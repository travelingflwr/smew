# Put a thing on the list

Write a JSON file to `~/.local/state/smew/things/`. It shows up within seconds. Change
the file and the row changes; remove it and the row goes.

    {"state": "trouble", "title": "Backup didn't finish", "detail": "The disk is full",
     "who": "backup", "at": "2026-12-28T09:00:00Z", "url": "https://example.com/log"}

The first time a program does this on a Mac, Smew asks its owner. It's known by its `who`.

- `state` and `title` are required. `state` is `needs`, `trouble`, `moving` or `done`.
- `when` is a short date to show, like "by Fri". `at` is when it became so: something
  marked as seen stays away until `at` changes.
- `why` is shown when somebody asks why it's there.
- `url` opens on a click, and must start with `https://`.

Write to a temporary name and rename it, so a half-written file is never read.
