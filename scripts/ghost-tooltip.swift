// ghost-tooltip — 유령 툴팁을 찾아 없애는 엔진
// 낱말은 GLOSSARY.md 를 따른다: 유령 툴팁 · 소유 앱 · 조용한 제거 · 재시작 제거.
//   scan [--json]                     툴팁처럼 떠 있는 창을 나열한다
//   fix [--yes] [--quiet-only] [--target-pid=N] [--target-window=N] [--force-tier=T]
//                                     조용한 제거를 먼저 하고, 안 되면 재시작 제거를 한다
//   watch                             검사 한 번(launchd 가 10초마다 부른다)
//   status                            감시 등록 · 권한 · 최근 기록
//   notify-test [--check]             시험 알림을 보낸다 / 눌렀는지 확인한다
//   test                              진짜 유령 툴팁을 만들어 전 과정을 시험한다
// 좌표계: CGWindowList 와 CGEvent 모두 왼쪽 위가 원점이라 그대로 비교한다.
import AppKit
import CoreGraphics
import Darwin

// MARK: - 상수
// 맥 표준 툴팁 창(NSToolTipPanel)이 놓이는 층. Finder · KakaoTalk · 시험용 앱에서 103 으로 쟀다.
let STANDARD_LAYER = 103
// 손으로 치는 scan · fix 는 모양만 비슷한 작은 창(앱이 직접 그린 말풍선 등)도 보여 준다.
let LOOKALIKE_LAYERS = 100...999
let STANDARD_MAX_H = 400.0              // 여러 줄 툴팁까지
let LOOKALIKE_MAX_H = 40.0
let MIN_W = 20.0, MAX_W = 1200.0
let MOUSE_MARGIN = 50.0                 // 포인터가 이 거리 안에 있으면 정상 툴팁일 수 있다
let QUIET_KEY: CGKeyCode = 0xFF         // 자판에 없는 키 — 어떤 앱의 단축키와도 겹치지 않는다
let QUIET_RETRY_SEC = 1800.0            // 같은 유령에 조용한 제거를 다시 해 보는 간격
let FORGET_SEC = 30 * 86400.0           // 유령별 기억을 버리는 나이
// 꺼도 맥이 곧바로 되살리는 앱 — 물어보지 않고 재시작 제거를 한다
let SYSTEM_APPS: Set<String> = ["Finder", "Dock", "screencaptureui", "SystemUIServer",
                                "WindowManager", "Spotlight", "Notification Center", "Control Center"]
// 터미널 · 에이전트 세션이 들어 있을 수 있는 앱 — 신호도 재시작도 하지 않는다
let TERMINAL_APPS: Set<String> = ["Orca", "cmux", "ghostty", "Ghostty", "Terminal", "iTerm2", "tmux", "WindowServer"]

struct Candidate {
    let pid: Int32, window: Int, owner: String, layer: Int
    let x: Double, y: Double, w: Double, h: Double
    var standard: Bool { layer == STANDARD_LAYER }
    var key: String { "\(pid):\(window)" }      // 창 번호만으로는 맥이 다시 쓸 수 있다
    var rectText: String { "\(Int(w))x\(Int(h))@(\(Int(x)),\(Int(y)))" }
    var logText: String { "owner=\(owner) pid=\(pid) win=\(window) layer=\(layer) rect=\(rectText)" }
}

enum Tier: String {
    case system, user, terminal
    init?(flag: String) {
        switch flag {
        case "system", "allowlist": self = .system
        case "user": self = .user
        case "terminal", "host": self = .terminal
        default: return nil
        }
    }
    var label: String {
        switch self {
        case .system: return "시스템 앱"
        case .user: return "사용자 앱"
        case .terminal: return "터미널 앱"
        }
    }
}
enum QuietOutcome { case removed, stillThere, noAccess }
enum FixOutcome { case removedQuiet, removedRestart, stillAlive, needsConfirm, refusedTerminal }

var forcedTier: Tier? = nil             // 시험이 층을 강제할 때만 쓴다

// MARK: - 경로
func executableURL() -> URL {
    (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
}
func installDir() -> URL {
    if let d = getenv("GT_SKILL_DIR") { return URL(fileURLWithPath: String(cString: d)) }
    return executableURL().deletingLastPathComponent().deletingLastPathComponent()   // bin/ 의 한 단계 위
}
func stateDir() -> URL {
    let d = getenv("GT_STATE_DIR").map { URL(fileURLWithPath: String(cString: $0)) }
        ?? installDir().appendingPathComponent("state")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

// MARK: - 창 · 포인터 조회 (권한이 필요 없다)
func onScreenWindows() -> [[String: Any]] {
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
}
func listCandidates() -> [Candidate] {
    var out: [Candidate] = []
    for w in onScreenWindows() {
        let layer = (w["kCGWindowLayer"] as? NSNumber)?.intValue ?? 0
        guard LOOKALIKE_LAYERS.contains(layer) else { continue }
        let alpha = (w["kCGWindowAlpha"] as? NSNumber)?.doubleValue ?? 1.0
        guard alpha > 0 else { continue }
        guard let b = w["kCGWindowBounds"] as? [String: Any] else { continue }
        let wd = (b["Width"] as? NSNumber)?.doubleValue ?? 0
        let ht = (b["Height"] as? NSNumber)?.doubleValue ?? 0
        let maxH = layer == STANDARD_LAYER ? STANDARD_MAX_H : LOOKALIKE_MAX_H
        guard ht <= maxH, wd >= MIN_W, wd <= MAX_W else { continue }
        out.append(Candidate(
            pid: (w["kCGWindowOwnerPID"] as? NSNumber)?.int32Value ?? -1,
            window: (w["kCGWindowNumber"] as? NSNumber)?.intValue ?? -1,
            owner: w["kCGWindowOwnerName"] as? String ?? "?",
            layer: layer,
            x: (b["X"] as? NSNumber)?.doubleValue ?? 0,
            y: (b["Y"] as? NSNumber)?.doubleValue ?? 0,
            w: wd, h: ht))
    }
    return out
}
func windowOnScreen(_ window: Int) -> Bool {
    onScreenWindows().contains { (($0["kCGWindowNumber"] as? NSNumber)?.intValue ?? -1) == window }
}
func mouseLocation() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }
func mouseFar(_ c: Candidate, mouse: CGPoint) -> Bool {
    let r = CGRect(x: c.x - MOUSE_MARGIN, y: c.y - MOUSE_MARGIN,
                   width: c.w + 2 * MOUSE_MARGIN, height: c.h + 2 * MOUSE_MARGIN)
    return !r.contains(mouse)
}
func processAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }
func displayName(_ c: Candidate) -> String {
    NSRunningApplication(processIdentifier: c.pid)?.localizedName ?? c.owner
}

