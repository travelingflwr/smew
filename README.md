# Smew

![A list on made-up mail, under headings such as Needs you, Trouble and Moving](docs/smew.png)

What needs you, and what you can let go of.

An inbox asks "what arrived?". In Smew a row is a thing and the state it's in, and
the emails are the evidence behind it. Mail comes from HEY; Claude says what each
thread means.

Point at a row to see what you can do with it: open, seen, delete. Seen mail leaves
the list, stays in All Mail, and comes back when there's news. Delete is HEY's
Trash. Both can be undone for 8 seconds.

| Key | Does |
| --- | --- |
| ↑ ↓ or J K | Pick something |
| Enter | Open it, in a floating window |
| S / D | Seen / delete |
| U | Undo |
| A | All Mail, and back |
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
- `helper/`: `smewmail`, in Blood, which all of them use. It runs `hey` for mail and
  `claude` for the sorting, both with your own sign-in. New Imbox mail is sent to
  Claude to be sorted. What Claude said is kept in `~/.local/state/smew`.

## You need

[HEY](https://hey.com) with its `hey` command signed in, [Claude Code](https://claude.com/claude-code)
signed in, [Omarchy](https://omarchy.org) (or Rex for the pane), and
[Blood](https://github.com/anomalyco/blood) to build the helper. This is early: it
reads and tidies mail, and can't write any yet.

## Build

    (cd helper && blood test && blood lint && blood build -o smewmail)
    bin/build && bin/test
    python3 -I rex/test/pty_test.py
    cmake --install build --prefix ~/.local
    cp -r omarchy/. ~/.config/omarchy/plugins/travelingflwr.smew/
    omarchy bar put travelingflwr.smew --section right

The tests use made-up mail (`rex/test/fake_helper`), never HEY. To see the app with
it: `SMEW_HELPER=$PWD/rex/test/fake_helper build/smew`.
