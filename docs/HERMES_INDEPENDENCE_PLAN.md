# Hermes 獨立化計畫（Hermes Independence Plan）

> Blue 令 2026-11-27：「原則上我希望我們的 APP 能夠獨立執行，不需要其他系統，這樣邏輯才說得通。」
> 大搬家後能搬進 APP 執行的就搬進 APP，減少對 Hermes 的依賴。

## 已獨立（查證 2026-11-27，零行動需求）

| 子系統 | 證據 |
|---|---|
| **Skills／插槽** | 202+ skill 實體檔在 App 容器 `Documents/skills/`（真檔非 symlink）；插槽 index 指向 `skill://` App 自有命名空間；`HermesSkillsMigration` 只是出生地搬遷器，來源不存在時安靜返回 |
| **開光（8420 MCP）** | `BridgeMcpServer` 是 App 內建 shelf server，App 啟動自拉；token 在 App 容器 Application Support。**依賴方向是 Hermes→App（Hermes 當 client）**，刪 Hermes 開光照跑，任何 agent 都能連 |
| 對話／記憶／畫布／向量庫 | 全在 App 容器 DB，agent_loop 零 Hermes runtime 引用 |

## 待獨立化作業（按風險排序）

### J1 排程真相源搬進 App（✅ 2026-11-27 完工＋驗收）

- **已交付**：`AppScheduleStore`（`lib/services/app_schedule_store.dart`）——真相源＝App 容器 `Application Support/<APP_SUPPORT_DIR>/schedule_store.json`（schema 照 Hermes jobs.json 原樣零翻譯）。首次讀取冪等 bootstrap（66 jobs 已搬入，帶 migrated_from provenance）；`ScheduleRegistry.loadAll/setJobEnabled` 全改走 store；上下架寫 store＋best-effort 鏡射回 Hermes（過渡期執行引擎同步；Hermes 不存在＝靜默跳過）。
- **daemon 閘門**（未爆彈拆除）：`bin/bridge_daemon.dart` `_scanAndFire` 硬攔 params.paused / params.enabled=false / 頂層 enabled=false；`ScheduleJob` 增 `topLevelEnabled` 欄＋`name` fallback。新版 daemon 已編譯部署（launchd kickstart 重啟驗證 49310 運行中）。
- **測試**：`app_schedule_store_test.dart` 8 案（含★獨立性驗收：Hermes 刪掉讀寫照常）；registry/lastrun/task_migration/task_toggle/galaxy_missions 回歸全過（33/33）；真容器驗收 harness `test/tools/run_j1_acceptance_test.dart`（66 jobs 搬入＋Hermes 模擬消失＋toggle 來復原）；daemon 閘門實測（active 觸發、paused/disabled 被攔）。
- **誠實邊界（→J1b 另案）**：任務**執行引擎**（prompt→LLM→Discord 推送）仍由 Hermes scheduler 承擔——`HermesCronService`（taskRunNow 通道）也依賴 hermes 二進位。J1 交付的是「Hermes 刪掉，排程定義／卡面／上下架／歷史資料全健在」。
- **J1b 時點（Blue 2026-11-27 拍板）：等大搬家後、任務全搬進 App 才做**——先把貨全搬進房子，再換引擎。J1b＝App 內建執行引擎（daemon P3/P4 路線：IPC 通知 App 執行 DAG）。

### J2 開發期殘留常數清理（P2——開源發佈前必做）

- `HermesMigrationService.hermesHome`、`hermes_incremental_update_service` 等寫死 `<HOME>/...` 常數——這些是開發機一次性搬遷器，開源版要拔除或改為環境偵測
- 各檔的 `<HOME>` 硬編碼（tray、galaxy、compass 等）統一改設定化
- 注意：MCP 安檢閘門（hermes_skills_gate）已把 `/Users/` 路徑列 RED——自家程式碼也要過同款標準

## 開源釋出敘事

「App 自己就是完整的房子」——開光不需要任何外部服務、skills／記憶／排程全在 App 內。Hermes 是開發者／進階用戶的可選引擎，不是前置條件。