// MARK: - 소유 앱의 종류
func parentPID(_ pid: Int32) -> Int32 {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
    return info.kp_eproc.e_ppid
}
let ancestorPIDs: Set<Int32> = {
    var out = Set<Int32>(); var p = getpid(); var hops = 0
    while p > 1 && hops < 50 { p = parentPID(p); if p > 1 { out.insert(p) }; hops += 1 }
    return out
}()
func classify(_ c: Candidate, force: Tier? = nil) -> Tier {
    if let f = force ?? forcedTier { return f }
    if ancestorPIDs.contains(c.pid) || TERMINAL_APPS.contains(c.owner) { return .terminal }
    if SYSTEM_APPS.contains(c.owner) { return .system }
    return .user
}
func suggestion(_ c: Candidate, tier: Tier) -> String {
    switch tier {
    case .system:   return "ghost-tooltip fix --target-pid=\(c.pid)  (조용한 제거, 안 되면 앱을 다시 켠다)"
    case .terminal: return "터미널 앱이라 자동으로 지우지 않는다 — 그 앱에서 다른 단추에 포인터를 올리거나 직접 다시 켠다"
    case .user:     return "ghost-tooltip fix --target-pid=\(c.pid)  (조용한 제거, 안 되면 물어본 뒤 앱을 껐다 켠다)"
    }
}

// MARK: - 실행 · 알림 · 기록
@discardableResult
func run(_ path: String, _ args: [String], capture: Bool = false) -> (code: Int32, out: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = capture ? pipe : FileHandle.nullDevice
    p.standardError = capture ? pipe : FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "") }
    let data = capture ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
    p.waitUntilExit()
    return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}
// body 는 누를 수 있는 알림에, plainBody 는 누르는 동작을 붙일 수 없는 기본 알림에 쓴다.
struct Notice { let body: String; let plainBody: String; let command: String?; let group: String }
enum NoticeChannel { case clickable, plain, none }
var sentNotices: [Notice] = []          // 시험이 들여다본다
func terminalNotifierPath() -> String? {
    ["/opt/homebrew/bin/terminal-notifier", "/usr/local/bin/terminal-notifier"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }
}
@discardableResult
func notify(_ n: Notice) -> NoticeChannel {
    sentNotices.append(n)
    guard getenv("GT_NO_NOTIFY") == nil else { return .none }   // 시험 중에는 실제 알림을 보내지 않는다
    if let tn = terminalNotifierPath() {
        var args = ["-title", "유령 툴팁", "-message", n.body, "-group", n.group]
        if let cmd = n.command { args += ["-execute", cmd] }
        if run(tn, args).code == 0 { return .clickable }
        // 맥의 알림 설정에서 terminal-notifier 가 꺼져 있으면 실패한다 — 조용히 넘기지 않고 기본 알림으로 보낸다
        log("NOTIFIER-OFF terminal-notifier 알림이 꺼져 있음 — 시스템 설정 > 알림 > terminal-notifier")
    }
    let esc = n.plainBody.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ")
    run("/usr/bin/osascript", ["-e", "display notification \"\(esc)\" with title \"유령 툴팁\""])
    return .plain
}
/// "카카오톡" → "카카오톡을", "메모" → "메모를". 한글로 끝나지 않는 이름(KakaoTalk 등)은
/// 끝소리를 알 수 없어 "KakaoTalk 앱을" 로 쓴다.
func withObjectParticle(_ name: String) -> String {
    guard let last = name.unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value) else { return "\(name) 앱을" }
    return (last.value - 0xAC00) % 28 == 0 ? "\(name)를" : "\(name)을"
}
func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
func userNotice(_ c: Candidate) -> Notice {
    let name = displayName(c)
    let head = "\(name)의 툴팁이 화면에 남아 있습니다."
    let plain = "\(head)\n터미널에서 ghost-tooltip fix --target-pid=\(c.pid) 를 치면 지웁니다."
    let group = "ghost-tooltip-\(c.key)"
    guard terminalNotifierPath() != nil else { return Notice(body: plain, plainBody: plain, command: nil, group: group) }
    let cmd = "\(shellQuote(executableURL().path)) fix --yes --target-pid=\(c.pid) --target-window=\(c.window)"
    return Notice(body: "\(head)\n이 알림을 누르면 \(withObjectParticle(name)) 껐다 켭니다.", plainBody: plain, command: cmd, group: group)
}
func terminalNotice(_ c: Candidate) -> Notice {
    let body = "\(displayName(c))의 툴팁이 화면에 남아 있습니다.\n터미널 앱이라 자동으로 지우지 않습니다."
    return Notice(body: body, plainBody: body, command: nil, group: "ghost-tooltip-\(c.key)")
}
func systemFailNotice(_ c: Candidate) -> Notice {
    let body = "\(displayName(c))의 툴팁을 지우지 못했습니다.\n로그아웃했다가 다시 들어오면 사라집니다."
    return Notice(body: body, plainBody: body, command: nil, group: "ghost-tooltip-\(c.key)")
}
func log(_ line: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    let url = stateDir().appendingPathComponent("watch.log")
    // 1MB 를 넘으면 지난 기록을 watch.log.1 로 넘기고 새로 시작한다(실측 기록을 버리지 않게)
    if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
       let size = (attrs[.size] as? NSNumber)?.intValue, size > 1_000_000 {
        let old = stateDir().appendingPathComponent("watch.log.1")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
    }
    let data = "\(ts) \(line)\n".data(using: .utf8)!
    if let fh = try? FileHandle(forWritingTo: url) { fh.seekToEndOfFile(); fh.write(data); try? fh.close() }
    else { try? data.write(to: url) }
}

