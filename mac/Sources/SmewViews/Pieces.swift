import SmewCore
import SwiftUI

extension EnvironmentValues {
    /// Whether it's for fingers alone, which need more room than a pointer.
    @Entry var roomy = false
}

/// An action, as a word: filled when it's pointed at.
struct WordButton: View {
    let word: String
    var tone = Plumage.accent
    var bold = false
    var scale: CGFloat = 1
    let type: Type
    let act: () -> Void
    @SwiftUI.State private var over = false
    @Environment(\.roomy) private var roomy

    var body: some View {
        Button(action: act) {
            Text(word)
                .font(type.font(scale)).bold(bold)
                .foregroundStyle(over ? Plumage.background : tone)
                .padding(.horizontal, (type.size * 0.6).rounded())
                .padding(.vertical, (type.size * 0.25).rounded())
                .background(over ? tone : .clear, in: .rect(cornerRadius: 4))
                .padding(.vertical, roomy ? 8 : 0)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { over = $0 }
    }
}

/// An answer that can be given with a click: an outline until it's pointed at,
/// because only what wants a person is filled.
struct Chip: View {
    let word: String
    let tone: Color
    let type: Type
    let act: () -> Void
    @SwiftUI.State private var over = false
    @Environment(\.roomy) private var roomy

    var body: some View {
        Button(action: act) {
            Text(word)
                .font(type.font())
                .lineLimit(1)
                .foregroundStyle(over ? Plumage.background : tone)
                .padding(.horizontal, (type.size * 0.8).rounded())
                .padding(.vertical, (type.size * (roomy ? 0.45 : 0.15)).rounded())
                .background(over ? tone : .clear, in: .capsule)
                .overlay(Capsule().strokeBorder(tone, lineWidth: 1))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
    }
}

/// Things beside each other, on as many lines as they need.
struct Flow: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, proposal.width ?? .infinity).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, at) in zip(subviews, place(subviews, bounds.width).at) {
            view.place(at: CGPoint(x: bounds.minX + at.x, y: bounds.minY + at.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
    private func place(_ views: Subviews, _ width: CGFloat) -> (at: [CGPoint], size: CGSize) {
        var (at, x, y, high, wide): ([CGPoint], CGFloat, CGFloat, CGFloat, CGFloat) = ([], 0, 0, 0, 0)
        for view in views {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width { (x, y, high) = (0, y + high + spacing, 0) }
            at.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            (high, wide) = (max(high, size.height), max(wide, x - spacing))
        }
        return (at, CGSize(width: wide, height: y + high))
    }
}

/// The near side of a round box, which holds the lines of a thing together.
struct Bracket: Shape {
    var radius: CGFloat
    func path(in box: CGRect) -> Path {
        let r = min(radius, box.height / 2, box.width)
        let b = box.insetBy(dx: 0.5, dy: 0.5)
        return Path { p in
            p.move(to: CGPoint(x: b.maxX, y: b.minY))
            p.addLine(to: CGPoint(x: b.minX + r, y: b.minY))
            p.addQuadCurve(to: CGPoint(x: b.minX, y: b.minY + r), control: CGPoint(x: b.minX, y: b.minY))
            p.addLine(to: CGPoint(x: b.minX, y: b.maxY - r))
            p.addQuadCurve(to: CGPoint(x: b.minX + r, y: b.maxY), control: CGPoint(x: b.minX, y: b.maxY))
            p.addLine(to: CGPoint(x: b.maxX, y: b.maxY))
        }
    }
}

/// The one place color is only for show: Plumage's thin rainbow. With `left` it's
/// the time there is to undo something, running out.
struct Rainbow: View {
    var body: some View {
        HStack(spacing: 0) { ForEach(Array(Plumage.rainbow.enumerated()), id: \.offset) { $0.element } }.frame(height: 2)
    }
}

/// Slides a row aside and shows the words underneath: the one it would do if you
/// let go now is filled. They're uncovered in order, so how far is what.
struct Swiped: ViewModifier {
    let id: String
    let desk: Desk

    func body(content: Content) -> some View {
        let swipe = desk.swipe?.id == id ? desk.swipe : nil
        let x = swipe?.x ?? 0
        content
            .offset(x: x)
            .overlay(alignment: x < 0 ? .topTrailing : .topLeading) {
                if let swipe, x != 0 { words(swipe) }
            }
            .clipped()
            #if os(iOS)
            .gesture(Across(id: id, desk: desk))
            #endif
    }

    private func words(_ swipe: Desk.Swipe) -> some View {
        let (type, left) = (desk.type, swipe.x < 0)
        let chosen = desk.chosen(swipe)
        let stops = desk.stops(id, left: left)
        return Group {
            if stops.first?.tight == true, let shown = chosen ?? stops.first {
                // One word at a time, and a dot for each so it's plain there are more.
                VStack(alignment: left ? .trailing : .leading, spacing: type.size * 0.4) {
                    word(shown, on: shown == chosen)
                    HStack(spacing: type.size * 0.4) {
                        ForEach(left ? stops.reversed() : stops) { Circle().fill($0 == chosen ? tone($0.act) : Plumage.line).frame(width: 5, height: 5) }
                    }
                    .padding(.horizontal, type.size * 0.7)
                }
            } else {
                HStack(spacing: type.size * 0.8) { ForEach(left ? stops.reversed() : stops) { word($0, on: $0 == chosen) } }
            }
        }
        .padding(.horizontal, type.size * 0.4)
        .padding(.top, (type.size * 0.15).rounded())
        .frame(width: abs(swipe.x), alignment: left ? .trailing : .leading)
        .clipped()
    }

    private func word(_ stop: Stop, on: Bool) -> some View {
        Text(stop.word)
            .font(desk.type.font())
            .fixedSize()
            .frame(height: desk.type.lineHeight)
            .padding(.horizontal, desk.type.size * 0.7)
            .foregroundStyle(on ? Plumage.chip : tone(stop.act))
            .background(on ? tone(stop.act) : .clear, in: .capsule)
            .opacity(on ? 1 : 0.7)
    }

    private func tone(_ act: Act) -> Color {
        switch act {
        case .seen, .letGo: Plumage.green
        case .delete: Plumage.red
        case .answer: Plumage.magenta
        default: Plumage.accent
        }
    }
}
