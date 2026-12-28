# Smew on Mac, iPhone and iPad

For whoever builds these. The Omarchy app (`src/`) is the reference; nothing for Apple
has been built yet.

## What Smew is

One page that an agent keeps true. A row is a thing and its state; mail is the evidence.
It answers "what needs me, and what can I let go of?", not "what arrived?".

## Decided

- The name is Smew everywhere. The icon is `share/smew.svg`, as it is.
- The look is locked in: see `docs/smew.png`, `src/RowCard.qml` and `src/Plumage.qml`.
  Round thin brackets, one line for each done thing, a pill on what's picked, the
  rainbow under the title. Color means a state; a fill means "you"; Claude's words are
  italic.
- One column. Never a right pane, on iPad and Mac too. Mail opens over the list.
- The list keeps to one page: Quiet folds first, then Done, then Moving, then details.
  What needs you and trouble never fold (`Backend::rebuild`).
- The words are open, seen, delete, why, answer. Seen mail leaves the list and stays in
  All Mail. Seen, delete and send wait 8 seconds and can be undone.
- Answers write a draft. Nothing is sent without showing the text and the recipients.
- The owner picks the font and its size.
- It's made for its owner first, and for others after.

## The seam

Everything the app knows comes from `helper/smewmail`, as JSON: `list`, `sort`, `read`,
`seen`, `delete`, `draft`, `send`, `rules`, `rule`, `forget`, `around`, `github`, `costs`.
The top of `helper/main.blood` says what each does, and `rex/test/fake_helper` answers
them with made-up mail, so an app can be built and tested without anybody's inbox.

How rows are made from that is in `src/backend.cpp`: grouping by `thing`, folds,
sign-ins as one question, who owes an answer, and the page. `tests/smew_tests.cpp`
says what must hold. Port the tests with it.

## Still open

1. **Who reads the mail for a phone?** `hey` and `claude` don't run on iOS. Proposal: a
   computer that is on runs the helper, and the phone talks to it over a private
   network. For other people that needs a server or another way into HEY.
2. **Mac:** `hey` and Claude Code exist there, so the helper may run as it is, if Blood
   builds for macOS. Not tried. SwiftUI over the helper would share its views with
   iPhone and iPad; the Qt app would be quicker but less at home. Proposal: SwiftUI.
3. **Touch has no pointing.** Proposal: answers stay visible as chips, a tap opens, a
   swipe is seen, a long press has why and delete.
4. **Notifications.** Proposal: only for Needs you and Trouble.

## Testing

Never send test mail to anybody but the address the owner names. `SMEW_ONLY_TO=address`
makes the helper refuse every other recipient.