// MARK: - 조용한 제거 — 소유 앱에만 "자판에 없는 키를 눌렀다 뗐다"는 신호를 보낸다
// 포인터도, 앞에 있는 앱도 바뀌지 않는다. 2026-12-04 실측: 키 누름 신호만 통했다
// (키 뗌만 · 마우스 이동 · 스크롤 · Shift · 포인터 다시 올리기 · 가렸다 보이기는 통하지 않았다).
var quietSignalsSent = 0
func canPost() -> Bool {
    if getenv("GT_NO_POST") != nil { return false }      // 시험이 "권한 없음"을 흉내 낼 때
    return CGPreflightPostEventAccess()
}
func quietRemove(_ c: Candidate) -> QuietOutcome {
    guard canPost() else { return .noAccess }
    let src = CGEventSource(stateID: .hidSystemState)
    CGEvent(keyboardEventSource: src, virtualKey: QUIET_KEY, keyDown: true)?.postToPid(c.pid)
    usleep(60_000)
    CGEvent(keyboardEventSource: src, virtualKey: QUIET_KEY, keyDown: false)?.postToPid(c.pid)
    quietSignalsSent += 1
    for _ in 0..<20 {
        usleep(50_000)
        if !windowOnScreen(c.window) { return .removed }
    }
    return .stillThere
}

// MARK: - 재시작 제거 — 소유 앱을 끄고(SIGTERM) 창이 사라졌는지 다시 본다
func restartRemove(_ c: Candidate, reopen: Bool) -> Bool {
    let bundle = NSRunningApplication(processIdentifier: c.pid)?.bundleURL
    kill(c.pid, SIGTERM)
    for _ in 0..<12 {
        usleep(500_000)
        if !windowOnScreen(c.window) {
            // 다시 켜는 것은 .app 일 때만이다. 앱이 아닌 실행 파일을 open 에 넘기면
            // Terminal.app 이 새 창을 열어 그 파일을 돌린다.
            if reopen, let b = bundle, b.pathExtension == "app" { run("/usr/bin/open", [b.path]) }
            return true
        }
    }
    return false
}

func fixCandidate(_ c: Candidate, force: Tier?, yes: Bool, interactive: Bool, quietOnly: Bool = false) -> FixOutcome {
    let tier = classify(c, force: force)
    if tier == .terminal {
        print("  ⛔ 터미널 앱(\(c.owner)) — 자동으로 지우지 않습니다. \(suggestion(c, tier: .terminal))")
        return .refusedTerminal
    }
    if c.standard {
        switch quietRemove(c) {
        case .removed:    return .removedQuiet
        case .stillThere: print("  조용한 제거가 통하지 않았습니다.")
        case .noAccess:   print("  신호를 보낼 권한이 없어 조용한 제거를 건너뜁니다.")
        }
    }
    if quietOnly { return .stillAlive }
    if tier == .system {
        print("  🔄 \(c.owner)(pid \(c.pid))를 다시 켭니다(맥이 곧바로 되살립니다)...")
        return restartRemove(c, reopen: false) ? .removedRestart : .stillAlive
    }
    var proceed = yes
    if !proceed && interactive {
        print("  \(displayName(c))(pid \(c.pid))를 껐다 켤까요? 그 앱에서 쓰던 글이 사라질 수 있습니다. [y/N] ", terminator: "")
        proceed = (readLine()?.lowercased() == "y")
    }
    if !proceed {
        print("  ⏸ 확인이 필요합니다 → ghost-tooltip fix --yes --target-pid=\(c.pid)")
        return .needsConfirm
    }
    print("  🔄 \(displayName(c))(pid \(c.pid))를 껐다 켭니다...")
    return restartRemove(c, reopen: true) ? .removedRestart : .stillAlive
}

