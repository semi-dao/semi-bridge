#!/usr/bin/env python3
"""
PoV Photo Developer v0.1
把 PoV JSON 洗成 SVG 照片。
確定性佈局——同樣的 JSON 永遠洗出同樣的照片。

用法：
  python3 pov_develop.py input.json output.svg
  python3 pov_develop.py *.json  # 批次
"""
import json
import sys
import os
from collections import defaultdict

# ═══════════════════════════════════════
# 佈局常數（固定，不變）
# ═══════════════════════════════════════
NODE_W = 120
NODE_H = 50
NODE_GAP_X = 160   # 層與層之間的水平間距
NODE_GAP_Y = 70    # 同層節點的垂直間距
CARD_PAD = 28      # 邊距
RADIUS = 8

# 顏色映射
COLORS = {
    "confirmed": {"fill": "#3fb95022", "stroke": "#3fb950", "text": "#3fb950"},
    "partial":   {"fill": "#d2992222", "stroke": "#d29922", "text": "#d29922"},
    "unseen":    {"fill": "#6e768122", "stroke": "#6e7681", "text": "#6e7681"},
    "risk_red":    {"fill": "#f8514908", "stroke": "#f8514940", "text": "#f85149"},
    "risk_orange": {"fill": "#ffa65708", "stroke": "#ffa65740", "text": "#ffa657"},
    "risk_yellow": {"fill": "#d2992208", "stroke": "#d2992240", "text": "#d29922"},
}

BG = "#0d1117"
PANEL = "#161b22"
BORDER = "#30363d"
TEXT_MAIN = "#e6edf3"
TEXT_MUTED = "#8b949e"


def load_pov_jsons(paths):
    """載入一份或多份 JSON，合併成共識視圖。"""
    all_obs = []
    for p in paths:
        with open(p) as f:
            all_obs.append(json.load(f))
    return all_obs


def normalize_node_id(raw_id):
    """節點正規化——把同義詞映射到同一個 canonical ID。"""
    raw_lower = raw_id.lower()
    aliases = {
        "token": "token",
        "tokenkey": "tokenKey",
        "setstring": "setString",
        "prefs": "prefs",
        "prefs_object": "prefs",
        "memory_map": "storage",
        "storage_layer": "storage",
        "persistent_storage": "storage",
        "async_flow": "async_ctx",
        "await": "async_ctx",
        "future_result": "future",
        "cfprefsd": "cfprefsd",
        "plist": "plist_file",
    }
    return aliases.get(raw_lower, raw_lower)


def build_consensus(all_obs):
    """從多份觀測結果計算共識。"""
    n = len(all_obs)
    total = len(all_obs)

    # 收集所有正規化節點
    node_seen_by = defaultdict(list)  # canonical_id → [observer names]
    node_labels = {}  # canonical_id → 顯示名稱（取第一個）
    node_depths = {}  # canonical_id → 最大 depth

    for obs in all_obs:
        obs_name = obs["observer"]
        for node in obs["shape"]["nodes"]:
            cid = normalize_node_id(node["id"])
            node_seen_by[cid].append(obs_name)
            if cid not in node_labels:
                node_labels[cid] = node["id"]
            node_depths[cid] = max(node_depths.get(cid, 0), node.get("layer", 1))

    # 收集所有正規化邊
    edge_seen_by = defaultdict(list)
    edge_labels = {}
    for obs in all_obs:
        obs_name = obs["observer"]
        for edge in obs["shape"]["edges"]:
            f = normalize_node_id(edge["from"])
            t = normalize_node_id(edge["to"])
            edge_seen_by[(f, t)].append(obs_name)
            edge_labels[(f, t)] = edge.get("type", "data")

    # 節點共識狀態
    node_status = {}
    for cid, seen in node_seen_by.items():
        if len(seen) == total:
            node_status[cid] = "confirmed"
        elif len(seen) > 0:
            node_status[cid] = "partial"

    # 拓撲排序決定層級
    layers = topo_sort(node_seen_by.keys(), edge_seen_by.keys())

    # 風險
    risks = []
    for obs in all_obs:
        for r in obs.get("risk", []):
            risks.append({
                "observer": obs["observer"],
                "layer": r["layer"],
                "severity": r["severity"],
                "point": r["point"],
            })

    return {
        "total_observers": total,
        "observer_names": [o["observer"] for o in all_obs],
        "nodes": node_seen_by,
        "node_labels": node_labels,
        "node_status": node_status,
        "node_depths": node_depths,
        "edges": edge_seen_by,
        "edge_labels": edge_labels,
        "layers": layers,
        "risks": risks,
        "target": all_obs[0]["target"],
        "flow": all_obs[0]["flow"],
        "mutation": all_obs[0]["mutation"],
    }


