// ghost-lab — 진짜 유령 툴팁(NSToolTipPanel)을 일부러 만드는 시험용 앱.
// 두 가지로 쓴다.
//   1) 엔진 시험의 재료: `ghost-lab --inactive --panel --trigger=closeWindow --hold=40`
//      → 다른 앱을 쓰는 동안에도 버티는 유령을 띄운 채 40초 남아 있는다(엔진이 지워 보게).
//   2) 실험: `--method=<지우는 법>` 을 주면 앱을 끄지 않고 지워지는지 재서 JSON 한 줄로 찍는다.
// 실행 한 번이 시험 한 번이고, 끝나면 유령도 함께 사라진다.
// 포인터는 움직이기만 하고 누르지 않는다. 키·스크롤 신호는 이 앱 자신(pid)에게만 보낸다.
// 유령이 생기는 길(2026-12-04 실측, macOS 26.5.1): 툴팁이 떠 있을 때 그 창을 닫는다(closeWindow).
// 숨기기·최소화·단추 없애기·창 옮기기·다른 앱으로 넘어가기로는 생기지 않았다.
import AppKit
import CoreGraphics

setvbuf(stdout, nil, _IONBF, 0)

var trigger = "none", method = "none", targetKind = "button"
var stuckWait = 7.0
var inactive = false, holdCmd = false, panelMode = false
var race = -1.0
var hold = 0.0
for a in CommandLine.arguments.dropFirst() {
    if a.hasPrefix("--hold=") { hold = Double(a.dropFirst(7)) ?? 0 }
    if a == "--inactive" { inactive = true }
    if a == "--cmd" { holdCmd = true }
    if a == "--panel" { panelMode = true }
    if a.hasPrefix("--race=") { race = Double(a.dropFirst(7)) ?? -1 }
    if a.hasPrefix("--trigger=") { trigger = String(a.dropFirst(10)) }
    else if a.hasPrefix("--method=") { method = String(a.dropFirst(9)) }
    else if a.hasPrefix("--stuck-wait=") { stuckWait = Double(a.dropFirst(13)) ?? 7.0 }
    else if a.hasPrefix("--target=") { targetKind = String(a.dropFirst(9)) }
}

let pid = getpid()
let prevApp = NSWorkspace.shared.frontmostApplication
let app = NSApplication.shared
app.setActivationPolicy(.regular)

