// agent_presence_overlay.dart
// [共視游標 Layer A · 小葵 2026-12-18] Agent 共視游標 overlay——蓋全 App 最上層，
// IgnorePointer 零攔截（Blue 拍板：純視覺，絕不吃手勢）。
//
// 語義（借鑑 Editroom AgentPresence，MIT）：
// - parkAgent 後游標以 300ms ease 從舊停駐點「移動」到新座標，然後停駐：
//   上下輕浮 bob（sin 波 ±2px、每游標不同相位）。
// - 12 秒無新動作 → 淡出 0.5s → 移除（prune）。
// - 造型：程式繪 CustomPainter 箭頭（18×24、白描邊、黑陰影、主體＝agent
//   指紋章色）＋名字標籤（半透明黑底圓角小籤、白字）。禁用 emoji/現成 icon。
//
// ⚠️ CPU 紀律（氣氛設計語言：repeat 動畫空燒先例 2026-10-05）：bob 用的
//    float controller 只在「有活著的游標」時 repeat，全部淡出即停——
//    零游標狀態絕不每幀空轉。
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;

import '../../services/presence_store.dart';

/// 共視游標 overlay。掛在 body Stack 的.children 末端（最上層）。
class AgentPresenceOverlay extends StatefulWidget {
  const AgentPresenceOverlay({super.key});

  @override
  State<AgentPresenceOverlay> createState() => _AgentPresenceOverlayState();
}

