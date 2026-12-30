# Smew

![A list on made-up mail, under headings such as Needs you, Trouble and Moving](docs/smew.png)

What needs you, and what you can let go of.

An inbox asks "what arrived?". In Smew a row is a thing and the state it's in, and
the emails are the evidence behind it. Mail comes from HEY; Claude says what each
thread means.

The list keeps itself to one page. When the window is too short, what matters least
folds up first: Quiet, then Done, then Moving. What needs you or went wrong is always
told in full. Several sign-ins and account changes are one question: was this you?

A question comes with its answers. Click "Saturday works" and Claude writes the reply
beside the mail; you see who gets it, change what you like, and send it, or don't.
Nothing is sent without that last click, and that one can be undone for 8 seconds
too. If somebody owes you an answer for three days, the row comes back to you with a
nudge to send.

It's light by day and dark by night, as the computer is.

"Why" says why a row is where it is. If that's wrong, say so in your own words
("receipts are never news") and Claude reads the list again by your rule.

Rows don't have to be mail. Your pull requests are there (through `gh`), and so are
Claude Code agents that [agentpad](https://github.com/travelingflwr/agentpad) follows.
Any program can add one: see `docs/things.md`. When nothing needs you, it says that,
and what it's keeping an eye on. When nothing is left at all, there's a feather.

Open any mail to answer it, in Claude's words or your own, or to pass it on. `N` starts a
new one: names complete as you type, and Claude can write that too, from a few words.
What you put away half written can be brought back. Pictures that come with a mail are
shown; those it only points to on the web aren't fetched, since that tells the sender
you read it.

Point at a row to see what you can do with it: open, seen, delete. Seen mail leaves
the list, stays in All Mail, and comes back when there's news. Delete is HEY's
Trash. Both can be undone for 8 seconds.

| Key | Does |
| --- | --- |
| ↑ ↓ or J K | Pick something |
| Enter | Open it, in a floating window |
| 1 2 3 | Give one of the answers |
| W | Why it's here, and your rules |
| S / D | Seen / delete |
| U | Undo |
| A | All Mail, and back; in a mail, answer it |
| N | New email |
| F | In a mail: pass it on |
| Ctrl Enter | Send it |
| R | Check for mail |
| M / F / ? | Menu / font and size / keys |
| Ctrl + − | Bigger or smaller text (Ctrl 0 puts it back) |
| Q | Quit |

## The parts

- `src/`: the app, in Qt Quick. `smew --watch` has no window: it prints how many
  things are in each state whenever that changes.
- `src/Plumage.qml`: how it looks. Plumage began as a Lua file for Rex blocks
  (`rex/plumage.lua`); this is the same shapes, colors and rules for Qt.
- `omarchy/`: the icon in Omarchy's bar, which runs `smew --watch`.
- `rex/`: the same list as a pane in Rex (1.1 or later), and `rex/smew-terminal`
  for any terminal. See `docs/blocks.md`.
- `mac/`, `ios/`: Smew for Mac, iPhone and iPad. See `docs/native.md`.
- `link/`: `smew-link`, for a computer that gets its page from your Mac: it answers like
  `smewmail` and has the Mac do the work. Then mail is read, sorted and paid for once.
- `helper/`: `smewmail`, in Blood, which all of them use. It runs `hey` for mail and
  `claude` for the sorting, both with your own sign-in. New Imbox mail is sent to
  Claude to be sorted, and a thread again when you ask for an answer to it. What Claude said is kept in `~/.local/state/smew`.

## You need

[HEY](https://hey.com) with its `hey` command signed in, [Claude Code](https://claude.com/claude-code)
signed in, [Omarchy](https://omarchy.org) (or Rex for the pane), and
[Blood](https://github.com/anomalyco/blood) to build the helper. This is early.

## Build

    (cd helper && blood test && blood lint && blood build -o smewmail)
    bin/build && bin/test
    python3 -I rex/test/pty_test.py
    cmake --install build --prefix ~/.local
    cp -r omarchy/. ~/.config/omarchy/plugins/travelingflwr.smew/
    omarchy bar put travelingflwr.smew --section right

With Smew on a Mac, a second computer needs neither HEY, Claude nor Blood. On the Mac:
☰, Your other devices, add one, copy a command for it. Paste that in a terminal here, and
start Smew again. `~/.local/lib/smew/smew-link forget` undoes it. Both need Tailscale.

The tests use made-up mail (`rex/test/fake_helper`), never HEY. To see the app with
it: `SMEW_HELPER=$PWD/rex/test/fake_helper build/smew`.
