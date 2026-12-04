// ghost-tooltip — 유령(고아) 툴팁 진단·해결 엔진
// 서브커맨드: scan [--json] | fix [--yes] [--force-tier=allowlist|user|host] [--target-pid=N] [--target-window=N] | watch | test
// 좌표계: CGWindowList/CGEvent 모두 top-left 원점(글로벌)이라 그대로 비교한다.
import Foundation
import CoreGraphics
import Darwin

// MARK: - 상수
let TOOLTIP_LAYERS = 100...999          // 도움말 태그/팝업 레벨대 (실증: Finder 툴팁 layer=103)
let MAX_H = 40.0, MIN_W = 20.0, MAX_W = 1200.0
let MOUSE_MARGIN = 50.0                 // 이 거리 안에 마우스가 있으면 정상 호버 가능성으로 간주
let RENOTIFY_SEC = 1800.0
// 죽여도 macOS가 자동 재기동하는 프로세스 — 확인 없이 재시작 가능
let ALLOWLIST: Set<String> = ["Finder", "Dock", "screencaptureui", "SystemUIServer",
                              "WindowManager", "Spotlight", "Notification Center", "Control Center"]
// Claude 세션·터미널을 호스팅할 수 있는 프로세스 — 자동 조치 절대 금지
let HOST_NAMES: Set<String> = ["Orca", "cmux", "ghostty", "Ghostty", "Terminal", "iTerm2", "tmux", "WindowServer"]

struct Candidate {
    let pid: Int32, window: Int, owner: String, layer: Int
    let x: Double, y: Double, w: Double, h: Double
}

enum Tier: String { case allowlist, user, host }
enum FixOutcome { case removed, stillAlive, needsConfirm, refusedHost }

