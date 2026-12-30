import SmewCore
import SwiftUI

/// What comes over the page: the menu, why a row is there, the owner's rules, the
/// font and the keys.
struct SheetView: View {
    let sheet: Desk.Sheet
    let desk: Desk
    @SwiftUI.State private var rule = ""
    @FocusState private var typing: Bool
    @Environment(\.roomy) private var roomy

    private var store: Store { desk.store }
    private var type: Type { desk.type }
    private var size: CGFloat { type.size }

    var body: some View {
        let menu = sheet == .menu
        VStack(alignment: .leading, spacing: menu ? 0 : (size * 0.6).rounded()) {
            switch sheet {
            case .menu: entries
            case .why(let row): why(row)
            case .rules: rules
            case .fonts: fonts
            case .keys: keys
            case .link: link
            }
        }
        .padding((size * 0.8).rounded())
        .background(Plumage.raised, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Plumage.line))
        .padding(.top, menu ? size * 3.4 : size * 2)
        .padding([.horizontal, .bottom], roomy ? size : size * 2)
        .frame(maxWidth: size * 64, maxHeight: .infinity, alignment: menu ? .topLeading : .center)
    }

    @ViewBuilder private var entries: some View {
        Entry("The list", "Esc", desk) { store.place = .list }
        Entry("All Mail", "A", desk) { store.place = .all }
        Entry("New email", "N", desk) { store.compose() }
        Entry("Check for mail", "R", desk) { store.refresh() }
        if !store.idle.isEmpty { Entry("Let go of what's done or quiet", "L", desk) { store.letGo() } }
        Entry("What you taught Smew", "", desk) { store.fetchRules(); desk.sheet = .rules }
        #if os(macOS)
        if let open = desk.openSettings { Entry("Settings", "⌘ ,", desk, open) }
        #else
        Entry("What Claude has cost", "", desk) { store.fetchCosts(); desk.costsShown = true }
        #endif
        if desk.hasLink { Entry(desk.pairing == nil ? "Your other devices" : "Your Mac", "", desk) { desk.sheet = .link } }
        Entry("Font and size", "F", desk) { desk.sheet = .fonts }
        Entry(roomy ? "Swipes" : "Keys and swipes", "?", desk) { desk.sheet = .keys }
    }

    @ViewBuilder private var link: some View {
        if let pairing = desk.pairing { PairingView(pairing: pairing, desk: desk) }
        #if os(macOS)
        if let devices = desk.devices { DevicesView(devices: devices, desk: desk).onAppear { devices.look() }.onDisappear { devices.takeBack() } }
        #endif
    }

    /// Why a row is where it is, and the place to say it should be otherwise.
    @ViewBuilder private func why(_ row: Row) -> some View {
        Text(Words.title(row)).bold()
        Text(row.why).font(type.italic).foregroundStyle(Plumage.soft)
        let teach = {
            if rule.trimmingCharacters(in: .whitespaces).isEmpty { return }
            store.teach(rule, about: row.who)
            desk.sheet = nil
        }
        if row.source.isEmpty {
            Line(hint: "Not right? Say how it should be, like “receipts are never news”", text: $rule, type: type, done: teach)
                .focused($typing)
                .frame(maxWidth: size * 40)
                .onAppear { typing = true }
        }
        HStack(spacing: 0) {
            if !rule.isEmpty { WordButton(word: "remember this", type: type, act: teach) }
            WordButton(word: "close", type: type) { desk.sheet = nil }
        }
    }

    @ViewBuilder private var rules: some View {
        Text("What you taught Smew").bold()
        RulesView(desk: desk)
    }

    @ViewBuilder private var fonts: some View {
        HStack(spacing: size * 0.4) {
            Text("Size")
            Spacer()
            WordButton(word: "−", type: type) { desk.resize(-1) }
            Text(Int(type.size).formatted())
            WordButton(word: "+", type: type) { desk.resize(1) }
        }
        .frame(maxWidth: size * 28)
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Type.families, id: \.self) { family in
                        Text(family)
                            .font(.custom(family, fixedSize: size))
                            .foregroundStyle(family == type.family ? Plumage.accent : Plumage.foreground)
                            .lineLimit(1)
                            .padding((size * 0.4).rounded())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                            .onTapGesture { desk.use(family) }
                    }
                }
            }
            .frame(maxWidth: size * 28, maxHeight: size * 30)
            .onAppear { reader.scrollTo(type.family, anchor: .center) }
        }
    }

    private var keys: some View {
        Grid(alignment: .leading, horizontalSpacing: size, verticalSpacing: (size * 0.5).rounded()) {
            ForEach((roomy ? [("tap", "Open it"), ("hold", "Why it's here, and the rest")] : [
                ("↑ ↓", "Pick something"), ("Enter", "Open it"), ("1 2 3", "Answer it"), ("W", "Why it's here"),
                ("S", "Mark it as seen"), ("D", "Delete it"), ("L", "Let go of all that's done or quiet"), ("U", "Undo"),
                ("N", "New email"), ("A F", "In a mail: answer it, forward it"), ("⌘ Enter", "Send it"),
                ("A", "All Mail, and back"), ("R", "Check for mail"), ("M", "Menu"), ("F", "Font and size"),
                ("⌘ + −", "Bigger or smaller text"), ("?", "Show or hide this"), ] + (desk.quit == nil ? [] : [("Q", "Quit")])) + [
                ("← swipe", "Seen; further, delete"), ("swipe →", roomy ? "Open; further, each answer" : "Open; further, each answer, then why"),
                ("← title", "Let go of all that's done or quiet"),
            ], id: \.0) { key, does in
                GridRow { Text(key).bold().foregroundStyle(Plumage.accent); Text(does) }
            }
        }
    }
}

/// The owner's rules, and room for one more.
struct RulesView: View {
    let desk: Desk
    @SwiftUI.State private var rule = ""
    var body: some View {
        let (store, type) = (desk.store, desk.type)
        ForEach(Array(store.rules.enumerated()), id: \.offset) { i, rule in
            HStack { Text(rule); Spacer(); WordButton(word: "forget", type: type) { store.forget(i) } }
        }
        .frame(maxWidth: type.size * 40)
        Line(hint: "Another rule, in your own words", text: $rule, type: type) { store.teach(rule); rule = "" }.frame(maxWidth: type.size * 40)
        Text("Claude reads the list again after each change.").foregroundStyle(Plumage.dim)
    }
}

private struct Entry: View {
    let word, key: String
    let desk: Desk
    let act: () -> Void
    @SwiftUI.State private var over = false
    @Environment(\.roomy) private var roomy
    init(_ word: String, _ key: String, _ desk: Desk, _ act: @escaping () -> Void) { (self.word, self.key, self.desk, self.act) = (word, key, desk, act) }

    var body: some View {
        let size = desk.type.size
        HStack {
            Text(word).foregroundStyle(over ? Plumage.background : Plumage.foreground)
            Spacer()
            Text(key).foregroundStyle(over ? Plumage.background : Plumage.dim)
        }
        .padding(.horizontal, size * 0.7)
        .frame(maxWidth: size * 26)
        .frame(height: (size * (roomy ? 2.8 : 2.2)).rounded())
        .background(over ? Plumage.accent : .clear, in: .rect(cornerRadius: 4))
        .contentShape(.rect)
        .onHover { over = $0 }
        .onTapGesture { desk.sheet = nil; act() }
    }
}
