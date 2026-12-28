# Smew for iPhone and iPad

One app over `mac/`'s SmewCore and SmewViews, for iOS 27. It shows mail
that nobody sent (`MadeUpHelper`) until it's paired with Smew on a Mac, and then that
Mac's page (`MacHelper`). How they talk is in `docs/native.md`.

    bin/project         # the icon and Smew.xcodeproj; needs xcodegen
    xcodebuild -project Smew.xcodeproj -scheme Smew \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath build/dd build-for-testing
    bin/test SIMULATOR  # real gestures and keys, with pictures in build/SIMULATOR
    bin/pair SIMULATOR SMEW.APP # pairs with a Mac app on made-up mail; needs Tailscale

- iPad: landscape first, on its keyboard. The pointer, two fingers on the trackpad and
  every key do what they do on a Mac. `Keyed` lists the keys when ⌘ is held.
- iPhone: a tap opens, a swipe does the same as on a trackpad, and a long press has why
  and the rest. When the words don't fit beside a row, they're shown one at a time.

## TestFlight

Put your Apple team's ID in `ios/.team` (it stays out of git), then run `bin/release`. It makes a signed build and opens it in Transporter, where you click Deliver. Raise `CURRENT_PROJECT_VERSION` in `project.yml` for each new build.
