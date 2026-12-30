import Foundation
import Observation
import SmewCore
import SwiftUI

/// What can be done with a row, by pointing, by a swipe or by a key.
enum Act: Equatable {
    case open, why, seen, delete, close, letGo
    case answer(String) // no words: the owner says it in their own
}

/// One place where a swipe can stop. `end` is how far the row has to go for the
/// word to be uncovered.
struct Stop: Equatable, Identifiable {
    var act: Act
    var word: String
    var end: CGFloat = 0
    /// The words don't all fit beside the row, so they're shown one at a time.
    var tight = false
    var id: String { word }
}

/// What the owner is doing: what's picked, pointed at, swiped or asked for. Keys and
/// swipes come in as plain words and distances, so a trackpad, a finger and any
/// keyboard all end up here.
@MainActor @Observable
public final class Desk {
    enum Sheet: Equatable { case menu, why(Row), rules, fonts, keys, link }
    struct Swipe: Equatable { var id: String; var x: CGFloat; var gone = false }

    public let store: Store
    /// Nil where apps aren't quit by hand.
    public var quit: (() -> Void)?
    /// A small bump under the finger when a swipe reaches another word.
    @ObservationIgnored public var tick: () -> Void = {}

    #if os(macOS)
    /// The devices that may come in, on a Mac.
    @ObservationIgnored public var devices: Devices?
    @ObservationIgnored public var settings: Chosen?
    @ObservationIgnored public var interrupting: Interrupting?
    @ObservationIgnored public var openSettings: (() -> Void)?
    /// Starts the server again, which macOS needs before a new permission counts.
    @ObservationIgnored public var restartServer: (() -> Void)?
    /// The page of the settings that's open.
    public var settingsPage = "Accounts"
    #endif
    /// The Mac that mail comes from, on a phone.
    @ObservationIgnored public var pairing: Pairing?
    public func showLink() { sheet = .link }
    var hasLink: Bool {
        #if os(macOS)
        devices != nil
        #else
        pairing != nil
        #endif
    }

    static let header = "header"
    var picked: String?
    public var hovered: String?
    var sheet: Sheet?
    /// The letter being written, as it is on the page now.
    public var written: Draft?
    /// Its To and Cc lines, which are only people once they're split.
    public var to = ""
    var cc = ""
    /// Whether it was tried to send it as it is, so that what it lacks is said.
    var tried = false
    var costsShown = false
    private(set) var swipe: Swipe?
    /// How far the open mail should scroll, and a number so that the same twice counts.
    private(set) var scroll = (number: 0, pages: 0.0)

    private(set) var type: Type { didSet { UserDefaults.standard.set(type.family, forKey: "family"); UserDefaults.standard.set(Double(type.size), forKey: "size") } }

    private let normal: CGFloat
    /// The width of the page. On a narrow one swipes have less room.
    var width: CGFloat = 0
    var narrow: Bool { width > 0 && width < 500 }

    public init(_ store: Store, size normal: CGFloat = 11, family usual: String? = nil) {
        self.store = store
        self.normal = normal
        let size = UserDefaults.standard.double(forKey: "size")
        let family = UserDefaults.standard.string(forKey: "family") ?? ""
        type = Type(family: Type.families.contains(family) ? family : usual ?? Type.fallback, size: size >= 6 && size <= 32 ? size : normal)
    }

    public func resize(_ by: Int) { type.size = by == 0 ? normal : max(6, min(32, type.size + CGFloat(by))) }
    func use(_ family: String) { type.family = family }

    // --------------------------------------------------------------- acting

    func act(_ act: Act, on id: String) {
        switch act {
        case .open:
            guard let row = store.row(id) else { return }
            if row.kind == .fold { store.toggle(row.fold) } else if row.kind != .heading { store.open(id) }
        case .why:
            if let row = store.row(id) ?? store.letter?.row, !row.why.isEmpty { sheet = .why(row) }
        case .seen, .delete:
            // What follows is picked next, so clearing a few takes the same key.
            if id == picked, let at = store.rows.firstIndex(where: { $0.id == id }) {
                let next = store.rows.dropFirst(at + 1).first
                picked = next?.kind == .heading ? nil : next?.id
            }
            store.decide(act == .seen ? .seen : .delete, id)
        case .answer(let words): store.answer(id, words)
        case .close: store.closeLetter()
        case .letGo: store.letGo()
        }
    }

    // -------------------------------------------------------------- writing

