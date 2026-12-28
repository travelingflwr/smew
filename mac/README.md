# Smew for the Mac

The same page as `src/`, in SwiftUI. For now it only knows made-up mail
(`rex/test/fake_helper`, which is copied into the app): there's no way from here to
the real helper yet.

    swift test          # tests/smew_tests.cpp, ported
    bin/build           # makes build/Smew.app

- `SmewCore` fetches and decides. It never draws, and its rows are Codable, so it can
  answer an iPhone or iPad later.
- `SmewViews` draws. Nothing in it is only for a Mac: keys come in as words and swipes
  as distances (`Desk.swift`).
- `SmewMac` is the window, the trackpad and the keyboard.

## Swipes

A row slides aside and uncovers words. How far it goes picks the word, and letting go
does it. Left: seen, then delete. Right: open, then each answer, then why. The title,
to the left: let go of everything that's done or quiet. An answer only writes a draft;
sending is never a swipe.

## A picture without anybody there

    SMEW_LOOK=out.png SMEW_LOOK_SIZE=760x880 \
      SMEW_LOOK_DO="point:thing:cabin hold:850" build/Smew.app/Contents/MacOS/Smew

`hold` stops mid-swipe, `swipe` lets go, `flick` is fast, and anything else is a key.
