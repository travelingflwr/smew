#if os(macOS)
import Foundation

/// Says when there may be something new, so that nothing is polled: HEY through
/// `hey watch`, and other programs through the folders they write in.
@MainActor public final class News {
    private let store: Store
    /// Told of all of it too: whoever else shows this page.
    public var tell: (_ mail: Bool) -> Void = { _ in }
    private let command: [String]
    private let environment: [String: String]
    private let retry: TimeInterval
    private var stdin: Pipe?
    private var folders: [String: DispatchSourceFileSystemObject] = [:]
    private var watched: [(path: String, mail: Bool)] = []
    private var stopped = false

    /// `command` prints a line of JSON whenever HEY changes. `state` is the helper's
    /// folder: what another Smew clears or sorts there shows here too.
    public init(_ store: Store, command: [String], state: String?, environment: [String: String] = [:], retry: TimeInterval = 60) {
        (self.store, self.command, self.environment, self.retry) = (store, command, environment, retry)
        if let state {
            // Where other programs can leave theirs.
            try? FileManager.default.createDirectory(atPath: state + "/things", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            watched = [(state, true), (state + "/things", false),
                       ((state as NSString).deletingLastPathComponent + "/agentpad/agents", false)]
            follow()
        }
        listen()
    }

    /// The watcher runs until it's stopped, so it must not outlive this program. The
    /// shell between them waits for its input to end, which happens however this one
    /// ends, and then stops it.
    private func listen() {
        if stopped { return }
        let program = Process()
        let (to, from) = (Pipe(), Pipe())
        program.executableURL = URL(filePath: "/bin/sh")
        program.arguments = ["-c", #""$@" </dev/null & it=$!; exec >&-; read -r _; kill $it 2>/dev/null"#, "sh"] + command
        program.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        program.standardInput = to
        program.standardOutput = from
        program.standardError = FileHandle.nullDevice
        do { try program.run() } catch { return again() }
        stdin = to
        Task { [weak self] in
            struct Line: Decodable { var change: String }
            do {
                for try await line in from.fileHandleForReading.bytes.lines {
                    guard let change = (try? JSONDecoder().decode(Line.self, from: Data(line.utf8)))?.change else { continue }
                    self?.heard(change)
                }
            } catch {}
            self?.ended()
        }
    }

    private func heard(_ change: String) {
        if stopped { return }
        if change == "ready" || change == "disconnected" { store.following = change == "ready" }
        if change != "disconnected" { store.soon(); tell(true) }
    }

    /// Closed by hand: the program holds on to its pipes for as long as it runs.
    private func hangUp() {
        try? stdin?.fileHandleForWriting.close()
        stdin = nil
    }
    private func ended() {
        hangUp()
        store.following = false
        again()
    }
    private func again() {
        if stopped { return }
        Task { [weak self, retry] in
            try? await Task.sleep(for: .seconds(retry))
            self?.follow()
            self?.listen()
        }
    }

    /// The helper replaces its files whole, so it's the folders that are watched.
    private func follow() {
        for (path, mail) in watched where folders[path] == nil {
            let file = open(path, O_EVTONLY)
            if file < 0 { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: [.write, .delete, .rename], queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if !source.data.intersection([.delete, .rename]).isEmpty { self.folders.removeValue(forKey: path)?.cancel() }
                    if mail { self.store.soon() } else { self.store.soonAround() }
                    self.tell(mail)
                }
            }
            source.setCancelHandler { close(file) }
            source.resume()
            folders[path] = source
        }
    }

    public func stop() {
        stopped = true
        hangUp()
        for source in folders.values { source.cancel() }
        folders = [:]
    }
}
#endif