let winRect = NSRect(x: 0, y: 0, width: 440, height: 170)
let win: NSWindow = panelMode
    ? NSPanel(contentRect: winRect, styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
    : NSWindow(contentRect: winRect, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
if let p = win as? NSPanel { p.hidesOnDeactivate = false; p.becomesKeyOnlyIfNeeded = false; p.isFloatingPanel = true }
win.title = "ghost-lab 실험 중 (저절로 닫힙니다)"
win.isReleasedWhenClosed = false
let b1 = NSButton(title: "A", target: nil, action: nil)
b1.frame = NSRect(x: 40, y: 60, width: 130, height: 44)
b1.toolTip = "ghost-lab-A"
let b2 = NSButton(title: "B", target: nil, action: nil)
b2.frame = NSRect(x: 270, y: 60, width: 130, height: 44)
b2.toolTip = "ghost-lab-B"
win.contentView!.addSubview(b1)
win.contentView!.addSubview(b2)
win.center()

var statusItem: NSStatusItem? = nil
if targetKind == "status" {
    let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    s.button?.title = "GL"
    s.button?.toolTip = "ghost-lab-status"
    statusItem = s
}

// MARK: 좌표 — CoreGraphics 는 왼쪽 위가 원점, AppKit 은 왼쪽 아래가 원점이다.
let primaryH = NSScreen.screens.first!.frame.height
func centerCG(of v: NSView) -> CGPoint {
    guard let w = v.window else { return .zero }
    let r = w.convertToScreen(v.convert(v.bounds, to: nil))
    return CGPoint(x: r.midX, y: primaryH - r.midY)
}

struct Tip { let num: Int; let rect: CGRect; let layer: Int }
func tips() -> [Tip] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    var out: [Tip] = []
    for w in list {
        guard (w["kCGWindowOwnerPID"] as? NSNumber)?.int32Value == pid else { continue }
        let layer = (w["kCGWindowLayer"] as? NSNumber)?.intValue ?? 0
        guard (100...999).contains(layer) else { continue }
        let alpha = (w["kCGWindowAlpha"] as? NSNumber)?.doubleValue ?? 1
        guard alpha > 0 else { continue }
        let b = w["kCGWindowBounds"] as? [String: Any] ?? [:]
        func d(_ k: String) -> Double { (b[k] as? NSNumber)?.doubleValue ?? 0 }
        out.append(Tip(num: (w["kCGWindowNumber"] as? NSNumber)?.intValue ?? -1,
                       rect: CGRect(x: d("X"), y: d("Y"), width: d("Width"), height: d("Height")),
                       layer: layer))
    }
    return out
}

// MARK: 마우스 — 실제 포인터를 옮기는 신호(누르지 않는다)
let src = CGEventSource(stateID: .hidSystemState)
func pointer() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }
func glide(to p: CGPoint, steps: Int = 14, seconds: Double = 0.28) {
    let s = pointer()
    for i in 1...steps {
        let t = Double(i) / Double(steps)
        let q = CGPoint(x: s.x + (p.x - s.x) * t, y: s.y + (p.y - s.y) * t)
        if let e = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: q, mouseButton: .left) {
            if holdCmd { e.flags = .maskCommand }
            e.post(tap: .cghidEventTap)
        }
        usleep(useconds_t(seconds / Double(steps) * 1_000_000))
    }
}
func onMain<T>(_ f: () -> T) -> T { DispatchQueue.main.sync(execute: f) }

// MARK: 유령을 만드는 법 — 툴팁이 떠 있는 동안 이 가운데 하나를 한다
func doTrigger() {
    switch trigger {
    case "removeView":    b1.removeFromSuperview()
    case "hideView":      b1.isHidden = true
    case "clearToolTip":  b1.toolTip = nil
    case "changeToolTip": b1.toolTip = "ghost-lab-A2"
    case "moveWindow":
        let f = win.frame, vis = (win.screen ?? NSScreen.screens[0]).visibleFrame
        let nx = f.origin.x - 520 > vis.minX ? f.origin.x - 520 : f.origin.x + 520
        win.setFrameOrigin(NSPoint(x: nx, y: f.origin.y))
    case "orderOut":      win.orderOut(nil)
    case "miniaturize":   win.miniaturize(nil)
    case "closeWindow":   win.close()
    case "appHide":       NSApp.hide(nil)
    case "deactivate":    prevApp?.activate()
    case "statusRemove":  if let s = statusItem { NSStatusBar.system.removeStatusItem(s) }
    case "statusRetitle": statusItem?.button?.title = "GL2"; statusItem?.button?.toolTip = "ghost-lab-status-2"
    case "statusHide":    statusItem?.isVisible = false
    default: break
    }
}

