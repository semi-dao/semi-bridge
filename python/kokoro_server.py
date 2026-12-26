#!/usr/bin/env python3
"""
kokoro_server.py — Kokoro TTS HTTP Server
==========================================

Kokoro-82M 語音合成模型的本機 HTTP server。
使用 FastAPI 提供 REST API，支援同步與串流兩種合成模式。

依賴套件：
    pip install kokoro fastapi uvicorn misaki[zh]

模型：
    hexgrad/Kokoro-82M (82M 參數, Apache 2.0)

API 端點：
    GET  /health      — 健康檢查
    GET  /voices      — 列出可用聲音
    POST /tts         — 同步語音合成（回傳完整音檔）
    POST /tts/stream  — 串流語音合成（逐段回傳）

情緒控制（透過 style vector 優化）：
    支援 amused, anger, disgust, neutral, sleepiness
    參考：github.com/eryawww/kokoro_hack

使用方式：
    python3 kokoro_server.py --port 18900
"""

import argparse
import io
import logging
import sys
import time
from typing import Optional

import numpy as np
import uvicorn
from fastapi import FastAPI, HTTPException
from fastapi.responses import StreamingResponse, Response
from pydantic import BaseModel, Field

# ============================================================
# 日誌設定
# ============================================================
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [KokoroTTS] %(levelname)s: %(message)s",
    stream=sys.stderr,
)
logger = logging.getLogger(__name__)

# ============================================================
# Kokoro 模型載入
# ============================================================
_kokoro = None
_voices_cache: dict = {}
_model_loaded = False
_load_error: Optional[str] = None


def load_model():
    """載入 Kokoro 模型（延遲載入，首次請求時觸發）"""
    global _kokoro, _model_loaded, _load_error, _voices_cache

    if _model_loaded:
        return

    try:
        logger.info("正在載入 Kokoro-82M 模型...")
        from kokoro import KModel, KPipeline

        # 建立模型實例
        _kokoro = {
            "model": KModel().eval(),
            "pipeline_zh": KPipeline(lang_code="z"),  # 中文 pipeline
            "pipeline_en": KPipeline(lang_code="a"),  # 英文 pipeline
        }

        # 快取可用聲音列表
        _voices_cache = _discover_voices()

        _model_loaded = True
        logger.info(f"✅ Kokoro 模型載入完成，可用聲音：{len(_voices_cache)} 個")

    except ImportError as e:
        _load_error = f"缺少依賴套件：{e}。請執行 pip install kokoro misaki[zh]"
        logger.error(_load_error)
        _model_loaded = True  # 標記已嘗試，避免重複載入
    except Exception as e:
        _load_error = f"模型載入失敗：{e}"
        logger.error(_load_error)
        _model_loaded = True


def _discover_voices() -> dict:
    """探索可用的聲音檔案"""
    import os
    import glob

    voices = {}

    # Kokoro 聲音檔案通常在 voices/ 目錄下
    # 嘗試多個可能的路徑
    search_paths = [
        "voices",
        os.path.join(os.path.dirname(__file__), "..", "voices"),
        os.path.expanduser("~/.local/share/kokoro/voices"),
    ]

    # 中文聲音對照表
    zh_voice_names = {
        "zf_xiaoxiao": ("小曉", "female", "zh"),
        "zf_xiaobei": ("小貝", "female", "zh"),
        "zf_xiaoni": ("小霓", "female", "zh"),
        "zf_xiaoyi": ("小藝", "female", "zh"),
        "zm_yunjian": ("雲健", "male", "zh"),
        "zm_yunxi": ("雲希", "male", "zh"),
        "zm_yunxia": ("雲夏", "male", "zh"),
        "zm_yunyang": ("雲揚", "male", "zh"),
    }

    # 先加入已知中文聲音
    for voice_id, (name, gender, lang) in zh_voice_names.items():
        voices[voice_id] = {
            "id": voice_id,
            "name": name,
            "gender": gender,
            "language": lang,
        }

    # 搜尋實際聲音檔案（.pt 或 .wav 格式）
    for search_path in search_paths:
        if not os.path.isdir(search_path):
            continue
        for f in glob.glob(os.path.join(search_path, "*.pt")):
            voice_id = os.path.splitext(os.path.basename(f))[0]
            if voice_id not in voices:
                # 推測性別和語言
                lang = "zh" if voice_id.startswith(("zf_", "zm_")) else "en"
                gender = "female" if voice_id.startswith("zf_") or voice_id.startswith("af_") else "male"
                voices[voice_id] = {
                    "id": voice_id,
                    "name": voice_id,
                    "gender": gender,
                    "language": lang,
                }

    return voices


