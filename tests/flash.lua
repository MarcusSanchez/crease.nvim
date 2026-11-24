-- Flash on a closed fold, on flash itself: a match on the drawn fold line
-- is labelled there and jumped to with the caret, the fold kept closed; a
-- match in the hidden text is none. For flash's jump and for the f and F
-- it takes over, on the Go fixture with gopls; then typed, in sessions of
-- their own. Flash is whatever copy the bench was given (a directory in
-- CREASE_TEST_RUNTIME); without one the suite is skipped.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  local check = t.check
  local found = vim.api.nvim_get_runtime_file("lua/flash/init.lua", false)[1]
  if not found then
    lib.skip("flash.nvim is not on the runtimepath")
  end
  local flash_dir = vim.fn.fnamemodify(found, ":h:h:h")
  local s = dofile(here .. "/shapes.lua")(t)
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

  -- Typed, in a session started with flash in its init: the stand-in
  -- server folds the same file the same way.
  local init = ([[
    Here, Flash = %q, %q
    vim.o.runtimepath = Flash .. "," .. vim.o.runtimepath
    function Open()
      local standin = dofile(Here .. "/server.lua")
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
        labels[#labels + 1] = m.pos[1] .. ":" .. m.pos[2] .. "=" .. tostring(m.label)
      end
      return { table.concat(labels, " "), (vim.fn.foldtextresult(5):gsub(" +$", "")) }
    end
  ]]):format(here, flash_dir, vim.inspect(sig))
  local session = lib.child({
    init = init .. [[
      require("crease").setup()
      Waiting = require("crease.integrations.flash").status
      require("flash").setup({})
    ]],
  })
  check("started with flash set up in the init after the plugin: on by the end of startup", {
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
    own[2],
    session.lua("return vim.fn.foldclosed(5)"),
  }, { "func h( ... ) (int, error) {", -1 })
  session.lua("St:hide()")
  session.forget()
  session.stop()

  -- A flash that is not as the hooks need it (its jump taken away before
  -- the plugin looks): nothing of flash is touched.
  local moved = lib.child({
    init = init .. [[
      require("flash").setup({})
      Theirs = { require("flash.highlight").update, require("flash.config").get }
      Jump = require("flash.jump")._jump
      require("flash.jump")._jump = nil
      require("crease").setup()
    ]],
  })
  check("a flash without the function its jump goes through: said, and flash's own functions are untouched", {
    moved.lua("return require('crease.integrations.flash').status"),
    moved.lua("return require('flash.highlight').update == Theirs[1] and require('flash.config').get == Theirs[2]"),
    moved.lua("return require('crease.line').labels == nil"),
  }, { "`flash.jump` has no `_jump`", true, true })
  moved.stop()

  -- Loaded late by lazy.nvim, where the bench was given a copy of it.
  local lazy = vim.api.nvim_get_runtime_file("lua/lazy/init.lua", false)[1]
  if not lazy then
    t.skip("lazy.nvim is not on the runtimepath: flash loaded late by it is not tried")
    return
  end
  local late = lib.child({
    init = ([[
      vim.o.runtimepath = %q .. "," .. vim.o.runtimepath
      require("crease").setup()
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
  local unloaded =
    { late.lua("return require('crease.integrations.flash').status"), late.lua("return package.loaded.flash == nil") }
  late.lua([[require("lazy").load({ plugins = { "flash.nvim" } })]])
  check("flash loaded late by lazy.nvim: the integration is on as lazy.nvim says it loaded it", {
    unloaded,
    late.lua("return require('crease.integrations.flash').status"),
  }, { { "flash is not loaded", true }, "on" })
  late.stop()
end)
