import ImageIO
import SmewCore
import SwiftUI

/// Where mail is written: under the mail it answers or passes on, or on a page of its
/// own. It says who gets it, and nothing is sent but from here.
struct Composer: View {
    let draft: Draft
    let desk: Desk
    @SwiftUI.State private var words = ""
    @SwiftUI.State private var changing = false
    @FocusState private var focus: Field?
    @Environment(\.roomy) private var roomy
    private enum Field { case to, cc, subject, text, words }

    private var store: Store { desk.store }
    private var type: Type { desk.type }
    private var size: CGFloat { type.size }
    private var asks: Bool { draft.step == .ask || draft.step == .trouble }
    /// Its lines can be typed in when it isn't known yet who gets it.
    private var open: Bool { draft.kind != .answer || changing }

    var body: some View {
        VStack(alignment: .leading, spacing: (size * 0.5).rounded()) {
            if draft.kind != .new { Plumage.magenta.frame(height: 1) }
            if !asks && (draft.step == .ready || draft.kind == .new) { envelope }
            if draft.step == .ready || draft.kind == .new && draft.step == .writing { text }
            if draft.step == .writing {
                said(draft.byHand ? "Asking HEY who it goes to…" : "Claude is writing it: “\(draft.words)”")
            }
            if draft.step == .trouble { said(draft.byHand ? "HEY didn't say who it goes to. Try again in a moment." : "Claude couldn't write it. Try again in a moment.") }
            if draft.failed { said("Claude couldn't write it. What was here still is.") }
            if desk.tried, let letter = desk.letter, let lacking = Store.lacking(letter) {
                Text(Words.lacking(lacking)).foregroundStyle(Plumage.red)
            }
            below
        }
        .onChange(of: draft, initial: true) { old, new in
            if new.step == .ask { words = "" }
            focus = switch new.step {
            case .ask: .words
            case .ready where new.kind == .answer: .text
            case .ready: new.to.isEmpty ? .to : .text
            default: focus
            }
        }
    }

    private func said(_ words: String) -> some View { Text(words).font(type.italic).foregroundStyle(Plumage.soft) }

    private var isText: Bool { draft.isText }

