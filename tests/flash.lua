-- Flash on a closed fold, on flash itself: a match on the drawn fold line
-- is labelled there and jumped to with the caret, the fold kept closed; a
-- match in the hidden text is none. For flash's jump and for the f and F
-- it takes over, on the Go fixture with gopls; then typed, in sessions of
-- their own. Flash is whatever copy the bench was given (a directory in
-- CREASE_TEST_RUNTIME); without one the suite is skipped.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

require("crease").setup()
lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  local check = t.check
  local found = vim.api.nvim_get_runtime_file("lua/flash/init.lua", false)[1]
  if not found then
    lib.skip("flash.nvim is not on the runtimepath")
  end
  local flash_dir = vim.fn.fnamemodify(found, ":h:h:h")
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  local line, caret = require("crease.line"), require("crease.caret")
  local F = require("crease.integrations.flash")
  local sig = {
    "package main",
    "",
    'import "errors"',
    "",
    "func h(",
    "\ta int,",
    "\tb int,",
    ") (int, error) {",
    '\treturn a + b, errors.New("x")',
    "}",
    "",
    "func g() {}",
  }
  vim.fn.writefile(sig, "sig.go")
  vim.cmd.edit("sig.go")
  assert(s.ranges(), "sig.go: no folds from gopls")
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  vim.cmd("normal! zR")
  s.fold(6)
  check("the parameters are folded", s.span(5), "5..8")
  -- flash, loaded after setup() and set up as its user sets it up
  local waiting = F.status
  require("flash").setup({})
  F.setup()
  check("flash loaded after setup(): found when the integration is set up again", { waiting, F.status }, {
    "flash is not loaded",
    "on",
  })
  check("flash draws its labels through the fold line", line.labels ~= nil, true)
  local function key(k)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(k, true, false, true), "x", false)
  end
  local function cursor()
    local c = vim.api.nvim_win_get_cursor(win)
    return c[1] .. ":" .. c[2]
  end
  --- Whether a piece of the fold line is drawn in a group (a piece has one
  --- group, or several laid over each other).
  local function is(piece, group)
    return vim.list_contains(type(piece[2]) == "table" and piece[2] or { piece[2] }, group)
  end
  local function fold_line() -- the fold line as drawn: its pieces
    return line.render(line.build(buf, 5, 8), caret.cell_at(win, buf, 5), 0, line.labels(win, buf, 5))
  end
  local function at_caret() -- the caret's character on the fold line
    for _, piece in ipairs(fold_line()) do
      if is(piece, "CreaseCaret") then
        return piece[1]
      end
    end
    return "none"
  end
  local function label() -- the flash label drawn on the fold line, "text@cell"
    local at = 0
    for _, piece in ipairs(fold_line()) do
      if is(piece, "FlashLabel") then
        return piece[1] .. "@" .. (at + 1)
      end
      at = at + vim.fn.strchars(piece[1])
    end
    return "none"
  end
  local function cell_of(lnum, col)
    for i, c in ipairs(line.cells(line.build(buf, 5, 8))) do
      if c.lnum == lnum and c.col == col then
        return i
      end
    end
  end
  -- flash's jump, a search for `in`: the hidden parameters have two, the
  -- fold line's `(int,` one, the first line another
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  local st = require("flash.state").new({
    pattern = "in",
    labels = "abc",
    search = { multi_window = false, wrap = true, mode = "exact" },
    jump = { autojump = false },
  })
  local matches, labelled = {}, nil
  for _, m in ipairs(st.results) do
    matches[#matches + 1] = m.pos[1] .. ":" .. m.pos[2] .. (m.cell and "+" or "")
    labelled = m.cell and m.label or labelled
  end
  check("matches: the open line's, the fold line's drawn one (+), none hidden", table.concat(matches, " "), "1:10 8:3+")
  check("the fold line's match has a label", labelled ~= nil and labelled ~= "", true)
  check("drawn on the fold line, after the match", label(), tostring(labelled) .. "@" .. cell_of(8, 5))
  check(
    "the label stands in for the character after the match",
    s.text(5),
    "func h( ... ) (in" .. tostring(labelled) .. ", error) {"
  )
  local matched
  for _, piece in ipairs(fold_line()) do
    matched = (is(piece, "FlashMatch") or is(piece, "FlashCurrent")) and piece[1] or matched
  end
  check("the match itself is highlighted on the fold line (an extmark the builder reads)", matched, "in")
  st:jump(labelled)
  check(
    "the jump: the caret on `i`, the fold closed",
    cursor() .. " " .. at_caret() .. " " .. vim.fn.foldclosed(5),
    "8:3 i 5"
  )
  st:hide()
  check("the label goes with flash", label(), "none")
  -- (what a search costs is flash's labeler looking through the window
  -- for the letters to leave out: once for a search, as with flash alone)
  local Labeler = require("flash.labeler")
  local skip, looked = Labeler.skip, 0
  Labeler.skip = function(...)
    looked = looked + 1
    return skip(...)
  end
  require("flash.state").new({ pattern = "in", search = { multi_window = false, mode = "exact" } }):hide()
  Labeler.skip = skip
  check("a search has flash's labeler look through the window once", looked, 1)
  -- (and it is one labeler for a search from its first letter to its
  -- last: flash's remembers the labels it gave, so that a match keeps
  -- its label as more is typed)
  local typed = require("flash.state").new({
    pattern = "e",
    labels = "abcdefgh",
    search = { multi_window = false, wrap = true, mode = "exact" },
    jump = { autojump = false },
  })
  local function labels_of(state)
    local out = {}
    for _, m in ipairs(state.results) do
      if m.label then
        out[m.pos[1] .. ":" .. m.pos[2]] = m.label
      end
    end
    return out
  end
  local gave = labels_of(typed)
  typed:update({ pattern = "er" })
  local kept, changed = 0, 0
  for at, l in pairs(labels_of(typed)) do
    if gave[at] == l then
      kept = kept + 1
    elseif gave[at] then
      changed = changed + 1
    end
  end
  typed:hide()
  check("a match that is still one after another letter keeps the label it had", { kept > 0, changed }, { true, 0 })
  -- f and F: flash's motions from the caret, over the drawn line. Flash
  -- keeps such a motion's state for ; and , until the cursor moves on;
  -- keys fed say nothing of that, so it is said here
  local function settle()
    vim.wait(20, function()
      return false
    end)
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
  end
  vim.api.nvim_win_set_cursor(win, { 5, 0 })
  key("fi")
  check(
    "f i: the drawn `i`, not a hidden parameter's",
    cursor() .. " " .. at_caret() .. " " .. vim.fn.foldclosed(5),
    "8:3 i 5"
  )
  settle()
  key("$")
  settle()
  key("Fh")
  check("F h: back on the first line's `h`", cursor() .. " " .. at_caret(), "5:5 h")
  settle()
  key("fb") -- the hidden `b int,` is passed by: the `b` of `a + b` below the fold
  check(
    "f b: the hidden parameter passed by, the `b` below the fold",
    cursor() .. " " .. vim.fn.foldclosed(5),
    "9:12 5"
  )
  key("<Esc>")

  -- A fault of the plugin's own in what it has put into flash: it is kept
  -- and said once, and flash goes on: with its own matches, its own jump
  -- and its own next match, its drawing and its clearing done. What flash
  -- itself raises is raised still, and nothing of it is kept.
  do
    local guard, Search = require("crease.guard"), require("flash.search")
    local told, active, publish, unpublish, to_caret, get =
      vim.notify, caret.active, F.publish, F.unpublish, caret.jump, Search.get
    vim.notify = function() end
    local function staged()
      error("staged, in flash")
    end
    local function search()
      vim.api.nvim_win_set_cursor(win, { 1, 0 })
      return require("flash.state").new({
        pattern = "in",
        labels = "abc",
        search = { multi_window = false, wrap = true, mode = "exact" },
        jump = { autojump = false },
      })
    end
    if vim.fn.foldclosed(5) == -1 then
      s.fold(6)
    end
    -- (the matches seen through the folds: failing, they are flash's own,
    -- the two in the hidden text among them)
    caret.active = staged
    local seen = { pcall(search) }
    caret.active = active
    local theirs = seen[1] and #seen[2].results
    if seen[1] then
      seen[2]:hide()
    end
    -- (the labels put onto the fold line, and taken off)
    F.publish = staged
    local drawn = { pcall(search) }
    F.publish, F.unpublish = publish, staged
    local hidden = drawn[1] and pcall(drawn[2].hide, drawn[2])
    F.unpublish = unpublish
    F.unpublish()
    -- (the jump to a match on the fold line: failing, it is flash's own)
    local st = search()
    local to
    for _, m in ipairs(st.results) do
      to = m.cell and m.label or to
    end
    caret.jump = staged
    local jumped = pcall(st.jump, st, to)
    caret.jump = to_caret
    local landed = cursor()
    st:hide()
    -- (the next match, which flash asks for by itself: flash's own search
    -- raising inside what the plugin makes of it is raised to flash, and
    -- nothing is kept; the plugin's seeing of the match failing, the match
    -- is flash's own)
    local find, from = Search.find, require("flash.search.matcher").from
    Search.find = function()
      error("flash's own, inside")
    end
    local inside = { pcall(function()
      return from(F.matcher)(win, st):find({ count = 0 })
    end) }
    local nothing_kept = guard.errors["flash's next match seen through the folds"] == nil
    -- (flash's own jump has opened the fold: closed again, for the match
    -- to be one on a fold line)
    if vim.fn.foldclosed(5) == -1 then
      s.fold(6)
    end
    local theirs_next = { pos = { 8, 3 }, end_pos = { 8, 4 }, win = win }
    Search.find = function()
      return theirs_next
    end
    caret.active = staged
    local next_one =
      { pcall(function()
        return from(F.matcher)(win, st):find({ count = 0 }) == theirs_next
      end) }
    caret.active = active
    Search.find = find
    -- (flash's own search raising)
    Search.get = function()
      error("flash's own")
    end
    local own = { pcall(search) }
    Search.get = get
    vim.wait(20, function()
      return false
    end)
    vim.notify = told
    local kept = {}
    for _, name in ipairs({
      "flash's matches seen through the folds",
      "flash's labels put onto fold lines",
      "flash's labels taken off fold lines",
      "flash's jump onto a fold line",
      "flash's next match seen through the folds",
    }) do
      kept[#kept + 1] = (guard.errors[name] or ""):find("staged, in flash", 1, true) ~= nil
      guard.errors[name], guard.counts[name] = nil, nil
    end
    check("a fault of the plugin's own in what it put into flash: kept, and flash goes on with what is its own", {
      seen[1],
      theirs,
      drawn[1],
      hidden,
      jumped,
      landed,
      kept,
      own[1],
      tostring(own[2]):find("flash's own", 1, true) ~= nil,
      inside[1],
      tostring(inside[2]):find("flash's own, inside", 1, true) ~= nil,
      nothing_kept,
      next_one,
      next(guard.errors) == nil,
    }, {
      true,
      4,
      true,
      true,
      true,
      "8:3",
      { true, true, true, true, true },
      false,
      true,
      false,
      true,
      true,
      { true, true },
      true,
    })
  end
  -- Typed, in a session started with flash in its init: the stand-in
  -- server folds the same file the same way.
  local init = ([[
    Here, Flash = %q, %q
    vim.o.runtimepath = Flash .. "," .. vim.o.runtimepath
    function Open()
      local standin = dofile(Here .. "/helpers/server.lua")
      Server = standin.new()
      Server.ranges = standin.ranges({ { 4, 6 } })
      vim.fn.writefile(%s, "sig.txt")
      vim.cmd.edit("sig.txt")
      Server.attach(vim.api.nvim_get_current_buf())
      vim.wait(2000, function()
        return require("crease.ranges").has(0)
      end, 5)
      vim.cmd("normal! zR")
      vim.api.nvim_win_set_cursor(0, { 6, 0 })
      vim.cmd("foldclose")
      vim.api.nvim_win_set_cursor(0, { 5, 0 })
      vim.api.nvim_exec_autocmds("CursorMoved", {})
    end
    function Where()
      local c = vim.api.nvim_win_get_cursor(0)
      return c[1] .. ":" .. c[2] .. " " .. vim.fn.foldclosed(5)
    end
    function Search(opts)
      St = require("flash.state").new(vim.tbl_deep_extend("force", {
        pattern = "in",
        labels = "abc",
        search = { multi_window = false, wrap = true, mode = "exact" },
        jump = { autojump = false },
      }, opts or {}))
      local labels = {}
      for _, m in ipairs(St.results) do
        labels[#labels + 1] = m.pos[1] .. ":" .. m.pos[2] .. "=" .. (m.label or "-")
      end
      return { table.concat(labels, " "), (vim.fn.foldtextresult(5):gsub(" +$", "")) }
    end
    function At()
      local c = vim.api.nvim_win_get_cursor(0)
      return c[1] .. ":" .. c[2]
    end
    -- a file with no fold: an x on every fifth line, and one in the first
    function Plain()
      vim.cmd("silent only | silent %%bwipeout!")
      local lines = { "abxdef q" }
      for i = 2, 100 do
        lines[i] = i %% 5 == 0 and "line x " .. i or "line " .. i
      end
      vim.fn.writefile(lines, "plain.txt")
      vim.cmd.edit("plain.txt")
    end
    -- a window that folds by its differences, its folds not the plugin's
    function Diffed()
      vim.cmd("silent only | silent %%bwipeout!")
      local lines = {}
      for i = 1, 30 do
        lines[i] = "item " .. i .. " = {"
      end
      vim.fn.writefile(lines, "diffed.txt")
      vim.cmd.edit("diffed.txt")
      vim.cmd("diffthis | vnew | setlocal buftype=nofile")
      lines[20] = "another"
      vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
      vim.cmd("diffthis | wincmd p")
      vim.api.nvim_win_set_cursor(0, { 15, 0 })
    end
    -- the pieces of the fold line at 5 drawn in a group, and its labels
    function Marked(group)
      local line, caret = require("crease.line"), require("crease.caret")
      local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
      local labels = line.labels and line.labels(win, buf, 5)
      local out = {}
      for _, piece in ipairs(line.render(line.build(buf, 5, 8), caret.cell_at(win, buf, 5), 0, labels)) do
        if vim.list_contains(type(piece[2]) == "table" and piece[2] or { piece[2] }, group) then
          out[#out + 1] = piece[1]
        end
      end
      return table.concat(out, "|")
    end
    -- each label on the fold line at 5 with its group, and the group
    -- flash gives a label at that place: the current one's where the
    -- label stands on a target of one character, a rainbow's where it
    -- has one
    function Labels()
      local line = require("crease.line")
      local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
      local cells = line.cells(line.build(buf, 5, 8))
      local got, want, t = {}, {}, St.target
      for cell, l in pairs(line.labels and line.labels(win, buf, 5) or {}) do
        local at = cells[cell]
        local on_target = t and at and t.pos == t.end_pos and t.pos[1] == at.lnum and t.pos[2] == at.col
        got[#got + 1] = cell .. "=" .. l[1] .. "/" .. l[2]
        local group = on_target and "FlashCurrent" or "FlashLabel"
        if St.rainbow then
          for _, m in ipairs(St.results) do
            group = m.label == l[1] and St.rainbow:get(m) or group
          end
        end
        want[#want + 1] = cell .. "=" .. l[1] .. "/" .. group
      end
      table.sort(got)
      table.sort(want)
      return { table.concat(got, " "), table.concat(want, " ") }
    end
  ]]):format(here, flash_dir, vim.inspect(sig))
  -- (the plugin starts as a file is read: flash is set up once it has, as
  -- the file is shown, and before Neovim has started)
  vim.fn.writefile({ "a file" }, "started.txt")
  local session = lib.child({
    args = { "started.txt" },
    init = init .. [[
      require("crease").setup()
      vim.api.nvim_create_autocmd("BufWinEnter", {
        once = true,
        callback = function()
          Waiting = require("crease.integrations.flash").status
          require("flash").setup({})
        end,
      })
    ]],
  })
  check("flash set up once the plugin has started, while Neovim is starting: on by the end of startup", {
    session.lua("return Waiting"),
    session.lua("return require('crease.integrations.flash').status"),
  }, { "flash is not loaded", "on" })
  session.lua("Open()")
  local walked = {}
  -- (Esc ends flash's motion: an F straight after an f repeats it backwards)
  for _, keys in ipairs({ "fr", ";", ";", ",", "<Esc>", "Fh" }) do
    session.typed(keys)
    walked[#walked + 1] = session.lua("return Where()")
  end
  -- (the fold line is `func h( ... ) (int, error) {`: its r's are the
  -- three of `error`)
  check("typed: f r and then ; ; , walk the r's of the drawn line, and F h goes back, the fold closed", walked, {
    "8:9 5",
    "8:10 5",
    "8:12 5",
    "8:10 5",
    "8:10 5",
    "5:5 5",
  })
  session.typed("<Esc>")
  session.lua("vim.api.nvim_win_set_cursor(0, { 1, 0 })")
  local after, before = session.lua("return Search()"), nil
  session.lua("St:hide()")
  before = session.lua("return Search({ label = { after = false, before = true } })")
  session.lua("St:hide()")
  check("a label after its match, and one before it, each in the fold line where flash would put it", {
    after[2],
    before[2],
  }, {
    "func h( ... ) (in" .. after[1]:match("8:3=(%a)") .. ", error) {",
    "func h( ... ) " .. before[1]:match("8:3=(%a)") .. "int, error) {",
  })
  -- three matches on one fold line: each has a label of its own (flash by
  -- itself labels one match a fold)
  local rs = session.lua("return Search({ pattern = 'r', labels = 'abcdefghijklmnop' })")[1]
  session.lua("St:hide()")
  local on_line, distinct = {}, {}
  for at, l in (" " .. rs):gmatch(" (8:%d+)=(%a)") do
    on_line[#on_line + 1] = at
    distinct[l] = true
  end
  check("every match on a fold line has a label of its own", { on_line, vim.tbl_count(distinct) }, {
    { "8:9", "8:10", "8:12" },
    3,
  })
  -- switched off: flash on its own labels the fold once, at its first
  -- line, and opens the fold on the jump
  session.lua([[require("crease").setup({ integrations = { flash = false } })]])
  local own = session.lua("return Search()")
  session.lua("St:jump((...))", own[1]:match(" [5-8]:%d+=(%a)"))
  check("switched off, flash is on its own: no label in the fold line, and its jump opens the fold", {
    select(2, (" " .. own[1]):gsub(" [5-8]:%d+=%a", "")), -- (the labels flash gives the fold's matches: one)
    session.lua("return vim.fn.foldclosed(5)"),
  }, { 1, -1 })
  session.lua("St:hide()")
  session.lua([[require("crease").setup()]])

  --- What `fn` leaves with the integration on, and with flash alone.
  local function both(fn)
    session.lua([[require("crease").setup()]])
    local with = fn()
    session.lua([[require("crease").setup({ integrations = { flash = false } })]])
    local alone = fn()
    session.lua([[require("crease").setup()]])
    return with, alone
  end
  -- In a file with no fold flash's motions are flash's own: past the
  -- screen's last line, back over where they began, and a t that has
  -- nowhere to go.
  local function walk()
    local at = {}
    local function keys(list)
      session.typed("<Esc>")
      for _, k in ipairs(list) do
        session.typed(k)
        at[#at + 1] = session.lua("return At()")
      end
    end
    session.typed("<Esc>")
    session.lua("Plain()")
    keys({ "fx", ";", ";", ";", ";", ";", ";", ";" })
    keys({ "G", "Fx", ",", "," })
    session.typed("<Esc>")
    session.lua("vim.api.nvim_win_set_cursor(0, { 1, 1 })")
    keys({ "tx" })
    session.typed("<Esc>")
    return at
  end
  local with, alone = both(walk)
  check("with no fold: flash alone goes on past the screen's end with ;, back past its start with , and t stays", {
    alone[8],
    alone[12],
    alone[13],
  }, { "35:5", "100:5", "1:1" })
  check("with no fold: f, ;, F, , and t go as with flash alone", with, alone)
  -- A window whose folds are not the plugin's: a match in a closed fold
  -- is flash's own, labelled at the fold and opened by the jump.
  local function diffed()
    session.typed("<Esc>")
    session.lua("Diffed()")
    local found = session.lua("return Search({ pattern = 'item 5' })")[1]
    session.lua("St:jump((...))", found:match("=(%a)"))
    local left = { found, session.lua("return At()"), session.lua("return vim.fn.foldclosed(5)") }
    session.lua("St:hide()")
    return left
  end
  with, alone = both(diffed)
  -- (and a match on the fold's own first line, which the fold line shows)
  local function first_line()
    session.typed("<Esc>")
    session.lua("Diffed()")
    local found = session.lua("return Search({ pattern = 'item 1 =' })")[1]
    session.lua("St:jump((...))", found:match("=(%a)"))
    local left = { found, session.lua("return At()"), session.lua("return vim.fn.foldclosed(1)") }
    session.lua("St:hide()")
    return left
  end
  local shown, shown_alone = both(first_line)
  check("and so is one on that fold's first line", shown, shown_alone)
  check("in a window that folds by its differences: flash alone finds the hidden match and its jump opens the fold", {
    alone[1]:match("5:0=%a") ~= nil,
    alone[2],
    alone[3],
  }, { true, "5:0", -1 })
  check("in such a window a match in a closed fold is as with flash alone", with, alone)
  -- Under an operator the jump is flash's own.
  local function deleted()
    session.typed("<Esc>")
    session.lua("vim.cmd('silent only | silent %bwipeout!')")
    session.lua("Open()")
    session.typed("dfr")
    return session.lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)")
  end
  with, alone = both(deleted)
  check("d f r from the fold line deletes what it deletes with flash alone", with, alone)
  -- What is drawn on the fold line, as flash would draw it.
  session.typed("<Esc>")
  session.lua("vim.cmd('silent only | silent %bwipeout!')")
  session.lua("Open()")
  session.typed("fr")
  -- (flash marks the other matches of the motion, where ; would go: the
  -- two other r's, each where it is drawn, and not the fold's first
  -- character)
  check("after f r the other r's are marked where they are drawn, and the line reads as it did", {
    session.lua("return Marked('FlashLabel')"),
    session.lua("return (vim.fn.foldtextresult(5):gsub(' +$', ''))"),
    session.lua("return At()"),
  }, { "r|r", "func h( ... ) (int, error) {", "8:9" })
  session.typed("<Esc>")
  -- (the caret on the first r of `error`: the next r is the target, and
  -- the first r's label stands on it)
  session.lua(
    "St = require('flash.state').new({ pattern = 'r', labels = 'abcdefghijklmnop', search = { multi_window = false, wrap = true, mode = 'exact' }, jump = { autojump = false } })"
  )
  local current = session.lua("return Labels()")
  session.lua("St:hide()")
  check("a label that stands on the target is drawn as the current one, as flash draws it", {
    current[1],
    current[1]:find("FlashCurrent", 1, true) ~= nil,
  }, { current[2], true })
  session.lua("Search({ label = { rainbow = { enabled = true } } })")
  local rainbow = session.lua("return Labels()")
  session.lua("St:hide()")
  check("with rainbow labels, a label on the fold line has the colour flash gives its match", {
    rainbow[1],
    rainbow[1]:find("FlashLabel", 1, true) == nil and rainbow[1] ~= "",
  }, { rainbow[2], true })
  -- (the caret on the `t` of `(int`: the label of `in` would stand there)
  session.lua("require('crease.caret').jump(vim.api.nvim_get_current_win(), 8, 5)")
  session.lua("Search()")
  local under = session.lua("return Labels()")[1]
  session.lua("St:hide()")
  check("no label is drawn where the cursor is, as flash draws none there", under, "")
  -- A key of flash's that takes the next one: what it reads is its own.
  session.typed("<Esc>")
  session.lua("vim.cmd('silent only | silent %bwipeout!')")
  session.lua("Open()")
  session.typed("fn")
  local sought = { session.lua("return At()"), session.lua("return vim.fn.foldclosed(5)") }
  session.typed("<Esc>")
  session.lua("vim.cmd('normal! zR'); vim.api.nvim_win_set_cursor(0, { 6, 1 })")
  session.typed("zc")
  session.typed("fziQ<Esc>")
  check("flash's f: the n it looks for is no search, and a z it looks for no fold command", {
    sought,
    session.lua("return { vim.fn.getline(5), vim.fn.getline(6) }"),
  }, { { "5:2", 5 }, { "Qfunc h(", "\ta int," } })
  session.lua("vim.cmd('silent undo')")
  -- The caret switched off: there is nothing to put a jump on.
  session.lua([[require("crease").setup({ caret = { enabled = false } })]])
  session.lua("vim.cmd('silent only | silent %bwipeout!')")
  session.lua("Open()")
  session.lua("vim.api.nvim_win_set_cursor(0, { 1, 0 })")
  local off = session.lua("return Search()")
  session.lua("St:jump((...))", off[1]:match(" [5-8]:%d+=(%a)"))
  check("the caret switched off: said, and flash is on its own (its jump opens the fold)", {
    session.lua("return require('crease.integrations.flash').status"),
    session.lua("return vim.fn.foldclosed(5)"),
  }, { "the caret is switched off", -1 })
  session.lua("St:hide()")
  session.forget()
  session.stop()

  -- Flash there from the start, in four ways.
  -- (each in a Neovim that has started: setup() starts the plugin at once there)
  local function started(lines)
    local child = lib.child({ init = init })
    child.lua(lines)
    local said = child.lua("return Said")
    child.stop()
    return said
  end
  check(
    "integrations.flash = true with flash not loaded yet: loaded for it, and on",
    started([[
    require("crease").setup({ integrations = { flash = true } })
    Said = { require("crease.integrations.flash").status, package.loaded.flash ~= nil }
  ]]),
    { "on", true }
  )
  check(
    "integrations.flash = false from the start: nothing of flash is touched",
    started([[
    require("flash").setup({})
    local theirs = { require("flash.config").get, require("flash.highlight").update, require("flash.jump")._jump }
    require("crease").setup({ integrations = { flash = false } })
    Said = {
      require("crease.integrations.flash").status,
      require("flash.config").get == theirs[1] and require("flash.highlight").update == theirs[2] and require("flash.jump")._jump == theirs[3],
    }
  ]]),
    { "off", true }
  )
  check(
    "flash's own setup() run with the hooks in, then switched off: flash's options are its own",
    started([[
    require("crease").setup({ integrations = { flash = true } })
    require("flash").setup({})
    local on = require("flash.config").get({}).matcher ~= nil
    require("crease").setup({ integrations = { flash = false } })
    local off = require("flash.config").get({})
    Said = { on, off.matcher == nil, off.labeler == nil }
  ]]),
    { true, true, true }
  )
  check(
    "each of flash's modes gets what is its: the jump the plugin's two, f its matcher, treesitter neither",
    started([[
    require("crease").setup()
    require("flash").setup({})
    require("crease.integrations.flash").setup()
    local ours, State = require("crease.integrations.flash"), require("flash.state")
    local function made(opts)
      local st = State.new(opts)
      local got = (st.opts.matcher == ours.matcher and "matcher " or "") .. (st.opts.labeler == ours.labeler and "labeler" or "")
      st:hide()
      return got
    end
    vim.fn.writefile({ "local function f(a)", "  return a", "end" }, "m.lua")
    vim.cmd.edit("m.lua")
    vim.bo.filetype = "lua" -- (flash's treesitter mode warns of a buffer that has no parser)
    Said = {
      made({ pattern = "a" }),
      made({ mode = "char", pattern = "a", labeler = function() end }),
      made({ mode = "treesitter", matcher = require("flash.plugins.treesitter").matcher, labeler = function() end }),
    }
  ]]),
    { "matcher labeler", "matcher ", "" }
  )

  -- A flash that is not as the hooks need it (its jump taken away before
  -- the plugin looks): nothing of flash is touched.
  local moved = lib.child({
    init = init .. [[
      require("flash").setup({})
      Theirs = { require("flash.highlight").update, require("flash.config").get }
      Jump = require("flash.jump")._jump
      require("flash.jump")._jump = nil
    ]],
  })
  moved.lua("require('crease').setup()")
  check("a flash without the function its jump goes through: said, and flash's own functions are untouched", {
    moved.lua("return require('crease.integrations.flash').status"),
    moved.lua("return require('flash.highlight').update == Theirs[1] and require('flash.config').get == Theirs[2]"),
    moved.lua("return require('crease.line').labels == nil"),
  }, { "`flash.jump` has no `_jump`", true, true })
  moved.stop()

  -- flash and setup() both in the init, a file on the command line: the
  -- plugin starts as the file is read, and hooks into the flash it finds
  local both = lib.child({
    args = { "started.txt" },
    init = init .. [[
      require("flash").setup({})
      require("crease").setup({ integrations = { flash = true } })
    ]],
  })
  check(
    "flash and setup() both in the init: on once the file has started the plugin",
    both.lua("return require('crease.integrations.flash').status"),
    "on"
  )
  both.stop()

  -- Loaded late by lazy.nvim, where the bench was given a copy of it.
  local lazy = vim.api.nvim_get_runtime_file("lua/lazy/init.lua", false)[1]
  if not lazy then
    t.skip("lazy.nvim is not on the runtimepath: flash loaded late by it is not tried")
    return
  end
  local late = lib.child({
    init = ([[
      vim.o.runtimepath = %q .. "," .. vim.o.runtimepath
      require("lazy").setup({ { dir = %q, name = "flash.nvim", lazy = true, opts = {} } }, {
        performance = { rtp = { reset = false }, reset_packpath = false, cache = { enabled = false } },
        install = { missing = false },
        checker = { enabled = false },
        change_detection = { enabled = false },
        readme = { enabled = false },
        pkg = { enabled = false },
        rocks = { enabled = false },
      })
    ]]):format(vim.fn.fnamemodify(lazy, ":h:h:h"), flash_dir),
  })
  late.lua("require('crease').setup()")
  local unloaded =
    { late.lua("return require('crease.integrations.flash').status"), late.lua("return package.loaded.flash == nil") }
  late.lua([[require("lazy").load({ plugins = { "flash.nvim" } })]])
  check("flash loaded late by lazy.nvim: the integration is on as lazy.nvim says it loaded it", {
    unloaded,
    late.lua("return require('crease.integrations.flash').status"),
  }, { { "flash is not loaded", true }, "on" })
  late.stop()
end)
