import Carbon
import Foundation
import SmewCore

/// Has Messages send a text: this Mac's own Messages, so it's from the owner as usual.
@MainActor enum Sender {
    private static let script = NSAppleScript(source: """
    on pass(theWords, theChat)
        with timeout of 30 seconds
            tell application "Messages" to send theWords to chat id theChat
        end timeout
    end pass
    """)

    /// True once Messages has written it down as sent by the owner.
    static func send(_ text: String, _ chat: Chat) async -> Bool {
        let started = Date()
        // The words are handed over as they are: nothing in them is ever part of the script.
        let call = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent), targetDescriptor: nil,
                                          returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        call.setDescriptor(NSAppleEventDescriptor(string: "pass"), forKeyword: AEKeyword(keyASSubroutineName))
        let what = NSAppleEventDescriptor.list()
        what.insert(NSAppleEventDescriptor(string: text), at: 1)
        what.insert(NSAppleEventDescriptor(string: chat.guid), at: 2)
        call.setParam(what, forKeyword: AEKeyword(keyDirectObject))
        var problem: NSDictionary?
        guard let script, script.executeAppleEvent(call, error: &problem) as NSAppleEventDescriptor? != nil, problem == nil else { return false }
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(250))
            let now = Messages.chats(since: started.addingTimeInterval(-2))?.first { $0.id == chat.id }
            if now?.messages.contains(where: { $0.from == nil && $0.at > started.addingTimeInterval(-2) }) == true { return true }
        }
        return false
    }
}