    /// What the store has is put on the page: Claude's words, or a letter that's back.
    func take(_ draft: Draft?) {
        written = draft
        to = draft?.to.joined(separator: ", ") ?? ""
        cc = draft?.cc.joined(separator: ", ") ?? ""
        tried = false
    }
    /// The letter as it's shown, with whoever is in its lines.
    var letter: Draft? {
        guard var now = written else { return nil }
        (now.to, now.cc) = (Address.split(to), Address.split(cc))
        return now
    }
    func send() {
        guard let letter, store.draft?.step == .ready else { return }
        if Store.lacking(letter) != nil { tried = true } else { store.sendDraft(letter) }
    }
    func drop() { store.dropDraft(store.draft?.step == .ready ? letter : nil) }

    /// Who could be meant by what is being typed at the end of a line.
    func suggest(_ line: String) -> [Person] {
        let last = line.split(separator: ",", omittingEmptySubsequences: false).last.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        if last.isEmpty || last.hasSuffix(">") { return [] }
        let there = Set(Address.split(line).dropLast().map { $0.lowercased() })
        return Array(store.people.lazy.filter { one in
            one.email.lowercased() != last && !there.contains(one.full.lowercased())
                && (one.email.lowercased().hasPrefix(last) || one.name.lowercased().hasPrefix(last)
                    || one.name.lowercased().split(separator: " ").contains { $0.hasPrefix(last) })
        }.prefix(4))
    }
    static func complete(_ line: String, with person: Person) -> String {
        let before = line.lastIndex(of: ",").map { String(line[...$0]) + " " } ?? ""
        return before + person.full + ", "
    }

    // -------------------------------------------------------------- swiping

    /// Where a swipe can stop, nearest first. To the left things leave; to the right
    /// they're looked at and answered. Nothing is ever sent by a swipe.
    func stops(_ id: String, left: Bool) -> [Stop] {
        var stops: [Stop] = []
        if id == Self.header {
            if left && !store.idle.isEmpty { stops = [Stop(act: .letGo, word: letGoWords)] }
        } else if let row = store.letter?.row.id == id ? store.letter?.row : store.row(id) {
            let reading = store.letter?.row.id == id
            if left {
                if row.canClear { stops.append(Stop(act: .seen, word: Words.seen(row))) }
                if row.canClear && row.canDelete && !row.mail.isEmpty { stops.append(Stop(act: .delete, word: Words.delete(row))) }
            } else if row.kind != .heading {
                stops.append(Stop(act: reading ? .close : .open, word: reading || (row.kind == .fold && row.open) ? "close" : "open"))
                stops += row.answers.map { Stop(act: .answer($0), word: $0) }
                if !row.chase.isEmpty { stops.append(Stop(act: .answer("nudge"), word: "nudge \(row.chase)")) }
                if reading && store.canAnswer { stops.append(Stop(act: .answer(""), word: "answer")) }
                // Narrow, it's in the menu that a long press opens.
                if !row.why.isEmpty && !narrow { stops.append(Stop(act: .why, word: "why")) }
            }
        }
        // The first word takes a little more than its width, so a nudge does nothing.
        var end = type.size * 1.5
        for i in stops.indices {
            end += type.width(stops[i].word) + type.size * 2.2
            stops[i].end = end
        }
        // What a thumb can reach is shared out evenly.
        let reach = width * 0.78
        if width > 0, end > reach, stops.count > 1 {
            let first = min(stops[0].end, 56)
            for i in stops.indices {
                stops[i].end = first + (reach - first) * CGFloat(i) / CGFloat(stops.count - 1)
                stops[i].tight = true
            }
        }
        return stops
    }
    var letGoWords: String { "let go of \(store.idle.count.formatted())" }

    func chosen(_ swipe: Swipe) -> Stop? { stops(swipe.id, left: swipe.x < 0).last { $0.end <= abs(swipe.x) + 0.5 } }