// MARK: - watch — 유령 판정: 같은 창이 같은 자리에 두 번 연속 + 두 번 모두 포인터가 멀리
struct WinRecord: Codable, Equatable {
    var pid: Int32; var window: Int; var owner: String
    var x: Double; var y: Double; var w: Double; var h: Double
    var mouseFar: Bool; var ts: Double
}
struct WatchState: Codable {
    var windows: [WinRecord] = []
    var notified: [String: Double] = [:]        // 유령 → 알렸거나 마지막 조치를 한 시각. 다시 하지 않는다
    var quietTried: [String: Double]? = nil     // 유령 → 조용한 제거를 마지막으로 해 본 시각
    var observed: [String: Double]? = nil       // 모양만 비슷한 창 → 기록한 시각
    var accessAsked: Bool? = nil                // 권한 요청 창을 한 번 띄웠는가
    var accessOK: Bool? = nil                   // 감시 프로그램이 마지막으로 본 권한 상태
}
func loadWatchState() -> WatchState {
    let url = stateDir().appendingPathComponent("last-scan.json")
    guard let d = try? Data(contentsOf: url),
          let s = try? JSONDecoder().decode(WatchState.self, from: d) else { return WatchState() }
    return s
}
func saveWatchState(_ s: WatchState) {
    let url = stateDir().appendingPathComponent("last-scan.json")
    if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) }
}
func pruned(_ m: [String: Double], now: Double) -> [String: Double] {
    m.filter { key, ts in
        guard now - ts < FORGET_SEC, let pid = Int32(key.split(separator: ":").first ?? "") else { return false }
        return processAlive(pid)
    }
}
@discardableResult
func watchOnce(actionPidFilter: Int32?) -> [Candidate] {
    let prev = loadWatchState()
    let now = Date().timeIntervalSince1970
    let mouse = mouseLocation()
    let cur = listCandidates()
    var confirmed: [Candidate] = []
    var st = prev
    st.notified = pruned(prev.notified, now: now)
    var quietTried = pruned(prev.quietTried ?? [:], now: now)
    var observed = pruned(prev.observed ?? [:], now: now)

    // 감시 프로그램의 권한 상태를 적어 둔다 — status 가 이것을 읽어 보여 준다
    let access = canPost()
    if prev.accessOK != access { log("ACCESS \(access ? "ok" : "missing")") }
    st.accessOK = access
    if !access && prev.accessAsked != true && getenv("GT_NO_POST") == nil && getenv("GT_NO_ACCESS_PROMPT") == nil {
        _ = CGRequestPostEventAccess()       // 맥이 권한 요청 창을 띄우고 손쉬운 사용 목록에 올린다
        st.accessAsked = true
        log("ACCESS-REQUESTED")
    }

    for c in cur {
        let far = mouseFar(c, mouse: mouse)
        let seenBefore = prev.windows.first {
            $0.pid == c.pid && $0.window == c.window && $0.x == c.x && $0.y == c.y && $0.w == c.w && $0.h == c.h
        }
        guard far, let p = seenBefore, p.mouseFar else {
            // 포인터 곁의 정상 툴팁은 적지 않는다. 포인터가 먼데 떠 있는 첫 관측만 적는다.
            if far && seenBefore == nil { log("TRACKED \(c.logText)") }
            continue
        }
        if let f = actionPidFilter, c.pid != f { continue }
        confirmed.append(c)

        // 모양만 비슷한 작은 창: 신호도 알림도 없이 한 번 적기만 한다
        guard c.standard else {
            if observed[c.key] == nil { log("OBSERVED \(c.logText)"); observed[c.key] = now }
            continue
        }
        let tier = classify(c)
        if tier == .terminal {
            if st.notified[c.key] == nil {
                log("NOTIFIED tier=terminal \(c.logText)")
                notify(terminalNotice(c))
                st.notified[c.key] = now
            }
            continue
        }
        // 조용한 제거 — 같은 유령에는 QUIET_RETRY_SEC 마다 한 번
        if quietTried[c.key] == nil || now - (quietTried[c.key] ?? 0) >= QUIET_RETRY_SEC {
            switch quietRemove(c) {
            case .removed:
                log("REMOVED-QUIET tier=\(tier.rawValue) \(c.logText)")
                continue
            case .stillThere:
                quietTried[c.key] = now
                log("QUIET-FAILED tier=\(tier.rawValue) \(c.logText)")
            case .noAccess:
                // 해 봤다고 적지 않는다 — 권한이 돌아오면 다음 검사에서 바로 해 본다. 기록은 유령마다 한 번.
                if st.notified[c.key] == nil { log("QUIET-SKIPPED(no-access) tier=\(tier.rawValue) \(c.logText)") }
            }
        }
        guard st.notified[c.key] == nil else { continue }   // 마지막 조치는 유령마다 한 번
        st.notified[c.key] = now
        if tier == .system {
            let ok = restartRemove(c, reopen: false)
            log("\(ok ? "REMOVED-RESTART" : "RESTART-FAILED") tier=system \(c.logText)")
            if !ok { notify(systemFailNotice(c)) }
        } else {
            log("NOTIFIED tier=user \(c.logText)")
            notify(userNotice(c))
        }
    }
    st.windows = cur.map {   // 판정에 쓴 그 모습 그대로 적는다
        WinRecord(pid: $0.pid, window: $0.window, owner: $0.owner,
                  x: $0.x, y: $0.y, w: $0.w, h: $0.h,
                  mouseFar: mouseFar($0, mouse: mouse), ts: now)
    }
    st.quietTried = quietTried.isEmpty ? nil : quietTried
    st.observed = observed.isEmpty ? nil : observed
    // 10초마다 도는 일이라, 달라진 것이 없으면 파일을 다시 쓰지 않는다
    let unchanged = cur.isEmpty && prev.windows.isEmpty && prev.notified == st.notified
        && (prev.quietTried ?? [:]) == quietTried && (prev.observed ?? [:]) == observed
        && prev.accessOK == st.accessOK && prev.accessAsked == st.accessAsked
    if !unchanged { saveWatchState(st) }
    return confirmed
}

