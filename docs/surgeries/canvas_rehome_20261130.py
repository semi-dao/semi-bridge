# 刀三：canvas_nodes 歸位手術（2026-11-30）
# 41 顆 default 節點按 props_json 特徵分 5 批 + 清理 zz-no-such 殭屍殘鉤
import io, json, sqlite3, os, shutil, datetime

BASE = os.path.expanduser('~/Library/Application Support/<APP_SUPPORT_DIR>')
DB = os.path.join(BASE, 'brain_container.db')
CJ = os.path.join(BASE, 'bridge_state', 'canvases.json')
VIN = os.path.join(BASE, 'bridge_state', 'conversations.json')

conn = sqlite3.connect(DB)
cur = conn.cursor()

# 批次規則（先驗總數=41）
rules = [
    # (目標 canvas_id, SQL WHERE)
    ('canvas-1130-relationship',
     "entity_id LIKE 'wf-1796%'"),  # 今天 5 顆（x -140~420 / y -180~380）
    ('canvas-1127-k1-memory',
     "entity_id IN ('wf-1795797604929-639008','wf-1795797604929-706517',"
     "'wf-1795797604929-707610','wf-1795797604929-752060',"
     "'wf-1795856731598-151413','wf-1795861427291-961327')"),  # K1守門員/記憶族＋K1・記憶樹 mermaid
    ('canvas-1127-covision',
     "entity_id = 'wf-1795869923406-765329'"),  # 人-AI 共視橋 mermaid
    ('canvas-1128-canvas-tutorial',
     "entity_id = 'wf-1795882533182-31276'"),  # 拖圖進畫布教學 mermaid
]
remaining = 41
for cid, where in rules:
    cur.execute("UPDATE canvas_nodes SET canvas_id=? WHERE canvas_id='default' AND " + where, (cid,))
    print(cid, 'moved', cur.rowcount)
    remaining -= cur.rowcount
# 11/26 架構圖批＝其餘全部（桌面主畫面/聊天控制器/LLM客戶端…＋架構 mermaid 286018）
cur.execute("UPDATE canvas_nodes SET canvas_id='canvas-1126-architecture' WHERE canvas_id='default'")
print('canvas-1126-architecture moved', cur.rowcount)
remaining -= cur.rowcount

# 殭屍 zz-no-such（App 關機已自行清節點，此處兜底＋清 dangling）
cur.execute("DELETE FROM canvas_nodes WHERE canvas_id='zz-no-such'")
print('zz-no-such nodes purged', cur.rowcount)

conn.commit()
cur.execute("SELECT canvas_id, COUNT(*) FROM canvas_nodes GROUP BY canvas_id")
print('FINAL:', dict(cur.fetchall()))
conn.close()

# canvases.json 補註冊（CanvasMetadata.toJson 格式）
now = datetime.datetime.now().astimezone().isoformat()
titles = {
    'canvas-1130-relationship': '關係圖（11/30 測試案）',
    'canvas-1126-architecture': '橋樑 App 架構圖（11/26）',
    'canvas-1127-k1-memory': '那包攤開：K1 守門員與記憶系統（11/27）',
    'canvas-1127-covision': '人機共視的橋（11/27）',
    'canvas-1128-canvas-tutorial': '畫布操作教學（11/28）',
}
existing = json.loads(io.open(CJ, encoding='utf-8').read() or '[]')
have = {c['id'] for c in existing}
for cid, title in titles.items():
    if cid not in have:
        existing.append({
            'id': cid, 'title': title,
            'status': 'completed',
            'createdAt': now, 'updatedAt': now,
        })
io.open(CJ, 'w', encoding='utf-8').write(json.dumps(existing, ensure_ascii=False, indent=2))
print('canvases.json registered', len(existing), 'entries')

# conversations.json：dangling canvasId='zz-no-such' 解除綁定
convs = json.loads(io.open(VIN, encoding='utf-8').read())
fixed = 0
for c in convs:
    if c.get('canvasId') == 'zz-no-such':
        c['canvasId'] = None
        fixed += 1
io.open(VIN, 'w', encoding='utf-8').write(json.dumps(convs, ensure_ascii=False))
print('dangling conversation bindings cleared', fixed)
print('SURGERY DONE')