// MARK: - 경로
func skillDir() -> URL {
    if let d = ProcessInfo.processInfo.environment["GT_SKILL_DIR"] {
        return URL(fileURLWithPath: d)
    }
    // bin/ghost-tooltip 기준 한 단계 위가 스킬 루트
    return URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent()
}
func stateDir() -> URL {
    let d = ProcessInfo.processInfo.environment["GT_STATE_DIR"].map { URL(fileURLWithPath: $0) }
        ?? skillDir().appendingPathComponent("state")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

// MARK: - 창/마우스 조회 (무권한)
func allWindows() -> [[String: Any]] {
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
}
func listCandidates() -> [Candidate] {
    var out: [Candidate] = []
    for w in allWindows() {
        let layer = (w["kCGWindowLayer"] as? NSNumber)?.intValue ?? 0
        guard TOOLTIP_LAYERS.contains(layer) else { continue }
        let alpha = (w["kCGWindowAlpha"] as? NSNumber)?.doubleValue ?? 1.0
        guard alpha > 0 else { continue }
        guard let b = w["kCGWindowBounds"] as? [String: Any] else { continue }
        let wd = (b["Width"] as? NSNumber)?.doubleValue ?? 0
        let ht = (b["Height"] as? NSNumber)?.doubleValue ?? 0
        guard ht <= MAX_H, wd >= MIN_W, wd <= MAX_W else { continue }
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
func windowExists(_ window: Int) -> Bool {
    allWindows().contains { (($0["kCGWindowNumber"] as? NSNumber)?.intValue ?? -1) == window }
}
func mouseLocation() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }
func mouseFar(_ c: Candidate, mouse: CGPoint) -> Bool {
    let r = CGRect(x: c.x - MOUSE_MARGIN, y: c.y - MOUSE_MARGIN,
                   width: c.w + 2 * MOUSE_MARGIN, height: c.h + 2 * MOUSE_MARGIN)
    return !r.contains(mouse)
}

// MARK: - 티어 판정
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
func classify(_ c: Candidate, force: Tier?) -> Tier {
    if let f = force { return f }
    if ancestorPIDs.contains(c.pid) || HOST_NAMES.contains(c.owner) { return .host }
    if ALLOWLIST.contains(c.owner) { return .allowlist }
    return .user
}
func suggestion(_ c: Candidate, tier: Tier) -> String {
    switch tier {
    case .allowlist: return "자동 재시작 대상 → ghost-tooltip fix"
    case .host:      return "호스트 프로세스(세션 보호) — 해당 앱에서 다른 툴팁 호버 유도 또는 수동 재시작"
    case .user:
        if c.owner.contains("Chrome") {
            return "주소창에 chrome://restart(세션 보존) 또는 ghost-tooltip fix --yes --target-pid \(c.pid)"
        }
        return "ghost-tooltip fix --yes --target-pid \(c.pid)"
    }
}

// MARK: - 조치
@discardableResult
func run(_ path: String, _ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return -1 }
    p.waitUntilExit()
    return p.terminationStatus
}
func notify(_ msg: String) {
    guard ProcessInfo.processInfo.environment["GT_NO_NOTIFY"] == nil else { return }
    let esc = msg.replacingOccurrences(of: "\"", with: "'")
    run("/usr/bin/osascript", ["-e", "display notification \"\(esc)\" with title \"Ghost Tooltip\""])
}
func log(_ line: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    let url = stateDir().appendingPathComponent("watch.log")
    // launchd 상시 실행에서 무한 성장 방지 — 1MB 초과 시 새로 시작
    if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
       let size = (attrs[.size] as? NSNumber)?.intValue, size > 1_000_000 {
        try? "\(ts) LOG-ROTATED\n".data(using: .utf8)!.write(to: url)
    }
    let data = "\(ts) \(line)\n".data(using: .utf8)!
    if let fh = try? FileHandle(forWritingTo: url) { fh.seekToEndOfFile(); fh.write(data); try? fh.close() }
    else { try? data.write(to: url) }
}
// SIGTERM 후 창 소멸을 재스캔으로 검증. 사용자 앱은 세션 복원 위해 재실행.
func remove(_ c: Candidate, reopen: Bool) -> Bool {
    kill(c.pid, SIGTERM)
    for _ in 0..<12 {
        usleep(500_000)
        if !windowExists(c.window) {
            if reopen { run("/usr/bin/open", ["-a", c.owner]) }
            return true
        }
    }
    return false
}
func fixCandidate(_ c: Candidate, force: Tier?, yes: Bool, interactive: Bool) -> FixOutcome {
    let tier = classify(c, force: force)
    switch tier {
    case .host:
        print("  ⛔ host 티어(\(c.owner)) — 자동 조치 거부. \(suggestion(c, tier: .host))")
        return .refusedHost
    case .allowlist:
        print("  🔄 \(c.owner)(pid \(c.pid)) 재시작(자동 재기동 무해)...")
        return remove(c, reopen: false) ? .removed : .stillAlive
    case .user:
        var proceed = yes
        if !proceed && interactive {
            print("  \(c.owner)(pid \(c.pid))를 재시작할까요? 탭·세션은 대체로 복원되지만 작성 중 내용은 잃을 수 있습니다. [y/N] ", terminator: "")
            proceed = (readLine()?.lowercased() == "y")
        }
        if !proceed {
            print("  ⏸ 확인 필요 → \(suggestion(c, tier: .user))")
            return .needsConfirm
        }
        print("  🔄 \(c.owner)(pid \(c.pid)) 재시작 후 재실행...")
        return remove(c, reopen: true) ? .removed : .stillAlive
    }
}

// MARK: - watch (유령 확정: 연속 2회 스캔 유지 + 두 시점 모두 마우스 원거리)
struct WinRecord: Codable {
    var pid: Int32; var window: Int; var owner: String
    var x: Double; var y: Double; var w: Double; var h: Double
    var mouseFar: Bool; var ts: Double
}
struct WatchState: Codable { var windows: [WinRecord]; var notified: [String: Double] }

func loadWatchState() -> WatchState {
    let url = stateDir().appendingPathComponent("last-scan.json")
    guard let d = try? Data(contentsOf: url),
          let s = try? JSONDecoder().decode(WatchState.self, from: d) else {
        return WatchState(windows: [], notified: [:])
    }
    return s
}
func saveWatchState(_ s: WatchState) {
    let url = stateDir().appendingPathComponent("last-scan.json")
    if let d = try? JSONEncoder().encode(s) { try? d.write(to: url) }
}
@discardableResult
func watchOnce(actionPidFilter: Int32?) -> [Candidate] {
    let prev = loadWatchState()
    let now = Date().timeIntervalSince1970
    let mouse = mouseLocation()
    let cur = listCandidates()
    var confirmed: [Candidate] = []
    var notified = prev.notified.filter { now - $0.value < RENOTIFY_SEC }

    for c in cur {
        let far = mouseFar(c, mouse: mouse)
        let seenBefore = prev.windows.first {
            $0.pid == c.pid && $0.window == c.window && $0.x == c.x && $0.y == c.y && $0.w == c.w && $0.h == c.h
        }
        guard far, let p = seenBefore, p.mouseFar else {
            log("TRACKED owner=\(c.owner) pid=\(c.pid) win=\(c.window) far=\(far)")
            continue
        }
        // 유령 확정
        if let f = actionPidFilter, c.pid != f {
            log("CONFIRMED-SKIP(filter) owner=\(c.owner) pid=\(c.pid) win=\(c.window)")
            continue
        }
        confirmed.append(c)
        let tier = classify(c, force: nil)
        if tier == .allowlist {
            let ok = remove(c, reopen: false)
            log("\(ok ? "REMOVED" : "REMOVE-FAILED") owner=\(c.owner) pid=\(c.pid) win=\(c.window)")
            notify(ok ? "유령 툴팁 제거: \(c.owner) 재시작함" : "유령 툴팁 제거 실패: \(c.owner) — ghost-tooltip fix로 수동 처리")
        } else {
            log("CONFIRMED tier=\(tier.rawValue) owner=\(c.owner) pid=\(c.pid) win=\(c.window)")
            let key = "\(c.pid):\(c.window)"  // window number 단독은 OS 재사용 가능
            if notified[key] == nil {
                notify("유령 툴팁 의심: \(c.owner) — 터미널에서 ghost-tooltip fix 실행")
                notified[key] = now
            }
        }
    }
    let recs = cur.map {   // 판정에 쓴 스냅샷 그대로 저장 (재스캔 시 어긋남 방지)
        WinRecord(pid: $0.pid, window: $0.window, owner: $0.owner,
                  x: $0.x, y: $0.y, w: $0.w, h: $0.h,
                  mouseFar: mouseFar($0, mouse: mouse), ts: now)
    }
    saveWatchState(WatchState(windows: recs, notified: notified))
    return confirmed
}

// MARK: - scan/fix CLI
func cmdScan(json: Bool) -> Int32 {
    let cs = listCandidates()
    if json {
        let arr: [[String: Any]] = cs.map { c in
            let tier = classify(c, force: nil)
            return ["pid": Int(c.pid), "window": c.window, "owner": c.owner, "layer": c.layer,
                    "rect": ["x": c.x, "y": c.y, "w": c.w, "h": c.h],
                    "tier": tier.rawValue, "suggest": suggestion(c, tier: tier)]
        }
        let d = try! JSONSerialization.data(withJSONObject: ["candidates": arr], options: [.prettyPrinted])
        print(String(data: d, encoding: .utf8)!)
        return 0
    }
    if cs.isEmpty { print("유령 툴팁 후보 없음 (툴팁 레이어에 떠 있는 창이 없습니다)"); return 0 }
    print("툴팁 레이어 후보 \(cs.count)건:")
    for c in cs {
        let tier = classify(c, force: nil)
        print("  [\(tier.rawValue)] \(c.owner) pid=\(c.pid) win=\(c.window) layer=\(c.layer) \(Int(c.w))x\(Int(c.h))@(\(Int(c.x)),\(Int(c.y)))")
        print("        → \(suggestion(c, tier: tier))")
    }
    return 0
}
func cmdFix(yes: Bool, force: Tier?, targetPid: Int32?, targetWindow: Int?) -> Int32 {
    var cs = listCandidates()
    if let tp = targetPid { cs = cs.filter { $0.pid == tp } }
    if let tw = targetWindow { cs = cs.filter { $0.window == tw } }
    if cs.isEmpty { print("유령 툴팁 후보 없음"); return 0 }
    let interactive = isatty(STDIN_FILENO) == 1
    var failed = false, refused = false, needs = false
    for c in cs {
        print("대상: \(c.owner) pid=\(c.pid) win=\(c.window) \(Int(c.w))x\(Int(c.h))@(\(Int(c.x)),\(Int(c.y)))")
        switch fixCandidate(c, force: force, yes: yes, interactive: interactive) {
        case .removed:      print("  ✅ 제거 확인(재스캔에서 창 소멸)")
        case .stillAlive:   print("  ❌ 창이 아직 남아 있음 — 로그아웃→로그인이 최후 수단"); failed = true
        case .refusedHost:  refused = true
        case .needsConfirm: needs = true
        }
    }
    if failed { return 1 }
    if refused { return 3 }
    if needs { return 4 }
    return 0
}

// MARK: - test (시뮬레이터 E2E)
func cmdTest() -> Int32 {
    let simBin = skillDir().appendingPathComponent("bin/ghost-simulator").path
    guard FileManager.default.isExecutableFile(atPath: simBin) else {
        print("FAIL: 시뮬레이터 바이너리 없음 (\(simBin)) — ghost-tooltip.sh test로 실행하세요"); return 1
    }
    // 테스트 격리: 임시 state + 알림 억제
    let tmp = NSTemporaryDirectory() + "gt-test-\(getpid())"
    setenv("GT_STATE_DIR", tmp, 1)
    setenv("GT_NO_NOTIFY", "1", 1)
    defer { try? FileManager.default.removeItem(atPath: tmp) }

    // 더미 창을 마우스 반대편(원거리)에 배치 — top-left 좌표로 계산해 시뮬레이터에 전달
    let bounds = CGDisplayBounds(CGMainDisplayID())
    let mouse = mouseLocation()
    let tx = mouse.x < bounds.width / 2 ? bounds.width - 420 : 120
    let ty = mouse.y < bounds.height / 2 ? bounds.height - 220 : 140

    let sim = Process()
    sim.executableURL = URL(fileURLWithPath: simBin)
    sim.arguments = ["--x", String(Int(tx)), "--y", String(Int(ty)), "--w", "215", "--h", "19"]
    let pipe = Pipe()
    sim.standardOutput = pipe
    do { try sim.run() } catch { print("FAIL: 시뮬레이터 실행 실패 \(error)"); return 1 }
    defer { if sim.isRunning { sim.terminate() } }
    let simPid = sim.processIdentifier

    var results: [(String, Bool)] = []
    func step(_ name: String, _ ok: Bool) { results.append((name, ok)); print("  \(ok ? "✓" : "✗") \(name)") }
    func findSim() -> Candidate? { listCandidates().first { $0.pid == simPid } }

    print("ghost-tooltip E2E 테스트 (sim pid \(simPid), 위치 (\(Int(tx)),\(Int(ty))))")

    // 1) 탐지: 최대 8초 폴링
    var cand: Candidate? = nil
    for _ in 0..<16 { if let c = findSim() { cand = c; break }; usleep(500_000) }
    step("탐지: 시뮬레이터 창이 scan 휴리스틱에 걸림", cand != nil)
    guard let c = cand else { print("FAIL"); return 1 }

    // 2) 티어: 시뮬레이터는 user로 분류되어야 함
    step("티어 판정: user", classify(c, force: nil) == .user)

    // 3) user 확인 경로: --yes 없이 비대화 → needsConfirm, 창 잔존
    let o3 = fixCandidate(c, force: nil, yes: false, interactive: false)
    step("user 티어 확인 경로: 조치 없이 needsConfirm + 창 잔존", o3 == .needsConfirm && windowExists(c.window))

    // 4) host 강제: 거부, 창 잔존
    let o4 = fixCandidate(c, force: .host, yes: true, interactive: false)
    step("host 티어 가드: refusedHost + 창 잔존", o4 == .refusedHost && windowExists(c.window))

    // 5) watch 1회차: 확정되면 안 됨
    let w1 = watchOnce(actionPidFilter: simPid)
    step("watch 1회 관측: 유령 미확정", !w1.contains { $0.window == c.window })

    // 6) watch 2회차: 확정 (user 티어라 자동 조치 없음 → 창 잔존)
    usleep(700_000)
    let w2 = watchOnce(actionPidFilter: simPid)
    step("watch 2회 연속+마우스 원거리: 유령 확정", w2.contains { $0.window == c.window })
    step("확정 후에도 user 티어는 자동 제거 안 함(알림만)", windowExists(c.window))

    // 7) allowlist 강제 제거 + 소멸 검증
    let o7 = fixCandidate(c, force: .allowlist, yes: true, interactive: false)
    step("allowlist 자동 제거 + 재스캔 소멸 검증", o7 == .removed && !windowExists(c.window))

    let pass = results.allSatisfy { $0.1 }
    print(pass ? "PASS (\(results.count)/\(results.count))" : "FAIL (\(results.filter { $0.1 }.count)/\(results.count))")
    return pass ? 0 : 1
}

// MARK: - main
var args = Array(CommandLine.arguments.dropFirst())
let cmd = args.first ?? "help"
args = Array(args.dropFirst())
var flagJson = false, flagYes = false
var force: Tier? = nil
var targetPid: Int32? = nil, targetWindow: Int? = nil
for a in args {
    if a == "--json" { flagJson = true }
    else if a == "--yes" { flagYes = true }
    else if a.hasPrefix("--force-tier=") { force = Tier(rawValue: String(a.dropFirst(13))) }
    else if a.hasPrefix("--target-pid=") { targetPid = Int32(a.dropFirst(13)) }
    else if a.hasPrefix("--target-window=") { targetWindow = Int(a.dropFirst(16)) }
}

switch cmd {
case "scan":  exit(cmdScan(json: flagJson))
case "fix":   exit(cmdFix(yes: flagYes, force: force, targetPid: targetPid, targetWindow: targetWindow))
case "watch": watchOnce(actionPidFilter: nil); exit(0)
case "test":  exit(cmdTest())
default:
    print("""
    ghost-tooltip — 유령 툴팁 진단·해결
      scan [--json]                        툴팁 레이어 후보 나열
      fix [--yes] [--force-tier=T] [--target-pid=N] [--target-window=N]
                                           티어드 제거(+소멸 검증)
      watch                                1회 스캔·유령 확정·조치 (launchd용)
      test                                 시뮬레이터 E2E
    """)
    exit(cmd == "help" ? 0 : 2)
}