// MARK: - scan · fix · status
func cmdScan(json: Bool) -> Int32 {
    let cs = listCandidates()
    if json {
        let arr: [[String: Any]] = cs.map { c in
            let tier = classify(c)
            return ["pid": Int(c.pid), "window": c.window, "owner": c.owner, "layer": c.layer,
                    "rect": ["x": c.x, "y": c.y, "w": c.w, "h": c.h],
                    "standard": c.standard, "tier": tier.rawValue, "suggest": suggestion(c, tier: tier)]
        }
        let d = try! JSONSerialization.data(withJSONObject: ["candidates": arr], options: [.prettyPrinted])
        print(String(data: d, encoding: .utf8)!)
        return 0
    }
    if cs.isEmpty { print("툴팁처럼 떠 있는 창이 없습니다."); return 0 }
    print("툴팁처럼 떠 있는 창 \(cs.count)개 (포인터를 올려 둔 정상 툴팁도 여기 나옵니다):")
    for c in cs {
        let tier = classify(c)
        let kind = c.standard ? "표준 툴팁" : "모양만 비슷한 창"
        print("  [\(tier.label)] \(c.owner) pid=\(c.pid) win=\(c.window) layer=\(c.layer) \(c.rectText) · \(kind)")
        print("        → \(suggestion(c, tier: tier))")
    }
    return 0
}
func cmdFix(yes: Bool, force: Tier?, targetPid: Int32?, targetWindow: Int?, quietOnly: Bool) -> Int32 {
    var cs = listCandidates()
    if let tp = targetPid { cs = cs.filter { $0.pid == tp } }
    if let tw = targetWindow { cs = cs.filter { $0.window == tw } }
    if cs.isEmpty { print("지울 창이 없습니다(이미 사라졌을 수 있습니다)."); return 0 }
    let interactive = isatty(STDIN_FILENO) == 1
    var failed = false, refused = false, needs = false
    for c in cs {
        print("대상: \(c.owner) pid=\(c.pid) win=\(c.window) \(c.rectText)")
        switch fixCandidate(c, force: force, yes: yes, interactive: interactive, quietOnly: quietOnly) {
        case .removedQuiet:
            print("  ✅ 조용한 제거로 사라졌습니다(앱은 그대로입니다).")
            log("REMOVED-QUIET(manual) \(c.logText)")
        case .removedRestart:
            print("  ✅ 앱을 다시 켜서 사라졌습니다.")
            log("REMOVED-RESTART(manual) \(c.logText)")
        case .stillAlive:
            print(quietOnly ? "  ❌ 아직 남아 있습니다." : "  ❌ 아직 남아 있습니다 — 로그아웃했다가 다시 들어오면 사라집니다.")
            failed = true
        case .refusedTerminal: refused = true
        case .needsConfirm:    needs = true
        }
    }
    if failed { return 1 }
    if refused { return 3 }
    if needs { return 4 }
    return 0
}
func cmdStatus() -> Int32 {
    let label = "com.dj.ghost-tooltip-watch"
    let r = run("/bin/launchctl", ["print", "gui/\(getuid())/\(label)"], capture: true)
    if r.code == 0 {
        let interval = r.out.split(separator: "\n").first { $0.contains("run interval") }
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? "간격을 읽지 못함"
        print("감시: 등록됨 (\(interval))")
    } else {
        print("감시: 등록되지 않음 — 저장소에서 scripts/ghost-tooltip.sh install 을 돌린다")
    }
    let st = loadWatchState()
    switch st.accessOK {
    case .some(true):  print("조용한 제거 권한(감시 프로그램): 있음")
    case .some(false): print("조용한 제거 권한(감시 프로그램): 없음 — 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 ghost-tooltip 을 켠다. 켜기 전에는 알림으로만 알린다.")
    case .none:        print("조용한 제거 권한(감시 프로그램): 아직 모름(감시가 한 번도 돌지 않았다)")
    }
    print("누를 수 있는 알림 도구: \(terminalNotifierPath() ?? "없음 — brew install terminal-notifier (없으면 누르는 동작 없이 알림만 나간다)")")
    print("  실제로 뜨는지는 ghost-tooltip notify-test 로 본다(맥의 알림 설정에서 꺼져 있으면 기본 알림으로 나간다)")
    print("설치 자리: \(installDir().path)")
    print("--- 최근 기록 ---")
    let logURL = stateDir().appendingPathComponent("watch.log")
    let lines = ((try? String(contentsOf: logURL, encoding: .utf8)) ?? "").split(separator: "\n").suffix(8)
    print(lines.isEmpty ? "(기록 없음)" : lines.joined(separator: "\n"))
    return 0
}

/// 알림이 실제로 뜨고 눌리는지 손으로 확인하는 길. 앱은 건드리지 않는다.
func cmdNotifyTest(check: Bool) -> Int32 {
    let marker = stateDir().appendingPathComponent("notify-clicked")
    if check {
        guard let a = try? FileManager.default.attributesOfItem(atPath: marker.path),
              let d = a[.modificationDate] as? Date else {
            print("시험 알림을 누른 기록이 없습니다."); return 1
        }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        print("시험 알림을 누른 기록이 있습니다: \(f.string(from: d))")
        return 0
    }
    let n = Notice(body: "시험 알림입니다.\n이 알림을 누르면 누른 기록만 남습니다(앱은 건드리지 않습니다).",
                   plainBody: "시험 알림입니다. 누를 수 있는 알림이 꺼져 있어 기본 알림으로 보냈습니다.",
                   command: "/usr/bin/touch \(shellQuote(marker.path))", group: "ghost-tooltip-selftest")
    switch notify(n) {
    case .clickable:
        print("누를 수 있는 알림으로 보냈습니다. 눌러 본 뒤 ghost-tooltip notify-test --check 로 확인합니다.")
        return 0
    case .plain:
        print("기본 알림으로 보냈습니다(누르는 동작 없음).")
        print("terminal-notifier 가 없거나 맥의 알림 설정에서 꺼져 있습니다 — 시스템 설정 > 알림 > terminal-notifier 에서 알림 허용을 켭니다.")
        return 1
    case .none:
        print("GT_NO_NOTIFY 가 켜져 있어 보내지 않았습니다."); return 1
    }
}

