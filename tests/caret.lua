-- The caret's switches: whether there is one at all, whether Vim's own
-- cursor is hidden while it shows, and whether a word motion that crosses
-- a fold's dots opens the fold. On a file folded by indentation.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

lib.run(function(t)
  local check = t.check
  local crease, caret, line = require("crease"), require("crease.caret"), require("crease.line")
  vim.fn.writefile({ "a", "\tb", "\tc", "d e" }, "f.txt")
  local hor = "block,hor,mark,percent,quickfix,search,tag,undo"
  check("Vim's own 'foldopen' has `hor`", vim.o.foldopen, hor)
  local function has_hor()
    return vim.list_contains(vim.opt.foldopen:get(), "hor")
  end
  local function listening()
    return #vim.api.nvim_get_autocmds({ group = "crease_caret" })
  end
  --- The file shown anew, its fold closed, the caret on its first cell;
  --- the plugin set up with `opts` first.
  local function closed(opts)
    crease.setup(opts)
    vim.cmd("silent! bwipeout!")
    vim.cmd.edit("f.txt")
    vim.cmd("normal! zR")
    vim.cmd("normal! 2Gzc")
    assert(vim.fn.foldclosed(2) == 2 and vim.fn.foldclosedend(2) == 3, "no fold of the lines 2..3")
    caret.refresh()
  end
  local function cursor()
    local c = vim.api.nvim_win_get_cursor(0)
    return c[1] .. ":" .. c[2]
  end

  -- the caret as a whole
  crease.setup()
  check("set up: the fold line draws a caret, and `hor` is out of 'foldopen'", {
    line.caret == caret.cell_at,
    has_hor(),
    listening() > 0,
  }, { true, false, true })
  crease.setup({ caret = { enabled = false } })
  check("switched off: no caret is drawn, nothing listens, and 'foldopen' has its `hor` back", {
    line.caret,
    has_hor(),
    listening(),
  }, { nil, true, 0 })
  -- (given back only if it was taken)
  vim.o.foldopen = "block,mark"
  crease.setup()
  crease.setup({ caret = { enabled = false } })
  check("a 'foldopen' that had no `hor` gets none when the caret is switched off", vim.o.foldopen, "block,mark")
  vim.o.foldopen = hor

  -- Vim's own cursor
  local guicursor = vim.o.guicursor
  closed()
  check("on a closed fold the caret shows, and Vim's own cursor is hidden", {
    caret.state(vim.api.nvim_get_current_win()) ~= nil,
    caret.hidden(),
    vim.o.guicursor ~= guicursor,
  }, { true, guicursor, true })
  closed({ caret = { hide_cursor = false } })
  check("hide_cursor off: the caret shows, and the cursor is as it was", {
    caret.state(vim.api.nvim_get_current_win()) ~= nil,
    caret.hidden(),
    vim.o.guicursor,
  }, { true, nil, guicursor })
  -- switched off with the cursor hidden: it comes back
  closed()
  assert(caret.hidden() ~= nil, "the cursor is not hidden")
  crease.setup({ caret = { enabled = false } })
  check("the caret switched off while it shows: Vim's cursor is back", { caret.hidden(), vim.o.guicursor }, {
    nil,
    guicursor,
  })

  -- A word motion that crosses the dots opens the fold and goes on inside,
  -- or passes the fold by: as the motion says, or as the option says where
  -- the motion says nothing. On a fold with text after its dots (a
  -- server's: a wrapped signature), from the word before them.
  local standin = dofile(here .. "/server.lua")
  local server = standin.new()
  server.ranges = standin.ranges({ { 0, 2 }, { 3, 4 } })
  vim.filetype.add({ extension = { sfx = "standinft" } })
  server.enable({ "standinft" })
  vim.fn.writefile({ "func h(", "\ta int,", "\tb int,", ") (int, error) {", "\treturn a", "}" }, "sig.sfx")
  local function after(opts, cross)
    crease.setup(opts)
    vim.cmd("silent! bwipeout!")
    vim.cmd.edit("sig.sfx")
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    t.wait(30)
    vim.cmd("normal! zR")
    assert(require("crease.folds").close_exact(1, 4), "no fold of the signature")
    assert(vim.trim(vim.fn.foldtextresult(1)) == "func h( ... ) (int, error) {", vim.fn.foldtextresult(1))
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    caret.refresh()
    -- to the next word of letters and digits, by search: from `func` to
    -- `h`, and from there to one beyond the dots. (Vim's own W would
    -- land on the dots themselves, which opens the fold either way.)
    local function word()
      vim.fn.search([[\w\+]], "")
    end
    caret.motion("e", word, false)
    assert(cursor() == "1:5", "not on the `h`: " .. cursor())
    caret.motion("e", word, cross)
    return { vim.fn.foldclosed(1), cursor() }
  end
  check("a word motion that crosses the dots opens the fold, and goes on inside", after(nil, true), { -1, "2:1" })
  check("one that does not passes them by, the fold closed", after(nil, false), { 1, "4:3" })
  check("a motion that does not say crosses", after(nil), { -1, "2:1" })
  check("`cross` off: one that does not say passes the dots by", after({ caret = { cross = false } }), { 1, "4:3" })
  check("one that says it crosses does, whatever the option", after({ caret = { cross = false } }, true), { -1, "2:1" })

  -- Vim's own word motions run in a copy of the buffer, each closed fold
  -- its one drawn line. Nothing is folded in the copy, whatever the window
  -- it is run from folds.
  local function own(opts)
    crease.setup(opts)
    vim.cmd("silent! bwipeout!")
    vim.cmd.edit("sig.sfx")
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    t.wait(30)
    vim.cmd("normal! zR")
    assert(require("crease.folds").close_exact(1, 4), "no fold of the signature")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    caret.refresh()
    caret.motion("W")
    return cursor()
  end
  check("Vim's own W from the first word of a fold line: onto the next", own(), "1:5")
  -- (its next stop is the dots themselves: a motion that lands on them
  -- opens the fold, whatever it says of crossing)
  caret.motion("W", nil, false)
  check(
    "W again, onto the dots, saying it does not cross: the fold opens",
    { vim.fn.foldclosed(1), cursor() },
    { -1, "2:1" }
  )

  -- the mapping the help file gives, on Vim's own keys
  crease.setup()
  vim.cmd("silent! bwipeout!")
  vim.cmd.edit("sig.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
  for _, key in ipairs({ "h", "l", "^", "_", "$", "w", "b", "e" }) do
    vim.keymap.set("n", key, function()
      caret.motion(key)
    end)
  end
  local function press(keys)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
  end
  vim.cmd("normal! zR")
  assert(require("crease.folds").close_exact(1, 4), "no fold of the signature")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  caret.refresh()
  press("3l")
  check("mapped as the help file says: 3l walks three cells of the fold line", cursor(), "1:3")
  press("$")
  check(
    "and $ goes to the fold line's last character, on the fold's last line",
    { vim.fn.foldclosed(1), cursor() },
    { 1, "4:15" }
  )
  press("w")
  check("and w from there leaves the fold for the line below", { vim.fn.foldclosed(1), cursor() }, { 1, "5:1" })
  -- Vim's own word motions on those keys, over `func h( ... ) (int, error) {`
  --- The signature folded, the caret on a place of it.
  local function from(lnum, col)
    vim.cmd("normal! zR")
    -- (after a line was put back the folds are a moment in coming)
    local there = vim.wait(2000, function()
      return require("crease.folds").close_exact(1, 4)
    end, 10)
    assert(there, "no fold of the signature")
    vim.api.nvim_win_set_cursor(0, { lnum, col })
    caret.refresh()
  end
  local function at()
    return { vim.fn.foldclosed(1), cursor() }
  end
  from(1, 0)
  press("w")
  check("w from `func`: the next word, `h`", at(), { 1, "1:5" })
  press("w")
  check("w again: the `(`, a word of its own to Vim", at(), { 1, "1:6" })
  press("w")
  check("w again: the dots are next, and the fold opens onto the first word inside", at(), { -1, "2:1" })
  from(1, 0)
  press("2w")
  check("2w from `func`: the `(`", at(), { 1, "1:6" })
  from(1, 0)
  press("e")
  check("e from `func`: its last letter", at(), { 1, "1:3" })
  press("e")
  check("e again: `h`", at(), { 1, "1:5" })
  from(4, 3)
  press("b")
  check("b from `int`: the `(` before it", at(), { 1, "4:2" })
  press("b")
  check("b again: the `)`", at(), { 1, "4:0" })
  press("b")
  check("b again: the dots, and the fold opens onto the last word inside", at(), { -1, "3:6" })
  from(4, 15)
  press("w")
  check("w from the last character of the fold line: the next word in the buffer", at(), { 1, "5:1" })
  press("b")
  check("b from there: back onto the fold line's last word, the fold closed", at(), { 1, "4:15" })
  -- x, X and r through the caret, with the counts Vim gives them, and
  -- insert mode left by Vim's own Esc (a column back)
  for _, key in ipairs({ "x", "X", "r" }) do
    vim.keymap.set("n", key, function()
      caret.edit(key)
    end)
  end
  local signature = ") (int, error) {"
  local function line4()
    return vim.fn.getline(4)
  end
  --- A line of the file as it was, and the server's answer for it in.
  local function put(lnum, text)
    vim.api.nvim_buf_set_lines(0, lnum - 1, lnum, false, { text })
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    t.wait(30)
  end
  local function fresh()
    put(4, signature)
  end
  from(4, 8)
  press("2r_")
  check("2r_ on `error`: two characters replaced, the caret on the second", { line4(), at() }, {
    ") (int, __ror) {",
    { 1, "4:9" },
  })
  fresh()
  from(4, 15)
  press("9r_")
  check("9r_ with one character left: nothing is replaced, as in Vim", { line4(), at() }, { signature, { 1, "4:15" } })
  press("r<CR>")
  check(
    "r and Enter: nothing is put into the line",
    { line4(), vim.fn.line("$"), at() },
    { signature, 6, { 1, "4:15" } }
  )
  from(4, 0)
  press("X")
  check("X on the first character of its line: nothing before it there", { line4(), at() }, { signature, { 1, "4:0" } })
  from(4, 8)
  press("3x")
  check("3x: three characters, the fold closed", { line4(), at() }, { ") (int, or) {", { 1, "4:8" } })
  vim.cmd("silent undo")
  check("and one undo brings them back", line4(), signature)
  fresh()
  from(4, 8)
  press("2X")
  check("2X before `error`: the two characters before it, the caret on it still", { line4(), at() }, {
    ") (interror) {",
    { 1, "4:6" },
  })
  fresh()
  from(4, 8)
  press("iX<Esc>")
  vim.api.nvim_exec_autocmds("SafeState", {})
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  check("insert, and Vim's own Esc: the fold closed again, the caret on the character put in", {
    line4(),
    at(),
    caret.cell_at(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), 1) ~= nil,
  }, { ") (int, Xerror) {", { 1, "4:8" }, true })
  fresh()
  -- a tab is one character, however many cells it is drawn as
  vim.cmd("silent! bwipeout!")
  vim.fn.writefile({ "a", "\tb x", "\tc", "d" }, "tab.txt")
  vim.cmd.edit("tab.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  caret.refresh()
  press("2x")
  check("2x on a tab: the tab and the character after it", vim.fn.getline(2), " x")
  vim.cmd("silent undo")
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.api.nvim_win_set_cursor(0, { 2, 1 })
  caret.refresh()
  press("X")
  check("X from the character after a tab: the tab", vim.fn.getline(2), "b x")
  vim.cmd("silent! bwipeout!")
  vim.fn.writefile({ "a", "\tx\ty z", "\tc", "d" }, "tabs.txt")
  vim.cmd.edit("tabs.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.api.nvim_win_set_cursor(0, { 2, 1 })
  caret.refresh()
  press("3x")
  check("3x from before a tab in the line: three characters, the tab one of them", vim.fn.getline(2), "\t z")
  vim.cmd("silent undo")
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.api.nvim_win_set_cursor(0, { 2, 3 })
  caret.refresh()
  press("X")
  check("X after a tab in the line: the tab, the caret on its character still", { vim.fn.getline(2), cursor() }, {
    "\txy z",
    "2:2",
  })
  vim.cmd("silent! bwipeout!")
  -- a count stops at the end of the caret's own line, also where the fold
  -- line runs straight on with the next line (`foo` and `.bar`)
  server.ranges = standin.ranges({ { 0, 3 }, { 1, 2 } })
  vim.fn.writefile({ "x = foo", "  .bar(() => {", "    y", "  });" }, "chain.sfx")
  vim.cmd.edit("chain.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
  vim.cmd("normal! zR")
  assert(require("crease.folds").close_exact(1, 4), "no fold of the chain")
  assert(vim.trim(vim.fn.foldtextresult(1)) == "x = foo.bar(() => { ... });", vim.fn.foldtextresult(1))
  vim.api.nvim_win_set_cursor(0, { 1, 6 })
  caret.refresh()
  press("3x")
  check("3x on the last character of the fold's first line: that one, and nothing of the next line", {
    vim.fn.getline(1),
    vim.fn.getline(2),
    vim.fn.foldclosed(1),
  }, { "x = fo", "  .bar(() => {", 1 })
  -- nor does X take what is hidden before a line's first drawn character
  vim.cmd("silent undo")
  vim.cmd("normal! zR")
  assert(require("crease.folds").close_exact(1, 4), "no fold of the chain")
  vim.api.nvim_win_set_cursor(0, { 2, 2 })
  caret.refresh()
  press("X")
  check("X on the first drawn character of a line: nothing of the indent hidden before it", {
    vim.fn.getline(1),
    vim.fn.getline(2),
  }, { "x = foo", "  .bar(() => {" })
  -- off a fold the keys are Vim's own
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 3, 4 })
  press("x")
  check("x on an open line: Vim's own", vim.fn.getline(3), "    ")
  -- and the register named goes with the key
  vim.fn.setreg("a", "AA")
  vim.api.nvim_win_set_cursor(0, { 4, 2 })
  press('"ax')
  check('"ax on an open line: into the register named', { vim.fn.getline(4), vim.fn.getreg("a") }, { "  );", "}" })
  vim.fn.setreg('"', "ZZ")
  press('"_x')
  check(
    '"_x on an open line: the unnamed register is left alone',
    { vim.fn.getline(4), vim.fn.getreg('"') },
    { "  ;", "ZZ" }
  )
  vim.fn.setreg("-", "MM")
  vim.fn.setreg("0", "YY")
  press("x")
  check("x on an open line: where Vim's x puts it, register 0 left alone", {
    vim.fn.getline(4),
    vim.fn.getreg('"'),
    vim.fn.getreg("-"),
    vim.fn.getreg("0"),
  }, { "  ", ";", ";", "YY" })
  vim.cmd("silent! bwipeout!")
  server.ranges = standin.ranges({ { 0, 2 }, { 3, 4 } })
  vim.cmd.edit("sig.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
  -- a character of several bytes is one character
  from(4, 8)
  press("r\195\169")
  check("r and a character of two bytes: one character replaced", { line4(), at() }, {
    ") (int, \195\169rror) {",
    { 1, "4:8" },
  })
  press("2r\195\169")
  check("2r and a character of two bytes: the caret on the second", { line4(), at() }, {
    ") (int, \195\169\195\169ror) {",
    { 1, "4:10" },
  })
  press("X")
  check("X after it: the whole character before", { line4(), at() }, { ") (int, \195\169ror) {", { 1, "4:8" } })
  press("x")
  check("x on it: the whole character", { line4(), at() }, { ") (int, ror) {", { 1, "4:8" } })
  fresh()
  -- a key that is no character, after r, puts nothing into the line
  for _, keys in ipairs({ "r<Left>", "r<BS>", "r<C-V>", "r<C-K>" }) do
    from(4, 8)
    press(keys)
    check("r and " .. keys:sub(2) .. ": nothing is put into the line", { line4(), at() }, { signature, { 1, "4:8" } })
    fresh()
  end
  from(4, 8)
  press("r<Tab>")
  check("r and Tab: a tab", line4(), ") (int, \trror) {")
  fresh()
  -- The edits are changes as Vim's own are. What x and X take goes where
  -- Vim puts it: the register named, or the small-delete register with
  -- the unnamed one pointing at it, and register 0 left alone.
  vim.fn.setreg("-", "MM")
  vim.fn.setreg("0", "YY")
  from(4, 8)
  press("x")
  check("x on the caret: the character goes where Vim's x puts it", {
    line4(),
    vim.fn.getreg('"'),
    vim.fn.getreg("-"),
    vim.fn.getreg("0"),
  }, { ") (int, rror) {", "e", "e", "YY" })
  check("and its place is the place of the last change", {
    vim.fn.getpos("'[")[2] .. ":" .. vim.fn.getpos("'[")[3],
    vim.fn.getpos("']")[2] .. ":" .. vim.fn.getpos("']")[3],
  }, { "4:9", "4:9" })
  fresh()
  from(4, 3)
  press('"ax')
  press(".")
  check('"ax on the caret, then `.`: into the register named, both times', { line4(), vim.fn.getreg("a") }, {
    ") (t, error) {",
    "n",
  })
  press('"Ax')
  check('"Ax: added to it', { line4(), vim.fn.getreg("a") }, { ") (, error) {", "nt" })
  fresh()
  from(4, 8)
  press("x")
  press("p")
  check("x and Vim's own p on the caret: the two characters change places, the fold closed", {
    line4(),
    vim.fn.foldclosed(1),
  }, { ") (int, reror) {", 1 })
  fresh()
  -- and `.` repeats them, with the count it is given
  from(4, 8)
  press("x")
  press(".")
  check("x on the caret, then `.`: the next character too, the fold closed", { line4(), at(), vim.fn.line("$") }, {
    ") (int, ror) {",
    { 1, "4:8" },
    6,
  })
  press("2.")
  check("`2.`: two characters", line4(), ") (int, r) {")
  press(".")
  check("and `.` after it: two again", { line4(), at() }, { ") (int,  {", { 1, "4:8" } })
  fresh()
  from(4, 8)
  press("r_")
  press("l")
  press(".")
  check("r on the caret, a step, then `.`: the same character put there", { line4(), at() }, {
    ") (int, __ror) {",
    { 1, "4:9" },
  })
  press("l")
  press("3.")
  check("`3.` after an r: three characters replaced, the caret on the last", { line4(), at() }, {
    ") (int, _____) {",
    { 1, "4:12" },
  })
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 5, 1 })
  press(".")
  check("and `.` on an open line after it: Vim's own r there, three times", vim.fn.getline(5), "\t___urn a")
  put(5, "\treturn a")
  fresh()
  from(4, 8)
  press("X")
  press(".")
  check("X on the caret, then `.`: the two characters before it", { line4(), at() }, { ") (interror) {", { 1, "4:6" } })
  fresh()
  -- an r that puts nothing in is no edit to repeat
  from(4, 8)
  press("x")
  press("r<Left>")
  press(".")
  check("x, an r with a key that is no character, then `.`: the x again", line4(), ") (int, ror) {")
  fresh()
  -- `.` on a closed fold that has no caret does nothing
  from(4, 8)
  press("x")
  vim.api.nvim_win_set_cursor(0, { 2, 3 })
  caret.cell_at(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), 1) -- (as a redraw would: the caret is gone)
  press(".")
  check("`.` on a closed fold with no caret: nothing", { line4(), vim.fn.getline(2), vim.fn.line("$") }, {
    ") (int, rror) {",
    "\ta int,",
    6,
  })
  fresh()
  -- nor on another closed fold than the caret's (in a macro, say: no
  -- caret has arrived there)
  from(4, 8)
  press("x")
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 5, 1 })
  vim.cmd("normal! zc")
  press(".")
  local other = vim.fn.foldclosed(5)
  check("`.` on another closed fold than the caret's: nothing", {
    other ~= -1 and other ~= 1,
    line4(),
    vim.fn.getline(5),
  }, { true, ") (int, rror) {", "\treturn a" })
  fresh()
  -- x with no caret is on the character the cursor's place stands for:
  -- the fold line's first, for a cursor on a hidden line
  vim.cmd("normal! zR")
  assert(require("crease.folds").close_exact(1, 4), "no fold of the signature")
  vim.api.nvim_win_set_cursor(0, { 2, 3 })
  caret.cell_at(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), 1)
  press("x")
  check("x with the cursor on a hidden line and no caret: the fold line's first character", {
    vim.fn.getline(1),
    vim.fn.getline(2),
    at(),
  }, { "unc h(", "\ta int,", { 1, "1:0" } })
  -- and the fold stays closed, with its caret, when the server has
  -- answered for the changed text
  t.wait(300)
  check("after the server's answer for it: the fold closed, the caret there", {
    vim.fn.foldclosed(1),
    caret.cell_at(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), 1),
  }, { 1, 1 })
  put(1, "func h(")
  -- a change Vim refuses leaves the fold closed, and is said
  from(4, 8)
  vim.cmd("normal! m'")
  vim.bo.modifiable = false
  local changed, why = pcall(caret.edit, "x")
  vim.bo.modifiable = true
  check("x where nothing may be changed: Vim's error, the fold closed", {
    changed,
    tostring(why):match("E21") ~= nil,
    line4(),
    vim.fn.foldclosed(1),
  }, { false, true, signature, 1 })
  check("the edits are what `.` repeats", vim.go.operatorfunc, "v:lua.require'crease.caret'.again")
  -- a window scrolled sideways stays where it is
  vim.wo.wrap = false
  put(4, ") (int, error, " .. ("y"):rep(150) .. ") {")
  from(4, 160)
  local leftcol = vim.fn.winsaveview().leftcol
  from(4, 150)
  press("x")
  check("x in a window scrolled sideways: the view stays", { leftcol > 0, vim.fn.winsaveview().leftcol - leftcol }, {
    true,
    0,
  })
  vim.wo.wrap = true
  fresh()
  -- and with the caret switched off
  crease.setup({ caret = { enabled = false } })
  from(4, 8)
  press("x")
  press(".")
  check("the caret switched off: `.` on a closed fold does nothing", { line4(), vim.fn.line("$") }, {
    ") (int, rror) {",
    6,
  })
  crease.setup()
  fresh()
  -- an x off a fold, then `.` on a caret: that character, not the fold
  -- (Vim's own x on a closed fold takes the whole fold)
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 5, 1 })
  press("x")
  from(4, 8)
  press(".")
  check("x on an open line, then `.` on the caret: the caret's character", {
    line4(),
    vim.fn.getline(5),
    vim.fn.line("$"),
    vim.fn.foldclosed(1),
  }, { ") (int, rror) {", "\teturn a", 6, 1 })
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 5, 1 })
  press(".")
  check("and `.` on an open line after it: Vim's own x there", vim.fn.getline(5), "\tturn a")
  put(5, "\treturn a")
  -- characters two columns wide
  vim.cmd("silent! bwipeout!")
  vim.fn.writefile({ "a", "\t\230\151\165\230\156\172\232\170\158 x", "\tc", "d" }, "wide.txt")
  vim.cmd.edit("wide.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.api.nvim_win_set_cursor(0, { 2, 1 })
  caret.refresh()
  press("x")
  check("x on a character two columns wide: that character", { vim.fn.getline(2), vim.fn.foldclosed(2), cursor() }, {
    "\t\230\156\172\232\170\158 x",
    2,
    "2:1",
  })
  press("2x")
  check("2x: two of them", { vim.fn.getline(2), cursor() }, { "\t x", "2:1" })
  vim.cmd("silent undo")
  vim.cmd("silent undo")
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.api.nvim_win_set_cursor(0, { 2, 7 })
  caret.refresh()
  press("2X")
  check("2X from the third: the two before it", { vim.fn.getline(2), cursor() }, { "\t\232\170\158 x", "2:1" })
  vim.cmd("silent! bwipeout!")
  -- The other keys a stock user moves along a line with: 0, | and Home,
  -- End, the arrows, Backspace and Space, ge and gE. Mapped the same way.
  local others = { "0", "<Bar>", "<Home>", "<End>", "<Left>", "<Right>", "<BS>", "<Space>", "ge", "gE" }
  for _, key in ipairs(others) do
    vim.keymap.set("n", key, function()
      caret.motion(key)
    end)
  end
  vim.cmd.edit("sig.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
  from(4, 8)
  press("0")
  check("0 from beyond the dots: the fold line's first character, the fold closed", at(), { 1, "1:0" })
  from(4, 8)
  press("<Home>")
  check("Home: the same", at(), { 1, "1:0" })
  press("<End>")
  check("End: the fold line's last character, as $", at(), { 1, "4:15" })
  from(1, 0)
  press("22|")
  check("22|: the 22nd column of the fold line", at(), { 1, "4:9" })
  press("|")
  check("| alone: the first", at(), { 1, "1:0" })
  press("99|")
  check("99|: no further than the last", at(), { 1, "4:15" })
  from(1, 0)
  press("10|")
  check("10|, a column of the dots: the fold opens where the hidden text begins", at(), { -1, "2:1" })
  from(1, 3)
  press("<Right>")
  press("2<Right>")
  check("the right arrow, and with a count: three characters on", at(), { 1, "1:6" })
  press("<Left>")
  check("the left arrow: one back", at(), { 1, "1:5" })
  from(1, 0)
  press("<Left>")
  check("the left arrow at the start: stays ('whichwrap' has no <)", at(), { 1, "1:0" })
  from(4, 15)
  press("<Right>")
  check("the right arrow at the end: stays ('whichwrap' has no >)", at(), { 1, "4:15" })
  vim.o.whichwrap = "b,s,<,>"
  press("<Right>")
  check("with > in 'whichwrap': onto the line below", at(), { 1, "5:0" })
  vim.o.whichwrap = "b,s"
  from(1, 0)
  press("<Space>")
  check("Space: one character on", at(), { 1, "1:1" })
  press("<BS>")
  check("Backspace: one back", at(), { 1, "1:0" })
  press("<BS>")
  check("Backspace on the buffer's first character: stays", at(), { 1, "1:0" })
  from(4, 15)
  press("<Space>")
  check("Space at the end: onto the line below ('whichwrap' has s)", at(), { 1, "5:0" })
  press("<BS>")
  check("Backspace from there: back onto the fold line's last character ('whichwrap' has b)", at(), { 1, "4:15" })
  from(4, 3)
  press("ge")
  check("ge from `int`: the end of the word before, the `(`", at(), { 1, "4:2" })
  press("ge")
  check("ge again: the `)`", at(), { 1, "4:0" })
  press("ge")
  check("ge again: across the dots, the fold opens onto the last word's end inside", at(), { -1, "3:6" })
  from(4, 8)
  press("gE")
  check("gE from `error`: the end of `(int,`", at(), { 1, "4:6" })
  press("gE")
  check("gE again: the `)`", at(), { 1, "4:0" })
  -- off a fold they are Vim's own
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 4, 8 })
  local own = {}
  for _, keys in ipairs({ "0", "5|", "<End>", "<Left>", "<Home>", "<Space>", "<BS>", "<Right>" }) do
    press(keys)
    own[#own + 1] = cursor()
  end
  check("off a fold: Vim's own 0, 5|, End, the left arrow, Home, Space, Backspace, the right arrow", own, {
    "4:0",
    "4:4",
    "4:15",
    "4:14",
    "4:0",
    "4:1",
    "4:0",
    "4:1",
  })
  -- A change Vim's own key makes on a caret (p, P, ~) leaves the cursor
  -- where that key leaves it, and the caret arrives there: not at the
  -- wanted column, which is 0 to Vim for a cursor in a closed fold.
  --- What follows such a key when it is typed: the text is said to have
  --- changed, the screen is drawn (a Neovim with no interface draws
  --- nothing until it is told to), and the cursor is said to have moved.
  local function after_change()
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
    vim.cmd("redraw")
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  end
  vim.fn.setreg('"', "QQ")
  from(1, 3)
  press("p")
  after_change()
  check("p on a caret: the text after it, the caret on its last character", { vim.fn.getline(1), at() }, {
    "funcQQ h(",
    { 1, "1:5" },
  })
  press("P")
  after_change()
  check("P on a caret: the text before it, the caret on its last character", { vim.fn.getline(1), at() }, {
    "funcQQQQ h(",
    { 1, "1:6" },
  })
  put(1, "func h(")
  from(1, 0)
  press("~")
  after_change()
  check("~ on a caret: the other case, the caret a character on", { vim.fn.getline(1), at() }, {
    "Func h(",
    { 1, "1:1" },
  })
  put(1, "func h(")
  -- f, F, t, T, ; and , are Vim's own on a fold line. They look along
  -- the buffer line the cursor is on, not along the fold line as drawn,
  -- and the caret goes where they put the cursor.
  local function typed(keys)
    press(keys)
    vim.cmd("redraw")
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  end
  local found = {}
  from(1, 0)
  for _, keys in ipairs({ "fn", "f(", "Fu", "th" }) do
    typed(keys)
    found[#found + 1] = cursor()
  end
  check("fn, f(, Fu and th from the fold line's first character: the caret on each place found", {
    vim.fn.foldclosed(1),
    found,
  }, { 1, { "1:2", "1:6", "1:1", "1:4" } })
  from(1, 0)
  typed("f)")
  check("f and a character the fold line shows from another line: not found, the caret stays", at(), { 1, "1:0" })
  found = {}
  from(4, 3)
  for _, keys in ipairs({ "fr", ";", ",", "T(" }) do
    typed(keys)
    found[#found + 1] = cursor()
  end
  check("fr, ;, a comma and T( with the caret on the fold's last line: along that line", {
    vim.fn.foldclosed(1),
    found,
  }, { 1, { "4:9", "4:10", "4:9", "4:3" } })
  -- arriving by a line move is by the column kept as ever, also where
  -- the text has changed elsewhere since the caret left
  from(4, 8)
  vim.cmd("normal! j")
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  check("the cursor off the fold: the caret's record is gone", caret.state(vim.api.nvim_get_current_win()), nil)
  vim.api.nvim_buf_set_text(0, 4, 8, 4, 9, { "b" })
  vim.cmd("normal! k")
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  check("back onto the fold after a change elsewhere: the column kept", at(), { 1, "4:8" })
  put(5, "\treturn a")
  vim.cmd("silent! bwipeout!")
  -- on a fold with a line above it, whose line ends inside the fold
  -- (`b x ...`, by indentation)
  vim.cmd.edit("tab.txt")
  local function indented(col)
    vim.cmd("normal! zR")
    vim.cmd("normal! 2Gzc")
    assert(vim.fn.foldclosed(2) == 2, "no fold of the indented lines")
    vim.api.nvim_win_set_cursor(0, { 2, col })
    caret.refresh()
  end
  local function on_it()
    return { vim.fn.foldclosed(2), cursor() }
  end
  indented(1)
  press("9<BS>")
  check("Backspace past a fold line's start: the end of the line above ('whichwrap' has b)", on_it(), { 2, "1:0" })
  indented(1)
  press("9<Left>")
  check("the left arrow past it: stays on the first character", on_it(), { 2, "2:0" })
  vim.o.whichwrap = "b,s,<,>"
  press("9<Left>")
  check("with < in 'whichwrap': the end of the line above", on_it(), { 2, "1:0" })
  vim.o.whichwrap = "b,s"
  indented(1)
  press("<End>")
  check("End on a fold line that ends inside its fold: the fold opens where its content begins", on_it(), {
    -1,
    "3:1",
  })
  indented(1)
  press("$")
  check("as $ does", on_it(), { -1, "3:1" })
  indented(3)
  press("0")
  check("0 on it: its first character", on_it(), { 2, "2:0" })
  vim.cmd("silent! bwipeout!")
  for _, key in ipairs(others) do
    vim.keymap.del("n", key)
  end
  for _, key in ipairs({ "h", "l", "^", "_", "$", "w", "b", "e", "x", "X", "r" }) do
    vim.keymap.del("n", key)
  end

  -- A fold line goes on with the very next line with a blank between, and
  -- no dots: nothing is hidden there. The blank stands in no place of the
  -- buffer, and the caret steps over it: stepping onto dots opens a fold,
  -- stepping onto this opens nothing.
  crease.setup()
  vim.cmd("silent! bwipeout!")
  server.ranges = standin.ranges({ { 0, 2 }, { 1, 2 } })
  vim.fn.writefile({ "void f()", "{", "  x();", "}" }, "braced.sfx")
  vim.cmd.edit("braced.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
  vim.cmd("normal! zR")
  assert(require("crease.folds").close_exact(1, 4), "no fold of the function")
  local cells = {}
  for _, c in ipairs(line.cells(line.build(0, 1, 4))) do
    cells[#cells + 1] = c.lnum and (c.ch .. c.lnum .. "." .. c.col) or ("<" .. c.ch .. ">")
  end
  check(
    "a brace on the next line: the cells, and which of them are drawn only",
    table.concat(cells, " "),
    "v1.0 o1.1 i1.2 d1.3  1.4 f1.5 (1.6 )1.7 < > {2.0 < > <.> <.> <.> < > }4.0"
  )
  vim.api.nvim_win_set_cursor(0, { 1, 7 })
  caret.refresh()
  caret.motion("l")
  check("l from `)` over the blank: onto the `{`, the fold closed", { vim.fn.foldclosed(1), cursor() }, { 1, "2:0" })
  caret.motion("h")
  check("h back over it: onto the `)`", { vim.fn.foldclosed(1), cursor() }, { 1, "1:7" })
  -- (with a count the blank is a column like any other: two to the right
  -- of the `)` is the `{`)
  vim.keymap.set("n", "l", function()
    caret.motion("l")
  end)
  vim.api.nvim_feedkeys("2l", "x", false)
  vim.keymap.del("n", "l")
  vim.cmd("normal! m'") -- (a command with no count: the 2 is not left for the calls below)
  check("2l from the `)`: the `{`, the blank counted", { vim.fn.foldclosed(1), cursor() }, { 1, "2:0" })
  vim.api.nvim_win_set_cursor(0, { 1, 7 })
  caret.refresh()
  -- (a word motion passes it as it passes any blank: it crosses no dots)
  vim.api.nvim_win_set_cursor(0, { 1, 5 })
  caret.refresh()
  caret.motion("W")
  check("W from `f()` over the blank: onto the `{`, the fold closed", { vim.fn.foldclosed(1), cursor() }, { 1, "2:0" })
  -- the caret's place is a cell of the line as drawn: where a change of
  -- the text moves what that cell is, with the cursor where it was, the
  -- caret is gone
  local here_win, here_buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  caret.refresh()
  local had = caret.cell_at(here_win, here_buf, 1)
  vim.api.nvim_buf_set_text(here_buf, 0, 0, 0, 0, { "x" })
  check("text added earlier on the fold line, the cursor unmoved: the caret is dropped", {
    had,
    cursor(),
    vim.fn.foldclosed(1),
    caret.cell_at(here_win, here_buf, 1),
  }, { 16, "4:0", 1, nil })
  vim.cmd("silent undo")
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  caret.refresh()
  caret.motion("l")
  check("l from the `{` onto the dots: the fold opens, as ever", { vim.fn.foldclosed(1), cursor() }, { -1, "3:2" })

  -- A character two columns wide is one cell: the caret steps over it in
  -- one step, and the column it keeps for the next move up or down is the
  -- screen's, not the count of cells.
  vim.cmd("silent! bwipeout!")
  vim.fn.writefile({ "a", "\t\230\151\165\230\156\172\232\170\158 x", "\tc", "d" }, "wide.txt")
  vim.cmd.edit("wide.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  assert(vim.fn.foldclosed(2) == 2, "no fold of the lines 2..3")
  caret.refresh()
  caret.motion("_")
  check("the first character of three, each two columns wide", cursor(), "2:1")
  caret.motion("l")
  caret.motion("l")
  check("two steps on: the third, and the column kept is the screen's", {
    cursor(),
    vim.fn.winsaveview().curswant,
  }, { "2:7", 12 })
  -- arriving from another line at that column
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.fn.winrestview({ lnum = 4, col = 0, curswant = 10 })
  vim.cmd("normal! k")
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  check("arriving from below at the second one's column: the second", cursor(), "2:4")
  -- a word motion lands by its place in the text, where a character is
  -- three bytes and one cell
  vim.keymap.set("n", "w", function()
    caret.motion("w")
  end)
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  caret.refresh()
  caret.motion("_")
  vim.api.nvim_feedkeys("w", "x", false)
  vim.keymap.del("n", "w")
  check(
    "w from a word of wide characters: the next word, the fold closed",
    { vim.fn.foldclosed(2), cursor() },
    { 2, "2:11" }
  )
end)
