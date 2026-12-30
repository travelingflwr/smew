import Foundation
import SmewCore

/// Sees to it that the server runs: now, and from the next login on.
enum Launch {
    static let label = "com.travelingflwr.smew.server"
    private static let program = Bundle.main.bundleURL.appending(path: "Contents/Library/LoginItems/SmewServer.app/Contents/MacOS/SmewServer")
    private static let file = URL.libraryDirectory.appending(path: "LaunchAgents/\(label).plist")
    private static let domain = "gui/\(getuid())"

    static func start() async { await Task.detached { run() }.value }

    private static func run() {
        let what: [String: Any] = [
            "Label": label, "ProgramArguments": [program.path], "RunAtLoad": true, "LimitLoadToSessionType": "Aqua",
            "KeepAlive": ["SuccessfulExit": false], // after a crash, not after it was told to quit
            "ProcessType": "Interactive", "ExitTimeOut": 60, "AssociatedBundleIdentifiers": ["com.travelingflwr.smew"],
        ]
        guard let new = try? PropertyListSerialization.data(fromPropertyList: what, format: .xml, options: 0) else { return }
        if (try? Data(contentsOf: file)) != new {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? new.write(to: file, options: .atomic)) != nil else { return }
            launchctl("bootout", "\(domain)/\(label)")
        }
        // Each does nothing when it's done already.
        for _ in 0..<20 {
            launchctl("bootstrap", domain, file.path)
            if launchctl("kickstart", "\(domain)/\(label)") { return }
            usleep(250_000) // the one before it is still finishing
        }
    }

    /// Stops the server and starts it, for a permission that only counts from the start.
    /// It's told to stop, and finishes what it's sending first.
    static func again() async {
        await start()
        await Task.detached { _ = launchctl("kickstart", "-k", "\(domain)/\(label)") }.value
    }

    /// An older server makes room for the one that came with this window.
    static func renew(_ server: MacHelper) async {
        // It says which one it is once the line is up, which takes a moment.
        for _ in 0..<150 where await server.build == nil { try? await Task.sleep(for: .milliseconds(200)) }
        guard let old = await server.build, old != Server.build(of: program) else { return }
        _ = await server.ask(["leave"], input: Data(), timeout: 5)
        for _ in 0..<60 where await server.build == old {
            try? await Task.sleep(for: .seconds(1))
            await start()
        }
    }

    @discardableResult private static func launchctl(_ words: String...) -> Bool {
        let program = Process()
        program.executableURL = URL(filePath: "/bin/launchctl")
        program.arguments = words
        program.standardOutput = FileHandle.nullDevice
        program.standardError = FileHandle.nullDevice
        guard (try? program.run()) != nil else { return false }
        program.waitUntilExit()
        return program.terminationStatus == 0
    }
}
