// ghost-simulator — 툴팁처럼 생긴 가짜 창을 띄우는 시험 재료
// 진짜 툴팁 창이 아니다. "모양만 비슷한 작은 창"을 엔진이 어떻게 다루는지 볼 때 쓴다(--level 로 층을 정한다).
// 입력 좌표는 top-left 원점(CGWindowList와 동일)으로 받고 Cocoa(bottom-left)로 변환한다.
import Cocoa

var x = 120.0, y = 140.0, w = 215.0, h = 19.0, level = 103.0
var it = CommandLine.arguments.dropFirst().makeIterator()
while let a = it.next() {
    let v = { Double(it.next() ?? "") }
    switch a {
    case "--x": x = v() ?? x
    case "--y": y = v() ?? y
    case "--w": w = v() ?? w
    case "--h": h = v() ?? h
    case "--level": level = v() ?? level
    default: break
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let screenH = CGDisplayBounds(CGMainDisplayID()).height
let cocoaY = screenH - y - h
let win = NSWindow(contentRect: NSRect(x: x, y: cocoaY, width: w, height: h),
                   styleMask: .borderless, backing: .buffered, defer: false)
win.level = NSWindow.Level(rawValue: Int(level))   // 103 = 맥 표준 툴팁 창이 놓이는 층
win.backgroundColor = NSColor.darkGray
win.ignoresMouseEvents = true               // 사용자 조작 방해 금지
win.collectionBehavior = [.canJoinAllSpaces, .stationary]
win.orderFrontRegardless()

print("READY \(getpid())")
fflush(stdout)
app.run()
