# Rex's Lua blocks, as we found them

Seen on Rex 1.1.0-snapshot.3930 (2026-12-28). There's no published spec yet: this comes from trying things and from Rex's own messages, so check it again after an update.

- **Keys belong to methods.** `Block.methods.reply = { title = "Reply", keys = { "r" }, when = fn, run = fn }`. A block with a `keys` table isn't declared at all.
- **`when(self)`** returns true, or false and a reason. Rex shows the reason in its shortcuts list, which every block gets under `?`.
- **`Block:key(ev)`** sees each key first (`ev.key`, `ev.text`). Return true to claim it; otherwise the method with that key runs. This is where typing goes.
- **`Block.on.mouse(self, ev)`** still works: `kind`, `button`, `x`, `y`, `mods`.
- **Text field:** `rex.tui.field{ text = "" }`, then `field:key(ev)`, `field.text`, and `frame:field(field)` to draw it.
- **Frames:** `cut_top(n)` and `cut_left(n)` return the piece, then the rest, and don't change the frame. Also seen: `cut_right`, `cut_bottom`, `print`, `print_right`, `row`, `list`, `hints`, `text_view`.
- **`draw` can't use the disk** or send events. Do that in a callback.
- **Unknown fields are ignored** with a warning in the server's log.

## Test on a real server without touching yours

    rex server run --listen unix:///tmp/t.sock --config test-init.lua --state-dir /tmp/t --restore=false

Then, with `REX_SERVER` set to that socket: `rex block new`, `rex block call -b ID resize '{"columns":110,"rows":30}'`, `rex send`, `rex send-key` and `rex capture`.

## Also

- `rex.exec` inside `self:after` or `self:every` doesn't hold up keys: a page changed while a slow fetch was running.
- A block's code comes from links in `~/.config/rex`; `rex config reload` picks up changes, and open panes restart by themselves.

# The mail helper

`helper/` is a small Blood program (0.0.25, `~/.blood/bin/blood`). `smewmail list` and `smewmail read TOPIC` run `hey` and print JSON. `hey ... --json` gives bodies as **Markdown**, not HTML.

    cd helper && blood test && blood lint && blood build -o smewmail

## Sorting

`smewmail sort` has Claude (Sonnet 5.6, through `claude -p` and its sign-in, with no tools) read up to 8 threads it hasn't seen and say what each one means. `sorter.txt` is the instructions and `sorter.json` the answer's shape; both must stay beside the program. Verdicts are in `~/.local/state/smew/verdicts.json`, readable only by the owner; delete it to sort everything again.

Each run's model, tokens, time and list price are in `runs.json` there, without any mail content: `smewmail costs`. `SMEW_MODEL=claude-haiku-5-5` tries another model. `fn claude` in `main.blood` is the only place that calls Claude, so the API can replace Claude Code there.

## Mouse, floating panes and sharing (3930)

- **No hover.** A block gets `press`, `release`, `wheel`, and `move` only while a button is down. No setting or event name we tried changes that. A program in a terminal pane can ask for every move.
- **Floating pane:** `rex.call("session.new_layer", { session_id, window_id, focus, bounds = { x, y, w, h }, layout = { block = { flavor, options } } })`, bounds as parts of the window. A block doesn't know its session; `rex block inspect ID --json` does. `self:close()` closes it.
- Block types of one plugin share Lua globals and module locals.
- `options = { name = "string" }` makes an option required. `menu` must be a function (the right-click menu); not tried further.
- `Block.methods.menu` is reserved (the context menu); a block with it is not declared, and its open panes fail to restore.
- Test clicks with `rex block call -b ID write` and the codes a terminal sends, such as `ESC[<0;10;5M`.

## Changing mail

`smewmail seen ID@AT` and `delete ID@AT` first look at the Imbox again and leave alone any thread that changed since `AT`. Delete is HEY's Trash; seen threads also go in `~/.local/state/smew/past.json`, which keeps them off the list until they have news.
