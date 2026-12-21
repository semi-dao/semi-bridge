import Cocoa
import ApplicationServices

/// [小葵 2026-12-05] 拖曳救援守衛（Drag Rescue）
///
/// 病：macOS 27.x 的 performWindowDragWithEvent: 回歸 bug（Apple Dev Forums
/// 834488 / Chromium 564169077）——標題欄拖曳對自繪 chrome 的 App
/// （Chromium/Electron/Flutter 系：Chrome、Discord、夥伴懸浮窗…）全滅，
/// WindowServer 每次拖曳都 log "no client initiated window drag trait
/// gesture to activate for mouse"，實體滑鼠與合成輸入法都死，
/// 要到登出（WindowServer 重啟）才清。
///
/// 解：listen-only tap 監看左鍵拖曳。按在別 App 標題欄（頂部 32px）且
/// 拖過 >6px 後 160ms，若視窗原地不動（= 手勢被 WindowServer 吞了），
/// 立刻接管：改用 AX kAXPositionAttribute 跟著游標搬窗。
/// 拖得動的健康視窗 → 位置檢查發現真的動了 → 自動解除，零干預零雙移。
/// 本 App 已有輔助使用權限，不需新增授權。
enum DragRescue {

    // MARK: 狀態
    private static var tapPort: CFMachPort?
    private static var armed = false            // 左鍵按在標題欄上
    private static var stallScheduled = false
    private static var takeover = false
    private static var targetPid: pid_t = 0
    private static var axWin: AXUIElement?
    private static var origOrigin = CGPoint.zero
    private static var origSize = CGSize.zero
    private static var downCursor = CGPoint.zero
    private static var lastCursor = CGPoint.zero
    private static var takeoverOrigin = CGPoint.zero
    private static var takeoverCursor = CGPoint.zero
    private static var lastSetPos: CGPoint?
    private static var draggedSinceArm = false

    // MARK: 啟動
    static func start() {
        guard tapPort == nil else { return }
        let mask = (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .listenOnly,               // 純觀察，一個事件都不吞
            eventsOfInterest: CGEventMask(mask),
            callback: callback, userInfo: nil
        ) else {
            dbg("tap 建立失敗（需輔助使用權限）")
            return
        }
        tapPort = port
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        dbg("拖曳救援守衛上崗（macOS 27 拖曳 bug 備胎）AXIsProcessTrusted=\(AXIsProcessTrusted())")
    }

    /// 除錯日誌走檔案（NSLog 在 debug.dylib 預載模式路由不到 syslog）
    static func dbg(_ s: String) {
        let line = "\(Date()): \(s)\n"
        let url = URL(fileURLWithPath: "/tmp/dragrescue.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.data(using: .utf8)?.write(to: url)
        }
    }

    // MARK: tap 回呼（main runloop，單執行緒無鎖）
    private static let callback: CGEventTapCallBack = { _, type, event, _ in
        switch type {
        case .leftMouseDown:    onDown(event.location)
        case .leftMouseDragged:
            onDrag(event.location)
            hookDrag(event.location)   // 接管中→跟著游標搬窗
        case .leftMouseUp:      onUp()
        default: break
        }
        return Unmanaged.passUnretained(event)
    }

    // MARK: 事件處理
    private static func onDown(_ p: CGPoint) {
        reset()
        guard let w = windowUnder(p) else { dbg("down @\(Int(p.x)),\(Int(p.y)) 無窗"); return }
        dbg("down on \(w.owner) @\(Int(p.x)),\(Int(p.y)) bounds=\(w.bounds)")
        // 只救「別人的 App 窗」：桌面/Dock/選單列不救
        if ["Dock", "Window Server", "WindowManager", "通知中心", "UserNotificationCenter"]
            .contains(w.owner) { return }
        // 標題欄 = 窗頂 32px（CGWindow 左上座標系比較；交通燈區也照救——
        // 點擊不觸發、拖過 6px 才武裝）
        // event.location 與 CGWindowList 同座標空間（左上原點，實測證明）
        guard p.y - w.bounds.minY <= 32, p.y >= w.bounds.minY else { return }
        armed = true
        dbg("武裝（標題欄命中）pid=\(w.pid)")
        targetPid = w.pid
        origOrigin = w.bounds.origin
        origSize = w.bounds.size
        downCursor = p
        lastCursor = p
    }