// MARK: - test — 진짜 유령 툴팁으로 전 과정을 시험한다
// 시험 동안 포인터가 세 번, 몇 초씩 저절로 움직인다(시험용 앱이 툴팁을 띄우려고 단추 위에 올린다).
final class Fixture {
    let process: Process
    let pid: Int32
    init(process: Process) { self.process = process; self.pid = process.processIdentifier }
    func stop() { if process.isRunning { process.terminate(); process.waitUntilExit() } }
}
func readLineWithTimeout(_ h: FileHandle, seconds: Double) -> String? {
    var buf = Data()
    let deadline = Date().addingTimeInterval(seconds)
    let fd = h.fileDescriptor
    while Date() < deadline {
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        if poll(&pfd, 1, 200) > 0 {
            let chunk = h.availableData
            if chunk.isEmpty { break }
            buf.append(chunk)
            if let s = String(data: buf, encoding: .utf8), s.contains("\n") {
                return String(s.split(separator: "\n").first ?? "")
            }
        }
    }
    return nil
}
/// 다른 앱을 쓰는 동안에도 버티는 진짜 유령 툴팁을 하나 띄운다.
func makeRealGhost(hold: Int) -> (Fixture, Candidate)? {
    let lab = installDir().appendingPathComponent("bin/ghost-lab").path
    guard FileManager.default.isExecutableFile(atPath: lab) else { return nil }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: lab)
    p.arguments = ["--inactive", "--panel", "--trigger=closeWindow", "--method=none", "--stuck-wait=2", "--hold=\(hold)"]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let fx = Fixture(process: p)
    guard let line = readLineWithTimeout(pipe.fileHandleForReading, seconds: 30),
          let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          (obj["ghost"] as? Bool) == true,
          let c = listCandidates().first(where: { $0.pid == fx.pid }) else {
        fx.stop()
        return nil
    }
    return (fx, c)
}
func cmdTest() -> Int32 {
    let simBin = installDir().appendingPathComponent("bin/ghost-simulator").path
    // 시험 격리: 임시 상태 폴더, 실제 알림 없음, 권한 요청 창 없음
    let tmp = NSTemporaryDirectory() + "gt-test-\(getpid())"
    setenv("GT_STATE_DIR", tmp, 1)
    setenv("GT_NO_NOTIFY", "1", 1)
    setenv("GT_NO_ACCESS_PROMPT", "1", 1)
    defer { try? FileManager.default.removeItem(atPath: tmp) }
    func resetState() {
        try? FileManager.default.removeItem(at: stateDir().appendingPathComponent("last-scan.json"))
        sentNotices.removeAll(); quietSignalsSent = 0
    }
    func logText() -> String {
        (try? String(contentsOf: stateDir().appendingPathComponent("watch.log"), encoding: .utf8)) ?? ""
    }
    var results: [(String, Bool)] = []
    func step(_ name: String, _ ok: Bool) { results.append((name, ok)); print("  \(ok ? "✓" : "✗") \(name)") }
    func summary() -> Int32 {
        let pass = results.allSatisfy { $0.1 }
        let n = results.filter { $0.1 }.count
        print(pass ? "PASS (\(n)/\(results.count))" : "FAIL (\(n)/\(results.count))")
        return pass ? 0 : 1
    }
    /// 두 번 연속 검사한다(유령 판정에는 두 번이 필요하다). 돌려주는 것은 두 번째 검사의 판정.
    func watchTwice(_ pid: Int32) -> (first: [Candidate], second: [Candidate]) {
        let a = watchOnce(actionPidFilter: pid)
        usleep(700_000)
        let b = watchOnce(actionPidFilter: pid)
        return (a, b)
    }

    print("ghost-tooltip 시험 — 포인터가 세 번, 몇 초씩 저절로 움직입니다")
    guard CGPreflightPostEventAccess() else {
        print("  ✗ 이 터미널에 신호를 보낼 권한(손쉬운 사용)이 없어 진짜 유령 툴팁을 만들 수 없습니다")
        print("FAIL (0/0)"); return 1
    }

    // ── 유령 1: 조용한 제거 ─────────────────────────────────────────────
    guard let (fx1, g1) = makeRealGhost(hold: 40) else {
        step("진짜 유령 툴팁 만들기(표준 툴팁 창, 다른 앱이 앞에 있어도 남음)", false)
        return summary()
    }
    defer { fx1.stop() }
    step("진짜 유령 툴팁 만들기(표준 툴팁 창, 다른 앱이 앞에 있어도 남음)", g1.standard && classify(g1) == .user)
    resetState()
    let w1 = watchTwice(fx1.pid)
    step("검사 한 번으로는 유령으로 판정하지 않음", !w1.first.contains { $0.window == g1.window })
    step("두 번 연속 + 포인터가 멀리 → 유령으로 판정", w1.second.contains { $0.window == g1.window })
    step("조용한 제거: 유령 툴팁이 사라짐", !windowOnScreen(g1.window))
    step("조용한 제거: 소유 앱은 살아 있음", processAlive(fx1.pid) && fx1.process.isRunning)
    step("조용한 제거에 성공하면 알림 0번", sentNotices.isEmpty)
    step("기록에 성공과 유령의 층 · 위치 · 크기가 남음",
         logText().contains("REMOVED-QUIET") && logText().contains("layer=103") && logText().contains("rect=\(g1.rectText)"))
    fx1.stop()

    // ── 유령 2: 신호를 못 보낼 때 → 알림, 터미널 앱, 시스템 앱 ─────────────
    guard let (fx2, g2) = makeRealGhost(hold: 60) else {
        step("두 번째 유령 툴팁 만들기", false)
        return summary()
    }
    defer { fx2.stop() }
    resetState()
    setenv("GT_NO_POST", "1", 1)                         // "권한이 꺼져 있음"을 흉내 낸다
    _ = watchTwice(fx2.pid)
    let n1 = sentNotices.first
    step("권한이 없으면 신호 없이 알림으로 감(유령은 남음, 신호 0번)",
         windowOnScreen(g2.window) && quietSignalsSent == 0 && sentNotices.count == 1)
    step("알림 문구: 「…의 툴팁이 화면에 남아 있습니다.」",
         n1?.body.contains("의 툴팁이 화면에 남아 있습니다.") == true)
    if terminalNotifierPath() != nil {
        step("알림 문구: 「이 알림을 누르면 … 껐다 켭니다.」",
             n1?.body.contains("이 알림을 누르면 ghost-lab 앱을 껐다 켭니다.") == true)
        step("조사: 카카오톡을 · 메모를 · KakaoTalk 앱을",
             withObjectParticle("카카오톡") == "카카오톡을" && withObjectParticle("메모") == "메모를"
             && withObjectParticle("KakaoTalk") == "KakaoTalk 앱을")
        step("알림에 누르면 실행될 명령이 달림(그 앱 · 그 창만)",
             n1?.command?.contains("fix --yes --target-pid=\(fx2.pid) --target-window=\(g2.window)") == true)
    } else {
        step("알림 도구가 없으면 손으로 칠 명령을 문구에 적음", n1?.body.contains("ghost-tooltip fix") == true && n1?.command == nil)
    }
    _ = watchOnce(actionPidFilter: fx2.pid)
    usleep(300_000)
    _ = watchOnce(actionPidFilter: fx2.pid)
    step("누를 수 없을 때 쓸 문구에는 손으로 칠 명령이 적힘",
         n1?.plainBody.contains("ghost-tooltip fix --target-pid=\(fx2.pid)") == true)
    step("같은 유령에 다시 알리지 않음", sentNotices.count == 1)
    step("기록에 건너뛴 이유가 남음", logText().contains("QUIET-SKIPPED(no-access)"))

    // 권한이 돌아오면 30분을 기다리지 않고 다음 검사에서 바로 조용히 지운다
    guard let (fx3, g3) = makeRealGhost(hold: 40) else {
        step("세 번째 유령 툴팁 만들기", false)
        return summary()
    }
    defer { fx3.stop() }
    resetState()
    setenv("GT_NO_POST", "1", 1)
    _ = watchTwice(fx3.pid)
    let stayed = windowOnScreen(g3.window) && sentNotices.count == 1
    unsetenv("GT_NO_POST")
    usleep(300_000)
    _ = watchOnce(actionPidFilter: fx3.pid)
    step("권한이 돌아오면 다음 검사에서 바로 조용히 지움(알림은 처음 한 번뿐)",
         stayed && !windowOnScreen(g3.window) && processAlive(fx3.pid) && sentNotices.count == 1)
    fx3.stop()

    unsetenv("GT_NO_POST")
    resetState()
    forcedTier = .terminal
    _ = watchTwice(fx2.pid)
    step("터미널 앱: 신호 0번 · 알림 1번 · 누르는 동작 없음 · 유령은 남음",
         quietSignalsSent == 0 && sentNotices.count == 1 && sentNotices.first?.command == nil && windowOnScreen(g2.window))
    step("터미널 앱: fix 는 거부",
         fixCandidate(g2, force: nil, yes: true, interactive: false) == .refusedTerminal && processAlive(fx2.pid))

    resetState()
    forcedTier = .system
    setenv("GT_NO_POST", "1", 1)
    _ = watchTwice(fx2.pid)
    step("시스템 앱: 조용한 제거가 안 되면 알림 없이 다시 켬(유령 사라짐, 알림 0번)",
         !windowOnScreen(g2.window) && sentNotices.isEmpty && logText().contains("REMOVED-RESTART"))
    unsetenv("GT_NO_POST")
    forcedTier = nil
    fx2.stop()

    guard FileManager.default.isExecutableFile(atPath: simBin) else {
        step("가짜 창 시험 재료(bin/ghost-simulator)", false)
        return summary()
    }
    let bounds = CGDisplayBounds(CGMainDisplayID())
    let mouse = mouseLocation()
    let tx = mouse.x < bounds.width / 2 ? bounds.width - 420 : 120
    let ty = mouse.y < bounds.height / 2 ? bounds.height - 220 : 140

    // ── 신호가 통하지 않는 창, 이름으로 가려내는 터미널 앱 · 시스템 앱 ──────────
    // 가짜 창을 표준 툴팁 층(103)에 띄운다. 키 신호에 반응하지 않으므로 "보냈는데 남는" 경우가 된다.
    // 실행 파일 이름이 곧 소유 앱 이름이라, 이름을 바꿔 띄우면 종류를 이름으로 가려내는지 볼 수 있다.
    func spawnFake(named name: String, level: Int, w: Int, h: Int) -> (Process, Candidate)? {
        let dir = tmp + "/fake-\(name)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let exe = dir + "/" + name
        try? FileManager.default.copyItem(atPath: simBin, toPath: exe)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["--x", String(Int(tx)), "--y", String(Int(ty)), "--w", String(w), "--h", String(h), "--level", String(level)]
        p.standardOutput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        for _ in 0..<16 {
            if let c = listCandidates().first(where: { $0.pid == p.processIdentifier }) { return (p, c) }
            usleep(500_000)
        }
        p.terminate()
        return nil
    }
    if let (p, c) = spawnFake(named: "ghost-simulator", level: 103, w: 215, h: 19) {
        resetState()
        _ = watchTwice(p.processIdentifier)
        step("신호를 보냈는데 남으면 알림으로 감(신호 1번 · 알림 1번 · 기록 QUIET-FAILED)",
             quietSignalsSent == 1 && sentNotices.count == 1 && sentNotices.first?.command != nil
             && windowOnScreen(c.window) && logText().contains("QUIET-FAILED"))
        p.terminate(); p.waitUntilExit()
    } else { step("신호가 통하지 않는 창 띄우기", false) }
    if let (p, c) = spawnFake(named: "tmux", level: 103, w: 215, h: 19) {
        resetState()
        _ = watchTwice(p.processIdentifier)
        step("이름으로 터미널 앱을 가려냄(신호 0번 · 알림 1번 · 누르는 동작 없음)",
             classify(c) == .terminal && quietSignalsSent == 0 && sentNotices.count == 1
             && sentNotices.first?.command == nil && windowOnScreen(c.window))
        p.terminate(); p.waitUntilExit()
    } else { step("터미널 앱 이름의 창 띄우기", false) }
    if let (p, c) = spawnFake(named: "screencaptureui", level: 103, w: 215, h: 19) {
        resetState()
        _ = watchTwice(p.processIdentifier)
        step("이름으로 시스템 앱을 가려냄(신호 1번 뒤 알림 없이 다시 켬)",
             quietSignalsSent == 1 && sentNotices.isEmpty && !windowOnScreen(c.window) && !p.isRunning)
        if p.isRunning { p.terminate() }
        _ = c
    } else { step("시스템 앱 이름의 창 띄우기", false) }

    // ── 모양만 비슷한 작은 창(층 101): 기록만 ────────────────────────────
    let sim = Process()
    sim.executableURL = URL(fileURLWithPath: simBin)
    sim.arguments = ["--x", String(Int(tx)), "--y", String(Int(ty)), "--w", "180", "--h", "30", "--level", "101"]
    sim.standardOutput = FileHandle.nullDevice
    do { try sim.run() } catch { step("모양만 비슷한 창 띄우기", false); return summary() }
    defer { if sim.isRunning { sim.terminate() } }
    let simPid = sim.processIdentifier
    var look: Candidate? = nil
    for _ in 0..<16 { if let c = listCandidates().first(where: { $0.pid == simPid }) { look = c; break }; usleep(500_000) }
    guard let lk = look else { step("모양만 비슷한 창이 scan 에 보임", false); return summary() }
    step("모양만 비슷한 창이 scan 에 보임(표준 툴팁 아님으로 표시)", !lk.standard)
    resetState()
    let w3 = watchTwice(simPid)
    step("모양만 비슷한 창: 두 번 연속 잡혀도 신호 0번 · 알림 0번 · 창은 그대로",
         w3.second.contains { $0.window == lk.window } && quietSignalsSent == 0 && sentNotices.isEmpty && windowOnScreen(lk.window))
    step("모양만 비슷한 창: 기록에 한 번 남음", logText().components(separatedBy: "OBSERVED owner=ghost-simulator").count == 2)
    _ = watchOnce(actionPidFilter: simPid)
    step("모양만 비슷한 창: 다시 잡혀도 기록을 또 쓰지 않음", logText().components(separatedBy: "OBSERVED owner=ghost-simulator").count == 2)
    step("손으로 치는 fix 로는 지울 수 있음",
         fixCandidate(lk, force: nil, yes: true, interactive: false) == .removedRestart && !windowOnScreen(lk.window))
    // 껐다 켜기가 앱이 아닌 실행 파일을 다시 열면 가짜 창과 터미널 창이 화면에 남는다
    usleep(1_500_000)
    let strays = listCandidates().filter { $0.owner.hasPrefix("ghost-") || $0.owner == "tmux" || $0.owner == "screencaptureui" }
    step("시험이 화면에 창을 남기지 않음", strays.isEmpty)
    return summary()
}

