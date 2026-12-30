#if os(macOS)
import SmewCore
import SwiftUI

/// The server's settings, in a small window of their own: four pages, by their names.
public struct SettingsView: View {
    static let pages = ["Accounts", "Devices", "Claude", "Sources", "Interruptions"]
    let desk: Desk
    @SwiftUI.State private var teaching = false
    @SwiftUI.State private var name = ""
    public init(desk: Desk) { self.desk = desk }

    private var type: Type { desk.type }
    private var size: CGFloat { type.size }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: size * 1.8) {
                ForEach(Self.pages, id: \.self) { page in
                    let here = page == desk.settingsPage
                    Text(page).bold(here).foregroundStyle(here ? Plumage.foreground : Plumage.accent)
                        .contentShape(.rect)
                        .onTapGesture { desk.settingsPage = page }
                        .accessibilityAddTraits(here ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.bottom, (size * 0.6).rounded())
            Rainbow().frame(height: 2)
            ScrollView {
                VStack(alignment: .leading, spacing: size * 1.1) {
                    if desk.settingsPage == "Devices" {
                        if let devices = desk.devices { DevicesView(devices: devices, desk: desk, page: true).onDisappear { devices.takeBack() } }
                    } else if desk.settingsPage == "Interruptions" {
                        if let gate = desk.interrupting, let now = gate.now { interruptions(gate, now) }
                    } else if let settings = desk.settings, let now = settings.now {
                        switch desk.settingsPage {
                        case "Claude": claude(settings, now)
                        case "Sources": sources(settings, now)
                        default: accounts(settings, now)
                        }
                    } else {
                        Text("Asking Smew's server…").foregroundStyle(Plumage.dim)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, size * 1.2)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, size * 1.8)
        .padding(.top, size * 0.6)
        .font(type.font())
        .foregroundStyle(Plumage.foreground)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Plumage.background)
        .onAppear { look() }
        .onChange(of: desk.settingsPage) { name = ""; look() }
    }
    private func look() { desk.settings?.look(); desk.interrupting?.look(); desk.devices?.look(); desk.store.fetchRules() }

    @ViewBuilder private func accounts(_ settings: Chosen, _ now: Chosen.Now) -> some View {
        let on = now.choices.mail
        Choice("HEY", type, dot: !on ? Plumage.dim : now.mailFailed ? Plumage.red : Plumage.green,
               about: !on ? "its mail is off the page" : now.mailFailed ? "can't be reached" : now.checked.map { "checked " + Self.ago($0) } ?? "",
               note: "Mail comes in as it arrives. The sign-in is HEY's own; Smew never sees it.") {
            Switch(on: on, type: type) { settings.set("mail", !on) }
        }
        if let access = desk.interrupting?.now?.access {
            Choice("Contacts", type, dot: access == .yes ? Plumage.green : access == .no ? Plumage.red : Plumage.dim,
                   about: access == .yes ? "" : access == .no ? "computer says no" : "not asked yet",
                   note: access == .no ? "Turn Smew on in System Settings, Privacy & Security, Contacts." : "To know who somebody is, by any of their addresses. It stays on this Mac.") { EmptyView() }
        }
        if let texts = now.texts { messages(settings, texts) }
    }

    @ViewBuilder private func messages(_ settings: Chosen, _ texts: Texts.Now) -> some View {
        Choice("iMessage", type, dot: !texts.on ? Plumage.dim : texts.access ? Plumage.green : Plumage.red, about: texts.on ? "new texts only" : "",
               note: "Claude reads new texts to sort them, never your older ones. Codes, and people you keep from it, it doesn't see at all.") {
            Switch(on: texts.on, type: type) { settings.set("texts", !texts.on) }
        }
        VStack(alignment: .leading, spacing: size) {
            if !texts.access {
                VStack(alignment: .leading, spacing: size * 0.2) {
                    Text("Computer says no: macOS only lets Smew read Messages with Full Disk Access. Turn on SmewServer there, then start it again here.")
                        .foregroundStyle(Plumage.yellow).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 0) {
                        WordButton(word: "open System Settings", type: type) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                        }
                        if let restart = desk.restartServer { WordButton(word: "it's on, start again", type: type, act: restart) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: size * 0.4) {
                Text("Kept from Claude").bold()
                Text("Their texts are on the page as they came.").foregroundStyle(Plumage.soft)
                ForEach(texts.kept) { one in
                    Choice(one.name, type) { WordButton(word: "remove", tone: Plumage.red, type: type) { settings.set("public", one.id) } }
                }
                if let gate = desk.interrupting {
                    Line(hint: "A name in your Contacts", text: $name, type: type) { gate.find(name) }.frame(maxWidth: size * 40)
                    ForEach((gate.now?.found ?? []).filter { one in !texts.kept.contains { $0.id == one.id } }) { one in
                        Choice(one.name, type, about: Self.ways(one)) { WordButton(word: "keep from Claude", type: type) { settings.set("private", one.id); name = ""; gate.look() } }
                    }
                }
            }
            Choice("Strangers", type, note: "Texts from numbers that aren't in your Contacts wait in the fold, unread by Claude.") {
                Switch(on: texts.strangers, type: type) { settings.set("strangers", !texts.strangers) }
            }
        }
        .padding(.leading, size * 1.6)
    }

    @ViewBuilder private func interruptions(_ gate: Interrupting, _ now: Interruptions.Now) -> some View {
        VStack(alignment: .leading, spacing: size * 0.4) {
            Text("They always get through").bold()
            Text("With a notification, and on the icon until you've looked.").foregroundStyle(Plumage.soft)
            ForEach(now.people) { one in
                Choice(one.name, type, about: Self.ways(one)) { WordButton(word: "remove", tone: Plumage.red, type: type) { gate.remove(one.id) } }
            }
            Line(hint: "A name in your Contacts", text: $name, type: type) { gate.find(name) }.frame(maxWidth: size * 40)
            if now.access == .no {
                Text("Computer says no. Turn Smew on in System Settings, Privacy & Security, Contacts.").foregroundStyle(Plumage.red)
            }
            ForEach(now.found.filter { one in !now.people.contains { $0.id == one.id } }) { one in
                Choice(one.name, type, about: Self.ways(one)) { WordButton(word: "add", type: type) { gate.add(one.id); name = "" } }
            }
        }
        VStack(alignment: .leading, spacing: size * 0.7) {
            VStack(alignment: .leading, spacing: size * 0.2) {
                Text("For the rest, Claude decides").bold()
                Text("Silently, for now: this is when it would have interrupted you. Was it right?").foregroundStyle(Plumage.soft)
            }
            if now.trials.isEmpty { Text("Nothing couldn't wait.").foregroundStyle(Plumage.dim) }
            ForEach(now.trials) { one in
                VStack(alignment: .leading, spacing: size * 0.2) {
                    Choice(one.what, type, about: Self.ago(one.at)) {
                        HStack(spacing: size * 0.3) {
                            Pill(word: "worth it", on: one.worth == true, type: type) { gate.judge(one.id, worth: true) }
                            Pill(word: "not worth it", on: one.worth == false, type: type) { gate.judge(one.id, worth: false) }
                        }
                    }
                    Text(one.why).font(type.italic).foregroundStyle(Plumage.soft)
                }
            }
        }
    }
    private static func ways(_ one: Interruptions.Now.Row) -> String {
        let said = [Words.count(one.emails, "address", "addresses"), Words.count(one.numbers, "number", "numbers")]
        return one.emails + one.numbers == 0 ? "no address on the card" : said.joined(separator: ", ")
    }

    @ViewBuilder private func claude(_ settings: Chosen, _ now: Chosen.Now) -> some View {
        Choice("Sorts your mail", type) { models(now.choices.sorter) { settings.set("sorter", $0.rawValue) } }
        Choice("Writes your answers", type) { models(now.choices.writer) { settings.set("writer", $0.rawValue) } }
        VStack(alignment: .leading, spacing: size * 0.4) {
            Choice("What it has cost", type, about: "today \(Self.money(now.week.last ?? 0)) · 7 days \(Self.money(now.week.reduce(0, +)))") { EmptyView() }
            Week(days: now.week, size: size)
        }
        VStack(alignment: .leading, spacing: 0) {
            Choice("Stop sorting for the day at", type, note: "Mail still arrives. It just waits, unsorted, until tomorrow or until you say.") {
                HStack(spacing: 0) {
                    WordButton(word: "−", type: type) { settings.set("limit", String(max(0.5, now.choices.limit - (now.choices.limit > 2 ? 1 : 0.5)))) }
                    Text(Self.money(now.choices.limit))
                    WordButton(word: "+", type: type) { settings.set("limit", String(min(100, now.choices.limit + (now.choices.limit >= 2 ? 1 : 0.5)))) }
                }
            }
            if now.waits {
                HStack(spacing: 0) {
                    Text("That's reached, so new mail waits.").foregroundStyle(Plumage.yellow)
                    WordButton(word: "sort it anyway today", type: type) { settings.set("anyway", true) }
                }
            }
        }
        let rules = desk.store.rules.count
        Choice("What you taught Smew", type, about: rules == 1 ? "1 rule" : "\(rules) rules") {
            WordButton(word: teaching ? "close" : "open", type: type) { teaching.toggle() }
        }
        if teaching { RulesView(desk: desk) }
    }

    @ViewBuilder private func sources(_ settings: Chosen, _ now: Chosen.Now) -> some View {
        let chosen = now.choices
        ForEach(now.asking, id: \.self) { name in
            Choice(name, type, dot: Plumage.magenta, about: "is new here", note: "It left something for this page. Let it?") {
                HStack(spacing: 0) {
                    WordButton(word: "yes", type: type) { settings.set("program:" + name, true) }
                    WordButton(word: "no", tone: Plumage.red, type: type) { settings.set("program:" + name, false) }
                }
            }
        }
        Choice("GitHub", type, about: Self.here(chosen.github ? now.pulls : 0), note: "Pull requests that wait for you, and yours.") {
            Switch(on: chosen.github, type: type) { settings.set("github", !chosen.github) }
        }
        Choice("agentpad", type, about: Self.here(chosen.agents ? now.agents : 0), note: "Your Claude Code agents, and which one needs you.") {
            Switch(on: chosen.agents, type: type) { settings.set("agents", !chosen.agents) }
        }
        Choice("Other programs", type, note: "Anything that leaves a note in Smew's folder. A new one asks you first.") {
            Switch(on: chosen.others, type: type) { settings.set("others", !chosen.others) }
        }
        if chosen.others {
            ForEach(chosen.programs.keys.sorted(), id: \.self) { name in
                let on = chosen.programs[name] == true
                Choice(name, type, about: Self.here(on ? now.left[name] ?? 0 : 0)) { Switch(on: on, type: type) { settings.set("program:" + name, !on) } }
                    .padding(.leading, size * 1.6)
            }
        }
        Text("Off takes its rows from the page. It changes nothing over there.").foregroundStyle(Plumage.dim)
    }

    private func models(_ chosen: Choices.Model, _ pick: @escaping (Choices.Model) -> Void) -> some View {
        HStack(spacing: size * 0.3) {
            ForEach(Choices.Model.allCases, id: \.self) { model in
                Pill(word: model.rawValue.capitalized, on: model == chosen, type: type) { pick(model) }
            }
        }
    }

    private static func here(_ count: Int) -> String { count == 0 ? "" : "on the page now" }
    private static func money(_ dollars: Double) -> String { dollars.formatted(.currency(code: "USD")) }
    static func ago(_ at: Date) -> String {
        let minutes = Int(Date().timeIntervalSince(at) / 60)
        return minutes < 1 ? "just now" : minutes < 60 ? "\(minutes) min ago" : minutes < 1440 ? "\(minutes / 60) h ago" : "\(minutes / 1440) d ago"
    }
}

/// One thing to choose: what it is, how it is now, and the choice.
private struct Choice<Pick: View>: View {
    let name, about, note: String
    let type: Type
    let dot: Color?
    let pick: Pick
    init(_ name: String, _ type: Type, dot: Color? = nil, about: String = "", note: String = "", @ViewBuilder pick: () -> Pick) {
        (self.name, self.type, self.dot, self.about, self.note, self.pick) = (name, type, dot, about, note, pick())
    }
    var body: some View {
        VStack(alignment: .leading, spacing: type.size * 0.2) {
            HStack(spacing: 0) {
                if let dot { Text("●").font(type.icons).foregroundStyle(dot).padding(.trailing, type.size * 0.6) }
                Text(name).bold()
                Text(about).foregroundStyle(Plumage.dim).lineLimit(1).padding(.leading, type.size)
                Spacer(minLength: type.size)
                pick
            }
            if !note.isEmpty { Text(note).foregroundStyle(Plumage.soft).fixedSize(horizontal: false, vertical: true) }
        }
        .accessibilityElement(children: .contain)
    }
}

/// A word that's filled when it's so.
private struct Pill: View {
    let word: String
    let on: Bool
    let type: Type
    let act: () -> Void
    var body: some View {
        Text(word).bold(on)
            .foregroundStyle(on ? Plumage.chip : Plumage.dim)
            .padding(.horizontal, type.size * 0.7).padding(.vertical, type.size * 0.1)
            .background(on ? Plumage.accent : .clear, in: .capsule)
            .contentShape(.capsule)
            .onTapGesture(perform: act)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
private struct Switch: View {
    let on: Bool
    let type: Type
    let act: () -> Void
    var body: some View { Pill(word: on ? "on" : "off", on: on, type: type, act: act) }
}

/// Seven days of cost, today last.
private struct Week: View {
    let days: [Double]
    let size: CGFloat
    var body: some View {
        let most = max(days.max() ?? 0, 0.01)
        HStack(alignment: .bottom, spacing: size * 0.4) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, day in
                RoundedRectangle(cornerRadius: 2).fill(i == days.count - 1 ? Plumage.accent : Plumage.accent.opacity(0.55))
                    .frame(width: size * 1.9, height: max(2, size * 2 * day / most))
            }
        }
        .frame(height: size * 2, alignment: .bottom)
        .accessibilityHidden(true)
    }
}
#endif