    private static var draggedCount = 0
    private static func onDrag(_ p: CGPoint) {
        draggedCount += 1
        if draggedCount % 30 == 1 { dbg("dragged #\(draggedCount) @\(Int(p.x)),\(Int(p.y)) armed=\(armed)") }
        guard armed else { return }
        lastCursor = p
        let travel = hypot(p.x - downCursor.x, p.y - downCursor.y)
        guard travel > 6 else { return }
        if !draggedSinceArm { dbg("拖曳位移達標 travel=\(Int(travel))") }
        draggedSinceArm = true
        guard !takeover, !stallScheduled else { return }
        stallScheduled = true
        // 160ms 後驗：拖了 >6px，窗有沒有跟著走？
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            stallScheduled = false
            guard armed, draggedSinceArm, !takeover else { dbg("stall 跳過 armed=\(armed)"); return }
            let live = currentBoundsOf(targetPid)
            guard let live = live else { dbg("stall: 找不到窗"); disarm(); return }
            dbg("stall 檢查 live=\(live.origin) orig=\(origOrigin)")
            // 窗真的動了（原生拖曳健康）→ 解除，不干預
            if abs(live.origin.x - origOrigin.x) > 4 || abs(live.origin.y - origOrigin.y) > 4 {
                disarm()
                return
            }
            // 原地不動 → 病發，接管
            guard let ax = resolveAXWindow(pid: targetPid, size: live.size) else { dbg("AX 窗解析失敗"); disarm(); return }
            takeover = true
            axWin = ax
            takeoverOrigin = live.origin
            takeoverCursor = lastCursor
            lastSetPos = nil
            dbg("接管拖曳 pid=\(targetPid) origin=\(live.origin)")
        }
    }

    private static func onUp() {
        if takeover { dbg("拖曳結束，交還") }
        reset()
    }

    /// 接管中：每個 dragged 事件把窗搬到「接管瞬位置 + 游標位移」
    private static func applyTakeover(_ cur: CGPoint) {
        // 注意：onDrag 先跑，takeover 分支要在那之後套用——放在 onDrag 尾部
    }

    // MARK: 重置
    private static func reset() {
        draggedCount = 0
        armed = false; takeover = false; draggedSinceArm = false
        stallScheduled = false; axWin = nil; lastSetPos = nil; targetPid = 0
    }
    private static func disarm() { takeover = false; armed = false }

    // MARK: 工具
    /// 游標下的最上層一般視窗（topmost on-screen）
    private static func windowUnder(_ p: CGPoint)
        -> (pid: pid_t, owner: String, bounds: CGRect)? {
        guard let wins = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        for w in wins {  // 陣列順序即 front-to-back
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0 else { continue }   // 只救一般層視窗
            let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
            let rect = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0,
                              width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard rect.width > 200, rect.height > 100, rect.contains(p) else { continue }
            let pid = pid_t(w[kCGWindowOwnerPID as String] as? Int ?? 0)
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            return (pid, owner, rect)
        }
        return nil
    }

    /// 該 pid 目前最大的 on-screen 窗（標題欄所在窗）
    private static func currentBoundsOf(_ pid: pid_t) -> CGRect? {
        guard let wins = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        var best = CGRect.infinite
        var found = false
        for w in wins {
            guard (w[kCGWindowOwnerPID as String] as? Int ?? 0) == Int(pid) else { continue }
            let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
            let rect = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0,
                              width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            if rect.width * rect.height < best.width * best.height || !found {
                if rect.width > 200, rect.height > 100 { best = rect; found = true }
            }
        }
        return found ? best : nil
    }

    /// 找該 App 裡尺寸對得上的 AX 窗
    private static func resolveAXWindow(pid: pid_t, size: CGSize) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        var winsRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &winsRef)
        guard err == .success, let arr = winsRef as? [AXUIElement] else {
            dbg("AX windows err=\(err.rawValue)")
            return nil
        }
        var best: AXUIElement?
        var bestDiff = CGFloat.greatestFiniteMagnitude
        for w in arr {
            var sz: CFTypeRef?
            guard AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &sz) == .success,
                  let v = sz else { continue }
            var s = CGSize.zero
            AXValueGetValue(v as! AXValue, .cgSize, &s)
            let diff = abs(s.width - size.width) + abs(s.height - size.height)
            if diff < bestDiff { bestDiff = diff; best = w }
        }
        return bestDiff <= 12 ? best : best  // 取最接近的（tolerance 寬鬆：陰影差）
    }
}

// MARK: - 把接管位移接進 onDrag 的擴充
// （Swift enum 無法在 onDrag 內直接遞迴引用 applyTakeover 之前的實作，
//   改法：onDrag 結尾檢查 takeover——見下方 hook）
extension DragRescue {
    /// 由 tap 回呼在 dragged 事件時多呼叫一次（takeover 套位移）
    static func hookDrag(_ p: CGPoint) {
        guard takeover, let win = axWin else { return }
        let pos = CGPoint(x: takeoverOrigin.x + (p.x - takeoverCursor.x),
                          y: takeoverOrigin.y + (p.y - takeoverCursor.y))
        // 防雙移：若實際位置和上次設定值差 >5px（= 原生拖曳又活了），解除
        if let last = lastSetPos,
           let live = currentBoundsOf(targetPid) {
            if abs(live.origin.x - last.x) > 5 || abs(live.origin.y - last.y) > 5 {
                disarm()
                dbg("原生拖曳復活，交還控制權")
                return
            }
        }
        var v = pos
        if let av = AXValueCreate(.cgPoint, &v) {
            AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, av)
            lastSetPos = pos
        }
    }
}