# ============================================================
# 情緒 style vector 優化
# ============================================================

# 情緒 → style vector 權重（參考 kokoro_hack）
# 這些權重會調整 Kokoro 的 style vector，讓語音帶有對應情緒色彩
EMOTION_STYLE_VECTORS = {
    "neutral": None,  # 不調整，使用原始聲音
    "amused": {
        # 愉悅：提升音調變化，加快節奏
        "pitch_shift": 0.15,
        "speed_factor": 1.08,
        "energy_boost": 0.1,
    },
    "anger": {
        # 憤怒：壓低音調，增強能量
        "pitch_shift": -0.2,
        "speed_factor": 1.1,
        "energy_boost": 0.25,
    },
    "disgust": {
        # 厭惡：降低能量，放慢
        "pitch_shift": -0.1,
        "speed_factor": 0.92,
        "energy_boost": -0.1,
    },
    "sleepiness": {
        # 困倦：大幅放慢，降低音調
        "pitch_shift": -0.15,
        "speed_factor": 0.85,
        "energy_boost": -0.15,
    },
}


def apply_emotion_to_audio(
    audio: np.ndarray,
    emotion: str,
    sensitivity: float = 0.5,
    sample_rate: int = 24000,
) -> np.ndarray:
    """
    對生成的音檔套用情緒 style vector 優化。

    參數：
        audio: 原始音檔 numpy 陣列
        emotion: 情緒標籤
        sensitivity: 敏感度 0.0–1.0（控制情緒強度）
        sample_rate: 取樣率

    回傳：調整後的音檔
    """
    style = EMOTION_STYLE_VECTORS.get(emotion)
    if style is None or style is None:
        return audio

    result = audio.copy().astype(np.float32)
    intensity = sensitivity  # 0.0 = 無效果, 1.0 = 完整效果

    # 音調偏移（透過重取樣實現簡易 pitch shift）
    pitch_shift = style.get("pitch_shift", 0.0) * intensity
    if abs(pitch_shift) > 0.01:
        # 簡易 pitch shift：調整重取樣比率
        ratio = 1.0 - pitch_shift
        if ratio > 0.5 and ratio < 2.0:
            new_length = int(len(result) / ratio)
            indices = np.linspace(0, len(result) - 1, new_length)
            result = np.interp(indices, np.arange(len(result)), result)

    # 能量調整
    energy_boost = style.get("energy_boost", 0.0) * intensity
    if abs(energy_boost) > 0.01:
        result = result * (1.0 + energy_boost)
        # 防止 clipping
        max_val = np.max(np.abs(result))
        if max_val > 0.99:
            result = result / max_val * 0.99

    # 速度調整（已在 TTS 生成時透過 speed 參數處理，此處做微調）
    speed_factor = style.get("speed_factor", 1.0)
    base_speed_adjust = 1.0 + (speed_factor - 1.0) * intensity * 0.3
    if abs(base_speed_adjust - 1.0) > 0.01:
        new_length = int(len(result) * base_speed_adjust)
        if new_length > 0:
            indices = np.linspace(0, len(result) - 1, new_length)
            result = np.interp(indices, np.arange(len(result)), result)

    return result


# ============================================================
# FastAPI 應用
# ============================================================

app = FastAPI(
    title="Kokoro TTS Server",
    description="Kokoro-82M 本機語音合成服務，支援中文與情緒控制",
    version="1.0.0",
)


# ============================================================
# 請求/回應模型
# ============================================================

class TtsRequest(BaseModel):
    """語音合成請求"""
    text: str = Field(..., description="要合成的文字", min_length=1, max_length=5000)
    voice: str = Field("zf_xiaoxiao", description="聲音名稱")
    speed: float = Field(1.0, ge=0.5, le=2.0, description="語速 0.5–2.0")
    emotion: Optional[str] = Field(None, description="情緒標籤（amused/anger/disgust/neutral/sleepiness）")
    emotion_sensitivity: float = Field(0.5, ge=0.0, le=1.0, description="情緒敏感度 0.0–1.0")
    # [小葵 2026-08-03] 混合聲音 (C3)
    secondary_voice: Optional[str] = Field(None, description="副聲音（混合用，null=不混合）")
    voice_blend: float = Field(1.0, ge=0.0, le=1.0, description="主聲音比例，1.0=全主, 0.0=全副, 0.7=70%主+30%副")


# ============================================================
# API 端點
# ============================================================

