#!/usr/bin/env python3
"""Phase 1：量測 bridge_app agent_loop.dart L624-670 硬截斷在 ContextBench kv_store 上的資訊存活率。

對照組（不截斷）vs 實驗組（L627 起 messages>16 觸發截斷）。
截斷規則 1:1 移植自 agent_loop.dart：
  - 保留 messages[0]（system）、messages[1]（最初任務）
  - 中間訊息：工具結果只留工具名+前80字；assistant 只留前60字
  - 保留最近 8 則
"""
import json, sys, urllib.request

API = "https://datasets-server.huggingface.co/rows?dataset=context-language-model%2FContextBench&config=kv_store&split=test&offset={o}&length=100"

def fetch_tasks(n_families_all=False):
    rows = []
    offset = 0
    while True:
        with urllib.request.urlopen(API.format(o=offset), timeout=60) as r:
            d = json.load(r)
        batch = d.get("rows", [])
        if not batch:
            break
        rows.extend(batch)
        offset += len(batch)
        if offset >= d.get("num_rows_total", 0):
            break
    return rows

def dart_truncate(messages):
    """agent_loop.dart L627-666 的 1:1 移植（含同款 80/60 字截斷）。"""
    if len(messages) <= 16:
        return messages, False
    kept = [messages[0], messages[1]]
    middle = messages[2:len(messages) - 8]
    summary_parts = []
    for m in middle:
        text = m["content"] if isinstance(m["content"], str) else "[含截圖]"
        if text.startswith("工具 ") and "執行結果" in text:
            import re
            mm = re.match(r"工具 (\w+) 的執行結果", text)
            name = mm.group(1) if mm else "unknown"
            summary_parts.append(f"[{name} 結果: {text[:80]}...]")
        elif m["role"] == "assistant":
            summary_parts.append(f"[AI: {text[:60]}...]")
    if summary_parts:
        kept.append({"role": "user", "content": "〔歷史摘要〕之前做過：\n" + "\n".join(summary_parts)})
    kept.extend(messages[-8:])
    return kept, True

def kv_to_messages(task):
    """把 ContextBench kv_store 任務轉成 agent_loop 形狀的 messages。
    chunks = 串流進對話的操作區塊（SET-BATCH / GET），模擬工具執行結果訊息。"""
    msgs = [
        {"role": "system", "content": "你是橋樑 App 的原生 Agent。"},
        {"role": "user", "content": "維護鍵值庫並回答後續查詢。"},
    ]
    for ch in task["chunks"]:
        body = ch["body"]
        msgs.append({"role": "user",
                     "content": f"工具 kv_exec 的執行結果：\n{ch['header']}\n{body}"})
    # 查詢階段（最後一段訊息 = 使用者要求作答）
    gold = json.loads(task["gold"])
    qkeys = [q["key"] for q in gold["queries"]]
    msgs.append({"role": "user", "content": "請回答以下鍵的值：\n" + "\n".join(qkeys)})
    return msgs, gold

def recall_from_context(context_text, gold):
    """從（截斷後的）context 文字中找查詢值。值有 #hash 尾碼，用整值精確匹配。"""
    hit = 0
    for q in gold["queries"]:
        if q["value"] in context_text:
            hit += 1
    return hit, len(gold["queries"])

def main():
    print("下載 ContextBench …", file=sys.stderr)
    rows = fetch_tasks()
    kv = [r["row"] for r in rows if r["row"]["family"] == "kv_store"]
    print(f"共 {len(rows)} 任務，kv_store 家族 {len(kv)} 件", file=sys.stderr)

    results = []
    for t in kv:
        msgs, gold = kv_to_messages(t)
        full_text = "\n".join(m["content"] if isinstance(m["content"], str) else "" for m in msgs)
        base_hit, nq = recall_from_context(full_text, gold)
        trunc, did = dart_truncate(msgs)
        trunc_text = "\n".join(m["content"] if isinstance(m["content"], str) else "" for m in trunc)
        trunc_hit, _ = recall_from_context(trunc_text, gold)
        results.append({
            "task_id": t["task_id"], "level": t["level"], "n_msgs": len(msgs),
            "truncated": did, "queries": nq,
            "recall_full": base_hit / nq, "recall_trunc": trunc_hit / nq,
            "chars_full": len(full_text), "chars_trunc": len(trunc_text),
        })

    out = "phase1_results.json"
    with open(out, "w") as f:
        json.dump(results, f, ensure_ascii=False, indent=2)
    n = len(results)
    avg_full = sum(r["recall_full"] for r in results) / n
    avg_trunc = sum(r["recall_trunc"] for r in results) / n
    trig = sum(1 for r in results if r["truncated"])
    print(f"\n=== Phase 1 結果（kv_store {n} 件，截斷觸發 {trig} 件）===")
    print(f"不截斷 recall   : {avg_full:.1%}")
    print(f"L624 硬截斷 recall: {avg_trunc:.1%}")
    print(f"字符量 full→trunc: {sum(r['chars_full'] for r in results)} → {sum(r['chars_trunc'] for r in results)}")
    by_level = {}
    for r in results:
        by_level.setdefault(r["level"], []).append(r)
    for lv in sorted(by_level):
        rs = by_level[lv]
        print(f"  {lv}: full={sum(x['recall_full'] for x in rs)/len(rs):.1%} trunc={sum(x['recall_trunc'] for x in rs)/len(rs):.1%} (n={len(rs)})")

if __name__ == "__main__":
    main()
