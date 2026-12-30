import SmewCore
import SwiftUI

/// One row of the list: a heading, a thing and its state, a fold of small matters,
/// or a single email. A thin round bracket holds the lines of a thing together, and
/// a pill marks what's pointed at. What can be done with it shows over the date, so
/// nothing moves. src/RowCard.qml is the original.
struct RowCard: View {
    let row: Row
    let desk: Desk
    let now: Date
    @Environment(\.roomy) private var roomy

    private var type: Type { desk.type }
    private var size: CGFloat { type.size }
    private var picked: Bool { desk.picked == row.id }
    private var on: Bool { picked || desk.hovered == row.id }
    private var stands: Bool { !row.holds.isEmpty } // a fold in place of a heading
    // The more it matters, the more it says. Something brief says the rest once it's
    // picked with the keys, not when pointed at, or the list would jump.
    private var brief: Bool { row.kind == .thing && row.brief && !picked }
    // What rests is in the text's own color, so that color stays for the rest.
    private var tone: Color {
        let calm = switch row.kind {
        case .fold: row.fold != "access" && !(stands && row.fold != "quiet")
        case .mail: true
        case .heading: Plumage.icon(row.state) == "○"
        case .thing: false
        }
        return calm ? Plumage.foreground : Plumage.tone(row.state)
    }

    var body: some View {
        Group { if row.kind == .heading { heading } else { card } }
            .padding(.leading, row.inside ? size * 2 : 0)
            .modifier(Swiped(id: row.id, desk: desk))
            .padding(.top, row.kind == .heading ? (size * (roomy ? 2.3 : 2.9)).rounded() - type.lineHeight - (size * 0.3).rounded() : stands ? (size * (roomy ? 0.5 : 0.9)).rounded() : 0)
            .contentShape(.rect)
            .onHover { over in
                if over { desk.hovered = row.id } else if desk.hovered == row.id { desk.hovered = nil }
            }
    }

    private var heading: some View {
        line {
            HStack(spacing: size) {
                Text(Words.heading(row.state)).bold().foregroundStyle(tone)
                Text(row.count.formatted()).foregroundStyle(Plumage.dim)
            }
            .padding(.leading, (size * 0.4).rounded())
        }
        .padding(.vertical, (size * 0.15).rounded())
        .accessibilityAddTraits(.isHeader)
    }

    /// The first line: a title, and at the far end the date or what can be done.
    private func line(@ViewBuilder _ title: () -> some View) -> some View {
        HStack(alignment: roomy ? .top : .center, spacing: 0) {
            title()
            Spacer(minLength: size)
            if on && desk.swipe?.id != row.id && (row.kind != .heading || row.canClear) { actions } else { when }
        }
        .font(type.font())
        .lineLimit(1)
        .frame(height: roomy ? nil : type.lineHeight)
    }

