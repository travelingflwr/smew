import Foundation

/// Whoever knows about the mail. On a Mac that's a program; on a phone it's the
/// Mac. Nothing else in Smew knows the difference.
public protocol Helper: Sendable {
    func ask(_ words: [String], input: Data, timeout: TimeInterval) async -> Reply
}

public enum Reply: Sendable {
    case said(Data)
    case failed
    case missing // it can't be started
    case away(Data?, Date?) // the Mac can't be reached: what it said last, and when
}

#if os(macOS)
/// `smewmail`, or something that answers like it.
public struct ProgramHelper: Helper {
    let path: String
    let environment: [String: String]

    public init(path: String, environment: [String: String] = [:]) {
        self.path = path
        self.environment = environment
    }

    /// The same one, told something more.
    func with(_ more: [String: String]) -> ProgramHelper { ProgramHelper(path: path, environment: environment.merging(more) { $1 }) }

    public func ask(_ words: [String], input: Data, timeout: TimeInterval) async -> Reply {
        await withCheckedContinuation { done in
            // It blocks a thread while the program runs, so not one of Swift's own few.
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: run(words, input, timeout)) }
        }
    }

    private func run(_ words: [String], _ input: Data, _ timeout: TimeInterval) -> Reply {
        let program = Process()
        let (to, from) = (Pipe(), Pipe())
        program.executableURL = URL(fileURLWithPath: path)
        program.arguments = words
        program.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        program.standardInput = to
        program.standardOutput = from
        program.standardError = FileHandle.nullDevice
        do { try program.run() } catch { return .missing }

        let limit = DispatchWorkItem { kill(program.processIdentifier, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
        // A program that doesn't read what it's told must not take this one down.
        _ = fcntl(to.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? to.fileHandleForWriting.write(contentsOf: input)
        try? to.fileHandleForWriting.close()
        let said = (try? from.fileHandleForReading.readToEnd()) ?? nil
        program.waitUntilExit()
        limit.cancel()
        guard program.terminationReason == .exit, program.terminationStatus == 0, let said else { return .failed }
        return .said(said)
    }
}
#endif
