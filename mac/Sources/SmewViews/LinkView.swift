import CoreImage.CIFilterBuiltins
import SmewCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// On a phone: which Mac it gets its mail from, and being let in by one.
@MainActor @Observable public final class Pairing {
    public enum Step: Sendable { case asking, trying, failed, badCode }
    public var mac: Mac?
    public var invite: Invite?
    public var step = Step.asking
    @ObservationIgnored public var pair: (Invite) -> Void = { _ in }
    @ObservationIgnored public var forget: () -> Void = {}
    public init() {}
}

/// Pairing from the phone's side. Nothing is said to a Mac before the owner agrees.
struct PairingView: View {
    let pairing: Pairing
    let desk: Desk
    private var type: Type { desk.type }

    var body: some View {
        if pairing.step == .badCode {
            Text("That isn't a code from Smew").bold()
            Text("Or it leads outside your own Tailscale network, where your Mac would never be.").foregroundStyle(Plumage.soft)
            WordButton(word: "close", type: type) { pairing.step = .asking; desk.sheet = nil }
        } else if let invite = pairing.invite {
            Text("Get your mail from \(invite.name)?").bold()
            Text("Only say yes if you just scanned this from your own Mac. It will see what you answer and what you clear.").foregroundStyle(Plumage.soft)
            if pairing.step == .failed {
                Text("It didn't answer. Is Tailscale on, here and there? A code works once, for five minutes.").foregroundStyle(Plumage.red)
            }
            HStack(spacing: 0) {
                if pairing.step == .trying { Text("Asking…").foregroundStyle(Plumage.dim) } else {
                    WordButton(word: pairing.step == .failed ? "try again" : "yes", type: type) { pairing.pair(invite) }
                    WordButton(word: "no", type: type) { pairing.invite = nil; desk.sheet = nil }
                }
            }
        } else if let mac = pairing.mac {
            Text("Your mail comes from \(mac.name)").bold()
            Text(desk.store.following ? "● Connected" : "Not connected").foregroundStyle(desk.store.following ? Plumage.green : Plumage.dim)
            Text("Only over Tailscale. This keeps the last page it saw, locked, and no more.").foregroundStyle(Plumage.soft)
            HStack(spacing: 0) {
                WordButton(word: "forget this Mac", tone: Plumage.red, type: type) { desk.sheet = nil; pairing.forget() }
                WordButton(word: "close", type: type) { desk.sheet = nil }
            }
        } else {
            Text("Your mail lives on your Mac").bold()
            Text("1. Turn on Tailscale, here and on the Mac.\n2. In Smew on the Mac: ☰, then Your other devices, then add one.\n3. Point this device's camera at the code.").foregroundStyle(Plumage.soft)
            WordButton(word: "close", type: type) { desk.sheet = nil }
        }
    }
}

#if os(macOS)
/// Pairing from the Mac's side: who may come in, and the code for one more.
struct DevicesView: View {
    let devices: Devices
    let desk: Desk
    private var type: Type { desk.type }
    private var size: CGFloat { type.size }
    /// In the settings, which has the title and is closed by itself.
    var page = false
    @SwiftUI.State private var copied = false

    var body: some View {
        if !page { Text("Your other devices").bold() }
        ForEach(devices.devices) { device in
            HStack(spacing: 0) {
                Text(device.name).bold(page)
                Text(device.here ? "  ● here now" : device.seen.map { "  " + SettingsView.ago($0) } ?? "").foregroundStyle(device.here ? Plumage.green : Plumage.dim)
                Spacer(minLength: size)
                WordButton(word: "remove", tone: Plumage.red, type: type) { devices.remove(device.id) }
            }
            .frame(maxWidth: page ? .infinity : size * 40)
        }
        if let invite = devices.invite {
            if let code = Self.code(invite.absoluteString) {
                Image(decorative: code, scale: 1).interpolation(.none).resizable().frame(width: size * 22, height: size * 22)
                    .accessibilityElement().accessibilityLabel("A code to scan with your phone's camera")
            }
            Text("Point the camera of your iPhone or iPad at this. It works once, for five minutes.").foregroundStyle(Plumage.soft)
            HStack(spacing: 0) {
                Text(copied ? "Copied. Paste it in a terminal there." : "A computer has no camera:").foregroundStyle(Plumage.soft)
                WordButton(word: copied ? "copy again" : "copy a command for it", type: type) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("~/.local/lib/smew/smew-link pair '\(invite.absoluteString)'", forType: .string)
                    copied = true
                }
            }
        }
        switch devices.door {
        case .noTailscale: Text("Tailscale is off on this Mac, so nobody can come in.").foregroundStyle(Plumage.red)
        case .stuck: Text("Something else is using Smew's place on Tailscale.").foregroundStyle(Plumage.red)
        case .open, .opening: Text("Open to these devices only, and only over Tailscale.").foregroundStyle(Plumage.dim)
        case .shut: Text("Nothing can reach Smew on this Mac until you add one.").foregroundStyle(Plumage.dim)
        }
        HStack(spacing: 0) {
            if devices.invite == nil { WordButton(word: "add one", type: type) { devices.add() } }
            if !page { WordButton(word: "close", type: type) { desk.sheet = nil } }
        }
    }

    private static func code(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let image = filter.outputImage else { return nil }
        // Cameras want the quiet edge around it.
        let page = CIImage(color: .white).cropped(to: image.extent.insetBy(dx: -3, dy: -3))
        let whole = image.composited(over: page)
        return CIContext().createCGImage(whole, from: whole.extent)
    }
}
#endif
