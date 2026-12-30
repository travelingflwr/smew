@preconcurrency import Contacts
import SmewCore

/// The owner's Contacts, which are only ever read, and only here.
enum AddressBook {
    static let book = Interruptions.Book(access: access, ask: ask, find: find, cards: cards, who: who)
    private static let store = CNContactStore()
    private static var keys: [any CNKeyDescriptor] {
        [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactOrganizationNameKey as any CNKeyDescriptor,
         CNContactEmailAddressesKey as any CNKeyDescriptor, CNContactPhoneNumbersKey as any CNKeyDescriptor]
    }

    @Sendable private static func access() -> Interruptions.Access {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: .yes
        case .notDetermined: .ask
        default: .no
        }
    }
    @Sendable private static func ask() async -> Bool { (try? await store.requestAccess(for: .contacts)) ?? false }
    @Sendable private static func find(_ name: String) -> [Interruptions.Card] {
        ((try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)) ?? []).map(card)
    }
    /// All of what is known of somebody, also when it's on several cards.
    @Sendable private static func cards(_ ids: [String]) -> [Interruptions.Card] {
        ids.compactMap { try? store.unifiedContact(withIdentifier: $0, keysToFetch: keys) }.map(card)
    }
    @Sendable private static func who(_ handle: String) -> Interruptions.Person? {
        let asked = handle.contains("@") ? CNContact.predicateForContacts(matchingEmailAddress: handle) : CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: handle))
        return (try? store.unifiedContacts(matching: asked, keysToFetch: keys))?.first.map(card)?.person
    }
    private static func card(_ one: CNContact) -> Interruptions.Card {
        let name = CNContactFormatter.string(from: one, style: .fullName) ?? one.organizationName
        return .init(.init(id: one.identifier, name: name), emails: one.emailAddresses.map { $0.value as String }, numbers: one.phoneNumbers.map(\.value.stringValue))
    }
}
