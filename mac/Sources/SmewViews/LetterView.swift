import SmewCore
import SwiftUI

/// The mail behind a row, over the list, with what came with it.
struct LetterView: View {
    let letter: Letter
    let desk: Desk
    @SwiftUI.State private var pointed = ""
    @SwiftUI.State private var position = ScrollPosition(edge: .top)
    @SwiftUI.State private var seen = CGRect.zero
    @SwiftUI.State private var most: CGFloat = 0
    @Environment(\.roomy) private var roomy

    private var store: Store { desk.store }
    private var type: Type { desk.type }
    private var size: CGFloat { type.size }
    private var row: Row { letter.row }

    var body: some View {
        VStack(alignment: .leading, spacing: (size * 0.8).rounded()) {
            HStack(alignment: .firstTextBaseline, spacing: (size * 0.6).rounded()) {
                if row.kind == .thing { Text(Plumage.icon(row.state)).foregroundStyle(Plumage.tone(row.state)).font(.custom("Menlo", fixedSize: size * 1.25)) }
                Text(Words.title(row)).font(type.font(1.25)).bold().lineLimit(3)
            }
            let detail = row.kind == .thing ? Words.detail(row, sorting: false) : ""
            if !detail.isEmpty { Text(detail).font(type.italic).foregroundStyle(Plumage.soft) }
            Plumage.line.frame(height: 1)
            mail
            if let draft = store.draft { Composer(draft: draft, desk: desk) } else { actions }
        }
        .padding((size * 1.4).rounded())
        .frame(maxWidth: size * 56, maxHeight: size * 60)
        .background(Plumage.background)
        .modifier(Swiped(id: row.id, desk: desk))
        .background(Plumage.background)
        .clipShape(.rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Plumage.line))
        .padding(roomy ? 6 : (size * 2).rounded())
    }

    private var mail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: (size * 1.6).rounded()) {
                ForEach(Array(letter.mails.enumerated()), id: \.offset) { _, mail in
                    VStack(alignment: .leading, spacing: (size * 1.2).rounded()) {
                        if !row.isText { Text(mail.title).bold().foregroundStyle(Plumage.accent) }
                        if !mail.here { Text(row.isText ? "Getting it from Messages…" : "Getting it from HEY…").foregroundStyle(Plumage.dim) }
                        if mail.failed { Text(row.isText ? "Couldn't get this from Messages." : "Couldn't get this from HEY.").foregroundStyle(Plumage.dim) }
                        ForEach(Array(mail.parts.enumerated()), id: \.offset) { _, part in
                            VStack(alignment: .leading, spacing: (size * 0.5).rounded()) {
                                Text("\(part.who) · \(part.at?.formatted(date: .abbreviated, time: .shortened) ?? "")")
                                    .font(type.font(0.9)).foregroundStyle(Plumage.dim).lineLimit(1)
                                    .onHover { pointed = $0 ? part.email : "" }
                                Text(part.text).textSelection(.enabled).lineSpacing(size * 0.2)
                                    .foregroundStyle(own(part) ? Plumage.accent : Plumage.foreground)
                            }
                            .padding(.leading, own(part) ? size * 3 : 0)
                        }
                        ForEach(mail.files) { FileView(file: $0, type: type) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { seen = $1 }
        .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentSize.height - $0.containerSize.height) } action: { most = $1 }
        .onChange(of: desk.scroll.number) {
            withAnimation(.snappy(duration: 0.15)) { position.scrollTo(y: max(0, min(most, seen.minY + seen.height * desk.scroll.pages))) }
        }
        .environment(\.openURL, OpenURLAction { ["https", "http"].contains($0.scheme) ? .systemAction : .discarded })
    }

    /// What the owner wrote, in a conversation.
    private func own(_ part: Letter.Part) -> Bool { row.isText && part.email.isEmpty }

    private var actions: some View {
        HStack(spacing: 0) {
            // Whose address it really is, before it's trusted.
            Text(pointed).font(type.font(0.9)).foregroundStyle(Plumage.dim).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if store.canAnswer { WordButton(word: "answer", type: type) { store.answer(row.id) } }
            if store.canForward { WordButton(word: "forward", type: type) { store.forward() } }
            if row.canClear { WordButton(word: Words.seen(row), type: type) { desk.act(.seen, on: row.id) } }
            if row.canClear && row.canDelete { WordButton(word: Words.delete(row), tone: Plumage.red, type: type) { desk.act(.delete, on: row.id) } }
            WordButton(word: "close", type: type) { store.closeLetter() }
        }
    }
}

/// One line to type in.
struct Line: View {
    let hint: String
    @Binding var text: String
    let type: Type
    let done: () -> Void
    @FocusState private var on: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(hint).foregroundStyle(Plumage.dim))
            .textFieldStyle(.plain)
            .focused($on)
            .onSubmit(done)
            .padding(.vertical, (type.size * 0.5).rounded())
            .padding(.horizontal, (type.size * 0.7).rounded())
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? Plumage.accent : Plumage.line))
    }
}