class _AgentPresenceOverlayState extends State<AgentPresenceOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _floatController = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  );

  // 每 agent 一條移動動畫（300ms ease）：from → to（依牆鐘時間插值）。
  final Map<String, _Glide> _glides = {};

  // 淡出中的游標（name → 淡出控制器），淡完即移除。
  final Map<String, AnimationController> _fadingOut = {};

  // [Layer B] 按下發光：scale 1.0→1.15（150ms 升）再回——beginAction 時觸發。
  // 依牆鐘時間插值（同 _Glide 慣例），零 controller、純渲染層算出。
  final Map<String, DateTime> _actionPulses = {};

  // 時鐘：TTL/移動插值需要定期重繪（500ms tick，純時序非 bob）。
  // ⚠️ 不用 AnimatedBuilder 驅動 _tick——build 內禁改狀態（setState during
  // build 慘案）。改掛 ticker 回調，只在 _hasAnyCursor 時運轉（零空燒）。
  Ticker? _clockTicker;

  @override
  void initState() {
    super.initState();
    PresenceStore.instance.addListener(_onStoreChanged);
  }

  /// TTL 偵測專用 ticker（500ms 節流）——有游標才存在，全場即銷毀。
  void _syncClockTicker() {
    if (_hasAnyCursor) {
      _clockTicker ??= createTicker(_onClockTick)..start();
    } else if (_clockTicker != null) {
      _clockTicker!.dispose();
      _clockTicker = null;
    }
  }

  Duration _lastTickElapsed = Duration.zero;

  void _onClockTick(Duration elapsed) {
    // 節流用 ticker 經過時間（非牆鐘 epoch）。16ms 級（=每幀）：淡出動畫
    // 需要每幀重繪，TTL 判定本身由 _tick 的牆鐘差決定，多跑無害。
    if (elapsed - _lastTickElapsed < const Duration(milliseconds: 16)) {
      return;
    }
    _lastTickElapsed = elapsed;
    if (!mounted) return;
    _tick();
  }

  @override
  void dispose() {
    PresenceStore.instance.removeListener(_onStoreChanged);
    _floatController.dispose();
    _clockTicker?.dispose();
    _clockTicker = null;
    for (final c in _fadingOut.values) {
      c.dispose();
    }
    _fadingOut.clear();
    super.dispose();
  }

  bool get _hasAnyCursor =>
      _glides.isNotEmpty || _fadingOut.isNotEmpty;

  void _syncFloatController() {
    // 有游標才 repeat（bob 需要每幀）；全空即停，零空燒。
    if (_hasAnyCursor) {
      if (!_floatController.isAnimating) _floatController.repeat();
    } else if (_floatController.isAnimating) {
      _floatController.stop();
    }
  }

  void _onStoreChanged() {
    if (!mounted) return;
    final now = presenceClock();
    final store = PresenceStore.instance;
    for (final a in store.agents) {
      final glide = _glides[a.name];
      // TTL 內又來新動作 → 打斷淡出、立刻回到全亮
      if (_fadingOut.containsKey(a.name)) {
        _fadingOut.remove(a.name)!.dispose();
      }
      if (glide == null) {
        // 首次出現：直接出現在座標（無從哪飛來的問題）
        _glides[a.name] = _Glide(from: Offset(a.x, a.y), to: Offset(a.x, a.y));
      } else if (glide.to.dx != a.x || glide.to.dy != a.y) {
        // 新動作：從目前位置 300ms ease 移動到新位置
        _glides[a.name] = _Glide(from: glide.current(now), to: Offset(a.x, a.y));
      }
    }
    // [Layer B] 按下發光：操作中（beginAction 未 endAction）→ 記 pulse 起點。
    // （beginAction 在 parkAgent 之後才呼叫，所以 _glides 必先建好。）
    for (final name in store.activeAgents) {
      _actionPulses.putIfAbsent(name, () => now);
    }
    // 操作結束（endAction）→ pulse 照走完 300ms 升降回 1.0（視覺自然收尾）。
    _actionPulses.removeWhere((name, _) =>
        !store.activeAgents.contains(name) &&
        !store.agents.any((a) => a.name == name));
    _syncFloatController();
    _syncClockTicker();
    setState(() {});
  }

  /// 時鐘 tick：檢查 TTL 期滿 → 開淡出；淡出完成（state=dismissed）→ 移除。
  void _tick() {
    final now = presenceClock();
    var dirty = false;
    // 淡出完成偵測（state-driven，不依賴 whenComplete 回調——fakeAsync/跳幀下
    // 回調可能不準時，這裡每幀檢查最穩）
    for (final entry in _fadingOut.entries.toList()) {
      if (entry.value.status == AnimationStatus.dismissed) {
        entry.value.dispose();
        _fadingOut.remove(entry.key);
        _glides.remove(entry.key);
        // [12-18 收口] 淡出完成必須同步回收 store 記錄——否則 build 照
        // store.agents 渲染、putIfAbsent 再生游標 → 永不消失（親驗抓包）。
        PresenceStore.instance.pruneExpired();
        dirty = true;
      }
    }
    // 全部清場 → 停 TTL ticker（零游標零 ticker，10-05 CPU 紀律）
    if (_glides.isEmpty && _fadingOut.isEmpty) {
      _syncClockTicker();
    }
    // [Layer B] 幽靈文字 2s+600ms 到期回收（同 TTL 慣例——store 端修剪）。
    PresenceStore.instance.pruneExpiredGhosts();
    // [Layer B] pulse 完成（acting=false 且超過收尾 150ms）→ 移除 pulse 記錄。
    _actionPulses.removeWhere((name, t) =>
        !PresenceStore.instance.isActing(name) &&
        now.difference(t) > const Duration(milliseconds: 300));
    for (final a in PresenceStore.instance.agents) {
      if (now.difference(a.parkedAt) > PresenceStore.presenceTtl &&
          !_fadingOut.containsKey(a.name)) {
        final c = AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 500),
          value: 1.0,
        );
        c.reverse();
        _fadingOut[a.name] = c;
        dirty = true;
      }
    }
    // 淡出啟動也要讓 TTL ticker 存活（淡出中=仍在場）
    if (_fadingOut.isNotEmpty) _syncClockTicker();
    // store 裡已被移除的幽靈記錄（防御：store prune 與本地表不同步）
    _glides.removeWhere(
        (name, _) => !_fadingOut.containsKey(name) && !PresenceStore.instance.agents.any((a) => a.name == name));
    if (dirty && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // ⚠️ 純函式渲染路徑：build 內禁改狀態（setState during build 慘案）。
    // TTL/淡出狀態變更全部由 ticker 回調（_onClockTick→_tick）驱动。
    // 重繪監聽＝float（bob 每幀）＋所有淡出中 controller（透明度每幀）。
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([
            _floatController,
            ..._fadingOut.values,
          ]),
          builder: (context, _) {
            final now = presenceClock();
            return Stack(
              children: [
                for (final a in PresenceStore.instance.agents)
                  _buildCursor(a, now),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCursor(AgentPresence a, DateTime now) {
    final glide =
        _glides.putIfAbsent(a.name, () => _Glide.from(a.x, a.y)); // build 內 putIfAbsent 是純緩存填充
    final base = glide.current(now);
    // bob：sin 波 ±2px、每游標不同相位（name hash，穩定不隨時間變）
    final phase = a.phaseSeed ??
        (a.name.codeUnits.fold<int>(0, (h, c) => h * 31 + c) % 100) /
                100 *
                2 *
                math.pi;
    final bob =
        2.0 * math.sin(_floatController.value * 2 * math.pi + phase);
    final fade = _fadingOut[a.name];
    final accent = Color(PresenceStore.accentOf(a.name));
    // [Layer B ①] 按下發光：scale 1.0→1.15（150ms ease 升）→回 1.0（300ms）。
    // 操作中（acting）＝升到 1.15 停住；endAction 後從頂點 300ms 降回。
    final acting = PresenceStore.instance.isActing(a.name);
    final pulseStart = _actionPulses[a.name];
    var scale = 1.0;
    if (pulseStart != null) {
      final t = now.difference(pulseStart).inMilliseconds;
      if (acting) {
        // 0-150ms 升（ease out），之後停 1.15
        scale = 1.0 +
            0.15 *
                Curves.easeOut
                    .transform((t.clamp(0, 150) / 150.0).toDouble());
      } else {
        // 收尾：150ms 內降回 1.0
        scale = 1.15 -
            0.15 *
                Curves.easeIn
                    .transform((t.clamp(0, 150) / 150.0).toDouble());
      }
    }
    // [Layer B ②] 打字幽靈：名牌旁文字（2s 內顯示，之後淡出）。
    final ghost = PresenceStore.instance.typeGhosts
        .cast<TypeGhostEntry?>()
        .firstWhere((g) => g!.name == a.name, orElse: () => null);
    return Positioned(
      left: 0,
      top: 0,
      child: Transform.translate(
        key: ValueKey('presence_cursor_${a.name}'),
        offset: Offset(base.dx, base.dy + bob),
        child: Opacity(
          opacity: fade == null ? 1.0 : fade.value,
          // [12-18 溢出收口] Row（名牌在游標右側、垂直置中）取代 Column——
          // Column（名牌在下方）在頂欄 y≈42 停駐時 bob 下壓爆 4px（BOTTOM
          // OVERFLOWED 實錄）；Row 總高=箭頭 30px，任何停駐高度都安全。
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // [Layer B] 發光縮放包在游標本體（箭頭）上，名牌不縮放。
              Transform.scale(
                key: ValueKey('presence_pulse_${a.name}'),
                scale: scale,
                child: SizedBox(
                  width: 24,
                  height: 30,
                  child: CustomPaint(painter: _ArrowCursorPainter(accent)),
                ),
              ),
              const SizedBox(width: 6),
              _NameTag(
                name: a.name,
                accent: accent,
                acting: acting,
                ghostText: ghost == null
                    ? null
                    : _ghostVisibleText(ghost.ghost, now),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 幽靈文字渲染值：2s 內全顯示；2s-2.6s 淡出期由 store 端回收（淡出動畫
  /// 留 600ms——這裡只判「還在不在」，文字一律全長顯示、透明度交給
  /// pruneExpiredGhosts 之前的窗口）。
  String? _ghostVisibleText(TypeGhost ghost, DateTime now) {
    final age = now.difference(ghost.shownAt);
    if (age > const Duration(seconds: 2, milliseconds: 600)) return null;
    return ghost.text;
  }
}

/// 名字標籤——半透明黑底圓角小籤、白字。
/// [Layer B] 狀態點：acting=true 亮（agent 色）、閒置暗綠——「操作中才亮，
/// 做完即滅」（狀態燈須真值鐵則）。ghostText＝打字幽靈（名牌下方一條）。
class _NameTag extends StatelessWidget {
  const _NameTag({
    required this.name,
    required this.accent,
    this.acting = false,
    this.ghostText,
  });

  final String name;
  final Color accent;
  final bool acting;
  final String? ghostText;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          key: ValueKey('presence_label_$name'),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
                color: accent.withValues(alpha: acting ? 1.0 : 0.8), width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // [Layer B ③] 讓位視覺：狀態點——操作中亮（agent 色＋光暈）、
              // 閒置暗綠（停駐旁觀）。
              Container(
                key: ValueKey('presence_status_dot_$name'),
                width: 6,
                height: 6,
                margin: const EdgeInsets.only(right: 4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: acting ? accent : const Color(0xFF4A7C59),
                  boxShadow: acting
                      ? [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.9),
                            blurRadius: 4,
                            spreadRadius: 0.5,
                          ),
                        ]
                      : null,
                ),
              ),
              Text(
                name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
        if (ghostText != null)
          // [Layer B] 打字幽靈——名牌下方同款小籤，斜體、較淡。
          Container(
            key: ValueKey('presence_ghost_$name'),
            margin: const EdgeInsets.only(top: 3, left: 2),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            constraints: const BoxConstraints(maxWidth: 200),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                  color: accent.withValues(alpha: 0.5), width: 0.8),
            ),
            child: Text(
              ghostText!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontSize: 10,
                fontStyle: FontStyle.italic,
                height: 1.2,
              ),
            ),
          ),
      ],
    );
  }
}

/// 箭頭游標造型——18×24 程式繪、白描邊、黑陰影、主體＝agent 色。
class _ArrowCursorPainter extends CustomPainter {
  _ArrowCursorPainter(this.accent);

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    // 18×24 箭頭（尖端左上 (0,0)）的經典指针形
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 17)
      ..lineTo(4.5, 13)
      ..lineTo(7.5, 19.5)
      ..lineTo(10.5, 18.2)
      ..lineTo(7.6, 11.9)
      ..lineTo(13.5, 11.4)
      ..close();
    canvas.save();
    canvas.translate(size.width * 0.14, size.height * 0.08);
    // 黑陰影
    canvas.drawShadow(path.shift(const Offset(1, 1.5)), Colors.black, 2, false);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    // 主體＝agent 指紋章色
    canvas.drawPath(path, Paint()..color = accent);
    // 白描邊
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = Colors.white,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ArrowCursorPainter old) => old.accent != accent;
}

/// 一條 300ms ease 的平移記錄（from → to，依 presence 時間源插值）。
class _Glide {
  _Glide({required this.from, required this.to})
      : startedAt = presenceClock();
  _Glide.from(double x, double y)
      : from = Offset(x, y),
        to = Offset(x, y),
        startedAt = presenceClock();

  final Offset from;
  final Offset to;
  final DateTime startedAt;

  Offset current(DateTime now) {
    final t = now.difference(startedAt);
    if (t.isNegative || t >= PresenceStore.moveDuration) return to;
    final p = Curves.ease
        .transform(t.inMilliseconds / PresenceStore.moveDuration.inMilliseconds);
    return from + (to - from) * p;
  }
}