@app.get("/health")
async def health_check():
    """健康檢查端點"""
    load_model()

    if _load_error:
        return {
            "status": "error",
            "detail": _load_error,
            "model_loaded": False,
        }

    return {
        "status": "ok",
        "model_loaded": _model_loaded and _kokoro is not None,
        "voices_count": len(_voices_cache),
        "version": "1.0.0",
    }


@app.get("/voices")
async def list_voices():
    """列出所有可用聲音"""
    load_model()

    voices_list = list(_voices_cache.values())
    return {
        "voices": voices_list,
        "count": len(voices_list),
    }


@app.post("/tts")
async def synthesize(req: TtsRequest):
    """
    同步語音合成 — 等待完整音檔生成後回傳。

    回傳 WAV 格式音檔（audio/wav）。
    """
    load_model()

    if _kokoro is None:
        raise HTTPException(
            status_code=503,
            detail=_load_error or "Kokoro 模型未載入",
        )

    if req.voice not in _voices_cache:
        raise HTTPException(
            status_code=400,
            detail=f"未知聲音：{req.voice}。可用聲音：{list(_voices_cache.keys())}",
        )

    try:
        start_time = time.time()
        audio_bytes = _generate_audio(req)
        elapsed = time.time() - start_time

        logger.info(
            f"✅ 合成完成：voice={req.voice}, "
            f"text_len={len(req.text)}, "
            f"audio_size={len(audio_bytes)} bytes, "
            f"elapsed={elapsed:.2f}s"
        )

        return Response(
            content=audio_bytes,
            media_type="audio/wav",
            headers={
                "X-Audio-Format": "wav",
                "X-Sample-Rate": "24000",
                "X-Duration-Sec": f"{len(audio_bytes) / (24000 * 2):.2f}",
            },
        )

    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"❌ 合成失敗：{e}", exc_info=True)
        raise HTTPException(status_code=500, detail=f"語音合成失敗：{e}")


@app.post("/tts/stream")
async def synthesize_stream(req: TtsRequest):
    """
    串流語音合成 — 逐段回傳音檔資料。

    適合即時播放場景，減少首音延遲。
    回傳 audio/wav 串流。
    """
    load_model()

    if _kokoro is None:
        raise HTTPException(
            status_code=503,
            detail=_load_error or "Kokoro 模型未載入",
        )

    if req.voice not in _voices_cache:
        raise HTTPException(
            status_code=400,
            detail=f"未知聲音：{req.voice}。可用聲音：{list(_voices_cache.keys())}",
        )

    async def audio_stream():
        """逐段生成並回傳音檔資料"""
        try:
            # 依句號分段生成（減少首次回應延遲）
            segments = _split_text(req.text)
            for segment in segments:
                if not segment.strip():
                    continue
                seg_req = TtsRequest(
                    text=segment,
                    voice=req.voice,
                    speed=req.speed,
                    emotion=req.emotion,
                    emotion_sensitivity=req.emotion_sensitivity,
                )
                chunk_bytes = _generate_audio(seg_req)
                yield chunk_bytes

        except Exception as e:
            logger.error(f"❌ 串流合成失敗：{e}", exc_info=True)
            yield b""  # 發送空 chunk 表示結束

    return StreamingResponse(
        audio_stream(),
        media_type="audio/wav",
        headers={
            "X-Audio-Format": "wav",
            "X-Sample-Rate": "24000",
        },
    )


# ============================================================
# 內部函式
# ============================================================

def _generate_audio(req: TtsRequest) -> bytes:
    """
    呼叫 Kokoro 模型生成音檔。

    [小葵 2026-08-03] Phase 1 (C3): 支援混合聲音
    - 如果有 secondary_voice 且 voice_blend < 1.0 → 合成兩次並線性疊加
    - voice_blend 接近 1.0 時仍走單聲音快速路徑（避免浪費時間）

    回傳 WAV 格式的 bytes。
    """
    import torch
    import scipy.io.wavfile as wavfile

    # [小葵 2026-08-03] 混合聲音快速路徑：blend 接近 1.0 = 全主聲音，跳過副聲音合成
    use_blend = (
        req.secondary_voice is not None
        and req.secondary_voice != req.voice
        and req.voice_blend < 0.99  # 99% 以上當作全主
    )

    if use_blend:
        full_audio = _synthesize_blended_audio(req)
    else:
        full_audio = _synthesize_single_audio(req, voice=req.voice, speed=req.speed)

    # 套用情緒 style vector（只在最終結果上套用一次）
    if req.emotion and req.emotion != "neutral":
        full_audio = apply_emotion_to_audio(
            full_audio,
            req.emotion,
            req.emotion_sensitivity,
            sample_rate=24000,
        )

    # 轉為 16-bit PCM
    audio_int16 = (full_audio * 32767).clip(-32768, 32767).astype(np.int16)

    # 編碼為 WAV
    buffer = io.BytesIO()
    wavfile.write(buffer, 24000, audio_int16)
    return buffer.getvalue()


