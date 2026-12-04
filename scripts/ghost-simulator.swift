// ghost-simulator — 툴팁 레이어에 더미 창을 띄우는 E2E 테스트 헬퍼
// 입력 좌표는 top-left 원점(CGWindowList와 동일)으로 받고 Cocoa(bottom-left)로 변환한다.
import Cocoa

var x = 120.0, y = 140.0, w = 215.0, h = 19.0
var it = CommandLine.arguments.dropFirst().makeIterator()
while let a = it.next() {
    let v = { Double(it.next() ?? "") }
    switch a {
    case "--x": x = v() ?? x
    case "--y": y = v() ?? y
    case "--w": w = v() ?? w
    case "--h": h = v() ?? h
    default: break
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let screenH = CGDisplayBounds(CGMainDisplayID()).height
let cocoaY = screenH - y - h
let win = NSWindow(contentRect: NSRect(x: x, y: cocoaY, width: w, height: h),
                   styleMask: .borderless, backing: .buffered, defer: false)
win.level = NSWindow.Level(rawValue: 103)   // 실증된 도움말 태그 레벨
win.backgroundColor = NSColor.darkGray
win.ignoresMouseEvents = true               // 사용자 조작 방해 금지
win.collectionBehavior = [.canJoinAllSpaces, .stationary]
win.orderFrontRegardless()

print("READY \(getpid())")
fflush(stdout)
app.run()
