import AppKit
import SmewViews

/// Shows the app without anybody at it, as OMARCHY_LOOK_* do for the Omarchy one.
/// SMEW_LOOK is where the picture goes, SMEW_LIGHT makes it day, SMEW_LOOK_SIZE the window's size, and
/// SMEW_LOOK_DO what happens first: keys, `point:ID`, and `swipe:DISTANCE`,
/// `flick:DISTANCE` (fast) or `hold:DISTANCE` (not let go of), as trackpad events, or
/// `invite:FILE` for a phone's code, `settings:PAGE`, `set:WHAT=TO`, `gate:find=NAME`, `gate:add=ID`, and `wait:SECONDS`. The
/// distance is what the trackpad says; the row moves less.
@MainActor enum Look {
    static func start(_ desk: Desk) {
        let environment = ProcessInfo.processInfo.environment
        guard let picture = environment["SMEW_LOOK"] else { return }
        NSApp.appearance = NSAppearance(named: environment["SMEW_LIGHT"] == nil ? .darkAqua : .aqua)
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard var window = NSApp.windows.first(where: { $0.contentView != nil && $0.isVisible }) else { exit(1) }
            let size = (environment["SMEW_LOOK_SIZE"] ?? "").split(separator: "x").compactMap { Double($0) }
            if size.count == 2 { window.setContentSize(NSSize(width: size[0], height: size[1])) }
            try? await Task.sleep(for: .seconds(1))
            for step in (environment["SMEW_LOOK_DO"] ?? "").split(separator: " ").map(String.init) {
                let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
                switch parts[0] {
                case "point": desk.hovered = parts[1]
                case "swipe", "hold", "flick": await swipe(Double(parts[1]) ?? 0, steps: parts[0] == "flick" ? 8 : 40, letGo: parts[0] != "hold")
                // Lets a phone in without a camera. There's only made-up mail here.
                case "invite":
                    desk.showLink()
                    desk.devices?.add()
                    for _ in 0..<40 where desk.devices?.invite == nil { try? await Task.sleep(for: .seconds(0.1)) }
                    try? desk.devices?.invite?.absoluteString.write(toFile: parts[1], atomically: true, encoding: .utf8)
                // Words for what is being written: `to:`, `subject:` or `text:`, with _ for a space.
                case "to": desk.to = parts[1].replacingOccurrences(of: "_", with: " ")
                case "subject": desk.written?.subject = parts[1].replacingOccurrences(of: "_", with: " ")
                case "text": desk.written?.text = parts[1].replacingOccurrences(of: "_", with: " ")
                case "settings":
                    desk.settingsPage = parts[1]
                    desk.openSettings?()
                    try? await Task.sleep(for: .seconds(1.5))
                    if let one = NSApp.windows.first(where: { $0.title == SmewApp.settings }) { window = one }
                case "set": let to = parts[1].split(separator: "=").map(String.init); desk.settings?.set(to[0].replacingOccurrences(of: "_", with: " "), to[1])
                case "gate":
                    let to = parts[1].split(separator: "=").map(String.init)
                    if to[0] == "find" { desk.interrupting?.find(to[1]) } else { desk.interrupting?.add(to[1]) }
                case "send": _ = desk.key("return", command: true)
                case "wait": try? await Task.sleep(for: .seconds(Double(parts[1]) ?? 1))
                default: _ = desk.key(step)
                }
                try? await Task.sleep(for: .seconds(0.4))
            }
            try? await Task.sleep(for: .seconds(0.4))
            if let view = window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: image)
                try? image.representation(using: .png, properties: [:])?.write(to: URL(filePath: picture))
            }
            desk.quit?()
        }
    }

    private static func swipe(_ distance: Double, steps: Int, letGo: Bool) async {
        func send(_ x: Double, _ phase: CGScrollPhase) {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(x), wheel3: 0) else { return }
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            if let event = NSEvent(cgEvent: event) { NSApp.postEvent(event, atStart: false) }
        }
        // Events made here don't say that scrolling is natural, so to the right is less.
        let way = -1.0
        send(0, .began)
        for _ in 0..<steps {
            send(distance / Double(steps) * way, .changed)
            try? await Task.sleep(for: .milliseconds(12))
        }
        if letGo { send(0, .ended) }
    }
}
