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
`seen`, `delete`, `draft`, `send`, `envelope`, `reply`, `forward`, `write`, `compose`,
`people`, `files`, `file`, `rules`, `rule`, `forget`, `around`, `github`, `costs`.
The top of `helper/main.blood` says what each does, and `rex/test/fake_helper` answers
them with made-up mail, so an app can be built and tested without anybody's inbox.

How rows are made from that is in `src/backend.cpp`: grouping by `thing`, folds,
sign-ins as one question, who owes an answer, and the page. `tests/smew_tests.cpp`
says what must hold. Port the tests with it.

## The order: Mac first

The owner's choice. The Mac has both hands: a trackpad that swipes like a phone, and a
keyboard. What works there carries over to iPad and iPhone, and `hey` and Claude Code
run on a Mac, so the question of who reads the mail for a phone can wait.

1. See whether the helper builds and runs on the Mac: `cd helper && blood test && blood
   build -o smewmail`, then `./smewmail list`. This decides the rest. If Blood has no
   macOS build, say so before porting the helper to anything else.
2. The list, on `rex/test/fake_helper`: look, folds, one page.
3. Every action three ways: pointing at a row, a two-finger swipe on it, and a key (the
   keys are in the README). A swipe is seen, and can be undone like the rest.
4. Mail over the list, answers and the draft, still on the fake helper.
5. Real mail. Then the menu bar icon.

Keep the views free of anything only a Mac has, so that iPad and iPhone can use them.

Each computer keeps its own state in `~/.local/state/smew`: what was marked as seen in
one Smew stays on the other's list, rules aren't shared, and both pay Claude to read the
same mail. Fine for a start; it needs an answer before both are used every day.

## Still open

1. **How the phone and iPad get the page.** Built: see below. Never open it to the
   internet.
2. **SwiftUI or Qt on the Mac?** SwiftUI over the helper would share its views with
   iPhone and iPad; the Qt app would be quicker but less at home. Proposal: SwiftUI.
3. **Touch has no pointing.** Proposal: answers stay visible as chips, a tap opens, a
   swipe is seen, a long press has why and delete.
4. **Notifications.** None yet. The rule for them is below.

## Texts

The Mac's server reads Messages' own file, `~/Library/Messages/chat.db`, and never
writes to it. It tells conversations as ordinary items of the `list`, with `source`
"text" and ids above 9 000 000 000 000, and answers `read`, `draft`, `envelope`, `send`,
`reply` and `seen` for those ids itself. So every Smew has them without knowing how.

- Off until the owner turns it on. Claude reads what came after that, never what was
  there before.
- Claude never gets a code to sign in with, a text from somebody who isn't in Contacts
  (unless the owner says so), or anything from whoever is kept from it. It gets names,
  not numbers. The rules are in `Texts.swift`, and `TextsTests` holds them.
- A conversation rests for 45 seconds before Claude reads it.
- A text goes to the conversation it answers and nowhere else, after **send**, through
  Messages itself. If something came in meanwhile, it isn't sent.
- What is seen here stays unread in Messages: no program may change that.

macOS wants Full Disk Access for the server to read the file, and asks once before the
first text is sent. It counts the server as part of the app around it, so the one to turn
on is Smew, not SmewServer.

## What reaches outside the app

Inside Smew, counts are fine: whoever looks at the page chose to. Outside it, on an icon,
in a menu bar or as a notification, nothing shows by itself. An unread counter costs its
owner something all day, whether or not there's anything to do.

So the agent decides each one, badge or notification, and says why. "It's new" is never
a reason. Silence means that nothing needs you now. A program that adds things to the
page can't ask for an interruption by itself.

`Interruptions` is where that's decided, on the server:

- **People the owner chose** always get through: a notification, and a number on the icon
  until it was looked at on any device. They're picked from the owner's Contacts. Only
  which card it is gets kept, and mail is matched by address, never by the name it gives.
- **For the rest** Claude says while sorting whether something can't wait, and why
  (`interrupt` in `sorter.txt`). For now that's only written down, for the owner to judge.

## The server, and the window on it

`SmewServer` lives in the Mac's menu bar, from login on. It does all the work: mail,
sorting, sending, and letting devices in. The window is a client like a phone is, so
closing it drops nobody.

- **Where it is**: an app of its own inside `Smew.app`. Opening the window writes a login
  job (`Launch`) that starts it, and starts it again after a crash, but not after it was
  told to quit.
- **How the window talks to it** (`Phones.letWindowsIn`): the same messages as a phone's,
  over a socket in `~/Library/Application Support/Smew`, a folder for its owner only. No
  key is needed there. A window may also decide who comes in; a phone may not.
- **A new version**: the window sees that the server is an older build and asks it to
  leave. It finishes what it was sending first.
- **What the owner chose** (`Chooser`): whose rows are on the page, which Claude sorts and
  writes, and what a day may cost. The server applies it to whoever asks, so a phone needs
  no update for it, and only a window on the Mac can change it. A program that wasn't here
  before is a question on the page first.
- **Made-up mail** never goes near it: such a window has a server of its own inside it.

## How a phone gets the page

Smew's server on the Mac reads, sorts and sends; a phone runs the same `Store` over `MacHelper`, which
has the Mac run the helper's commands. Nothing of it is in a cloud.

- **The door** (`Phones`, `Gate`). There is none until a phone is asked for. It's on the
  Mac's Tailscale address only, port 47377, and takes callers from Tailscale only.
- **The wire** (`Wire`). TLS 1.2 with a key that both ends have, one per phone. Without
  one, nothing is answered.
- **Pairing.** The Mac shows a code with a key that works once, for five minutes. The
  phone's camera opens Smew, which asks before it says a word, and swaps that key for one
  that was never on a screen. The phone keeps it in its keychain, the Mac in
  `~/Library/Application Support/Smew/phones.json`, for its owner only.
- **What a phone may ask** is a short list (`Phones.limit`). Terminals aren't on it.
- **A computer** comes in by the same door, with `link/smew-link`: the code is copied
  instead of scanned. Its own agents are added to the Mac's.
- **Sorting** is paid for once: whoever asks meanwhile gets the same answer.
- **Without the Mac** a phone shows the last page it saw and how old that is. What was
  decided comes back on the list, and nothing that may have been done is sent twice.

## Writing

- An answer to a row is sent with `send ID@AT`. For any other mail it's `reply TOPIC@AT` and
  `forward TOPIC@AT`, where `AT` is the newest message that was on the screen: with news
  since then, nothing is sent.
- What was typed is sent as HTML with the same letters and lines. As Markdown, a line
  break would be lost.
- `hey` has to be 1.15 or later. Older ones don't know `reply --dry-run`.

## Testing

Never send test mail to anybody but the address the owner names. `SMEW_ONLY_TO=address`
makes the helper refuse every other recipient.
