-- Smew: your HEY mail in Rex, as things and the state they're in. An email is
-- only news about a thing, so the list shows what it meant, not its subject.
--
-- helper/smewmail (written in Blood) asks the `hey` command for mail and has
-- Claude say what each thread means. Reading here doesn't mark mail as seen in
-- HEY. Only Seen and Delete change it, and both wait a few seconds first, so they
-- can be undone. Seen mail leaves the list, and is in All Mail. Mail is kept in memory only, never in a block's saved state.
--
-- Work from the list: point at something, or click it, and what you can do shows
-- beside it. Mail opens in a floating pane. Every action has a key too, under ?.
--
-- Everything on screen comes from plumage.lua, a copy: change it in Plumage.
-- Written for the block API in Rex 1.1.0-snapshot.3930; see docs/blocks.md.
local ui = require("plumage")
local HELPER = SMEW_HELPER or (rex.fs.home_dir() .. "/Projects/smew/helper/smewmail")

local Smew = rex.block_type{ name = "smew.rex.mail", title = "Smew" }
-- One opened thing, in a floating pane. `topics` says which threads, as "1,2".
local Letter = rex.block_type{ name = "smew.rex.letter", title = "Mail", options = { topics = "string" } }

-- Threads that were fetched, and the last list, for every pane to use.
local THREADS, LAST = {}, {}

-- What Claude calls a state, Plumage's name for it, and its heading, in the
-- order they're shown. New and quiet mail isn't things, only folds.
local STATES = { { "needs", "blocked", "Needs you" }, { "trouble", "error", "Trouble" }, { "moving", "working", "Moving" },
  { "unknown", "idle", "Not sure" }, { "new", "idle", "New" }, { "done", "done", "Done" }, { "quiet", "idle", "Quiet" },
  { "all", "idle", "All Mail" } }
local LOOK = {}
for _, s in ipairs(STATES) do LOOK[s[1]] = s[2] end
local WIDEST = 100  -- columns, so that dates stay near what they're about
local REFRESH = 120 -- seconds between looks at HEY
local PAUSE = 600   -- seconds before asking Claude again after it failed
local HOLD = SMEW_HOLD or 8      -- seconds before what's deleted really goes to HEY's Trash
local CLEARS = { done = true, quiet = true } -- headings that can be cleared at once
local FADE = 2 * 86400 -- how long a finished thing keeps its own card

------------------------------------------------------------------- the mail

-- "2026-12-28T14:33:06Z" as seconds.
local function seconds(iso)
  local y, m, d, h, min, s = (iso or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if m <= 2 then y, m = y - 1, m + 12 end
  local days = 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400) + math.floor((153 * (m - 3) + 2) / 5) + d - 719469
  return days * 86400 + h * 3600 + min * 60 + s
end

local function ago(iso)
  local at = seconds(iso)
  return at and ui.ago(math.max(0, os.time() - at)) or ""
end

local ALL = {} -- stands for All Mail, which no fold holds