    /// Takes hold of what's pointed at. False when there's nothing to swipe there.
    public func swipeBegan(on id: String? = nil) -> Bool {
        if sheet != nil || store.draft != nil { return false }
        guard let id = store.letter?.row.id ?? id ?? hovered else { return false }
        if stops(id, left: true).isEmpty && stops(id, left: false).isEmpty { return false }
        swipe = Swipe(id: id, x: 0)
        return true
    }
    /// How far a row goes for two fingers on a trackpad. The system makes a fast swipe
    /// go much further than the fingers did, which runs past the words. Here a row
    /// moves less than half as far, and speed only counts so much.
    public static func calm(_ x: CGFloat) -> CGFloat {
        let (share, most) = (0.4, 9.0)
        return most * tanh(x * share / most)
    }
    public func swipeMoved(by x: CGFloat) {
        guard var now = swipe, !now.gone else { return }
        let before = chosen(now)
        now.x += x
        // Past the last word it only gives a little.
        let end = stops(now.id, left: now.x < 0).last?.end ?? 0
        let most = end + type.size * 1.5
        now.x = max(-most, min(most, now.x))
        swipe = now
        if chosen(now) != before { tick() }
    }
    public func swipeEnded(cancelled: Bool = false) {
        guard var now = swipe, !now.gone else { return }
        let stop = cancelled ? nil : chosen(now)
        let leaves = stop?.act == .seen || stop?.act == .delete
        guard let stop else {
            withAnimation(.snappy(duration: 0.25)) { swipe = nil }
            return
        }
        if !leaves {
            withAnimation(.snappy(duration: 0.25)) { swipe = nil }
            act(stop.act, on: now.id)
            return
        }
        // It keeps going the way it was pushed.
        now.gone = true
        swipe = now
        act(stop.act, on: now.id)
        Task {
            try? await Task.sleep(for: .seconds(0.3))
            if swipe == now { swipe = nil }
        }
    }

    // ----------------------------------------------------------------- keys

    /// Whether there's anything on the page to type in.
    var writes: Bool {
        if store.draft != nil { return true }
        return switch sheet { case .why, .rules: true; default: false }
    }

    func pick(_ by: Int) {
        let can = store.rows.filter { $0.kind != .heading || $0.canClear }.map(\.id)
        if can.isEmpty { return }
        guard let picked, let at = can.firstIndex(of: picked) else {
            picked = by > 0 ? can.first : can.last
            return
        }
        if can.indices.contains(at + by) { self.picked = can[at + by] }
    }

    /// Whether a key did something. `typing` is when it's meant for a text field,
    /// which keeps all but the ones that leave it.
    public func key(_ key: String, command: Bool = false, typing: Bool = false) -> Bool {
        if command {
            switch key {
            case "return" where store.draft != nil: send()
            case "z" where !typing: store.undo()
            default: return false
            }
            return true
        }
        if key == "escape" { back(); return true }
        if typing || store.draft?.kind == .new { return false }
        if sheet != nil {
            if key == "?" || key == "q" { sheet = nil }
            return true
        }
        if let letter = store.letter { return read(key, letter) }
        switch key {
        case "down", "j": pick(1)
        case "up", "k": pick(-1)
        case "return", "space": if let picked { act(.open, on: picked) }
        case "1", "2", "3": if let picked { answer(picked, Int(key)! - 1) }
        case "w": if let picked { act(.why, on: picked) }
        case "s": if let picked { act(.seen, on: picked) }
        case "d": if let picked { act(.delete, on: picked) }
        case "l": store.letGo()
        case "n": store.compose()
        case "u": store.undo()
        case "a": store.place = store.place == .all ? .list : .all
        case "r": store.refresh()
        case "m": sheet = .menu
        case "f": sheet = .fonts
        case "?": sheet = .keys
        case "q" where quit != nil: quit?()
        default: return false
        }
        return true
    }

    private func read(_ key: String, _ letter: Letter) -> Bool {
        let id = letter.row.id
        switch key {
        case "a": store.answer(id)
        case "f": store.forward()
        case "u": store.undo()
        case "1", "2", "3": answer(id, Int(key)! - 1)
        case "w": act(.why, on: id)
        case "s": act(.seen, on: id)
        case "d": act(.delete, on: id)
        case "q": store.closeLetter()
        case "down", "j": scroll = (scroll.number + 1, 0.12)
        case "up", "k": scroll = (scroll.number + 1, -0.12)
        case "space", "pagedown": scroll = (scroll.number + 1, 0.9)
        case "pageup": scroll = (scroll.number + 1, -0.9)
        default: return false
        }
        return true
    }

    private func answer(_ id: String, _ n: Int) {
        guard let row = store.letter?.row ?? store.row(id) else { return }
        if !row.chase.isEmpty { if n == 0 { store.answer(id, "nudge") } } else if row.answers.indices.contains(n) { store.answer(id, row.answers[n]) }
    }

    /// One step back at a time, so what was written isn't lost with the mail.
    func back() {
        if swipe != nil { swipeEnded(cancelled: true) } else if sheet != nil { sheet = nil } else if store.draft != nil { drop() } else if store.letter != nil { store.closeLetter() } else {
            picked = nil
            store.place = .list
        }
    }
}
