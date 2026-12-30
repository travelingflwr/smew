import Foundation
import Observation

/// Who may come in, as a window sees it. The server is the one that decides.
@MainActor @Observable public final class Devices {
    public struct Device: Codable, Identifiable, Sendable { public var id, name: String; public var here: Bool; public var seen: Date? }
    public enum Door: String, Codable, Sendable { case shut, opening, open, noTailscale, stuck }
    struct Now: Codable, Sendable { var devices: [Device]; var invite: URL?; var door: Door }

    public private(set) var devices: [Device] = []
    public private(set) var invite: URL?
    public private(set) var door = Door.shut
    @ObservationIgnored private let server: any Helper
    @ObservationIgnored private var number = 0

    public init(_ server: any Helper) { self.server = server }

    public func look() { ask([]) }
    public func add() { ask(["add"]) }
    public func takeBack() { if invite != nil { ask(["takeback"]) } }
    public func remove(_ id: String) { ask(["remove", id]) }

    private func ask(_ what: [String]) {
        number += 1
        let mine = number
        Task {
            guard case .said(let data) = await server.ask(["devices"] + what, input: Data(), timeout: 10),
                  mine == number, let now = try? JSONDecoder().decode(Now.self, from: data) else { return }
            (devices, invite, door) = (now.devices, now.invite, now.door)
        }
    }
}