-- The mail as rows, in the order they're shown. A row is a thing with its mail
-- (newest first), or a fold: many small matters as one card, until it's opened.
local function rows_of(self)
  if self.cache.view == "all" then
    local rows = {}
    for i, it in ipairs(self.cache.all or {}) do rows[i] = { id = "all:" .. it.topic, items = { it }, inside = ALL, section = "all" } end
    return rows, { all = #rows }
  end
  local c, things, by_name = self.cache, {}, {}
  local folds = { new = {}, old = {}, access = {}, offer = {}, newsletter = {}, notice = {} }
  for _, it in ipairs(c.items or {}) do
    local v = it.verdict
    if (c.gone or {})[it.id .. "@" .. it.at] then -- deleted
    elseif not v then folds.new[#folds.new + 1] = it
    elseif v.status == "quiet" and v.kind == "access" then folds.access[#folds.access + 1] = it -- only the owner knows if it was them
    elseif v.status == "quiet" and v.sure then
      local fold = folds[v.kind] or folds.notice
      fold[#fold + 1] = it
    else
      local name = v.thing ~= "" and v.status ~= "quiet" and v.thing or "mail-" .. it.id
      local t = by_name[name]
      if not t then
        t = { id = "thing:" .. name, items = {}, state = v.status, lead = v }
        by_name[name], things[#things + 1] = t, t
      elseif v.status == "needs" and t.state ~= "done" and t.state ~= "needs" then
        t.state, t.lead = "needs", v -- newer news doesn't answer an older question
      end
      t.items[#t.items + 1] = it
      if not v.sure then t.unsure = true end
    end
  end
  if #folds.access == 1 then -- one alone says more as a card of its own
    local it = table.remove(folds.access)
    things[#things + 1] = { id = "thing:mail-" .. it.id, items = { it }, state = "unknown", lead = it.verdict }
  end
  local rows, counts = {}, {}
  local function fold(state, name)
    if #folds[name] == 0 then return end
    local r = { id = "fold:" .. name, fold = name, section = state, items = folds[name], open = (c.open or {})[name] }
    rows[#rows + 1], counts[state] = r, (counts[state] or 0) + (name == "access" and 1 or #r.items) -- which is one question
    if not r.open then return end
    for _, it in ipairs(r.items) do rows[#rows + 1] = { id = "mail:" .. it.id, items = { it }, inside = r, section = state } end
  end
  for _, s in ipairs(STATES) do
    for _, t in ipairs(things) do
      -- What Claude wasn't sure is quiet comes with what it couldn't place.
      local state = t.state == "quiet" and "unknown" or LOOK[t.state] and t.state or "unknown"
      if state == s[1] then
        if state == "done" and os.time() - (seconds(t.items[1].at) or 0) > FADE then
          for _, it in ipairs(t.items) do folds.old[#folds.old + 1] = it end
        else
          t.section = state
          rows[#rows + 1], counts[state] = t, (counts[state] or 0) + 1
        end
      end
    end
    if s[1] == "new" then fold("new", "new")
    elseif s[1] == "unknown" then fold("unknown", "access")
    elseif s[1] == "done" then fold("done", "old")
    elseif s[1] == "quiet" then for _, name in ipairs{ "offer", "newsletter", "notice" } do fold("quiet", name) end end
  end
  return rows, counts
end

-- What's picked is remembered by its id, so new mail doesn't move it.
local function current(self)
  local rows, counts = rows_of(self)
  for i, r in ipairs(rows) do if r.id == self.cache.pick then return r, i, rows, counts end end
  local i = math.max(1, math.min(#rows, self.cache.pick_at or 1))
  return rows[i], i, rows, counts
end

local function count(n, one, many) return n .. " " .. (n == 1 and one or many or one .. "s") end

-- What a fold holds, such as "9 offers".
local function fold_title(r)
  if r.fold == "new" then return count(#r.items, "email") .. " not sorted yet" end
  if r.fold == "old" then return count(#r.items, "email") .. " about things that finished earlier" end
  if r.fold == "access" then return count(#r.items, "sign-in or account change", "sign-ins and account changes") end
  return count(#r.items, r.fold)
end

local function ask(seconds_, trouble, ...)
  local r, err = rex.exec({ HELPER, ... }, { timeout = seconds_ })
  if not r then return nil, "Couldn't start the mail helper: " .. tostring(err) end
  if not r.ok then return nil, trouble end
  local ok, answer = pcall(rex.json.decode, r.stdout)
  if not ok or type(answer) ~= "table" then return nil, "The mail helper's answer made no sense." end
  return answer
end

local function take(self, answer) LAST.items = answer.items; self.cache.items, self.cache.left = answer.items, answer.left or 0 end

-- Claude reads what's new, a few threads at a time, so the list fills in.
local function sort_new(self)
  local c = self.cache
  if c.sorting or (c.left or 0) == 0 or os.time() < (c.sort_after or 0) then return end
  c.sorting = true
  while c.left > 0 do
    self:redraw()
    local before = c.left
    local answer = ask(180, "", "sort")
    if answer then take(self, answer) end
    if not answer or c.left >= before then c.sort_after = os.time() + PAUSE; break end
    c.sort_after = nil
  end
  c.sorting = false
  self:redraw()
end

local function refresh(self)
  local c = self.cache
  c.looked = os.time()
  local answer, err = ask(30, "Couldn't get mail from HEY.", "list")
  c.trouble = err
  if answer then take(self, answer) end
  self:redraw()
  sort_new(self)
end

local function fetch(self, it)
  local answer, err = ask(30, "Couldn't get this from HEY.", "read", tostring(it.topic))
  THREADS[it.topic] = { at = it.at, parts = answer and answer.parts, trouble = err }
  self:redraw()
end

-- The thread, if it's here and nothing was added to it since.
local function thread_of(self, it)
  local t = THREADS[it.topic]
  return t and t.at == it.at and t or nil
end

------------------------------------------------------------------- drawing

-- Part of a frame, as a frame. What falls outside it isn't drawn.
local function pane(frame, x, y, width, height)
  return { width = width, height = height, print = function(_, px, py, ...) frame:print(x + px - 1, y + py - 1, ...) end }
end

local function senders(items)
  local seen, names = {}, {}
  for _, it in ipairs(items) do
    if not seen[it.who] then seen[it.who] = true; names[#names + 1] = it.who end
  end
  return table.concat(names, ", ", 1, math.min(#names, 3)) .. (#names > 3 and " and more" or "")
end

local function card_of(self, r, on, width, offers)
  if r.fold then
    local note = r.open and "" or senders(r.items)
    if r.fold == "access" and note ~= "" then note = "Was this you? " .. note end
    if r.fold == "new" then note = self.cache.sorting and "Claude is reading them…" or "Claude couldn't be reached. Open them here, or try again with g." end
    return { title = fold_title(r), icon = r.open and "▾" or "▸", color = r.fold == "access" and ui.state("idle").color or nil, strong = on, when = offers, lines = note ~= "" and { { { { note, nil, "dim" } } } } or {} }
  end
  -- The more it matters, the more it says. What's picked says everything.
  local s, v = ui.state(LOOK[r.section]), r.lead
  local when, new = v.when ~= "" and v.when or ago(r.items[1].at), false
  for _, it in ipairs(r.items) do new = new or it.unseen end
  local card = { title = (new and "• " or "") .. v.what, icon = s.icon, color = s.color, strong = on, when = offers or when, lines = {} }
  if on or r.section ~= "done" then
    for _, l in ipairs(ui.wrap(v.detail, width - 6, on and 3 or 1)) do card.lines[#card.lines + 1] = { { { l, nil, on and "note" or "soft" } } } end
  end
  if on or r.unsure then
    card.lines[#card.lines + 1] = { { { r.unsure and r.section ~= "unknown" and "not sure  " or "", "yellow" }, { senders(r.items), nil, "dim" } }, on and { { when .. " ", nil, "dim" } } or nil }
  end
  return card
end

-- What can be done with a row, or with all of a heading: { name, title }.
local function offers_of(r)
  if r.inside == ALL then return { { "open", "open" } } end
  local out = {}
  if r.fold then out[1] = { "open", r.open and "close" or "open" } else out[1] = { "open", "open" } end
  if r.fold ~= "new" then out[#out + 1] = { "seen", (r.fold == "access" or r.lead and r.lead.kind == "access") and "it was me" or "seen" } end
  if r.fold ~= "new" then out[#out + 1] = { "delete", #r.items > 1 and "delete " .. #r.items or "delete" } end
  return out
end

-- The offers as text for the right of a line, and where each one is, so that a
-- click finds it. `x` is the last column.
local function place(self, y, x, offers, rows)
  local words, at = {}, x
  for i = #offers, 1, -1 do
    local w = ui.width(offers[i][2])
    self.cache.spots[#self.cache.spots + 1] = { y = y, from = at - w, to = at - 1, name = offers[i][1], rows = rows }
    words[#words + 1], at = offers[i][2], at - w - 3
  end
  local out = {}
  for i = #words, 1, -1 do out[#out + 1] = words[i] end
  return table.concat(out, "   ")
end

local function draw_list(self, p)
  local f, at_row, rows, counts = current(self)
  self.cache.hits, self.cache.spots, self.cache.heads = {}, {}, {}
  if not f then
    if self.cache.view == "all" then ui.line(p, 2, { { "  " .. (self.cache.all_trouble or "Getting all your mail…"), nil, "soft" } }); return end
    if not self.cache.items then ui.line(p, 2, { { "  " .. (self.cache.trouble or "Getting your mail…"), nil, "soft" } }); return end
    local egg = ui.egg("all_done", ui.today())
    ui.line(p, 2, { { " ● ", "green", "bold" }, { "Nothing left on your list.", nil, "bold" } })
    if egg then ui.line(p, 3, { { "   " .. egg, nil, "soft" } }) end
    return
  end
  local parts, heads, y = {}, {}, 1
  for i, r in ipairs(rows) do
    local on = i == at_row
    if r.section ~= (rows[i - 1] or {}).section then
      if i > 1 then y = y + 1 end
      heads[#heads + 1] = { y = y, section = r.section }
      y = y + 1
    end
    if r.inside then
      parts[i] = { y = y, tall = 1, row = r, item = r.items[1] }
      y = y + 1
    else
      local card = card_of(self, r, on, p.width, (on or self.cache.over == r.id) and " " or nil)
      parts[i] = { y = y, row = r, card = card, tall = ui.card_height(card) }
      y = y + parts[i].tall
    end
  end
  local on = parts[at_row]
  local scroll = ui.scroll_to(self.cache.list_scroll or 0, p.height, y - 1, on.y - (rows[at_row].section ~= (rows[at_row - 1] or {}).section and 1 or 0), on.y + on.tall - 1)
  self.cache.list_scroll = scroll
  for _, h in ipairs(heads) do
    for _, st in ipairs(STATES) do
      if st[1] == h.section and h.y > scroll and h.y - scroll <= p.height then
        local y, all, offers = h.y - scroll, {}, nil
        self.cache.heads[y] = h.section
        if CLEARS[h.section] and (rows[at_row].section == h.section or self.cache.over == "head:" .. h.section) then
          local many = 0
          for _, r in ipairs(rows) do
            if r.section == h.section and not r.inside then all[#all + 1], many = r, many + #r.items end
          end
          offers = place(self, y, p.width, { { "seen", "all seen" }, { "delete", many > 1 and "delete all " .. many or "delete" } }, all)
        end
        ui.line(p, y, { { " " .. st[3], LOOK[st[1]] ~= "idle" and ui.state(st[2]).color or nil, "bold" }, { "  " .. counts[st[1]], nil, "dim" } },
          offers and { { offers .. " ", "blue" } } or nil)
      end
    end
  end
  for i, part in ipairs(parts) do
    local top = part.y - scroll
    local offers = top >= 1 and top <= p.height and (i == at_row or self.cache.over == part.row.id) and place(self, top, p.width, offers_of(part.row), { part.row })
    if part.card then
      if offers then part.card.when = offers end
      ui.card(p, top, part.card)
    elseif top >= 1 and top <= p.height then
      local it, picked = part.item, i == at_row
      ui.line(p, top, { { picked and "  ❯ " or "    ", "green" }, { it.who .. "  ", nil, not picked and "dim" or nil },
        { it.verdict and it.verdict.what or it.title, nil, picked and "bold" or it.unseen and "note" or "soft" } }, { { (offers or ago(it.at)) .. " ", offers and "blue" or nil, not offers and "dim" or nil } })
    end
    for n = 0, part.tall - 1 do self.cache.hits[top + n] = i end
  end
end

local function draw_message(self, p, r)
  local out, wide = {}, math.min(p.width - 3, 72)
  local function add(left, right) out[#out + 1] = { left or {}, right } end
  local function rule() add(); add{ { (" ─"):rep(math.floor(wide / 2)), nil, "dim" } } end
  if r.fold then
    add{ { " " .. fold_title(r), nil, "bold" } }
    add()
    for _, it in ipairs(r.items) do
      add({ { " " .. it.who }, { "  " .. (it.verdict and it.verdict.what or it.title), nil, "soft" } }, { { ago(it.at) .. " ", nil, "dim" } })
    end
  else
    local v = r.lead or r.items[1].verdict
    for _, l in ipairs(ui.wrap(v and v.what or r.items[1].title, p.width - 8, 3)) do add{ { " " .. l, nil, "bold" } } end
    out[1][2] = { { (v and v.when ~= "" and v.when or ago(r.items[1].at)) .. " ", nil, "dim" } }
    if v then
      for _, l in ipairs(ui.wrap(v.detail, wide, 3)) do add{ { " " .. l, nil, "soft" } } end
      if not v.sure or r.unsure then add{ { " Claude wasn't sure about this one. The mail is below.", "yellow" } } end
    end
    for _, it in ipairs(r.items) do
      rule()
      for _, l in ipairs(ui.wrap(it.title, wide, 3)) do add{ { " " .. l, nil, "note" } } end
      local t = thread_of(self, it)
      if not t then add(); add{ { "  Opening…", nil, "soft" } }
      elseif t.trouble then add(); add{ { "  " .. t.trouble, nil, "soft" } }
      else
        for i, part in ipairs(t.parts) do
          if i > 1 then add() end
          add({ { " " .. part.who }, { part.email ~= part.who and "  " .. part.email or "", nil, "dim" } }, { { ago(part.at) .. " ", nil, "dim" } })
          add()
          for raw in ((part.text ~= "" and part.text or "(no words, maybe just pictures)") .. "\n"):gmatch("(.-)\n") do
            if raw == "" then add() end
            for _, l in ipairs(ui.wrap(raw, wide, 10000)) do add{ { " " .. l } } end
          end
        end
      end
    end
  end
  self.cache.scroll = math.max(0, math.min(self.cache.scroll or 0, #out - p.height))
  for y = 1, p.height do
    local l = out[y + self.cache.scroll]
    if l then ui.line(p, y, l[1], l[2]) end
  end
  local left = #out - p.height - self.cache.scroll
  if left > 0 then ui.line(p, p.height, {}, { { left + 1 .. " more ", nil, "dim" } }) end
end

local send, MENU
function Smew:draw(frame)
  local c = self.cache
  c.height = frame.height
  if not c.started then
    c.started = true
    self:after(0, function() refresh(self) end)
    self:every(0.25, function()
      if c.held and os.time() >= c.held_until then
        local held = c.held
        c.held = nil
        return send(self, held)
      end
      if c.said and os.time() >= c.said_until then c.said = nil; self:redraw() end
      if os.time() - (c.looked or os.time()) >= REFRESH then return refresh(self) end
      -- Once you've stopped on something, get it, so it's there when you open it.
      local f = current(self)
      if not f or f.fold or c.fetching then return end
      if c.resting ~= f.id then c.resting = f.id; return end
      for _, it in ipairs(f.items) do
        if not thread_of(self, it) then c.fetching = true; fetch(self, it); c.fetching = false; return end
      end
    end)
  end
  local f = current(self)
  for y = 1, frame.height do ui.line(frame, y, {}) end

  local news = c.trouble and c.items and { "can't reach HEY ", "red" } or c.sorting and { "sorting " .. c.left .. "… ", "yellow" } or { "", nil }
  ui.line(frame, 1, { { " ☰ ", c.menu and "green" or "blue", "bold" }, { " Smew", nil, "bold" }, { c.view == "all" and "  All Mail" or "", nil, "dim" } }, { news, { c.looked and ui.ago(os.time() - c.looked) .. " " or "", nil, "dim" } })
  ui.rule(frame, 2)

  local room = frame.height - 4
  local page = pane(frame, 1, 4, math.min(frame.width, WIDEST), room)
  if f and c.reading then c.spots = {}; draw_message(self, page, f) else draw_list(self, page) end

  -- The menu, over the list.
  if c.menu then
    c.spots = {}
    local box = pane(frame, 2, 2, math.min(34, frame.width - 2), #MENU + 2)
    ui.line(box, 1, { { "╭" .. ("─"):rep(box.width - 2) .. "╮", "blue" } })
    for i, m in ipairs(MENU) do
      local on, here = i == c.menu, m.view and m.view == (c.view or "list")
      ui.line(box, i + 1, { { "│", "blue" }, { on and " ❯ " or "   ", "green", "bold" }, { m.title, on and "green" or nil, on and "bold" or nil }, { here and "  ●" or "", "blue" } }, { { "│", "blue" } })
    end
    ui.line(box, #MENU + 2, { { "╰" .. ("─"):rep(box.width - 2) .. "╯", "blue" } })
  end

  -- The last line: what just happened and a way back, or where the keys are.
  c.undo_at = nil
  if c.held then
    local many = count(#c.held.marks, "email")
    local said = c.held.verb == "delete" and " Deleted " .. many .. ".  " or " " .. many .. " seen, now in All Mail.  "
    c.undo_at = { ui.width(said) + 1, ui.width(said) + 4 }
    ui.line(frame, frame.height, { { said, nil, "note" }, { "Undo", "green", "bold" } })
  elseif c.said and os.time() < c.said_until then ui.line(frame, frame.height, { { " " .. c.said, "yellow" } })
  else ui.line(frame, frame.height, {}, { { c.reading and "esc goes back " or "? for keys ", nil, "dim" } }) end
end

------------------------------------------------------------------ actions

local function say(self, words) self.cache.said, self.cache.said_until = words, os.time() + 8 end

local function pick(self, i, rows)
  self.cache.pick, self.cache.pick_at, self.cache.scroll = rows[i] and rows[i].id, i, 0
end

local function step(self, by)
  local c = self.cache
  if c.menu then c.menu = math.max(1, math.min(#MENU, c.menu + by)); return end
  if c.reading then c.scroll = (c.scroll or 0) + by; return end
  local r, i, rows = current(self)
  if r then pick(self, math.max(1, math.min(#rows, i + by)), rows) end
end

-- The mail of some rows, each thread once, as the helper wants it: its id, and
-- how new it was when you decided. The helper leaves alone what changed since.
local function marks_of(rows)
  local out, seen = {}, {}
  for _, r in ipairs(rows) do
    for _, it in ipairs(r.items) do
      local mark = it.id .. "@" .. it.at
      if not seen[mark] then seen[mark] = true; out[#out + 1] = mark end
    end
  end
  return out
end

-- Tells HEY what was decided: to its Trash, or seen.
function send(self, held)
  local c, marks = self.cache, held.marks
  local answer = ask(60, "failed", held.verb, unpack(marks))
  if not answer then
    for _, m in ipairs(marks) do c.gone[m] = nil end
    say(self, "HEY didn't take that. The mail is back in the list.")
  elseif #answer.kept > 0 then
    for _, m in ipairs(answer.kept) do c.gone[m] = nil end
    say(self, count(#answer.kept, "email") .. " changed in the meantime, so nothing happened to it.")
    refresh(self)
  end
  self:redraw()
end

local function hold(self, verb, rows)
  local c, marks = self.cache, marks_of(rows)
  if #marks == 0 then return end
  local before = c.held
  c.gone = c.gone or {}
  for _, m in ipairs(marks) do c.gone[m] = true end
  c.held, c.held_until, c.reading, c.over = { verb = verb, marks = marks }, os.time() + HOLD, false, nil
  if before then self:after(0, function() send(self, before) end) end
end

local function undo(self)
  local c = self.cache
  for _, m in ipairs(c.held and c.held.marks or {}) do c.gone[m] = nil end
  c.held = nil
end

local function delete(self, rows) hold(self, "delete", rows) end
-- Seen mail leaves the list. It's in All Mail, and comes back when there's news.
local function mark_seen(self, rows) hold(self, "seen", rows) end

-- Opens a row's mail in a pane that floats over this tab, in place of the last
-- one. In a plain terminal there's nothing to float in, so it takes the screen.
local function float(self, r)
  local c = self.cache
  if not rex.call then c.reading, c.scroll = true, 0; return end
  local topics = {}
  for i, it in ipairs(r.items) do topics[i] = tostring(it.topic) end
  LAST[table.concat(topics, ",")] = { items = r.items, lead = r.lead, unsure = r.unsure }
  self:after(0, function()
    local found = rex.exec({ "rex", "block", "inspect", self.id, "--json" }, { timeout = 10 })
    local ok, me = pcall(rex.json.decode, found and found.stdout or "")
    local session, window = ok and me.session_id, ok and me.block and me.block.window_id
    local view = session and rex.call("session.view", { session_id = session })
    for _, w in ipairs(view and view.windows or {}) do
      for _, l in ipairs(w.layers or {}) do
        for _, b in ipairs(l.kind == "floating" and l.blocks or {}) do
          if b.flavor == "smew.rex.letter" then rex.call("session.close_layer", { session_id = session, layer_id = l.layer_id }) end
        end
      end
    end
    local made = session and rex.call("session.new_layer", { session_id = session, window_id = window, focus = true, bounds = { 0.18, 0.08, 0.64, 0.84 },
      layout = { block = { flavor = "smew.rex.letter", label = "Mail", options = { topics = table.concat(topics, ",") } } } })
    if not made then c.reading, c.scroll = true, 0 end
    self:redraw()
  end)
end

local function open(self, r)
  local c = self.cache
  if r.fold then
    c.open = c.open or {}
    c.open[r.fold], c.pick = not c.open[r.fold] or nil, r.id
  else float(self, r) end
end

local DO = { open = function(self, rows) open(self, rows[1]) end, seen = mark_seen, delete = delete }

local function show(self, view)
  local c = self.cache
  c.view, c.pick, c.pick_at, c.list_scroll, c.over, c.reading = view, nil, 1, 0, nil, false
  if view ~= "all" then return end
  self:after(0, function()
    local answer, err = ask(60, "Couldn't get mail from HEY.", "all")
    c.all_trouble = err
    if answer then c.all = answer.items end
    self:redraw()
  end)
end

MENU = {
  { title = "The list", view = "list", run = function(self) show(self, nil) end },
  { title = "All Mail", view = "all", run = function(self) show(self, "all") end },
  { title = "Check for mail", run = function(self) self.cache.sort_after = nil; self:after(0, function() refresh(self) end) end },
  { title = "What Claude has cost", run = function(self)
    self:after(0, function()
      local answer, usd, threads = ask(10, "", "costs"), 0, 0
      for _, r in ipairs(answer and answer.runs or {}) do usd, threads = usd + r.usd, threads + r.threads end
      say(self, ("Claude read %s, worth $%.2f at list price."):format(count(threads, "thread"), usd))
      self:redraw()
    end)
  end },
}
local function choose(self, i)
  self.cache.menu = nil
  if MENU[i] then MENU[i].run(self) end
end

local function action(name, title, keys, fn, when)
  Smew.methods[name] = { title = title, keys = keys, when = when, run = function(self) fn(self); self:redraw() end }
end

local function when_picked(test, why)
  return function(self)
    local r = current(self)
    if r and test(r, self) then return true end
    return false, why
  end
end
-- What Claude hasn't read can't be cleared unread, and All Mail is only for looking.
local function mine(r) return r.fold ~= "new" and r.inside ~= ALL end
local function reading(self)
  if self.cache.reading then return true end
  return false, "Nothing is open"
end
-- All of the picked row's heading.
local function group(self)
  local r, _, rows = current(self)
  local out = {}
  for _, o in ipairs(rows) do if o.section == r.section and not o.inside then out[#out + 1] = o end end
  return out
end

action("next", "Next", { "down", "j" }, function(self) step(self, 1) end)
action("previous", "Previous", { "up", "k" }, function(self) step(self, -1) end)
action("show_menu", "Menu", "m", function(self) self.cache.menu = not self.cache.menu and 1 or nil end)
action("open", "Open", "enter", function(self)
  if self.cache.menu then choose(self, self.cache.menu) else open(self, (current(self))) end
end, function(self)
  if self.cache.menu or current(self) then return true end
  return false, "Nothing is picked"
end)
action("seen", "Mark as Seen", "s", function(self) mark_seen(self, { (current(self)) }) end, when_picked(mine, "Not here"))
action("delete", "Delete", "d", function(self) delete(self, { (current(self)) }) end,
  when_picked(mine, "Not here"))
action("group_seen", "Mark the Whole Heading as Seen", "a", function(self) mark_seen(self, group(self)) end,
  when_picked(function(r) return CLEARS[r.section] end, "Only for Done and Quiet"))
action("group_delete", "Delete the Whole Heading", "x", function(self) delete(self, group(self)) end,
  when_picked(function(r) return CLEARS[r.section] end, "Only for Done and Quiet"))
action("undo", "Undo Delete", "u", undo, function(self)
  if self.cache.held then return true end
  return false, "Nothing to undo"
end)
action("back", "Back", "escape", function(self)
  local c, r = self.cache, (current(self))
  if c.menu then c.menu = nil
  elseif c.reading then c.reading = false
  elseif c.view == "all" then show(self, nil)
  elseif r and r.inside then c.open[r.inside.fold], c.pick = nil, r.inside.id end
end, function(self)
  local r = current(self)
  if self.cache.menu or self.cache.view or self.cache.reading or (r and r.inside) then return true end
  return false, "Nothing is open"
end)
action("page_down", "Page Down", { "space", "pagedown" }, function(self) step(self, 15) end, reading)
action("page_up", "Page Up", { "b", "pageup" }, function(self) step(self, -15) end, reading)
action("refresh", "Check for Mail", "g", function(self) self.cache.sort_after = nil; refresh(self) end)

local function in_hey(topic) rex.exec({ "rex", "open", ("https://app.hey.com/topics/%d"):format(topic) }, { timeout = 10 }) end
action("open_in_hey", "Open in HEY", "o", function(self) in_hey(current(self).items[1].topic) end,
  when_picked(function(r) return not r.fold end, "Pick one email first"))

Smew.on["mouse"] = function(self, ev)
  local c = self.cache
  local y = ev.y and ev.y - 3
  local _, was, rows = current(self)
  local i = not c.reading and y and (c.hits or {})[y] or nil
  local head = not c.reading and y and (c.heads or {})[y] or nil
  if ev.kind == "move" then
    if c.menu then
      local on = MENU[ev.y - 2] and ev.y - 2
      if on and on ~= c.menu then c.menu = on; self:redraw() end
      return
    end
    -- Rex 1.1 only reports this while a button is down; terminals always do.
    local over = i and rows[i] and rows[i].id or head and "head:" .. head or nil
    if over ~= c.over then c.over = over; self:redraw() end
    return
  end
  if ev.kind == "wheel" then
    local by = (ev.dy or 0) > 0 and 1 or -1
    if c.reading then c.scroll = (c.scroll or 0) + by * 3 else step(self, by) end
    return self:redraw()
  end
  if ev.kind ~= "press" or ev.button ~= "left" then return end
  if ev.y == 1 and ev.x <= 4 then c.menu = not c.menu and 1 or nil; return self:redraw() end
  if c.menu then -- a click beside the menu only closes it
    local on = ev.y - 2
    if ev.x >= 2 and ev.x <= 35 and MENU[on] then choose(self, on) else c.menu = nil end
    return self:redraw()
  end
  if c.undo_at and ev.y == c.height and ev.x >= c.undo_at[1] and ev.x <= c.undo_at[2] then undo(self); return self:redraw() end
  for _, s in ipairs(c.spots or {}) do
    if s.y == y and ev.x >= s.from and ev.x <= s.to then DO[s.name](self, s.rows); return self:redraw() end
  end
  if i and rows[i] then
    if i ~= was then pick(self, i, rows) end
    if i == was or rows[i].fold then open(self, rows[i]) end
  elseif head then
    for n, r in ipairs(rows) do if r.section == head then pick(self, n, rows); break end end
  end
  self:redraw()
end

-------------------------------------------------------------- the open mail

function Letter:draw(frame)
  local c = self.cache
  if not c.row then
    local wanted, r = {}, { items = {} }
    for t in self.options.topics:gmatch("%d+") do wanted[tonumber(t)] = true end
    for _, it in ipairs(LAST.items or {}) do if wanted[it.topic] then r.items[#r.items + 1] = it end end
    for k, v in pairs(LAST[self.options.topics] or {}) do r[k] = v end
    if #r.items > 0 then c.row = r end
  end
  if not c.started then
    c.started = true
    self:after(0, function()
      if not c.row then -- after a restart nothing is known yet
        local answer = ask(30, "", "list")
        if answer then LAST.items = answer.items end
        c.trouble = answer and "This isn't on your list any more." or "Couldn't get mail from HEY."
        self:redraw()
      end
    end)
    self:every(0.25, function()
      if c.fetching then return end
      for _, it in ipairs(c.row and c.row.items or {}) do
        if not thread_of(self, it) then c.fetching = true; fetch(self, it); c.fetching = false; return end
      end
    end)
  end
  for y = 1, frame.height do ui.line(frame, y, {}) end
  c.width = frame.width
  ui.line(frame, 1, { { " " .. (c.row and senders(c.row.items) or ""), nil, "dim" } }, { { "open in HEY   ", "blue" }, { "close ", "blue" } })
  ui.rule(frame, 2)
  local page = pane(frame, 2, 4, frame.width - 2, frame.height - 4)
  if c.row then draw_message(self, page, c.row) else ui.line(page, 1, { { " " .. (c.trouble or "Opening…"), nil, "soft" } }) end
end

local function letter(name, title, keys, fn) Letter.methods[name] = { title = title, keys = keys, run = function(self) fn(self); self:redraw() end } end
local function scroll(by) return function(self) self.cache.scroll = (self.cache.scroll or 0) + by end end
letter("down", "Down", { "down", "j" }, scroll(1))
letter("up", "Up", { "up", "k" }, scroll(-1))
letter("page_down", "Page Down", { "space", "pagedown" }, scroll(15))
letter("page_up", "Page Up", { "b", "pageup" }, scroll(-15))
letter("open_in_hey", "Open in HEY", "o", function(self) in_hey(tonumber(self.options.topics:match("%d+"))) end)
Letter.methods.close = { title = "Close", keys = { "escape", "q" }, run = function(self) self:close() end }

Letter.on["mouse"] = function(self, ev)
  if ev.kind == "wheel" then scroll((ev.dy or 0) > 0 and 3 or -3)(self); return self:redraw() end
  if ev.kind ~= "press" or ev.button ~= "left" or ev.y ~= 1 then return end
  local x = self.cache.width - ev.x
  if x >= 1 and x <= 5 then self:close()
  elseif x >= 9 and x <= 19 then in_hey(tonumber(self.options.topics:match("%d+"))) end
end

return { Smew, Letter }