// MARK: 지우는 법 — 앱을 끄지 않는 것만
func doMethod(tip: Tip, origin: CGPoint, away: CGPoint) {
    let me = NSRunningApplication.current
    switch method {
    case "pidMouseMoved":   // 포인터는 그대로 두고, 이 앱에게만 "마우스가 움직였다"고 알린다
        for p in [origin, away, origin, away] {
            CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?
                .postToPid(pid)
            usleep(120_000)
        }
    case "pidFlags":        // 이 앱에게만 "Shift 를 눌렀다 뗐다"고 알린다
        if let e = CGEvent(source: src) { e.type = .flagsChanged; e.flags = .maskShift; e.postToPid(pid) }
        usleep(120_000)
        if let e = CGEvent(source: src) { e.type = .flagsChanged; e.flags = []; e.postToPid(pid) }
    case "pidScroll":       // 이 앱에게만 "1픽셀 굴렸다"고 알린다
        CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0)?
            .postToPid(pid)
    case "pidKey":          // 이 앱에게만 F13 을 눌렀다 뗐다고 알린다
        CGEvent(keyboardEventSource: src, virtualKey: 0x69, keyDown: true)?.postToPid(pid)
        usleep(60_000)
        CGEvent(keyboardEventSource: src, virtualKey: 0x69, keyDown: false)?.postToPid(pid)
    case "pidKeyUp":        // 이 앱에게만 "F13 을 뗐다"만 알린다(눌렀다는 신호 없이)
        CGEvent(keyboardEventSource: src, virtualKey: 0x69, keyDown: false)?.postToPid(pid)
    case "pidKeyDownOnly":  // 이 앱에게만 "F13 을 눌렀다"만 알린다
        CGEvent(keyboardEventSource: src, virtualKey: 0x69, keyDown: true)?.postToPid(pid)
    case "pidKeyUnknown":   // 이 앱에게만 "자판에 없는 키(0xFF)를 눌렀다 뗐다"고 알린다
        CGEvent(keyboardEventSource: src, virtualKey: 0xFF, keyDown: true)?.postToPid(pid)
        usleep(60_000)
        CGEvent(keyboardEventSource: src, virtualKey: 0xFF, keyDown: false)?.postToPid(pid)
    case "hoverOrigin":     // 실제 포인터를 툴팁이 뜨던 자리에 올렸다 뗀다
        glide(to: origin); usleep(600_000); glide(to: away)
    case "hoverGhost":      // 실제 포인터를 유령 위에 올렸다 뗀다
        glide(to: CGPoint(x: tip.rect.midX, y: tip.rect.midY)); usleep(600_000); glide(to: away)
    case "hoverOther":      // 실제 포인터를 같은 앱의 다른 단추에 올려 새 툴팁을 띄웠다 뗀다
        let o = onMain { centerCG(of: b2) }
        glide(to: o); usleep(2_800_000); glide(to: away)
    case "activateCycle":   // 이 앱을 앞으로 불렀다가 원래 앱으로 돌아간다
        me.activate(); usleep(700_000); prevApp?.activate()
    case "deactivate":      // 원래 앱을 앞으로 부른다(이 앱은 뒤로 간다)
        prevApp?.activate()
    case "hideUnhide":      // 이 앱을 가렸다가(Cmd-H 와 같다) 다시 보인다
        me.hide(); usleep(900_000); me.unhide()
    case "activateOnly":    // 이 앱을 앞으로 부르기만 한다
        me.activate()
    case "reopenOnly":      // 닫힌 창을 다시 연다(Dock 아이콘을 누른 것과 같다). 포인터는 그대로
        onMain { win.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    case "reopenHover":     // 창을 다시 열고, 실제 포인터를 원래 자리에 잠깐 올렸다 뗀다
        onMain { win.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
        usleep(500_000); glide(to: origin); usleep(600_000); glide(to: away)
    case "reopenHoverLong": // 위와 같되, 새 툴팁이 뜰 만큼 오래 올려 둔다
        onMain { win.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
        usleep(500_000); glide(to: origin); usleep(2_800_000); glide(to: away)
    case "hideOnly":
        me.hide()
    case "unhide":
        me.unhide(); usleep(300_000); me.activate()
    default: break
    }
}

func finish(_ res: [String: Any], home: CGPoint) -> Never {
    glide(to: home)
    if let d = try? JSONSerialization.data(withJSONObject: res, options: [.sortedKeys]),
       let s = String(data: d, encoding: .utf8) { print(s) }
    prevApp?.activate()
    if hold > 0 { usleep(useconds_t(hold * 1_000_000)) }   // 유령을 띄운 채 남아 있는다
    usleep(150_000)
    exit(0)
}
func r1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

Thread.detachNewThread {
    usleep(700_000)
    if !(panelMode && inactive) {
        onMain { NSApp.activate(ignoringOtherApps: true); win.makeKeyAndOrderFront(nil) }
    }
    usleep(700_000)

    var res: [String: Any] = ["trigger": trigger, "method": method, "target": targetKind]
    let home = pointer()
    if inactive && panelMode {
        onMain { win.level = .floating; win.orderFrontRegardless(); win.makeKey() }
        usleep(500_000)
        res["inactive"] = true
        res["panelKey"] = onMain { win.isKeyWindow }
    } else if inactive {
        onMain { win.level = .floating }
        prevApp?.activate()
        usleep(900_000)
        res["inactive"] = true
    }
    if holdCmd { res["cmd"] = true }
    res["active"] = onMain { NSApp.isActive }

    let origin: CGPoint = onMain {
        if targetKind == "status", let b = statusItem?.button { return centerCG(of: b) }
        return centerCG(of: b1)
    }
    let bounds = CGDisplayBounds(CGMainDisplayID())
    let away = CGPoint(x: min(max(origin.x - 300, 20), bounds.width - 20),
                       y: min(max(origin.y + 330, 60), bounds.height - 60))

    // 1) 단추 위에 포인터를 올리고 툴팁이 뜨기를 기다린다
    glide(to: CGPoint(x: origin.x - 40, y: origin.y - 6))
    glide(to: origin, steps: 6, seconds: 0.15)
    let t0 = Date()
    var shown: Tip? = nil
    if race >= 0 {
        usleep(useconds_t(race * 1_000_000))
        prevApp?.activate()
        res["race"] = race
    }
    for _ in 0..<300 { if let t = tips().first { shown = t; break }; usleep(20_000) }
    res["shownAfterSec"] = shown == nil ? -1 : (Date().timeIntervalSince(t0) * 100).rounded() / 100
    guard let tip = shown else {
        res["tooltipShown"] = false
        finish(res, home: home)
    }
    usleep(250_000)
    let p = pointer()
    res["tooltipShown"] = true
    res["pid"] = Int(pid)
    res["tipWindow"] = tip.num
    res["activeAtShow"] = onMain { NSApp.isActive }
    res["tip"] = ["w": tip.rect.width, "h": tip.rect.height, "layer": tip.layer,
                  "dxFromPointer": r1(tip.rect.minX - p.x), "dyFromPointer": r1(tip.rect.minY - p.y)]
    res["windows"] = onMain { NSApp.windows.map { "\(type(of: $0))" } }

    // 2) 툴팁이 떠 있는 채로 "만드는 법"을 하고, 포인터를 멀리 치운다
    onMain { doTrigger() }
    usleep(300_000)
    glide(to: away)
    usleep(useconds_t(stuckWait * 1_000_000))
    let ghost = tips().contains { $0.num == tip.num }
    res["ghost"] = ghost
    res["frontAtGhostCheck"] = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
    res["activeAtGhostCheck"] = onMain { NSApp.isActive }

    // 3) 유령이 됐으면 "지우는 법"을 하고 사라지는지 본다
    if ghost && method != "none" {
        let cur = tips().first { $0.num == tip.num } ?? tip
        doMethod(tip: cur, origin: origin, away: away)
        var goneAfter = -1.0
        for i in 0..<50 {
            if tips().isEmpty { goneAfter = Double(i) * 0.1; break }
            usleep(100_000)
        }
        res["dismissed"] = goneAfter >= 0
        res["goneAfterSec"] = goneAfter
        res["tipsLeft"] = tips().count
    }
    finish(res, home: home)
}

// 무슨 일이 있어도 (45초 + 남아 있기로 한 시간) 뒤에는 끝난다
DispatchQueue.global().asyncAfter(deadline: .now() + 45 + hold) { exit(9) }

if panelMode && inactive {
    app.setActivationPolicy(.accessory)   // Dock 에 나오지 않는 보조 앱(Raycast 와 같은 종류)
} else {
    win.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
}
app.run()