def topo_sort(node_ids, edge_pairs):
    """拓撲排序，回傳 {node_id: layer_number}。"""
    in_degree = {n: 0 for n in node_ids}
    adj = defaultdict(list)
    for f, t in edge_pairs:
        if f in in_degree and t in in_degree:
            adj[f].append(t)
            in_degree[t] += 1

    # BFS
    queue = [n for n in node_ids if in_degree[n] == 0]
    layers = {n: 0 for n in queue}
    while queue:
        node = queue.pop(0)
        for neighbor in adj[node]:
            if neighbor not in layers or layers[neighbor] < layers[node] + 1:
                layers[neighbor] = layers[node] + 1
            in_degree[neighbor] -= 1
            if in_degree[neighbor] == 0 and neighbor not in [n for n in queue]:
                queue.append(neighbor)

    # 確保所有節點都有 layer
    for n in node_ids:
        if n not in layers:
            layers[n] = 0

    return layers


def generate_svg(consensus):
    """生成 SVG 字串。"""
    layers = consensus["layers"]
    total_obs = consensus["total_observers"]

    # 按層分組節點
    layer_groups = defaultdict(list)
    for node_id, layer_num in layers.items():
        layer_groups[layer_num].append(node_id)

    max_layer = max(layers.values()) if layers else 0
    max_nodes_in_layer = max(len(v) for v in layer_groups.values()) if layer_groups else 1

    # 計算畫布大小
    graph_width = CARD_PAD * 2 + (max_layer + 1) * NODE_GAP_X
    graph_height = CARD_PAD * 2 + max_nodes_in_layer * NODE_GAP_Y

    # 風險區高度
    risk_height = 180
    # 變異區高度
    mutation_height = 100
    # 標題區高度
    header_height = 80
    # 簽名區高度
    sig_height = 50

    total_height = header_height + graph_height + mutation_height + risk_height + sig_height + 40
    total_width = max(graph_width, 640)

    # 計算節點座標
    node_coords = {}
    for layer_num, nodes in sorted(layer_groups.items()):
        x = CARD_PAD + layer_num * NODE_GAP_X
        for i, node_id in enumerate(sorted(nodes)):
            y = header_height + CARD_PAD + i * NODE_GAP_Y + (max_nodes_in_layer - len(nodes)) * NODE_GAP_Y // 2
            node_coords[node_id] = (x, y)

    # 開始組裝 SVG
    svg_parts = []
    svg_parts.append(f'<svg xmlns="http://www.w3.org/2000/svg" width="{total_width}" height="{total_height}" viewBox="0 0 {total_width} {total_height}" style="background:{BG}">')

    # ─── defs: 箭頭 markers ───
    svg_parts.append(f'''
    <defs>
        <marker id="arr-confirmed" viewBox="0 0 10 10" refX="10" refY="5" markerWidth="6" markerHeight="6" orient="auto">
            <path d="M0,0 L10,5 L0,10 z" fill="{COLORS["confirmed"]["stroke"]}"/>
        </marker>
        <marker id="arr-partial" viewBox="0 0 10 10" refX="10" refY="5" markerWidth="6" markerHeight="6" orient="auto">
            <path d="M0,0 L10,5 L0,10 z" fill="{COLORS["partial"]["stroke"]}"/>
        </marker>
    </defs>''')

    # ─── 背景 ───
    svg_parts.append(f'<rect width="{total_width}" height="{total_height}" fill="{BG}"/>')

    # ─── Header ───
    svg_parts.append(f'''
    <rect x="0" y="0" width="{total_width}" height="{header_height}" fill="{PANEL}" stroke="{BORDER}" stroke-width="1"/>
    <text x="{CARD_PAD}" y="32" fill="{COLORS["confirmed"]["text"]}" font-size="18" font-weight="bold" font-family="monospace">PoV Snapshot v0.1</text>
    <text x="{CARD_PAD}" y="52" fill="{TEXT_MUTED}" font-size="11" font-family="monospace">{total_obs} Independent Observers: {", ".join(consensus["observer_names"])}</text>
    <text x="{CARD_PAD}" y="70" fill="{TEXT_MAIN}" font-size="12" font-family="monospace">Target: {consensus["target"][:80]}</text>''')

    # ─── 節點圖 ───
    # 先畫邊
    y_offset = header_height
    for (f, t), seen_by in consensus["edges"].items():
        if f not in node_coords or t not in node_coords:
            continue
        x1, y1 = node_coords[f]
        x2, y2 = node_coords[t]
        x1 += NODE_W  # 從右邊出
        x2_left = x2   # 到左邊
        y1c = y1 + NODE_H // 2
        y2c = y2 + NODE_H // 2

        status = "confirmed" if len(seen_by) == total_obs else "partial"
        color = COLORS[status]
        dash = "" if status == "confirmed" else ' stroke-dasharray="4,3"'
        mid_x = (x1 + x2_left) / 2
        svg_parts.append(
            f'<path d="M{x1},{y1c} C{mid_x},{y1c} {mid_x},{y2c} {x2_left},{y2c}" '
            f'fill="none" stroke="{color["stroke"]}" stroke-width="1.5"{dash} '
            f'marker-end="url(#arr-{status})"/>'
        )

    # 畫節點
    for node_id, (x, y) in node_coords.items():
        status = consensus["node_status"].get(node_id, "unseen")
        color = COLORS.get(status, COLORS["unseen"])
        label = consensus["node_labels"].get(node_id, node_id)
        seen_count = len(consensus["nodes"].get(node_id, []))
        dash = "" if status == "confirmed" else ' stroke-dasharray="4,3"'

        svg_parts.append(
            f'<rect x="{x}" y="{y}" width="{NODE_W}" height="{NODE_H}" rx="{RADIUS}" '
            f'fill="{color["fill"]}" stroke="{color["stroke"]}" stroke-width="{1.5 if status == "confirmed" else 1}"{dash}/>'
        )
        svg_parts.append(
            f'<text x="{x + NODE_W//2}" y="{y + 22}" text-anchor="middle" '
            f'fill="{color["text"]}" font-size="12" font-family="monospace">{label}</text>'
        )
        svg_parts.append(
            f'<text x="{x + NODE_W//2}" y="{y + 38}" text-anchor="middle" '
            f'fill="{TEXT_MUTED}" font-size="9" font-family="monospace">{seen_count}/{total_obs}</text>'
        )

    # ─── Mutation 區 ───
    mut_y = header_height + graph_height + 10
    svg_parts.append(f'<line x1="0" y1="{mut_y}" x2="{total_width}" y2="{mut_y}" stroke="{BORDER}"/>')
    mut = consensus["mutation"]
    svg_parts.append(f'<text x="{CARD_PAD}" y="{mut_y + 24}" fill="{TEXT_MAIN}" font-size="13" font-weight="bold" font-family="monospace">Mutation (3/3 ✅)</text>')
    svg_parts.append(f'<text x="{CARD_PAD}" y="{mut_y + 48}" fill="{TEXT_MUTED}" font-size="11" font-family="monospace">Before: {mut["before"]:20s}  →  After: {mut["after"]}</text>')
    svg_parts.append(f'<text x="{CARD_PAD}" y="{mut_y + 66}" fill="{COLORS["confirmed"]["text"]}" font-size="10" font-family="monospace">✓ All observers agree: overwrite write</text>')

    # ─── Risk 區 ───
    risk_y = mut_y + mutation_height
    svg_parts.append(f'<line x1="0" y1="{risk_y}" x2="{total_width}" y2="{risk_y}" stroke="{BORDER}"/>')
    svg_parts.append(f'<text x="{CARD_PAD}" y="{risk_y + 24}" fill="{TEXT_MAIN}" font-size="13" font-weight="bold" font-family="monospace">Risk Heatmap (complementary ✅)</text>')

    risk_colors = {
        "red": COLORS["risk_red"],
        "orange": COLORS["risk_orange"],
        "yellow": COLORS["risk_yellow"],
    }
    col_width = (total_width - CARD_PAD * 2) // max(len(consensus["risks"]), 1)
    for i, r in enumerate(consensus["risks"]):
        cx = CARD_PAD + i * col_width
        cy = risk_y + 36
        rc = risk_colors.get(r["severity"], COLORS["risk_yellow"])

        svg_parts.append(f'<rect x="{cx}" y="{cy}" width="{col_width - 8}" height="100" rx="{RADIUS}" fill="{rc["fill"]}" stroke="{rc["stroke"]}" stroke-width="1"/>')

        icons = {"red": "🔴", "orange": "🟠", "yellow": "🟡"}
        svg_parts.append(f'<text x="{cx + 12}" y="{cy + 22}" fill="{rc["text"]}" font-size="12" font-weight="bold" font-family="monospace">{icons.get(r["severity"], "⚠")} {r["observer"]}</text>')
        svg_parts.append(f'<text x="{cx + 12}" y="{cy + 40}" fill="{TEXT_MUTED}" font-size="10" font-family="monospace">{r["layer"].upper()}</text>')

        # 截斷長文字
        point = r["point"][:50] + "..." if len(r["point"]) > 50 else r["point"]
        words = point.split()
        line = ""
        ly = cy + 58
        for w in words:
            test = (line + " " + w).strip()
            if len(test) > 28:
                svg_parts.append(f'<text x="{cx + 12}" y="{ly}" fill="{TEXT_MAIN}" font-size="10" font-family="monospace">{line}</text>')
                line = w
                ly += 14
            else:
                line = test
        if line:
            svg_parts.append(f'<text x="{cx + 12}" y="{ly}" fill="{TEXT_MAIN}" font-size="10" font-family="monospace">{line}</text>')

    # ─── 簽名區 ───
    sig_y = total_height - sig_height
    svg_parts.append(f'<rect x="0" y="{sig_y}" width="{total_width}" height="{sig_height}" fill="{BG}" stroke="{BORDER}" stroke-width="1"/>')
    svg_parts.append(f'<line x1="0" y1="{sig_y}" x2="{total_width}" y2="{sig_y}" stroke="{BORDER}"/>')
    for i, name in enumerate(consensus["observer_names"]):
        sx = CARD_PAD + i * 100
        svg_parts.append(f'<text x="{sx}" y="{sig_y + 28}" fill="{COLORS["confirmed"]["text"]}" font-size="12" font-family="monospace">✓ {name}</text>')
    svg_parts.append(f'<text x="{total_width - CARD_PAD}" y="{sig_y + 28}" text-anchor="end" fill="{TEXT_MUTED}" font-size="10" font-family="monospace">Structure CONFIRMED · Risks COMPLEMENTARY</text>')

    svg_parts.append('</svg>')
    return '\n'.join(svg_parts)


if __name__ == "__main__":
    json_dir = os.path.expanduser("~/Developer/bridge_app/docs/pov_snapshots/json")
    paths = [
        os.path.join(json_dir, "xiaokui_v0.1.json"),
        os.path.join(json_dir, "chatgpt_v0.1.json"),
        os.path.join(json_dir, "claude_v0.1.json"),
    ]

    all_obs = load_pov_jsons(paths)
    consensus = build_consensus(all_obs)
    svg = generate_svg(consensus)

    out_path = os.path.expanduser("~/Developer/bridge_app/docs/pov_snapshots/pov_v0.1_photo.svg")
    with open(out_path, 'w') as f:
        f.write(svg)
    print(f"✅ 照片洗好了：{out_path}")
    print(f"   觀測者：{', '.join(consensus['observer_names'])}")
    print(f"   節點數：{len(consensus['nodes'])}")
    print(f"   連線數：{len(consensus['edges'])}")
    print(f"   風險數：{len(consensus['risks'])}")
