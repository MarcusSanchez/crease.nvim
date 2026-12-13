-- The caret's switches: whether there is one at all, whether Vim's own
-- cursor is hidden while it shows, and whether a word motion that crosses
-- a fold's dots opens the fold. On a file folded by indentation.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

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
    vim.cmd("silent bwipeout!")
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
  crease.setup({ caret = { hide_cursor = false } })
  check("hide_cursor switched off while the caret shows: Vim's cursor is back at once", {
    caret.hidden(),
    vim.o.guicursor,
  }, { nil, guicursor })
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
  local standin = dofile(here .. "/helpers/server.lua")
  local server = standin.new()
  server.ranges = standin.ranges({ { 0, 2 }, { 3, 4 } })
  vim.filetype.add({ extension = { sfx = "standinft" } })
  server.enable({ "standinft" })
  vim.fn.writefile({ "func h(", "\ta int,", "\tb int,", ") (int, error) {", "\treturn a", "}" }, "sig.sfx")
  local function after(opts, cross)
    crease.setup(opts)
    vim.cmd("silent bwipeout!")
    vim.cmd.edit("sig.sfx")
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    t.wait(30)
    vim.cmd("normal! zR")
    assert(require("crease.window.folds").close_exact(1, 4), "no fold of the signature")
    assert(vim.trim(vim.fn.foldtextresult(1)) == "func h( ... ) (int, error) {", vim.fn.foldtextresult(1))
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    caret.refresh()
    -- to the next word of letters and digits, by search: from `func` to
    -- `h`, and from there to one beyond the dots. (Vim's own W would
    -- land on the dots themselves, which opens the fold either way.)
    local function word()
      vim.fn.search([[\w\+]], "")
    end
    caret.motion("e", word, true)
    assert(cursor() == "1:5", "not on the `h`: " .. cursor())
    caret.motion("e", word, cross)
    return { vim.fn.foldclosed(1), cursor() }
  end
  check("a word motion that crosses over the dots passes the fold by, the fold closed", after(nil, true), { 1, "4:3" })
  check("one that does not opens the fold, and goes on inside", after(nil, false), { -1, "2:1" })
  check("a motion that does not say opens the fold", after(nil), { -1, "2:1" })
  check("`cross` on: one that does not say crosses over", after({ caret = { cross = true } }), { 1, "4:3" })
  check(
    "one that says it does not cross opens the fold, whatever the option",
    after({ caret = { cross = true } }, false),
    {
      -1,
      "2:1",
    }
  )

  -- Vim's own word motions run in a copy of the buffer, each closed fold
  -- its one drawn line. Nothing is folded in the copy, whatever the window
  -- it is run from folds.
  local function own(opts)
    crease.setup(opts)
    vim.cmd("silent bwipeout!")
    vim.cmd.edit("sig.sfx")
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    t.wait(30)
    vim.cmd("normal! zR")
    assert(require("crease.window.folds").close_exact(1, 4), "no fold of the signature")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    caret.refresh()
    caret.motion("W")
    return cursor()
  end
  check("Vim's own W from the first word of a fold line: onto the next", own(), "1:5")
  -- (its next stop would be the dots themselves: to a motion that crosses
  -- over the fold they are blanks, and it goes over them)
  caret.motion("W", nil, true)
  check(
    "W again, told to cross over: over the dots, onto the `)`, the fold closed",
    { vim.fn.foldclosed(1), cursor() },
    { 1, "4:0" }
  )

  -- the mapping the help file gives, on Vim's own keys
  crease.setup()
  vim.cmd("silent bwipeout!")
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
  assert(require("crease.window.folds").close_exact(1, 4), "no fold of the signature")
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
      return require("crease.window.folds").close_exact(1, 4)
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
  -- A motion that crosses the dots goes on inside: on a file whose hidden
  -- lines do not begin and end where the fold opens (the first non-blank,
  -- the last character), so that going on shows.
  vim.fn.writefile({ "func h(", "\tab int,", "\tb int", ") (int, error) {", "\treturn a", "}" }, "sig2.sfx")
  vim.cmd.edit("sig2.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
  from(1, 6)
  press("e")
  check("e from `(` across the dots: the fold opens, and e goes on to the end of the first word inside", at(), {
    -1,
    "2:2",
  })
  from(4, 0)
  press("b")
  check("b from `)` across the dots: the fold opens, and b goes on to the start of the last word inside", at(), {
    -1,
    "3:3",
  })
  vim.cmd("silent bwipeout!")
  -- a word motion that meets two closed folds: each is its drawn line to
  -- it. (It comes to the first by landing in hidden text beyond it.)
  vim.fn.writefile({ "a1 a2", "\tb1 b2", "\tc1 c2", "d1 d2", "\te1 e2", "\tf1 f2", "g1 g2" }, "two.txt")
  vim.cmd.edit("two.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 5Gzc")
  vim.cmd("normal! 2Gzc")
  assert(vim.fn.foldclosedend(2) == 3 and vim.fn.foldclosedend(5) == 6, "no folds of the indented lines")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  press("5w")
  check("5w from above two closed folds: five words as they are drawn, `a2`, `b1`, `b2`, the dots, `d1`", {
    vim.fn.foldclosed(2),
    vim.fn.foldclosed(5),
    cursor(),
  }, { 2, 5, "4:0" })
  vim.cmd("silent bwipeout!")
  -- a word is what 'iskeyword' makes it in the buffer
  vim.fn.writefile({ "a", "\tfoo-bar baz", "\tc", "d" }, "kw.txt")
  vim.cmd.edit("kw.txt")
  vim.bo.iskeyword = vim.bo.iskeyword .. ",-"
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.api.nvim_win_set_cursor(0, { 2, 1 })
  caret.refresh()
  press("w")
  check("w with `-` in the buffer's 'iskeyword': over `foo-bar` as one word", { vim.fn.foldclosed(2), cursor() }, {
    2,
    "2:9",
  })
  vim.cmd("silent bwipeout!")
  vim.cmd.edit("sig.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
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
  -- (as a session goes: the cursor is said to have moved, the screen is
  -- drawn, and then Vim is idle)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  vim.cmd("redraw")
  vim.api.nvim_exec_autocmds("SafeState", {})
  check("insert, and Vim's own Esc: the fold closed again, the caret on the character put in", {
    line4(),
    at(),
    caret.cell_at(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), 1) ~= nil,
  }, { ") (int, Xerror) {", { 1, "4:8" }, true })
  fresh()
  -- a tab is one character, however many cells it is drawn as
  vim.cmd("silent bwipeout!")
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
  vim.cmd("silent bwipeout!")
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
  vim.cmd("silent bwipeout!")
  -- Insert and Visual mode on a caret: the folds opened for them are
  -- closed again, wherever the lines of the insert went. Staged as a
  -- session goes: the cursor is said to have moved, the screen is drawn,
  -- and then Vim is idle.
  local function settled()
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
    vim.cmd("redraw")
    vim.api.nvim_exec_autocmds("SafeState", {})
  end
  local function indent_fold(col)
    vim.cmd("silent bwipeout!")
    vim.fn.writefile({ "a", "\tbcd", "\tefg", "z" }, "rt.txt")
    vim.cmd.edit("rt.txt")
    vim.cmd("normal! zR")
    vim.cmd("normal! 2Gzc")
    assert(vim.fn.foldclosed(2) == 2 and vim.fn.foldclosedend(2) == 3, "no fold of the lines 2..3")
    vim.api.nvim_win_set_cursor(0, { 2, col })
    caret.refresh()
  end
  local function span()
    return vim.fn.foldclosed(2) .. ".." .. vim.fn.foldclosedend(2)
  end
  vim.keymap.set("n", "v", caret.visual)
  indent_fold(2)
  press("i<CR><Esc>")
  settled()
  check("an insert that breaks the line: the fold, a line longer, is closed again", { span(), vim.fn.getline(2) }, {
    "2..4",
    "\tb",
  })
  indent_fold(2)
  press("Oq<Esc>")
  settled()
  -- (the new line has the fold's indentation, and joins it once the folds
  -- are worked out as Insert mode is left: there is no fold of the old
  -- lines to close again, and the longer one is left open, as Vim's own
  -- indent method leaves a fold typed beside)
  check("a line opened above the fold's first, at its indentation: it joins the fold, which is left open", {
    vim.fn.foldclosed(3) .. ".." .. vim.fn.foldclosedend(3),
    { vim.fn.foldlevel(2), vim.fn.foldlevel(3), vim.fn.foldlevel(4), vim.fn.foldlevel(5) },
    vim.fn.getline(2),
  }, { "-1..-1", { 1, 1, 1, 0 }, "\tq" })
  indent_fold(2)
  -- (Vim is idle, once, while CTRL-O waits for its command: the fold is
  -- looked at then)
  press(
    "iP<C-o><Cmd>lua vim.api.nvim_exec_autocmds('SafeState', {}); vim.g.crease_test_seen = vim.fn.foldclosed(2)<CR>Q<Esc>"
  )
  settled()
  check("CTRL-O in the middle of an insert is not its end: the fold open till the insert is over, closed then", {
    vim.g.crease_test_seen,
    span(),
    vim.fn.getline(2),
  }, { -1, "2..3", "\tbPQcd" })
  indent_fold(2)
  press("vl<C-g><Esc>")
  settled()
  check("v on a caret, then Select mode, then Esc: the fold is closed again", span(), "2..3")
  indent_fold(2)
  press("vj<Esc>")
  settled()
  -- (the selection ended on the fold's second line, which the fold hides
  -- once it is closed again: the cursor has no character on the fold line)
  check(
    "v on a caret, down a line, Esc: closed again around a cursor on a line it hides, the caret is on the first that is no blank",
    {
      span(),
      cursor(),
      (caret.cell_at(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), 2)),
    },
    { "2..3", "2:1", 9 }
  )
  indent_fold(2)
  press("i<Tab><Esc>")
  settled()
  check("a tab inserted at the caret: the caret on the tab's last cell, as Vim's cursor is", {
    span(),
    vim.fn.getline(2),
    (caret.cell_at(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), 2)),
  }, { "2..3", "\tb\tcd", 16 })
  vim.keymap.del("n", "v")
  -- Vim's own cursor, hidden while the caret shows: back when the fold is
  -- opened under it by a key that moves nothing, hidden again on coming
  -- back to the window, and left alone where 'guicursor' is empty
  indent_fold(2)
  local hidden = { caret.hidden() ~= nil }
  vim.cmd("normal! zo")
  vim.api.nvim_exec_autocmds("SafeState", {})
  hidden[2] = caret.hidden() ~= nil
  check("zo on the caret's fold: Vim's cursor is back", hidden, { true, false })
  indent_fold(2)
  vim.api.nvim_exec_autocmds("WinLeave", {})
  hidden = { caret.hidden() ~= nil }
  vim.api.nvim_exec_autocmds("WinEnter", {})
  hidden[2] = caret.hidden() ~= nil
  check("the window left and entered again, the caret still there: the cursor shown, then hidden again", hidden, {
    false,
    true,
  })
  vim.cmd("normal! zR")
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  local guicursor_was = vim.o.guicursor
  vim.o.guicursor = ""
  local placed = pcall(indent_fold, 2)
  check("an empty 'guicursor': the caret is placed, and nothing is done to the cursor", {
    placed,
    caret.state(vim.api.nvim_get_current_win()) ~= nil,
    vim.o.guicursor,
    caret.hidden() ~= nil,
  }, { true, true, "", false })
  vim.cmd("normal! zR")
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  vim.o.guicursor = guicursor_was
  vim.cmd("silent bwipeout!")
  -- a line added after the fold, from its last line: the fold as it was
  server.ranges = standin.ranges({ { 0, 2 }, { 3, 4 } })
  vim.cmd.edit("sig.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
  from(4, 15)
  press("A<CR>x := 1<Esc>")
  settled()
  local at_once = vim.fn.foldclosed(1) ~= -1
  t.wait(300) -- (the server's answer for the new text: the fold is its four lines)
  check("a line added after the fold's last: the fold is closed again, and as it was once the server has answered", {
    at_once,
    vim.fn.foldclosed(1) .. ".." .. vim.fn.foldclosedend(1),
    vim.fn.getline(5),
  }, { true, "1..4", "x := 1" })
  vim.api.nvim_buf_set_lines(0, 4, 5, false, {})
  -- (on this fold and not on the indented file's: there a line changed in
  -- Insert mode keeps the level it had while it was blank, and no fold of
  -- two lines is left to close)
  vim.keymap.set("n", "v", caret.visual)
  from(4, 8)
  press("viwcZ<Esc>")
  settled()
  check("v on a caret, then c: the fold is closed again when the insert ends", {
    vim.fn.foldclosed(1) .. ".." .. vim.fn.foldclosedend(1),
    line4(),
  }, { "1..4", ") (int, Z) {" })
  -- The folds opened for Insert and Visual mode bring lines into view
  -- above the cursor's line: the window is scrolled so that the line is
  -- on the row of the screen the fold line was on, and when they close
  -- again the fold line is on the row the cursor's line has then. A
  -- signature of eight lines with `above` lines over it, the caret on
  -- its last line's brace; with `top`, the file's first three lines are a
  -- closed fold; with `more`, the signature is that many lines longer.
  local function tall(above, top, more)
    local lines = {}
    for i = 1, above do
      lines[i] = "// " .. i
    end
    vim.list_extend(lines, { "func h(", "\ta int,", "\tb int,", "\tc int,", "\td int,", "\te int,", "\tf int," })
    for _ = 1, more or 0 do
      lines[#lines + 1] = "\tg int,"
    end
    vim.list_extend(lines, { ") (int, error) {", "\treturn a", "}" })
    local last = above + 8 + (more or 0) -- (the signature's last line)
    for i = 1, 60 do
      lines[#lines + 1] = "// below " .. i
    end
    vim.fn.writefile(lines, "tall.sfx")
    server.ranges = standin.ranges({ { above, last - 2 }, { last - 1, last }, top and { 0, 2 } or nil })
    vim.cmd("silent bwipeout!")
    vim.cmd.edit("tall.sfx")
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    t.wait(30)
    vim.cmd("normal! zR")
    assert(require("crease.window.folds").close_exact(above + 1, last), "no fold of the signature")
    assert(not top or require("crease.window.folds").close_exact(1, 3), "no fold of the first three lines")
  end
  --- The caret on the brace of the signature's last line, the screen drawn.
  local function on_brace(above)
    vim.api.nvim_win_set_cursor(0, { above + 8, 15 })
    caret.refresh()
    settled()
  end
  local rows = {} ---@type integer[][] the cursor's row and the window's first line, as noted
  local function note()
    rows[#rows + 1] = { vim.fn.winline(), vim.fn.line("w0") }
  end
  _G.crease_test_note = note
  local noted = "<Cmd>lua crease_test_note()<CR>"
  --- The row and the first line: before `keys`, where they say, and once
  --- the mode has ended and Vim is idle.
  local function through(keys)
    rows = {}
    note()
    press(keys)
    settled()
    note()
    return rows
  end
  tall(10)
  on_brace(10)
  check(
    "v on a caret of the fold's last line: that line on the fold line's row, and the fold line there again after",
    through("v" .. noted .. "<Esc>"),
    { { 11, 1 }, { 11, 8 }, { 11, 1 } }
  )
  tall(10)
  on_brace(10)
  check(
    "i there: the same",
    { through("i" .. noted .. "<Esc>"), vim.fn.foldclosed(11) .. ".." .. vim.fn.foldclosedend(11) },
    { { { 11, 1 }, { 11, 8 }, { 11, 1 } }, "11..18" }
  )
  tall(10)
  on_brace(10)
  local typed = through("iZ" .. noted .. "<Esc>")
  vim.cmd("normal! \5") -- (CTRL-E: a line up, before the server has answered)
  t.wait(300) -- (the server's answer for the new text: the fold is closed once more)
  note()
  check(
    "an insert that changes the text: the same, and nothing is scrolled when the server has answered for it",
    { typed, vim.fn.foldclosed(11) .. ".." .. vim.fn.foldclosedend(11), vim.fn.getline(18) },
    { { { 11, 1 }, { 11, 8 }, { 11, 1 }, { 10, 2 } }, "11..18", ") (int, error) Z{" }
  )
  tall(10)
  vim.cmd("normal! 5Gzt")
  on_brace(10)
  typed = through("A<CR>x" .. noted .. "<Esc>")
  t.wait(300)
  note()
  check(
    "a line typed after the fold's last: on the row it was typed on, the fold line above it, then and after the answer",
    { typed, vim.fn.foldclosed(11) .. ".." .. vim.fn.foldclosedend(11), vim.fn.getline(19) },
    { { { 7, 5 }, { 8, 12 }, { 8, 5 }, { 8, 5 } }, "11..18", "x" }
  )
  tall(10)
  vim.api.nvim_win_set_cursor(0, { 11, 5 })
  caret.refresh()
  settled()
  check(
    "v on a caret of the fold's first line: nothing comes into view above it, and nothing is scrolled",
    through("v" .. noted .. "<Esc>"),
    { { 11, 1 }, { 11, 1 }, { 11, 1 } }
  )
  tall(10)
  vim.cmd("normal! 5Gzt")
  on_brace(10)
  -- (not the first line the window had when the fold opened: line 5)
  check(
    "the window scrolled two lines while the fold was open: the fold line is on the row the cursor's line had last",
    through("v" .. noted .. "<C-e><C-e>" .. noted .. "<Esc>"),
    { { 7, 5 }, { 7, 12 }, { 5, 14 }, { 5, 7 } }
  )
  tall(2)
  vim.wo.scrolloff = 5
  on_brace(2)
  -- (five lines are kept in view above the cursor once the window's first
  -- line is not the file's: the sixth row is the nearest to the third)
  check(
    "with 'scrolloff' 5 and the fold line on the third row: the nearest row that leaves, and the third again after",
    through("v" .. noted .. "<Esc>"),
    { { 3, 1 }, { 6, 5 }, { 3, 1 } }
  )
  vim.wo.scrolloff = 0
  tall(10)
  vim.api.nvim_buf_set_lines(0, 5, 6, false, { "// " .. ("w"):rep(vim.fn.winwidth(0) * 2) })
  vim.wait(2000, function()
    return require("crease.window.folds").close_exact(11, 18)
  end, 10)
  on_brace(10)
  -- (the sixth line takes three rows: with it in view the line is two rows
  -- low, without it one row high)
  check(
    "a wrapped line goes out of view whole: the nearest row to the fold line's, and that row kept after",
    through("v" .. noted .. "<Esc>"),
    { { 13, 1 }, { 12, 7 }, { 12, 2 } }
  )
  tall(10)
  local two_rows = "// " .. ("w"):rep(vim.fn.winwidth(0))
  vim.api.nvim_buf_set_lines(0, 4, 6, false, { two_rows, two_rows })
  vim.wait(2000, function()
    return require("crease.window.folds").close_exact(11, 18)
  end, 10)
  on_brace(10)
  -- (the fifth and sixth lines take two rows each: a row low with the
  -- sixth in view, a row high without it)
  check(
    "two rows as near, one of them past the fold line's: the window is scrolled no further than the nearer side",
    through("v" .. noted .. "<Esc>"),
    { { 13, 1 }, { 14, 6 }, { 13, 1 } }
  )
  tall(10, true)
  on_brace(10)
  check(
    "a closed fold at the top of the window goes out of view as its one row, and comes back as it",
    { through("v" .. noted .. "<Esc>"), vim.fn.foldclosed(1) .. ".." .. vim.fn.foldclosedend(1) },
    { { { 9, 1 }, { 9, 10 }, { 9, 1 } }, "1..3" }
  )
  -- (a line that wraps, the cursor in its second row: the line begins
  -- on the fold line's row, and the cursor is a row under it)
  tall(10)
  vim.api.nvim_buf_set_lines(0, 17, 18, false, { ") (int, error, " .. ("y"):rep(100) .. ") {" })
  vim.wait(2000, function()
    return require("crease.window.folds").close_exact(11, 18)
  end, 10)
  vim.api.nvim_win_set_cursor(0, { 18, 100 })
  caret.refresh()
  settled()
  local function begins()
    return vim.fn.screenpos(0, vim.fn.line("."), 1).row
  end
  _G.crease_test_begins = function()
    rows[#rows + 1] = { begins(), vim.fn.winline() }
  end
  rows = { { begins(), vim.fn.winline() } }
  press("v<Cmd>lua crease_test_begins()<CR><Esc>")
  settled()
  rows[#rows + 1] = { begins(), vim.fn.winline() }
  check("a line that wraps, the caret on a place in its second row: the line begins on the fold line's row", rows, {
    { 11, 11 },
    { 11, 12 },
    { 11, 11 },
  })
  _G.crease_test_begins = nil
  -- (nineteen lines come into view over the cursor's, all in the window)
  tall(1, false, 12)
  on_brace(13)
  check(
    "a fold of twenty lines on the window's second row, all of it in view when open: its last line on that row",
    through("v" .. noted .. "<Esc>"),
    { { 2, 1 }, { 2, 20 }, { 2, 1 } }
  )
  tall(10, false, 50)
  on_brace(60) -- (its last line is the 68th)
  -- (Vim brings the cursor's line into view as the fold opens; from there)
  check("a fold taller than the window: its last line on the fold line's row all the same, and back", {
    vim.fn.winheight(0) < 50,
    through("v" .. noted .. "<Esc>"),
    vim.fn.foldclosed(11) .. ".." .. vim.fn.foldclosedend(11),
  }, { true, { { 11, 1 }, { 11, 58 }, { 11, 1 } }, "11..68" })
  -- (placing the caret has the screen drawn at once: by then the window
  -- is to be where it stays, or every line is drawn a second time on
  -- another row)
  local tops = {} ---@type integer[] the window's first line at each drawing of the fold closed
  local watch = vim.api.nvim_create_namespace("crease_test_drawn")
  local function closing(keys)
    tall(10)
    on_brace(10)
    tops = {}
    vim.api.nvim_set_decoration_provider(watch, {
      on_start = function()
        if vim.fn.foldclosed(11) ~= -1 then
          tops[#tops + 1] = vim.fn.line("w0")
        end
      end,
    })
    press(keys .. "<Esc>")
    settled()
    vim.cmd("redraw")
    vim.api.nvim_set_decoration_provider(watch, {})
    return { #tops > 0, vim.fn.line("w0"), vim.fn.uniq(tops) }
  end
  check(
    "the folds closed again after v and after i: each drawing of them has the window where it stays",
    { closing("v"), closing("i") },
    { { true, 1, { 1 } }, { true, 1, { 1 } } }
  )
  -- (the server's answer for a text typed in Insert mode comes when
  -- another window on the file is the current one, which folds by hand
  -- and has another fold closed at that line: the folds asked about are
  -- the first window's own, and its caret is on its own fold line)
  tall(10)
  on_brace(10)
  local first = vim.api.nvim_get_current_win()
  vim.cmd("split")
  vim.cmd("setlocal foldmethod=manual")
  vim.cmd("normal! zE")
  vim.cmd("15,19fold")
  vim.cmd("wincmd p")
  press("iZ<Esc>")
  settled()
  local answered = false
  vim.api.nvim_create_autocmd("User", {
    pattern = "CreaseFolded",
    once = true,
    callback = function()
      answered = true
    end,
  })
  vim.cmd("wincmd p")
  -- (the answer for the new text: the fold is closed once more, in the first window)
  vim.wait(2000, function()
    return answered
  end, 5)
  local on = caret.state(first)
  check("the server's answer come while another window is the current one: the caret on its own window's fold line", {
    answered,
    on and on.start .. ".." .. on.stop,
    vim.api.nvim_win_call(first, function()
      return vim.fn.foldclosed(11) .. ".." .. vim.fn.foldclosedend(11)
    end),
    vim.fn.foldclosed(18) .. ".." .. vim.fn.foldclosedend(18),
  }, { true, "11..18", "11..18", "15..19" })
  vim.cmd("close")
  -- (an error in what follows every move of the cursor: kept and said
  -- once, and not raised at every key)
  do
    local guard, folds = require("crease.guard"), require("crease.window.folds")
    local opening, told = folds.opening, vim.notify
    vim.notify = function() end
    tall(10)
    folds.opening = function()
      error("staged, at the cursor's move")
    end
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    for i = 1, 3 do
      vim.api.nvim_win_set_cursor(0, { i == 2 and 1 or 11, 0 })
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
    end
    folds.opening = opening
    vim.wait(20, function()
      return false
    end)
    vim.notify = told
    check("an error at the cursor's move: kept under its name, counted, and the caret's handler goes on", {
      (guard.errors["the caret kept up with the cursor"] or ""):find("staged", 1, true) ~= nil,
      guard.counts["the caret kept up with the cursor"],
    }, { true, 2 })
    guard.errors["the caret kept up with the cursor"], guard.counts["the caret kept up with the cursor"] = nil, nil
  end
  -- (and in what closes the folds again once Vim is idle, after Insert
  -- mode begun on a fold line: a handler made then, for that once)
  do
    local guard, ranges = require("crease.guard"), require("crease.ranges")
    local has, told = ranges.has, vim.notify
    vim.notify = function() end
    tall(10)
    on_brace(10)
    ranges.has = function()
      error("staged, as the folds close again")
    end
    local typed = { pcall(press, "iZ<Esc>"), (pcall(settled)) }
    ranges.has = has
    vim.wait(20, function()
      return false
    end)
    vim.notify = told
    check("an error as the folds close again after Insert mode: kept under its name, nothing raised", {
      typed,
      (guard.errors["the folds closed again after a mode"] or ""):find("staged", 1, true) ~= nil,
    }, { { true, true }, true })
    guard.errors["the folds closed again after a mode"], guard.counts["the folds closed again after a mode"] = nil, nil
  end
  -- (a word motion of the user's own that raises, on a fold line: it is
  -- run in a copy of the line, across a call of the API's, which makes a
  -- string of whatever is raised across it. The error is theirs still:
  -- raised to them as it was, and nothing is kept)
  do
    local guard = require("crease.guard")
    local told = vim.notify
    vim.notify = function() end
    tall(10)
    on_brace(10)
    local own = {
      pcall(caret.motion, "w", function()
        error("the user's own, on a fold line")
      end),
    }
    vim.wait(20, function()
      return false
    end)
    vim.notify = told
    check("a word motion of the user's own that raises on a fold line: raised to them as it was, nothing kept", {
      own[1],
      tostring(own[2]):find("the user's own, on a fold line", 1, true) ~= nil,
      guard.errors["the caret's motion by w"] == nil,
    }, { false, true, true })
    guard.errors["the caret's motion by w"], guard.counts["the caret's motion by w"] = nil, nil
  end
  _G.crease_test_note = nil
  vim.keymap.del("n", "v")
  vim.cmd("silent bwipeout!")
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
  assert(require("crease.window.folds").close_exact(1, 4), "no fold of the chain")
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
  assert(require("crease.window.folds").close_exact(1, 4), "no fold of the chain")
  vim.api.nvim_win_set_cursor(0, { 2, 2 })
  caret.refresh()
  press("X")
  check("X on the first drawn character of a line: nothing of the indent hidden before it", {
    vim.fn.getline(1),
    vim.fn.getline(2),
  }, { "x = foo", "  .bar(() => {" })
  -- x on the last character of a line leaves the caret on that line, as
  -- Vim's cursor is left: not on the next line, where the fold line runs
  -- straight on
  vim.api.nvim_win_set_cursor(0, { 1, 6 })
  caret.refresh()
  press("x")
  local once_x = { vim.fn.getline(1), cursor() }
  press("x")
  check("x twice at the end of the fold's first line: backwards along that line", {
    once_x,
    { vim.fn.getline(1), cursor() },
    vim.fn.getline(2),
  }, { { "x = fo", "1:5" }, { "x = f", "1:4" }, "  .bar(() => {" })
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
  vim.cmd("silent bwipeout!")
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
  -- an r that puts nothing in, or is given up, is no edit to repeat: on
  -- a fold line and off one
  from(4, 8)
  press("x")
  press("r<Left>")
  press(".")
  check("x, an r with a key that is no character, then `.`: the x again", line4(), ") (int, ror) {")
  press("r<Esc>")
  press(".")
  check("an r given up with Esc, then `.`: the x again", line4(), ") (int, or) {")
  fresh()
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 5, 1 })
  local kept = {}
  for _, keys in ipairs({ "x", "r<Left>", ".", "9r_", ".", "r<Esc>", "." }) do
    press(keys)
    kept[#kept + 1] = vim.fn.getline(5)
  end
  check("off a fold: an r with an arrow, an r Vim refuses and an r given up each leave `.` to the x", kept, {
    "\teturn a",
    "\teturn a",
    "\tturn a",
    "\tturn a",
    "\turn a",
    "\turn a",
    "\trn a",
  })
  put(5, "\treturn a")
  -- `.` goes by where the cursor is when it is pressed, as the key
  -- itself does, not by the caret's record: in a macro no caret arrives
  -- between two keys
  from(4, 8)
  press("x")
  vim.api.nvim_win_set_cursor(0, { 4, 3 })
  press(".")
  check(
    "x, the cursor moved along the fold with no caret arriving, then `.`: the character there",
    line4(),
    ") (nt, rror) {"
  )
  fresh()
  from(4, 8)
  press("x")
  vim.api.nvim_win_set_cursor(0, { 2, 3 })
  caret.cell_at(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), 1) -- (as a redraw would: the caret is gone)
  press(".")
  check("`.` with the cursor on a hidden line and no caret: the fold line's first character, as x", {
    line4(),
    vim.fn.getline(1),
    vim.fn.getline(2),
    vim.fn.line("$"),
  }, { ") (int, rror) {", "unc h(", "\ta int,", 6 })
  put(1, "func h(")
  fresh()
  from(4, 8)
  press("x")
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 5, 1 })
  vim.cmd("normal! zc")
  press(".")
  local other = vim.fn.foldclosed(5)
  check("`.` on another closed fold than the caret's: the character the cursor is on there", {
    other ~= -1 and other ~= 1,
    line4(),
    vim.fn.getline(5),
    vim.fn.line("$"),
  }, { true, ") (int, rror) {", "\teturn a", 6 })
  put(5, "\treturn a")
  fresh()
  -- x with no caret is on the character the cursor's place stands for:
  -- the fold line's first, for a cursor on a hidden line
  vim.cmd("normal! zR")
  -- (asked for as the fold key asks: the body, closed by Vim's own zc
  -- above, had taken the line it shares with the signature)
  local first, last = require("crease.ranges").fold(0, vim.api.nvim_get_current_win(), 0, 3)
  assert(
    first == 1 and last == 4 and require("crease.window.folds").close_exact(first, last),
    "no fold of the signature"
  )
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
    (caret.cell_at(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), 1)),
  }, { 1, 1 })
  put(1, "func h(")
  -- a change Vim refuses leaves the fold closed, and is said as Vim says
  -- it: on a fold line and off one
  --- What Vim says of an x it refuses: its error, as the message words it.
  local function refused()
    local ok, err = pcall(vim.api.nvim_exec2, [[lua require("crease.caret").edit("x")]], { output = true })
    return ok and "" or (tostring(err):gsub("^.-Vim%(lua%):", ""))
  end
  from(4, 8)
  vim.cmd("normal! m'")
  vim.bo.modifiable = false
  local on_fold = refused()
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 5, 1 })
  local off_fold = refused()
  vim.bo.modifiable = true
  local refusal = "E21: Cannot make changes, 'modifiable' is off"
  check("x where nothing may be changed, on a fold and off one: Vim's error as Vim words it", {
    on_fold,
    off_fold,
    line4(),
    vim.fn.getline(5),
  }, { refusal, refusal, signature, "\treturn a" })
  from(4, 8)
  vim.bo.modifiable = false
  refused()
  vim.bo.modifiable = true
  check("and the fold it was refused on is closed still", vim.fn.foldclosed(1), 1)
  press("x")
  check("the edits are what `.` repeats", vim.go.operatorfunc, "v:lua.require'crease.caret'.again")
  fresh()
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
  -- With 'wrap' on, which is Vim's own value, Vim scrolls no line sideways
  -- and cuts a fold line off at the window's edge. The fold line is drawn
  -- from further along while the caret is beyond the edge: read off the
  -- screen, on a fold line of 168 columns in a window of 80 with a `Q` at
  -- its 163rd.
  put(4, ") (int, error, " .. ("y"):rep(135) .. "Q" .. ("y"):rep(14) .. ") {")
  local function shift()
    local record = caret.state(vim.api.nvim_get_current_win())
    return record and record.shift
  end
  --- The character the screen shows in a column (from 0) of the fold's row.
  local function shown(col)
    vim.cmd("redraw")
    local info = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1]
    return vim.fn.screenstring(vim.fn.screenpos(0, 1, 1).row, info.wincol + info.textoff + col)
  end
  from(4, 150)
  check("with 'wrap' on, a caret beyond the window's edge: the fold line is drawn from where it comes into view", {
    vim.wo.wrap,
    vim.api.nvim_win_get_width(0),
    vim.fn.winsaveview().leftcol,
    shift(),
    shown(79),
    shown(78),
    shown(0),
  }, { true, 80, 0, 83, "Q", "y", "y" })
  press("3h")
  check("steps back that stay in view leave the line where it is", { cursor(), shift(), shown(79), shown(76) }, {
    "4:147",
    83,
    "Q",
    "y",
  })
  press("^")
  check("back at its start, the fold line is drawn from its start", { cursor(), shift(), shown(0), shown(3) }, {
    "1:0",
    0,
    "f",
    "c",
  })
  from(4, 150)
  vim.cmd("normal! j")
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  check("the cursor off the fold: its line is drawn from its start again", { shift(), shown(0), shown(79) }, {
    nil,
    "f",
    "y",
  })
  vim.cmd("normal! k")
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  check("and back onto it by a line move: the caret at the column kept, the line drawn from there", {
    cursor(),
    shift(),
    shown(79),
  }, { "4:150", 83, "Q" })
  -- a character two columns wide cut in half by the place the line is
  -- drawn from is drawn `<`, as Vim draws one at a scrolled window's edge
  put(4, ") (int, e, " .. ("\230\151\165"):rep(60) .. "  x) {")
  from(4, 193)
  check("a wide character cut by the left edge of a fold line drawn from further along", {
    vim.fn.getline(4):sub(194, 194),
    shift() % 2,
    shown(0),
    shown(79),
  }, { "x", 0, "<", "x" })
  put(4, ") (int, error, " .. ("y"):rep(135) .. "Q" .. ("y"):rep(14) .. ") {")
  -- the window's own columns (a number column) and 'sidescrolloff' count
  -- as they do for a line Vim scrolls
  vim.wo.number = true
  from(4, 150)
  local textoff = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].textoff
  check("with a number column: the fold line's part of the window is that much narrower", {
    textoff > 0,
    shift() - 83,
    shown(79 - textoff),
  }, { true, textoff, "Q" })
  vim.wo.number = false
  vim.wo.sidescrolloff = 5
  from(4, 150)
  check("with 'sidescrolloff' 5: five columns are kept in view beyond the caret", { shift(), shown(74) }, { 88, "Q" })
  vim.wo.sidescrolloff = 0
  -- A window that floats at the cursor (a hover, a diagnostic's) is made
  -- where Vim has the cursor, which on a closed fold is the fold line's
  -- first column: it is moved along the line to the caret. Where it is
  -- then, in the window it floats over: its row and column (from 0).
  local function placed(float)
    local made = vim.api.nvim_win_get_config(float)
    vim.api.nvim_win_close(float, true)
    return { made.row, made.col }
  end
  --- A window as Neovim's hover makes one.
  local function hover(opts)
    local _, float = vim.lsp.util.open_floating_preview({ "text" }, "markdown", opts or {})
    return placed(float)
  end
  --- A window of five columns, floating as `where` says.
  local function float(where)
    local made = vim.tbl_extend("force", { width = 5, height = 1 }, where)
    return placed(vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, made))
  end
  local long = vim.fn.getline(4)
  from(1, 0) -- (from its start: the line is drawn from the column a caret before this one kept)
  from(4, 150)
  check(
    "a hover on a caret at the window's 80th column, the fold line drawn from further along: under the caret",
    { shift(), hover(), caret.offset() },
    { 83, { 1, 79 }, 79 }
  )
  vim.wo.number = true
  from(1, 0)
  from(4, 150)
  textoff = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].textoff
  check(
    "with a number column: under the caret, which is that much nearer Vim's cursor",
    { textoff > 0, hover(), caret.offset() + textoff },
    { true, { 1, 79 }, 79 }
  )
  vim.wo.number = false
  vim.wo.wrap = false
  from(1, 0)
  from(4, 150)
  check(
    "with 'wrap' off, the window scrolled sideways for the caret: under the caret",
    { vim.fn.winsaveview().leftcol, hover(), caret.offset() },
    { 83, { 1, 79 }, 79 }
  )
  from(1, 0)
  vim.wo.wrap = true
  put(4, ") (int, error) {")
  from(4, 8)
  check(
    "a hover on the `e` of `error`, the fold line's 21st cell: under it",
    { hover(), caret.offset() },
    { { 1, 20 }, 20 }
  )
  check(
    "other floating windows, the caret there: one that opens upwards from the cursor and one that opens leftwards from the column after it are moved; one two rows under it, one placed in the window, one in the editor and one at a place of the text are not",
    {
      float({ relative = "cursor", anchor = "SW", row = 0, col = 0 }),
      float({ relative = "cursor", anchor = "NE", row = 1, col = 1 }),
      -- (as a window is that was given a distance of one column; and one
      -- over the cursor's own cell)
      float({ relative = "cursor", row = 1, col = 1 }),
      float({ relative = "cursor", row = 1, col = 2 }),
      float({ relative = "cursor", row = 0, col = 0 }),
      float({ relative = "cursor", row = 2, col = 0 }),
      float({ relative = "win", win = 0, row = 1, col = 10 }),
      float({ relative = "editor", row = 1, col = 0 }),
      float({ relative = "win", win = 0, bufpos = { 0, 0 }, row = 1, col = 0 })[2],
    },
    { { 0, 20 }, { 1, 21 }, { 1, 1 }, { 1, 2 }, { 0, 0 }, { 2, 0 }, { 1, 10 }, { 1, 0 }, 0 }
  )
  local marks = vim.api.nvim_create_namespace("crease_test_diagnostic")
  vim.diagnostic.set(marks, 0, { { lnum = 3, col = 8, end_col = 13, message = "no such type" } })
  from(4, 8)
  textoff = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].textoff
  local _, told = vim.diagnostic.open_float({ scope = "cursor" })
  check("a diagnostic's window, asked for at the cursor: under the caret", { told ~= nil, told and placed(told) }, {
    true,
    { 1, textoff + 20 },
  })
  vim.diagnostic.reset(marks, 0)
  from(1, 0)
  check(
    "a hover on the fold line's first cell, where Vim's cursor is: where it was made",
    { hover(), caret.offset() },
    {
      { 1, 0 },
      0,
    }
  )
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 4, 8 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  check("on an open line there is no caret: a hover is at the cursor, and the caret is no column from it", {
    hover(),
    caret.offset(),
  }, { { 4, 8 }, 0 })
  crease.setup({ caret = { floats = false } })
  from(4, 8)
  check(
    "`floats` off: a hover is where Vim has the cursor; given the caret's distance by who asks for it, under the caret",
    { hover(), caret.offset(), hover({ offset_x = caret.offset() }) },
    { { 1, 0 }, 20, { 1, 20 } }
  )
  crease.setup()
  from(4, 8)
  check(
    "`floats` on, and the distance given as well: under the caret, not twice as far",
    hover({ offset_x = caret.offset() }),
    {
      1,
      20,
    }
  )
  from(1, 1)
  check("the same one column from Vim's cursor: one column, with the distance given and without", {
    caret.offset(),
    hover({ offset_x = caret.offset() }),
    hover(),
  }, { 1, { 1, 1 }, { 1, 1 } })
  put(4, long)
  -- the place a fold line is drawn from is that fold line's, in that window
  from(4, 150)
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 5, 1 })
  vim.cmd("normal! zc")
  caret.refresh()
  check("the caret put on another fold: that one's line is drawn from its start", {
    vim.fn.foldclosed(5) ~= 1 and vim.fn.foldclosed(5) ~= -1,
    shift(),
  }, { true, 0 })
  from(4, 150)
  vim.cmd("split")
  vim.cmd("redraw")
  -- (the new window has the same fold closed and no caret of its own yet)
  local first = vim.fn.win_getid(vim.fn.winnr("#"))
  local there = vim.fn.getwininfo(first)[1]
  check("a second window on the buffer: its fold line from the start, the first one's as it was", {
    shown(0),
    vim.fn.screenstring(vim.fn.screenpos(first, 1, 1).row, there.wincol + there.textoff + 79),
  }, { "f", "Q" })
  vim.cmd("close")
  vim.wo.wrap = false
  from(4, 150)
  local scrolled = vim.fn.winsaveview().leftcol
  check("with 'nowrap' the window is scrolled instead, and the caret keeps no place of its own to draw from", {
    shift(),
    scrolled > 0,
    shown(162 - scrolled),
  }, { nil, true, "Q" })
  vim.wo.wrap = true
  fresh()
  -- With the caret switched off, and in a window whose fold line is not
  -- the plugin's, there is no caret and the functions are Vim's own keys.
  local function bare()
    local win = vim.api.nvim_get_current_win()
    from(4, 8)
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
    press("l")
    local seen = { cursor(), caret.state(win) == nil, caret.hidden() == nil }
    local report = vim.o.report
    vim.o.report = 9999
    press("x")
    vim.o.report = report
    seen[#seen + 1] = vim.fn.line("$")
    vim.cmd("silent undo")
    -- (the fold Vim opens for an insert is not closed again after it, and
    -- none is opened for v)
    from(4, 8)
    press("i<Esc>")
    vim.api.nvim_exec_autocmds("SafeState", {})
    seen[#seen + 1] = vim.fn.foldclosed(1)
    from(4, 8)
    vim.keymap.set("n", "v", caret.visual)
    press("v")
    seen[#seen + 1] = vim.fn.foldclosed(1)
    press("<Esc>")
    vim.keymap.del("n", "v")
    return seen
  end
  -- (off, `hor` is back in 'foldopen': l opens the fold as the key itself
  -- does, and x then takes a character. On, `hor` is out of it for every
  -- window: the fold stays closed, and x takes it whole.)
  crease.setup({ caret = { enabled = false } })
  check("the caret switched off: l, x, an insert and v are Vim's own, and there is no caret", bare(), {
    "4:9",
    true,
    true,
    6,
    -1,
    1,
  })
  crease.setup()
  vim.wo.foldtext = "foldtext()"
  -- (`hor` is out of 'foldopen' for the caret, and is the user's still:
  -- where there is no caret a fold opens for l as it did before)
  check("a window whose fold line is not the plugin's: the same, by the user's own 'foldopen'", bare(), {
    "4:9",
    true,
    true,
    6,
    -1,
    1,
  })
  vim.wo.foldtext = require("crease.window.options").foldtext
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
  vim.cmd("silent bwipeout!")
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
  vim.cmd("silent bwipeout!")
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
  local record = caret.state(vim.api.nvim_get_current_win())
  check("and the caret is recorded there", record and (record.lnum .. ":" .. record.col), "4:9")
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
    -- (as typed: 'foldopen' acts on typed keys only)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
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
  -- (it is `hor` being out of 'foldopen' that keeps the fold closed under
  -- these keys: with it back, the same key opens the fold)
  vim.opt.foldopen:append("hor")
  from(1, 0)
  typed("fn")
  check("with `hor` back in 'foldopen', Vim's own f opens the fold", vim.fn.foldclosed(1), -1)
  vim.opt.foldopen:remove("hor")
  -- u is Vim's own too, and 'foldopen' has `undo`
  from(4, 8)
  press("x")
  -- (typed, and what it says of the change kept off the screen)
  vim.api.nvim_exec2([[call feedkeys("u", "xt")]], { output = true })
  check("u after an edit on a caret: the text is back, and the fold open", { line4(), vim.fn.foldclosed(1) }, {
    signature,
    -1,
  })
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
  vim.cmd("silent bwipeout!")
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
  -- a counted $ from another line arrives as a line move does: nothing
  -- opens, though the fold line ends inside its fold
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  press("2$")
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
  check("2$ from the line above a fold: the fold closed, the caret on its last character", on_it(), { 2, "2:3" })
  vim.cmd("silent bwipeout!")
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
  vim.cmd("silent bwipeout!")
  server.ranges = standin.ranges({ { 0, 2 }, { 1, 2 } })
  vim.fn.writefile({ "void f()", "{", "  x();", "}" }, "braced.sfx")
  vim.cmd.edit("braced.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
  vim.cmd("normal! zR")
  assert(require("crease.window.folds").close_exact(1, 4), "no fold of the function")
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
  vim.cmd("silent bwipeout!")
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
  -- (the cursor is said to have moved there, as it is in a session: the
  -- caret's record of the fold goes, and the arrival is by the column)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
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
  -- $ into a fold line that ends inside its fold, where what the fold
  -- hides begins with another closed fold: the outer one opens, and the
  -- caret is on the inner one's first character
  vim.cmd("silent bwipeout!")
  server.ranges = standin.ranges({ { 0, 3 }, { 1, 2 } })
  vim.fn.writefile({ "func a() {", "\tif x {", "\t\ty", "\t}", "}" }, "nested.sfx")
  vim.cmd.edit("nested.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
  vim.cmd("normal! zR")
  assert(require("crease.window.folds").close_exact(2, 4), "no fold of the if")
  assert(require("crease.window.folds").close_exact(1, 5), "no fold of the function")
  assert(vim.trim(vim.fn.foldtextresult(1)) == "func a() { ... }", vim.fn.foldtextresult(1))
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  caret.refresh()
  vim.cmd("normal! m'")
  caret.motion("$")
  local inner = caret.state(vim.api.nvim_get_current_win())
  check("$ into hidden text that begins with a closed fold: the caret on that fold's first character", {
    vim.fn.foldclosed(1),
    vim.fn.foldclosed(2),
    cursor(),
    inner and inner.start,
  }, { -1, 2, "2:1", 2 })

  -- `cross` is for the motions that jump, the word motions. A step and $
  -- open the fold they come to, whatever is said of crossing over.
  vim.cmd("silent bwipeout!")
  server.ranges = standin.ranges({ { 0, 2 }, { 3, 4 } })
  vim.cmd.edit("sig.sfx")
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(30)
  local function moved(lnum, col, key, cross)
    from(lnum, col)
    caret.motion(key, nil, cross)
    return at()
  end
  check("l onto the dots, and h back onto them, open the fold though told to cross over", {
    moved(1, 6, "l", true),
    moved(4, 0, "h", true),
  }, { { -1, "2:1" }, { -1, "3:6" } })
  check("w, b and e told to cross over go over the dots, also where they would have landed on them", {
    moved(1, 6, "w", true),
    moved(4, 0, "b", true),
    moved(1, 5, "e", true),
    moved(1, 6, "e", true),
    moved(1, 6, "w", nil),
  }, { { 1, "4:0" }, { 1, "1:6" }, { 1, "1:6" }, { 1, "4:0" }, { -1, "2:1" } })
  -- (a motion of the user's own that lands in the dots all the same: the
  -- next character drawn, and nothing opens)
  from(1, 6)
  caret.motion("w", function()
    vim.fn.search([[\s\{3}]], "W")
  end, true)
  check("a motion run by a function, told to cross over, that lands in the dots: the next character drawn", at(), {
    1,
    "4:0",
  })
  crease.setup({ caret = { cross = true } })
  check("and so with `caret.cross` on, for a key that does not say; l opens the fold all the same", {
    moved(1, 6, "w", nil),
    moved(1, 6, "l", nil),
  }, { { 1, "4:0" }, { -1, "2:1" } })
  crease.setup()
  -- a fold line that ends in its dots
  local function ending(key, cross, lnum, col)
    closed()
    vim.api.nvim_win_set_cursor(0, { lnum or 2, col or 0 })
    caret.refresh()
    caret.motion(key, nil, cross)
    return { vim.fn.foldclosed(2), cursor() }
  end
  check("on a line that ends in the fold: w told to cross over goes by to the line below, b comes back onto it", {
    ending("w", true, 2, 1),
    ending("b", true, 4, 0),
  }, { { 2, "4:0" }, { 2, "2:1" } })
  -- (b onto a fold line that ends in its dots after a word of several
  -- characters: the dots are no word to it, and it lands on that word's
  -- first character, as it would on the line with nothing folded)
  vim.fn.writefile({ "a", "\tbc de", "\tf", "g h" }, "words.txt")
  vim.cmd("silent bwipeout!")
  vim.cmd.edit("words.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  local ends_in_dots = vim.trim(vim.fn.foldtextresult(2))
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  caret.refresh()
  caret.motion("b", nil, true)
  check("b told to cross over, from below a fold line that ends in its dots: the first character of its last word", {
    ends_in_dots,
    vim.fn.foldclosed(2),
    cursor(),
  }, { "bc de ...", 2, "2:4" })
  -- (with a count, from the line below: the dots are no word on the way)
  vim.keymap.set("n", "b", function()
    caret.motion("b", nil, true)
  end)
  closed()
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  vim.api.nvim_feedkeys("2b", "x", false)
  vim.keymap.del("n", "b")
  vim.cmd("normal! m'")
  check("2b from the line below, told to cross over: two words back, the dots none of them", {
    vim.fn.foldclosed(2),
    cursor(),
  }, { 2, "1:0" })
  -- (and from the line above: the end of the second word on is beyond the
  -- fold, the dots no word between)
  vim.keymap.set("n", "e", function()
    caret.motion("e", nil, true)
  end)
  closed()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys("2e", "x", false)
  vim.keymap.del("n", "e")
  vim.cmd("normal! m'")
  check("2e from the line above, told to cross over: the end of the second word, beyond the fold", {
    vim.fn.foldclosed(2),
    cursor(),
  }, { 2, "4:0" })
  check("and $ and End open the fold, though told to cross over", {
    ending("$", true)[1],
    ending("<End>", true)[1],
  }, { -1, -1 })
  vim.cmd("silent bwipeout!")

  -- In a session of its own, with the keys typed: where there is no caret
  -- the functions are Vim's own keys, and 'foldopen' acts on typed keys
  -- only. Each key through its function does to a closed fold what the
  -- key itself does.
  local session = lib.child({
    init = [[
      vim.o.shiftwidth = 4
      require("crease").setup({ caret = { enabled = false } })
      local caret = require("crease.caret")
      Keys = { "h", "l", "<Left>", "<Right>", "<BS>", "<Space>", "$", "<End>", "^", "_", "0", "<Home>", "<Bar>" }
      vim.list_extend(Keys, { "w", "b", "e", "ge" })
      function Mapped(on)
        for _, key in ipairs(Keys) do
          if on then
            vim.keymap.set("n", key, function()
              caret.motion(key)
            end)
          else
            pcall(vim.keymap.del, "n", key)
          end
        end
        if on then
          vim.keymap.set("n", "x", function()
            caret.edit("x")
          end)
        else
          pcall(vim.keymap.del, "n", "x")
        end
      end
      function Fresh(col)
        vim.cmd("silent bwipeout!")
        vim.fn.writefile({ "top", "    abc def ghi", "    b", "end" }, "typed.txt")
        vim.cmd.edit("typed.txt")
        vim.cmd("normal! zR")
        vim.cmd("normal! 2Gzc")
        vim.api.nvim_win_set_cursor(0, { 2, col })
      end
      function Seen()
        local c = vim.api.nvim_win_get_cursor(0)
        return (vim.fn.foldclosed(2) == -1 and "open " or "closed ") .. c[1] .. ":" .. c[2]
      end
    ]],
  })
  --- What each key leaves of the closed fold, typed from the column given.
  local function each(col)
    local seen = {}
    for _, key in ipairs(session.lua("return Keys")) do
      session.lua("Fresh(...)", col)
      session.lua("vim.api.nvim_input(...)", key)
      session.lua("return 1") -- (answered when what was typed has been run)
      seen[#seen + 1] = key .. " " .. session.lua("return Seen()")
    end
    return seen
  end
  session.lua("Mapped(false)")
  local own = { each(8), each(0) }
  session.lua("Mapped(true)")
  local through = { each(8), each(0) }
  check("typed, the caret off: the keys themselves open a closed fold as 'foldopen' says (the ones that do)", {
    own[1][2],
    own[1][7],
    own[1][10],
    own[1][14],
    own[2][1],
    own[2][11],
  }, { "l open 2:9", "$ open 2:14", "_ closed 2:4", "w closed 4:0", "h closed 2:0", "0 open 2:0" })
  check("typed, the caret off: each key through its function leaves the fold as the key itself does", through, own)
  -- (and under an operator nothing is opened: to Vim's operators a closed
  -- fold is one thing)
  local function deleting()
    session.lua("Fresh(...)", 8)
    session.lua("vim.api.nvim_input('dl')")
    session.lua("return 1")
    return session.lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)")
  end
  session.lua("Mapped(false)")
  local whole = deleting()
  session.lua("Mapped(true)")
  session.lua([[vim.keymap.set("o", "l", function() require("crease.caret").motion("l") end)]])
  check("typed, the caret off: dl on a closed fold, l through its function: the fold goes, as with the key", {
    whole,
    deleting(),
  }, { { "top", "end" }, { "top", "end" } })
  session.lua([[vim.keymap.del("o", "l")]])
  -- A key that fails stops what was typed ahead, as the key itself does: a
  -- macro that goes on until `l` fails at the line's end stops there. With
  -- no caret, and with the caret on and the cursor on an open line.
  local function ahead()
    local left = {}
    local tries = { { 1, 2, "lx" }, { 1, 0, "hx" }, { 5, 2, "wx" }, { 5, 2, "ex" }, { 1, 0, "bx" }, { 1, 0, "gex" } }
    vim.list_extend(tries, { { 1, 0, "2bx" }, { 5, 2, "2ex" }, { 5, 2, "2$x" }, { 4, 0, "xiZ" }, { 1, 0, "lx" } })
    for _, try in ipairs(tries) do
      session.lua("Fresh(0)")
      -- (an empty line above the last, which stays the buffer's end)
      session.lua("vim.cmd('normal! zR'); vim.api.nvim_buf_set_lines(0, 3, 3, false, { '' })")
      session.lua("vim.api.nvim_win_set_cursor(0, { ... })", try[1], try[2])
      session.lua("vim.fn.setreg('q', ...)", try[3])
      session.lua("vim.api.nvim_input('@q<Esc>')")
      session.lua("return 1")
      left[#left + 1] = try[3] .. ": " .. session.lua("return vim.fn.getline(...)", try[1])
    end
    return left
  end
  session.lua("Mapped(false)")
  local stops = ahead()
  session.lua("Mapped(true)")
  local off = ahead()
  session.lua([[require("crease").setup()]])
  local on = ahead()
  session.lua([[require("crease").setup({ caret = { enabled = false } })]])
  -- (an x with nothing to take does not: Vim goes on)
  check("typed: a key that fails stops the macro it is in (steps, word motions and counts with nowhere to go)", stops, {
    "lx: top",
    "hx: top",
    "wx: end",
    "ex: end",
    "bx: top",
    "gex: top",
    "2bx: top",
    "2ex: end",
    "2$x: end",
    "xiZ: Z",
    "lx: tp", -- (and one that has somewhere to go goes on)
  })
  check("typed: and so does each through its function, with no caret and with the caret on", { off, on }, {
    stops,
    stops,
  })
  -- Vim's refusal stops what was typed ahead, also where vim.notify is not
  -- Neovim's own: off a fold and on a caret
  session.lua([[
    require("crease").setup()
    vim.notify = function() end
    Mapped(true)
    function Refused(lnum)
      Fresh(0)
      vim.api.nvim_win_set_cursor(0, { lnum, 0 })
      require("crease.caret").refresh()
      vim.bo.modifiable = false
      vim.fn.setreg("q", "xj")
    end
  ]])
  local stopped = {}
  for _, lnum in ipairs({ 1, 2 }) do
    session.lua("Refused(...)", lnum)
    session.lua("vim.api.nvim_input('3@q')")
    session.lua("return 1")
    stopped[#stopped + 1] = session.lua("return vim.fn.line('.')")
  end
  session.forget({ "^E21: Cannot make changes, 'modifiable' is off$" }) -- (the refusals asked for)
  check("typed: a macro stops at the x Vim refuses, off a fold and on a caret", stopped, { 1, 2 })
  session.stop()

  -- Typed, in a session of its own, with the keys as setup() maps them.
  local keyed = lib.child({
    init = [[
      vim.o.shiftwidth = 4
      require("crease").setup()
      function File(lines, close, lnum, col)
        vim.cmd("silent %bwipeout!")
        vim.fn.writefile(lines, "keyed.txt")
        vim.cmd.edit("keyed.txt")
        vim.cmd("normal! zR")
        vim.api.nvim_win_set_cursor(0, { close, 0 })
        vim.cmd("foldclose")
        vim.api.nvim_win_set_cursor(0, { lnum, col })
        vim.api.nvim_exec_autocmds("CursorMoved", {})
        vim.cmd("messages clear")
      end
      function Seen()
        local c = vim.api.nvim_win_get_cursor(0)
        local st = require("crease.caret").state(vim.api.nvim_get_current_win())
        local said = vim.trim(vim.fn.execute("messages"))
        return ("%d:%d %s cell %s%s"):format(c[1], c[2], vim.fn.foldclosed(c[1]) == -1 and "open" or "closed", st and st.cell or "-", said)
      end
    ]],
  })
  local function seen(setting, lines, close, lnum, col, keys)
    keyed.typed("<Esc>")
    keyed.lua("vim.cmd(...)", "set foldminlines& | " .. setting)
    keyed.lua("File(...)", lines, close, lnum, col)
    if type(keys) == "string" then
      keyed.typed(keys)
    else
      keyed.lua("require('crease.caret').motion(...)", keys[1])
    end
    return keyed.lua("return Seen()")
  end
  local single = { "top", "    alpha beta", "end" }
  check("typed: a closed fold of one line ('foldminlines' 0) is the caret's as any other", {
    seen("set foldminlines=0", single, 2, 2, 0, "w"),
    seen("set foldminlines=0", single, 2, 2, 0, "e"),
    seen("set foldminlines=0", single, 2, 2, 0, "3l"),
  }, { "2:4 closed cell 5", "2:8 closed cell 9", "2:3 closed cell 4" })
  -- a line of blanks is no text to stop at: a word motion over one onto a
  -- closed fold is the caret's, as over an empty line
  local below = { "top", "    a", "    b", "  ", "end" }
  local above = { "top", "  ", "    a", "    b", "end" }
  check("typed: over a line of blanks onto a closed fold a word motion is what the caret's function makes of it", {
    seen("", below, 2, 5, 0, "ge"),
    seen("", below, 2, 5, 0, "b"),
    seen("", above, 3, 1, 0, "w"),
    seen("", above, 3, 1, 2, "e"),
  }, {
    seen("", below, 2, 5, 0, { "ge" }),
    seen("", below, 2, 5, 0, { "b" }),
    seen("", above, 3, 1, 0, { "w" }),
    seen("", above, 3, 1, 2, { "e" }),
  })
  -- a window whose folds are not the plugin's: the keys are Vim's own, and
  -- open a closed fold as the user's 'foldopen' says, `hor` taken out of it
  -- for the caret or not
  local function foreign(keys)
    keyed.typed("<Esc>")
    keyed.lua([[
      vim.cmd("silent %bwipeout!")
      vim.fn.writefile({ "top", "one two", "three", "four", "end" }, "foreign.txt")
      vim.cmd.edit("foreign.txt")
      vim.cmd("setlocal foldmethod=manual foldtext=foldtext() | 2,4fold")
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      vim.cmd("messages clear")
    ]])
    keyed.typed(keys)
    return keyed.lua("return Seen()")
  end
  check("typed, in a window whose folds are not the plugin's: l, $ and 0 open a closed fold as Vim's do, w does not", {
    foreign("l"),
    foreign("$"),
    foreign("0"),
    foreign("w"),
  }, { "2:1 open cell -", "2:6 open cell -", "2:0 open cell -", "5:0 open cell -" })
  -- keys run from Lua and by :normal fail as the keys do
  local function run(lnum, col, command)
    keyed.typed("<Esc>")
    keyed.lua("File(...)", { "one two", "    a", "    b", "end", "", "tail" }, 2, lnum, col)
    -- (the command's own word too: what a mapping raised while it ran
    -- would be told there, and nowhere else)
    local ran = keyed.lua("return { pcall(vim.cmd, ...) }", command)
    local raised = ran[1] and "" or (" RAISED " .. tostring(ran[2]))
    return keyed.lua("return vim.fn.getline(...)", lnum)
      .. vim.trim(keyed.lua("return vim.fn.execute('messages')"))
      .. raised
  end
  check("a counted key that fails, run by :normal from Lua, stops what follows it and says nothing", {
    run(1, 6, "normal 3lx"),
    run(1, 0, "normal 2bx"),
    run(6, 3, "normal 2ex"),
    run(1, 0, "normal 3lx"),
  }, { "one two", "one two", "tail", "onetwo" })
  -- on a fold line too a key that cannot be carried out fails: a word
  -- motion at the buffer's start, a counted $ with no line below
  local function macro(lines, close, keys)
    keyed.typed("<Esc>")
    keyed.lua("File(...)", lines, close, close, 0)
    keyed.lua("vim.fn.setreg('q', ...)", keys)
    keyed.typed("@q")
    return keyed.lua("return vim.fn.getline(...)", close) .. vim.trim(keyed.lua("return vim.fn.execute('messages')"))
  end
  check("typed, on a fold line: a macro stops at a b with nowhere to go, and at a counted $ with no line below", {
    macro({ "    a", "    b", "end" }, 1, "bx"),
    macro({ "one", "    a", "    b" }, 2, "2$x"),
    macro({ "one", "    a", "    b" }, 2, "lx"),
  }, { "    a", "    a", "   a" }) -- (and a step that has somewhere to go goes on)
  -- a step with nowhere to go fails as well, as h does in a line's first
  -- column: at the fold line's first cell, with a count or without
  check("typed, on a fold line: a macro stops at a step with nowhere to go", {
    macro({ "one", "    a", "    b" }, 2, "hx"),
    macro({ "one", "    a", "    b" }, 2, "3hx"),
    macro({ "one", "    a", "    b" }, 2, "lhhx"),
    macro({ "one", "    a", "    b" }, 2, "0x"), -- (a key that is where it goes has not failed)
  }, { "    a", "    a", "    a", "   a" })
  -- a counted r with fewer characters than its count to replace fails as
  -- Vim's own does, and replaces none: what was typed after it is dropped.
  -- (One with enough goes on; and so does an X with nothing before it, as
  -- after Vim's.)
  check("typed, on a fold line: a macro stops at a counted r with too few characters to replace", {
    macro({ "one", "    a", "    b" }, 2, "9rZx"),
    keyed.lua("return vim.fn.foldclosed(2)"),
    macro({ "one", "    a", "    b" }, 2, "2rZx"),
    macro({ "one", "    a", "    b" }, 2, "Xx"),
  }, { "    a", 2, "Z  a", "   a" })
  -- (known limit: a count reaches the characters a fold line draws, and
  -- blanks at a line's end are not drawn. An r whose count goes into them
  -- is refused, where Vim's own replaces them; an x takes what is drawn,
  -- and leaves them.)
  check(
    "known limit: a counted r that reaches into the blanks a line ends in replaces none and fails; an x stops there",
    {
      macro({ "one", "    ab   ", "    b" }, 2, "7rZx"),
      macro({ "one", "    ab   ", "    b" }, 2, "9x"),
    },
    { "    ab   ", "   " }
  )
  -- a window made narrower: a caret that was near its edge is in view
  -- still, the fold line drawn from where it would be had the caret gone
  -- there at that width
  local function narrowed(before)
    keyed.typed("<Esc>")
    keyed.lua("File(...)", { "top", "    call(" .. ("argument, "):rep(12) .. "last)", "    b" }, 2, 2, 0)
    keyed.lua("vim.cmd('silent only') vim.wo.wrap = false vim.cmd('vsplit') vim.cmd('vertical resize 70')")
    if before then
      keyed.typed(":vertical resize 24<CR>")
    end
    keyed.typed("40l")
    if not before then
      keyed.typed(":vertical resize 24<CR>")
    end
    keyed.typed("<Ignore>")
    local seen = keyed.lua([[
      local st = require("crease.caret").state(vim.api.nvim_get_current_win())
      return { vim.fn.winsaveview().leftcol, vim.api.nvim_win_get_width(0), st and st.cell or "no caret", vim.fn.getcurpos()[5] }
    ]])
    keyed.lua("vim.cmd('silent only')")
    return seen
  end
  -- (and the column a later j or k heads for is left as it was)
  keyed.typed("<Esc>")
  keyed.lua("File(...)", { "top", "    call(" .. ("argument, "):rep(12) .. "last)", "    b" }, 2, 2, 0)
  keyed.lua("vim.cmd('silent only') vim.wo.wrap = false vim.cmd('vsplit') vim.cmd('vertical resize 70')")
  keyed.typed("40l")
  keyed.lua("local c = vim.fn.getcurpos() vim.fn.cursor({ c[2], c[3], 0, 78 })")
  keyed.typed(":vertical resize 24<CR>")
  keyed.typed("<Ignore>")
  check("typed: a window made narrower leaves the column the cursor heads for as it was", {
    keyed.lua("return vim.fn.winsaveview().leftcol > 0"),
    keyed.lua("return vim.fn.getcurpos()[5]"),
  }, { true, 78 })
  keyed.lua("vim.cmd('silent only')")
  -- (the line's end as well, which is Vim's largest number: one more
  -- is no number to it. Under 'wrap' too, where no window scrolls
  -- sideways and the fold line is drawn from a column of the caret's.)
  local function to_the_end(wrap)
    keyed.typed("<Esc>")
    keyed.lua("File(...)", { "top", "    call(" .. ("argument, "):rep(12) .. "last)", "    b" }, 2, 2, 0)
    keyed.lua("vim.cmd('silent only') vim.wo.wrap = ... vim.cmd('vsplit') vim.cmd('vertical resize 70')", wrap)
    keyed.typed("40l")
    keyed.lua("vim.fn.winrestview({ curswant = vim.v.maxcol })")
    keyed.typed(":vertical resize 24<CR>")
    keyed.typed("<Ignore>")
    local st = keyed.lua([[
      local st = require("crease.caret").state(vim.api.nvim_get_current_win())
      return { st and st.cell ~= nil, vim.fn.winsaveview().curswant == vim.v.maxcol }
    ]])
    keyed.lua("vim.cmd('silent only')")
    return st
  end
  check("typed: and where it heads for the line's end, it does so still, with 'wrap' off and on", {
    to_the_end(false),
    to_the_end(true),
  }, { { true, true }, { true, true } })
  keyed.lua("vim.cmd('silent only')")
  local at_that_width = narrowed(true)
  check("typed: a window made narrower shows its caret still, as if it had gone there at that width", {
    at_that_width[1] > 0,
    narrowed(false),
  }, { true, at_that_width })
  -- 'langmap': a key typed for another is that key to the caret as well
  keyed.typed("<Esc>")
  keyed.lua("File(...)", { "one", "    a b c", "    b" }, 2, 2, 0)
  keyed.lua("vim.o.langmap = 'ql,Qh'")
  keyed.typed("qq")
  local by_langmap = keyed.lua("return Seen()")
  keyed.typed("Q")
  check("typed: with 'langmap', the keys that stand for l and h step along the fold line", {
    by_langmap,
    keyed.lua("return Seen()"),
  }, { "2:2 closed cell 3", "2:1 closed cell 2" })
  keyed.lua("vim.o.langmap = ''")
  -- 'selectmode': the caret's v where v starts Select mode
  keyed.typed("<Esc>")
  keyed.lua("File(...)", { "one", "    a b c", "    b" }, 2, 2, 0)
  keyed.lua("vim.o.selectmode = 'cmd'")
  keyed.typed("v")
  local selecting = { keyed.lua("return vim.api.nvim_get_mode().mode"), keyed.lua("return vim.fn.foldclosed(2)") }
  keyed.typed("<Esc>")
  keyed.typed("<Ignore>")
  check("typed: with 'selectmode' the caret's v opens the fold for Select mode, and it is closed again after", {
    selecting,
    keyed.lua("return Seen()"),
  }, { { "s", -1 }, "2:0 closed cell 1" })
  keyed.lua("vim.o.selectmode = ''")
  -- there too an edit is Vim's own: an x on a closed fold takes the fold
  foreign("x")
  check("typed, in a window whose folds are not the plugin's: x on a closed fold is Vim's own", {
    keyed.lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)"),
  }, { { "top", "end" } })
  -- 'foldopen' as the user has it: with `all` it holds `hor` too, and
  -- with `hor` taken out by the user nothing is opened. (The caret is
  -- switched off first, so that it gives `hor` back and takes none.)
  local function with(foldopen)
    keyed.lua(
      [[
        require("crease").setup({ caret = { enabled = false } })
        vim.cmd(...)
        require("crease").setup()
      ]],
      foldopen
    )
    local there = foreign("l")
    keyed.lua([[vim.cmd("set foldopen&"); require("crease").setup()]])
    return there
  end
  check("typed, in such a window: l opens the fold under 'foldopen' all, and leaves it under one without hor", {
    with("set foldopen=all"),
    with("set foldopen-=hor"),
  }, { "2:1 open cell -", "2:1 closed cell -" })
  -- a motion of the user's own after a key of Vim's that failed is not
  -- failed for it
  keyed.typed("<Esc>")
  keyed.lua("File(...)", { "one two", "    a", "    b", "end", "", "tail" }, 2, 1, 0)
  keyed.lua([[
    vim.keymap.set("n", "Q", function()
      require("crease.caret").motion("w", function()
        vim.cmd("normal! w")
      end)
    end)
    vim.fn.setreg("q", "Qx")
  ]])
  keyed.typed("2b")
  keyed.typed("@q")
  check("typed: after a counted b that failed, a motion run by a function of the user's is carried out", {
    keyed.lua("return vim.fn.getline(1)"),
  }, { "one wo" })
  keyed.lua([[vim.keymap.del("n", "Q")]])
  -- after the one command of Insert mode's CTRL-O nothing is handed on:
  -- there the key would be Insert mode's own (with 'allowrevins' it
  -- turns the typing round)
  keyed.typed("<Esc>")
  keyed.lua("File(...)", { "one two", "    a", "    b", "end", "", "tail" }, 2, 1, 0)
  keyed.lua("vim.cmd('set allowrevins')")
  keyed.typed("i<C-o>2bZ<Esc>")
  check("typed: a counted key that fails after Insert mode's CTRL-O leaves Insert mode as it was", {
    keyed.lua("return vim.o.revins"),
    keyed.lua("return vim.fn.getline(1)"),
  }, { false, "Zone two" })
  keyed.lua("vim.cmd('set noallowrevins norevins')")
  -- A key draws the fold line the caret is on, or was on, and not the
  -- window: the fold lines Vim asks for after each key, by their first
  -- lines. Below a fold line it draws, Vim draws every closed fold that
  -- follows with no open line between: three of the folds here touch (a
  -- server's: by indentation none do), and the fourth, past an open
  -- line, is never drawn for a key on those three.
  keyed.typed("<Esc>")
  keyed.lua(
    [[
      vim.cmd("silent %bwipeout!")
      local lines = { "top", "    a1", "    b1", "    a2", "    b2", "    a3", "    b3", "mid one", "    a4", "    b4", "end" }
      vim.fn.writefile(lines, "drawn.txt")
      vim.cmd.edit("drawn.txt")
      local standin = dofile(...)
      local server = standin.new()
      server.ranges = standin.ranges({ { 1, 2 }, { 3, 4 }, { 5, 6 }, { 8, 9 } })
      server.attach(0)
      local buf = vim.api.nvim_get_current_buf()
      vim.wait(2000, function()
        return require("crease.ranges").has(buf)
      end, 5)
      vim.cmd("normal! zM")
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      vim.api.nvim_exec_autocmds("CursorMoved", {})
      local crease = require("crease")
      Fold_text, Drawn = crease.foldtext, {}
      crease.foldtext = function(...)
        Drawn[#Drawn + 1] = vim.v.foldstart
        return Fold_text(...)
      end
    ]],
    here .. "/helpers/server.lua"
  )
  local closed = keyed.lua([[
    local closed = {}
    for l = 1, 11 do
      closed[l] = vim.fn.foldclosed(l) .. ":" .. vim.fn.foldclosedend(l)
    end
    return table.concat(closed, " ")
  ]])
  check(
    "the file for it: three closed folds that touch, an open line, a fourth",
    closed,
    "-1:-1 2:3 2:3 4:5 4:5 6:7 6:7 -1:-1 9:10 9:10 -1:-1"
  )
  local function drawn(keys)
    keyed.lua("vim.cmd.redraw() Drawn = {}")
    keyed.typed(keys)
    keyed.lua("vim.cmd.redraw()")
    local lines = keyed.lua("return Drawn")
    table.sort(lines)
    return table.concat(lines, " ") .. " at " .. keyed.lua("return Seen()")
  end
  local keys = { "l", "w", "j", "l", "j", "j", "x", "j", "h", "k" }
  local was = {}
  for i, key in ipairs(keys) do
    was[i] = drawn(key)
  end
  check(
    "typed: a key draws the caret's fold line, the one it left and the closed folds touching below, no other",
    was,
    {
      "2 4 6 at 2:1 closed cell 2",
      "2 4 6 at 2:4 closed cell 5",
      "2 4 4 6 6 at 4:4 closed cell 5", -- (the one left with what touches it, then the one arrived on with its own)
      "4 6 at 4:5 closed cell 6",
      "4 6 6 at 6:5 closed cell 6",
      "6 at 8:5 open cell -",
      " at 8:5 open cell -",
      "9 at 9:5 closed cell 6",
      "9 at 9:4 closed cell 5",
      "9 at 8:4 open cell -",
    }
  )
  keyed.lua("require('crease').foldtext = Fold_text")
  keyed.stop()
end)