    private var card: some View {
        let words = (size * 1.2).rounded() + (row.kind == .mail ? 0 : (size * 1.4).rounded())
        return VStack(alignment: .leading, spacing: (size * 0.1).rounded()) {
            line {
                HStack(alignment: .top, spacing: 0) {
                    if row.kind != .mail {
                        Text(row.kind == .fold ? (row.open ? "▾" : "▸") : Plumage.icon(row.state))
                            .font(type.icons)
                            .accessibilityHidden(true)
                            .foregroundStyle(on ? Plumage.chip : tone)
                            .frame(width: (size * 1.4).rounded(), height: type.lineHeight, alignment: .leading)
                    }
                    Text((row.kind == .thing && row.unseen ? "• " : "") + Words.title(row))
                        .bold(row.kind != .mail || row.unseen)
                        .lineLimit(roomy ? 2 : 1)
                        .fixedSize(horizontal: false, vertical: roomy)
                        .foregroundStyle(on ? Plumage.chip : Plumage.foreground)
                        // Read out as one thing with what can be done to it, not line by line.
                        .accessibilityLabel(spoken)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { desk.act(.open, on: row.id) }
                        .accessibilityActions {
                            if row.canClear { Button(Words.seen(row)) { desk.act(.seen, on: row.id) } }
                            if row.canClear && row.canDelete && !row.mail.isEmpty { Button(Words.delete(row)) { desk.act(.delete, on: row.id) } }
                            if !row.why.isEmpty { Button("why") { desk.act(.why, on: row.id) } }
                        }
                }
                .frame(height: roomy ? nil : type.lineHeight)
                .background { if on { Capsule().fill(tone).padding(.horizontal, -(size * 0.5).rounded()) } }
                .padding(.leading, (size * 1.2).rounded())
            }
            Group {
                let detail = Words.detail(row, sorting: desk.store.sorting)
                if !detail.isEmpty && !brief {
                    Text(detail)
                        .font(row.kind == .thing && !row.said ? type.italic : type.font()) // Claude's words
                        .foregroundStyle(row.kind == .thing && on ? Plumage.soft : Plumage.dim)
                        .lineLimit(row.kind == .thing ? 3 : 1)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                }
                if row.kind == .mail || row.kind == .thing && (!brief || row.unsure && row.state == .done) {
                    Text(Words.from(row)).foregroundStyle(Plumage.dim).lineLimit(1).accessibilityHidden(true)
                }
                if !row.answers.isEmpty || !row.chase.isEmpty || row.said { answers }
            }
            .font(type.font())
            .padding(.leading, words)
        }
        .padding(.trailing, (size * 0.6).rounded())
        .padding(.vertical, (size * 0.15).rounded())
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topLeading) { bracket }
        .contentShape(.rect)
        .onTapGesture { desk.act(.open, on: row.id) }
        // A long press, or a click with two fingers: all of it, for whoever doesn't swipe.
        .contextMenu {
            if !row.why.isEmpty { Button("Why it's here", systemImage: "questionmark") { desk.act(.why, on: row.id) } }
            Button(row.kind == .fold && row.open ? "Close" : "Open", systemImage: "envelope.open") { desk.act(.open, on: row.id) }
            if row.canClear { Button(Words.seen(row).capitalizedFirst, systemImage: "checkmark") { desk.act(.seen, on: row.id) } }
            if row.canClear && row.canDelete && !row.mail.isEmpty {
                Button(Words.delete(row).capitalizedFirst, systemImage: "trash", role: .destructive) { desk.act(.delete, on: row.id) }
            }
        }
    }

    // From the middle of the first line to the middle of the last.
    @ViewBuilder private var bracket: some View {
        if row.kind != .mail {
            GeometryReader { box in
                let high = box.size.height - (size * 0.3).rounded() - type.lineHeight
                if high > type.lineHeight * 0.5 {
                    Bracket(radius: (size * 0.4).rounded())
                        .stroke(tone, lineWidth: 1)
                        .frame(width: (size * 0.5).rounded(), height: high)
                        .offset(x: (size * 0.2).rounded(), y: (size * 0.15).rounded() + (type.lineHeight / 2).rounded())
                }
            }
        }
    }

    // A question comes with its answers. They write a reply to look at; none of them
    // sends anything by itself.
    private var answers: some View {
        Flow(spacing: (size * 0.6).rounded()) {
            ForEach(row.answers, id: \.self) { words in Chip(word: words, tone: tone, type: type) { desk.act(.answer(words), on: row.id) } }
            if !row.chase.isEmpty { Chip(word: "nudge \(row.chase)", tone: tone, type: type) { desk.act(.answer("nudge"), on: row.id) } }
            Chip(word: roomy ? "…" : "say it myself…", tone: Plumage.dim, type: type) { desk.act(.answer(""), on: row.id) }
                .accessibilityLabel("say it myself")
        }
        .padding(.top, (size * 0.3).rounded())
        .padding(.bottom, (size * 0.4).rounded())
    }

    private var spoken: String {
        let state = row.kind == .thing ? Words.heading(row.state) : ""
        let when = row.when.isEmpty ? Words.ago(row.at, now) : row.when
        return [state, Words.title(row), Words.detail(row, sorting: desk.store.sorting), row.kind == .fold ? "" : Words.from(row), row.kind == .fold ? "" : when]
            .filter { !$0.isEmpty }.joined(separator: ". ")
    }

    @ViewBuilder private var when: some View {
        let text = row.kind == .heading || row.kind == .fold ? "" : row.when.isEmpty ? Words.ago(row.at, now) : row.when
        // A fill means "you", so only what wants a person gets one.
        let pill = row.kind == .thing && !text.isEmpty && Plumage.loud(row.state)
        Text(text)
            .bold(pill)
            .foregroundStyle(pill ? Plumage.chip : row.kind == .thing ? tone : Plumage.dim)
            .padding(.horizontal, pill ? (size * 0.7).rounded() : 0)
            .frame(height: type.lineHeight)
            .background { if pill { Capsule().fill(tone) } }
            .fixedSize()
            .accessibilityHidden(true)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            if row.kind == .thing && !row.why.isEmpty { word("why", .why) }
            if row.kind != .heading { word(row.kind == .fold && row.open ? "close" : "open", .open) }
            if row.canClear { word(Words.seen(row), .seen) }
            if row.canClear && row.canDelete && !row.mail.isEmpty { word(Words.delete(row), .delete) }
        }
        .padding(.trailing, row.kind == .heading ? (size * 0.4).rounded() : -(size * 0.2).rounded())
    }
    private func word(_ word: String, _ act: Act) -> some View { WordButton(word: word, type: type) { desk.act(act, on: row.id) } }
}
