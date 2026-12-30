import SmewCore
import SwiftUI

/// The page: one column, even in a wide window, so dates stay near what they're about.
public struct SmewView: View {
    let desk: Desk
    /// Whether none of this is real, which has to be plain at a glance.
    let madeUp: Bool
    /// For fingers alone, on a phone.
    let roomy: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    public init(desk: Desk, madeUp: Bool = false, roomy: Bool = false) {
        self.desk = desk
        self.madeUp = madeUp
        self.roomy = roomy
    }

    private var store: Store { desk.store }
    private var type: Type { desk.type }
    private var size: CGFloat { type.size }

    public var body: some View {
        TimelineView(.everyMinute) { time in
            ZStack {
                Plumage.background.ignoresSafeArea()
                VStack(alignment: .leading, spacing: (size * 0.4).rounded()) {
                    header
                    Rainbow()
                    calm
                    list(max(time.date, Date()))
                    footer
                }
                .frame(maxWidth: size * 62)
                .padding([.horizontal, .top], size.rounded())
                .padding(.bottom, roomy ? 0 : size.rounded())
                if let letter = store.letter {
                    shade { store.closeLetter() }
                    LetterView(letter: letter, desk: desk).transition(.opacity)
                }
                if let draft = store.draft, draft.kind == .new, store.letter == nil {
                    shade {}
                    NewLetter(draft: draft, desk: desk).transition(.opacity)
                }
                if let sheet = desk.sheet {
                    shade { desk.sheet = nil }
                    SheetView(sheet: sheet, desk: desk)
                }
            }
        }
        .font(type.font())
        .foregroundStyle(Plumage.foreground)
        .tint(Plumage.accent)
        .environment(\.roomy, roomy)
        .onChange(of: store.draft, initial: true) { _, draft in desk.take(draft) }
    }

    private func shade(_ close: @escaping () -> Void) -> some View {
        Plumage.background.opacity(0.7).ignoresSafeArea().contentShape(.rect).onTapGesture(perform: close)
    }

    private var header: some View {
        HStack(spacing: (size * 0.4).rounded()) {
            WordButton(word: "☰", scale: 1.2, type: type) { desk.sheet = .menu }.accessibilityLabel("Menu")
            Text(store.place == .all ? "All Mail" : "Smew").font(type.font(1.2)).bold()
            if madeUp {
                Text("made-up mail").bold().foregroundStyle(Plumage.chip)
                    .padding(.horizontal, (size * 0.7).rounded())
                    .background(Plumage.yellow, in: .capsule)
                    .padding(.leading, (size * 0.4).rounded())
            }
            if store.place == .all { WordButton(word: "back to the list", type: type) { store.place = .list } }
            Spacer()
            Text(store.sorting ? "Claude is reading…" : "").foregroundStyle(Plumage.dim).padding(.trailing, size)
            // On a Mac it's N, and it's in the menu.
            #if os(iOS)
            WordButton(word: "write", type: type) { store.compose() }
            #endif
        }
        .modifier(Swiped(id: Desk.header, desk: desk))
        .contentShape(.rect)
        .onHover { over in
            if over { desk.hovered = Desk.header } else if desk.hovered == Desk.header { desk.hovered = nil }
        }
    }

    // Silence can be trusted when it says what it's listening to. It isn't said while
    // there's mail that nobody has read.
    @ViewBuilder private var calm: some View {
        if store.loaded, store.place == .list, store.trouble == nil, [.needs, .trouble, .new].allSatisfy({ (store.counts[$0] ?? 0) == 0 }) {
            VStack(alignment: .leading, spacing: 1) {
                Text("● Nothing needs you").bold().foregroundStyle(Plumage.green)
                Text((store.following ? "Listening for mail" : store.checked.map { "Looked at \($0.formatted(date: .omitted, time: .shortened))" } ?? "")
                    + (store.watching.isEmpty ? "" : ". Keeping an eye on: " + store.watching.joined(separator: " · ")))
                    .foregroundStyle(Plumage.dim)
                    .lineLimit(1)
                    .padding(.leading, (size * 1.2).rounded())
            }
            .padding(.top, (size * 0.6).rounded())
            .padding(.leading, (size * 0.4).rounded())
        }
    }