def _synthesize_single_audio(req: TtsRequest, voice: str, speed: float) -> np.ndarray:
    """
    合成單一聲音的音檔（不套情緒）。

    [小葵 2026-08-03] Phase 1 (C3): 抽出來給 _synthesize_blended_audio 共用
    """
    import torch

    pipeline = _kokoro["pipeline_zh"] if voice.startswith("z") else _kokoro["pipeline_en"]

    generator = pipeline(
        req.text,
        voice=voice,
        speed=speed,
    )

    audio_chunks = []
    for _, _, audio in generator:
        if isinstance(audio, torch.Tensor):
            audio_np = audio.cpu().numpy()
        else:
            audio_np = np.array(audio, dtype=np.float32)
        audio_chunks.append(audio_np)

    if not audio_chunks:
        raise RuntimeError(f"Kokoro 未產生任何音檔資料 (voice={voice})")

    return np.concatenate(audio_chunks)


def _synthesize_blended_audio(req: TtsRequest) -> np.ndarray:
    """
    混合聲音合成：style vector 層加權平均 → 單次合成。

    [小葵 2026-09-08] 根治版：
    舊做法（兩次合成+線性疊加音訊）= 兩個人同時講話——節奏、斷句、
    音高軌跡全不對齊，使用者實測「很混亂」。
    新做法：Kokoro 的聲音本體是 style vector（KModel.forward 的 ref_s），
    load_voice() 可直接回傳張量。兩向量加權平均後只合成一次，
    出來是單一「中間人」聲音，節奏斷句天然對齊。
    """
    import torch

    primary_pipe = _kokoro["pipeline_zh"] if req.voice.startswith("z") else _kokoro["pipeline_en"]
    secondary_name = req.secondary_voice or req.voice
    secondary_pipe = _kokoro["pipeline_zh"] if secondary_name.startswith("z") else _kokoro["pipeline_en"]

    v_primary = primary_pipe.load_voice(req.voice)
    v_secondary = secondary_pipe.load_voice(secondary_name)

    blend = float(req.voice_blend)
    blended = v_primary * blend + v_secondary * (1.0 - blend)
    blended = torch.as_tensor(blended, dtype=v_primary.dtype)

    logger.info(
        f"🎭 向量混合：{req.voice} ({blend:.0%}) + {secondary_name} ({1-blend:.0%}) "
        f"→ shape={tuple(blended.shape)} 單次合成"
    )

    generator = primary_pipe(req.text, voice=blended, speed=req.speed)

    audio_chunks = []
    for _, _, audio in generator:
        if isinstance(audio, torch.Tensor):
            audio_chunks.append(audio.cpu().numpy())
        else:
            audio_chunks.append(np.array(audio, dtype=np.float32))

    if not audio_chunks:
        raise RuntimeError(f"Kokoro 向量混合未產生音檔 (voice={req.voice}+{secondary_name})")

    return np.concatenate(audio_chunks)


def _split_text(text: str) -> list:
    """
    將文字依句號分段，用於串流模式。

    保留標點符號在段落末尾。
    """
    import re

    # 依中英文句號分段
    segments = re.split(r"(?<=[。！？!?；;])", text)

    # 合併過短的段落
    result = []
    buffer = ""
    for seg in segments:
        buffer += seg
        if len(buffer) >= 20:
            result.append(buffer)
            buffer = ""
    if buffer.strip():
        result.append(buffer)

    return result if result else [text]


# ============================================================
# 啟動入口
# ============================================================

def main():
    parser = argparse.ArgumentParser(description="Kokoro TTS HTTP Server")
    parser.add_argument(
        "--port",
        type=int,
        default=18900,
        help="HTTP server 端口（預設：18900）",
    )
    parser.add_argument(
        "--host",
        type=str,
        default="127.0.0.1",
        help="綁定地址（預設：127.0.0.1）",
    )
    parser.add_argument(
        "--preload",
        action="store_true",
        help="啟動時立即載入模型（而非延遲到首次請求）",
    )
    args = parser.parse_args()

    if args.preload:
        logger.info("預先載入模型...")
        load_model()

    logger.info(f"🚀 Kokoro TTS server 啟動中：http://{args.host}:{args.port}")
    uvicorn.run(
        app,
        host=args.host,
        port=args.port,
        log_level="info",
    )


if __name__ == "__main__":
    main()