    @ViewBuilder private var envelope: some View {
        if open {
            people("To", .to, Binding { desk.to } set: { desk.to = $0 })
            if changing || !desk.cc.isEmpty { people("Cc", .cc, Binding { desk.cc } set: { desk.cc = $0 }) }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(isText ? "Text to " + draft.to.map { $0.replacingOccurrences(of: " <", with: ", ").replacingOccurrences(of: ">", with: "") }.joined(separator: "; ")
                    : "To \(draft.to.joined(separator: ", "))" + (draft.cc.isEmpty ? "" : ", copy to \(draft.cc.joined(separator: ", "))"))
                    .foregroundStyle(Plumage.magenta)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: size)
                // A text goes to the conversation it's in and nowhere else.
                if !isText { WordButton(word: "change", tone: Plumage.dim, type: type) { changing = true; store.knowPeople() } }
            }
        }
        if draft.kind == .new {
            field("Subject", .subject, Binding { desk.written?.subject ?? "" } set: { desk.written?.subject = $0 }) { focus = .text }
            if !changing || store.senders.count > 1 { from }
        }
        if draft.kind == .forward { Text("Passes on “\(draft.subject)”, with what is attached.").foregroundStyle(Plumage.dim).lineLimit(1) }
    }

    /// Whom it's from, for whoever has more than one address.
    private var from: some View {
        HStack(spacing: 0) {
            if store.senders.count > 1 {
                Menu {
                    ForEach(store.senders, id: \.self) { one in Button(one) { desk.written?.from = one } }
                } label: { Text("From \(desk.written?.from ?? "")").foregroundStyle(Plumage.dim).lineLimit(1) }
                    .menuStyle(.button).buttonStyle(.plain).fixedSize()
            }
            Spacer(minLength: 0)
            if !changing && desk.cc.isEmpty { WordButton(word: "copy to…", tone: Plumage.dim, type: type) { changing = true; Task { focus = .cc } } } // once the line is there
        }
    }

    private func field(_ name: String, _ which: Field, _ text: Binding<String>, _ done: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(name).foregroundStyle(Plumage.dim).fixedSize().padding(.trailing, (size * 0.85).rounded())
            TextField("", text: text)
                .textFieldStyle(.plain)
                .foregroundStyle(which == .subject ? Plumage.foreground : Plumage.magenta)
                .focused($focus, equals: which)
                .onSubmit(done)
                .disabled(draft.step == .writing)
                .accessibilityLabel(name)
        }
        .padding(.vertical, (size * 0.3).rounded())
        .overlay(alignment: .bottom) { (focus == which ? Plumage.accent : Plumage.line).frame(height: 1) }
    }

    @ViewBuilder private func people(_ name: String, _ which: Field, _ line: Binding<String>) -> some View {
        let some = focus == which ? desk.suggest(line.wrappedValue) : []
        field(name, which, line) {
            // Enter takes the first of those shown, and then goes on.
            let last = Address.split(line.wrappedValue).last ?? ""
            // The line has let go of the keyboard by now, so `some` can be empty already.
            if let first = desk.suggest(line.wrappedValue).first, !Address.good(last) {
                line.wrappedValue = Desk.complete(line.wrappedValue, with: first)
                focus = which
            } else { focus = draft.kind == .new && desk.written?.subject.isEmpty == true ? .subject : .text }
        }
        #if os(iOS)
        .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
        #endif
        if !some.isEmpty {
            Flow(spacing: (size * 0.5).rounded()) {
                ForEach(some, id: \.email) { one in
                    Chip(word: one.full, tone: Plumage.magenta, type: type) { line.wrappedValue = Desk.complete(line.wrappedValue, with: one); focus = which }
                }
            }
        }
    }

    private var text: some View {
        TextEditor(text: Binding { desk.written?.text ?? "" } set: { desk.written?.text = $0 })
            .scrollContentBackground(.hidden)
            .focused($focus, equals: .text)
            .disabled(draft.step == .writing)
            .overlay(alignment: .topLeading) {
                if desk.written?.text.isEmpty != false, focus != .text {
                    Text(draft.kind == .forward ? "A few words above it, or none" : "Write it here").foregroundStyle(Plumage.dim)
                        .padding(.leading, 5).allowsHitTesting(false)
                }
            }
            // On the page itself, like the lines above it. The editor keeps 5 points to itself.
            .padding(.leading, -5)
            .padding(.vertical, (size * 0.3).rounded())
            .overlay(alignment: .bottom) { (focus == .text ? Plumage.accent : Plumage.line).frame(height: 1) }
            .frame(minHeight: size * (draft.kind == .forward ? 4 : 6), maxHeight: draft.kind == .new ? .infinity : size * 14)
            .accessibilityLabel("The letter")
    }

    /// Claude writes when asked, and never over what the owner wrote.
    private var claude: Bool {
        switch draft.kind {
        case .forward: false
        case .new: draft.step == .ready && (desk.written?.text.isEmpty != false || desk.written?.text == draft.text)
        case .answer: !draft.byHand
        }
    }

    private var below: some View {
        let hint = draft.kind == .new && draft.isEmpty ? "Or tell Claude what to say, in a few words" : draft.step == .ready ? "Or say it differently…" : "What do you want to say, in a few words?"
        let buttons = HStack(spacing: 0) {
            if draft.step == .ask { WordButton(word: "write it myself", type: type) { store.answerByHand() } }
            if draft.step == .ready { WordButton(word: draft.kind == .forward ? "forward" : "send", tone: Plumage.magenta, bold: true, type: type) { desk.send() } }
            WordButton(word: "never mind", type: type) { desk.drop() }
        }
        return Group {
            if claude && roomy {
                VStack(alignment: .trailing, spacing: 0) { line(hint); buttons }
            } else {
                HStack(spacing: 0) { if claude { line(hint) } else { Spacer(minLength: 0) }; buttons }
            }
        }
    }
    private func line(_ hint: String) -> some View {
        Line(hint: hint, text: $words, type: type) {
            if words.trimmingCharacters(in: .whitespaces).isEmpty { return }
            if draft.kind == .new { if let letter = desk.letter { store.write(words, letter) } } else { store.answer(draft.id, words) }
            words = ""
        }
        .focused($focus, equals: .words)
        .disabled(draft.step == .writing)
    }
}

/// A new letter, on a page over the list.
struct NewLetter: View {
    let draft: Draft
    let desk: Desk
    @Environment(\.roomy) private var roomy

    var body: some View {
        let size = desk.type.size
        VStack(alignment: .leading, spacing: (size * 0.8).rounded()) {
            Text("New email").font(desk.type.font(1.25)).bold()
            Composer(draft: draft, desk: desk)
        }
        .padding((size * 1.4).rounded())
        .frame(maxWidth: size * 56, maxHeight: size * 42)
        .background(Plumage.background)
        .clipShape(.rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Plumage.line))
        .padding(roomy ? 6 : (size * 2).rounded())
    }
}

/// Something that came with a mail: a picture as itself, anything else by its name.
struct FileView: View {
    let file: Letter.File
    let type: Type
    @SwiftUI.State private var picture: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: (type.size * 0.4).rounded()) {
            if let picture {
                Image(decorative: picture, scale: 2)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: min(CGFloat(picture.width), type.size * 50), maxHeight: type.size * 32, alignment: .leading)
                    .clipShape(.rect(cornerRadius: 6))
                    .accessibilityLabel("Picture: \(file.name)")
                    .accessibilityAddTraits(.isImage)
            }
            Text((picture == nil ? "▤ " : "") + file.name + " · " + file.size.formatted(.byteCount(style: .file))
                + (file.isPicture && picture == nil ? file.failed || file.data != nil ? " · couldn't show it" : " · getting it…" : ""))
                .font(type.font(0.9)).foregroundStyle(Plumage.dim).lineLimit(1).truncationMode(.middle)
        }
        .task(id: file.data?.count) {
            guard let data = file.data else { return }
            picture = await Task.detached { Self.small(data) }.value
        }
    }

    /// Never larger than it's shown: a small file can hold a huge picture.
    private nonisolated static func small(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1800,
        ] as CFDictionary)
    }
}