    private func list(_ now: Date) -> some View {
        GeometryReader { box in
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(store.rows) { row in
                            RowCard(row: row, desk: desk, now: now)
                                .id(row.id)
                                .transition(still ? .opacity : .asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity)))
                        }
                    }
                    .animation(.snappy(duration: 0.25), value: store.rows.map(\.id))
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: desk.picked) { if let picked = desk.picked { reader.scrollTo(picked) } }
            }
            .overlay { if store.rows.isEmpty { empty(now) } }
            // The page the list keeps to: what fits in the window at this text size.
            .onChange(of: Fit(box.size, type), initial: true) { _, fit in
                store.setPage(lines: fit.lines, columns: fit.columns, chips: roomy ? 2.5 : 1.8, wraps: roomy)
                desk.width = box.size.width
            }
        }
    }
    private struct Fit: Equatable {
        var lines, columns: Int
        @MainActor init(_ box: CGSize, _ type: Type) {
            lines = max(1, Int(box.height / (type.lineHeight + type.size * 0.1)))
            columns = max(20, Int((box.width - type.size * 3.2) / type.characterWidth))
        }
    }

    private func empty(_ now: Date) -> some View {
        VStack(spacing: size) {
            if store.place == .all {
                if store.trouble == nil { Text("Getting all your mail…") }
            } else if store.loaded {
                Text("There's nothing left to let go of.")
                if store.trouble == nil { Text(Plumage.saying(now)).font(type.italic) }
            } else if store.trouble == nil {
                Text("Getting your mail…")
            }
        }
        .foregroundStyle(Plumage.dim)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if store.place == .list, store.loaded, store.trouble == nil { Feather().padding(.vertical, size * 1.5).transition(.opacity) }
        }
        .animation(still ? nil : .easeOut(duration: 1.2), value: store.loaded)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Group {
                if let held = store.held {
                    Text(Words.held(held)).lineLimit(1)
                } else if store.dropped != nil {
                    Text("Put away, not sent.")
                } else if let trouble = store.trouble {
                    Text(Words.trouble(trouble, from: store.checked)).foregroundStyle(Plumage.red)
                } else if desk.costsShown, let costs = store.costs {
                    Text("Claude has read \(Words.count(costs.threads, "thread", "threads")), worth \(costs.usd.formatted(.currency(code: "USD"))) at list price.")
                }
            }
            .padding(.leading, (size * 0.6).rounded())
            if store.held != nil || store.dropped != nil { WordButton(word: store.held == nil ? "bring it back" : "undo", type: type) { store.undo() } }
            Spacer(minLength: size)
            // The other half of the question: what can I let go of?
            if store.held == nil, store.dropped == nil, store.place == .list, !store.idle.isEmpty {
                WordButton(word: desk.letGoWords, tone: Plumage.dim, type: type) { desk.act(.letGo, on: "") }
            }
        }
        .frame(height: (size * (roomy ? 2.6 : 1.9)).rounded())
        .overlay(alignment: .topLeading) { if let held = store.held { Draining(held: held).id(held.until) } }
    }
}

/// ⌘ and + or −, in the menu bar of a Mac or an iPad.
public struct TextSizeCommands: Commands {
    let desk: Desk
    public init(desk: Desk) { self.desk = desk }
    public var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Bigger Text") { desk.resize(1) }.keyboardShortcut("+")
            Button("Smaller Text") { desk.resize(-1) }.keyboardShortcut("-")
            Button("Normal Text") { desk.resize(0) }.keyboardShortcut("0")
        }
    }
}

/// The time there is to undo something: a rainbow that runs out.
struct Draining: View {
    let held: Held
    var body: some View {
        TimelineView(.animation) { time in
            GeometryReader { box in
                let left = max(0, min(1, held.until.timeIntervalSince(time.date) / 8))
                Rainbow().mask(alignment: .leading) { Rectangle().frame(width: box.size.width * left) }
            }
        }
        .frame(height: 2)
        .allowsHitTesting(false)
    }
}
