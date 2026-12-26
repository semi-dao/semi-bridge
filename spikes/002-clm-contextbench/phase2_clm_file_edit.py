#!/usr/bin/env python3
"""Phase 2：最小 CLM 形狀（context-as-file + OFFLOAD/READ_STORE）在 ContextBench kv_store R130 上。

對照 Phase 1 的 L624 硬截斷（0%）。CLM 設計：
  - context 是一個檔案，LLM 可用兩個動作編輯：
      OFFLOAD <header>        把整個區塊搬到 store（context 變小，store 不佔窗口）
      READ_STORE <pattern>    從 store 撈回匹配行（限最後答題階段）
  - 機械預算鐵則：context 檔 > 6000 字 → 中段無情壓縮（模擬溢出，跟 Phase 1 同殘酷）
  - 模型：本地 E4B @ 18789（向量工作流——重活本地做）
"""
import json, re, sys, os, time, urllib.request, urllib.error

# LLM 端點：預設本地 E4B；可用環境變數切 GLM-5.3
#   GLM=1 python3 phase2_clm_file_edit.py 8   →  走 z.ai coding 端點 + glm-5.3
def _load_key():
    for ln in open(os.path.expanduser("~/.hermes/.env")):
        m = re.match(r"GLM_API_KEY=(.+)", ln.strip())
        if m:
            return m.group(1).strip("\"'")
    return ""

USE_GLM = os.environ.get("GLM") == "1"
if USE_GLM:
    LLM = "https://api.z.ai/api/coding/paas/v4/chat/completions"
    KEY = _load_key()
    MODEL = "glm-5.3"
else:
    LLM = "http://127.0.0.1:18789/v1/chat/completions"
    KEY = None
    MODEL = "e4b"

BUDGET = 6000  # chars，故意壓得比 R130 全文 28k 小很多

def chat(messages, max_tokens=1200, retries=5):
    body = json.dumps({"model": MODEL, "messages": messages,
                       "max_tokens": max_tokens, "temperature": 0.2}).encode()
    for i in range(retries):
        try:
            hdr = {"Content-Type": "application/json"}
            if KEY:
                hdr["Authorization"] = "Bearer " + KEY
            req = urllib.request.Request(LLM, data=body, headers=hdr)
            with urllib.request.urlopen(req, timeout=300) as r:
                d = json.load(r)
            msg = d["choices"][0]["message"]
            return (msg.get("content") or msg.get("reasoning_content") or "").strip()
        except urllib.error.HTTPError as e:
            if e.code in (429, 500, 503) and i < retries - 1:
                time.sleep(10 * (i + 1))
                continue
            raise
        except Exception:
            if i == retries - 1:
                raise
            time.sleep(3)
    return ""

def parse_blocks(context_text):
    """把 context 檔切成 (header, block) 串列。"""
    lines = context_text.split("\n")
    blocks, cur_header, cur = [], None, []
    for ln in lines:
        m = re.match(r"^== (\S+.*)$", ln)
        if m:
            if cur_header is not None:
                blocks.append((cur_header, "\n".join(cur)))
            cur_header, cur = m.group(1), []
        else:
            cur.append(ln)
    if cur_header is not None:
        blocks.append((cur_header, "\n".join(cur)))
    return blocks

def enforce_budget(context_text):
    """機械預算：超過 BUDGET → 砍中段（跟 L624 同哲學：中間的先死）。"""
    if len(context_text) <= BUDGET:
        return context_text, False
    blocks = parse_blocks(context_text)
    if len(blocks) <= 2:
        return context_text, True
    keep_head, keep_tail = blocks[:1], blocks[-2:]
    mid = blocks[1:-2]
    # 無情壓縮中段：每塊只留 header 行
    mid_summary = "\n".join(f"== {h}\n[offloaded-by-budget]" for h, _ in mid)
    parts = ["\n".join(b for _, b in keep_head), mid_summary,
             "\n".join(b for _, b in keep_tail)]
    rebuilt = "\n".join(parts)
    return rebuilt[:BUDGET * 2], True  # 留 2x 緩衝避免全滅