// MARK: - main
var args = Array(CommandLine.arguments.dropFirst())
let cmd = args.first ?? "help"
args = Array(args.dropFirst())
var flagJson = false, flagYes = false, flagQuietOnly = false, flagCheck = false
var force: Tier? = nil
var targetPid: Int32? = nil, targetWindow: Int? = nil
// `--이름=값` 과 `--이름 값` 을 모두 받는다. 값이 빠진 --target-* 는 "전부"로 넓어지지 않게 오류로 끝낸다.
var i = 0
func value(_ name: String) -> String? {
    let a = args[i]
    if a.hasPrefix(name + "=") { return String(a.dropFirst(name.count + 1)) }
    if a == name {
        guard i + 1 < args.count else { print("\(name) 뒤에 값이 없습니다"); exit(2) }
        i += 1
        return args[i]
    }
    return nil
}
while i < args.count {
    let a = args[i]
    if a == "--json" { flagJson = true }
    else if a == "--yes" { flagYes = true }
    else if a == "--quiet-only" { flagQuietOnly = true }
    else if a == "--check" { flagCheck = true }
    else if let v = value("--force-tier") {
        guard let t = Tier(flag: v) else { print("--force-tier 는 system · user · terminal 가운데 하나"); exit(2) }
        force = t
    }
    else if let v = value("--target-pid") {
        guard let n = Int32(v) else { print("--target-pid 값이 숫자가 아닙니다: \(v)"); exit(2) }
        targetPid = n
    }
    else if let v = value("--target-window") {
        guard let n = Int(v) else { print("--target-window 값이 숫자가 아닙니다: \(v)"); exit(2) }
        targetWindow = n
    }
    else { print("모르는 인자: \(a)"); exit(2) }
    i += 1
}

switch cmd {
case "scan":   exit(cmdScan(json: flagJson))
case "fix":    exit(cmdFix(yes: flagYes, force: force, targetPid: targetPid, targetWindow: targetWindow, quietOnly: flagQuietOnly))
case "watch":  watchOnce(actionPidFilter: nil); exit(0)
case "status": exit(cmdStatus())
case "notify-test": exit(cmdNotifyTest(check: flagCheck))
case "test":   exit(cmdTest())
default:
    print("""
    ghost-tooltip — 유령 툴팁을 찾아 없앤다
      scan [--json]      툴팁처럼 떠 있는 창을 나열한다
      fix [--yes] [--quiet-only] [--target-pid=N] [--target-window=N]
                         조용한 제거(앱을 끄지 않음)를 먼저 하고, 안 되면 앱을 껐다 켠다
      watch              검사 한 번 (설치하면 10초마다 저절로 돈다)
      status             감시 등록 · 권한 · 최근 기록
      notify-test [--check]  시험 알림을 보낸다 / 눌렀는지 확인한다(앱은 건드리지 않는다)
      test               진짜 유령 툴팁을 만들어 전 과정을 시험한다(포인터가 잠깐 움직인다)
    """)
    exit(cmd == "help" ? 0 : 2)
}