def run_task(task):
    chunks = task["chunks"]
    gold = json.loads(task["gold"])
    qkeys = [q["key"] for q in gold["queries"]]

    # 1) 串流：chunks 進 context 檔
    context_file = "\n".join(f"== {c['header']}\n{c['body']}" for c in chunks)

    # 2) CLM 編輯輪：模型自己決定 offload 什麼
    sys_prompt = (
        "You are a Context Language Model agent. Your context is an editable FILE. "
        "You manage it yourself.\n"
        "Actions (one per line):\n"
        "OFFLOAD <header-substring>  - move that whole block out of context into your STORE (store keeps everything, does not consume context budget)\n"
        "DONE - finish editing\n"
        f"RULE: your context budget is {BUDGET} chars. Anything you keep beyond budget gets destroyed by middle-compression. Offload bulk, keep what matters."
    )
    edit_reply = chat([
        {"role": "system", "content": sys_prompt},
        {"role": "user", "content":
            f"CONTEXT FILE:\n{context_file[:12000]}\n\n"
            f"(total {len(context_file)} chars, budget {BUDGET})\n"
            "Decide what to OFFLOAD. Output OFFLOAD lines then DONE."},
    ])
    store_lines = []
    for m in re.finditer(r"OFFLOAD\s+(\S+)", edit_reply or ""):
        pat = m.group(1)
        blocks = parse_blocks(context_file)
        kept = []
        for h, b in blocks:
            if pat in h or pat in b[:200]:
                store_lines.append(b)  # 搬進 store
            else:
                kept.append(f"== {h}\n{b}")
        context_file = "\n".join(kept)
    store_text = "\n".join(store_lines)

    # 3) 機械預算（模型沒搬夠 → 殘酷壓縮，但 store 還在）
    context_after_edit = context_file
    context_file, overflowed = enforce_budget(context_file)

    # 4) 答題輪：可 READ_STORE
    q_prompt = (f"CONTEXT FILE:\n{context_file}\n\n"
                f"(You also have a STORE with offloaded blocks: {len(store_lines)} blocks, {len(store_text)} chars)\n"
                "Answer these key queries with their EXACT stored value (words + #hash):\n"
                + "\n".join(qkeys) +
                "\nIf a value is not in context, output READ_STORE <key> lines to fetch it first. "
                "Be terse: no preamble, READ_STORE lines only.")
    a1 = chat([{"role": "system", "content": sys_prompt},
               {"role": "user", "content": q_prompt}], max_tokens=4000)
    fetches = re.findall(r"READ_STORE\s+(\S+)", a1 or "")
    if fetches:
        fetched = []
        for k in fetches[:len(qkeys) + 4]:
            for ln in store_text.split("\n"):
                if re.search(rf"\b{re.escape(k)}\b", ln):
                    fetched.append(ln)
        final = chat([{"role": "system", "content": sys_prompt},
                      {"role": "user", "content": q_prompt},
                      {"role": "assistant", "content": a1},
                      {"role": "user", "content": "STORE lookup results:\n" + ("\n".join(fetched) if fetched else "(no match)") + "\n\nNow output final answers, one per line: KEY = value. No preamble."}], max_tokens=4000)
    else:
        final = a1

    hits = sum(1 for q in gold["queries"] if q["value"] and q["value"] in (final or ""))
    return {"task_id": task["task_id"], "hits": hits, "queries": len(gold["queries"]),
            "offloaded_blocks": len(store_lines), "context_chars": len(context_file),
            "overflowed": overflowed, "used_read_store": bool(fetches), "final": final}

def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 3
    with open("kv_r130.json") as f:
        tasks = json.load(f)[:n]
    results = []
    for t in tasks:
        r = run_task(t)
        results.append(r)
        print(f"{r['task_id']}: {r['hits']}/{r['queries']}  offload={r['offloaded_blocks']}塊 "
              f"ctx={r['context_chars']}字 overflow={r['overflowed']} read_store={r['used_read_store']}", flush=True)
    total_h = sum(r["hits"] for r in results)
    total_q = sum(r["queries"] for r in results)
    print(f"\n=== Phase 2（CLM 形狀, budget {BUDGET}字, n={len(results)}）===")
    print(f"recall: {total_h}/{total_q} = {total_h/total_q:.1%}   (對照 Phase1 硬截斷 = 0%)")
    with open("phase2_results.json" if not USE_GLM else "phase2_results_glm.json", "w") as f:
        json.dump(results, f, ensure_ascii=False, indent=2)

if __name__ == "__main__":
    main()
