-- A search does not unfold what it passes through: a match inside a
-- closed fold opens it for the visit only. On a file folded by
-- indentation, through the keys of the fixture.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

lib.run(function(t)
  local check = t.check
  require("crease").setup()
  dofile(here .. "/remapped.lua")()
  vim.o.shiftwidth = 4 -- (the file's indent; Vim's own value is 8, and nothing would fold)
  vim.fn.writefile({
    "block one",
    "    one line 1",
    "        one deep 1",
    "        one deep 2",
    "    one line 2",
    "block two",
    "    two line 1",
    "    two line 2",
    "block three",
    "    three line 1",
    "    three line 2",
  }, "search.txt")
  vim.cmd.edit("search.txt")
  --- Keys as typed, and what a search says of itself kept off the screen.
  local feeding
  function _G.crease_test_feed()
    vim.api.nvim_feedkeys(feeding, "x", false)
  end
  local function key(k)
    feeding = vim.api.nvim_replace_termcodes(k, true, false, true)
    vim.api.nvim_exec2("lua crease_test_feed()", { output = true })
  end
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  key(",d") -- the inner block, then the outer around it
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  key(",d")
  vim.api.nvim_win_set_cursor(0, { 10, 0 })
  key(",d")
  check("indent folds closed (outer hides inner)", vim.fn.foldclosed(2) .. " " .. vim.fn.foldclosed(10), "2 10")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("/2$<CR>") -- matches: one deep 2, one line 2, two line 2, three line 2
  -- (as in a session: the cursor is said to have moved before anything
  -- put off till later is run. The caret, which is on, listens too.)
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  vim.wait(200, function()
    return vim.fn.foldclosed(4) == -1
  end, 10)
  check("cursor on the match inside the nested fold", vim.api.nvim_win_get_cursor(0)[1], 4)
  check("both levels open for the visit", vim.fn.foldclosed(4) .. " " .. vim.fn.foldclosed(2), "-1 -1")
  check("the fold it passed over stays closed", vim.fn.foldclosed(10), 10)
  -- a save during the visit still records the fold as closed
  require("crease.persist").save(0, vim.api.nvim_get_current_win())
  local path = vim.uv.cwd() .. "/search.txt"
  local state = vim.fn.stdpath("state") .. "/crease/" .. path:gsub("[/\\:]", "%%") .. ".json"
  local saved = vim.fn.filereadable(state) == 1 and table.concat(vim.fn.readfile(state), "") or ""
  check("saving mid-visit keeps the visited fold", saved:find('"start":2', 1, true) ~= nil, true)
  key("n") -- `one line 2`: still inside the outer fold
  check("a match in the same fold keeps it open", vim.fn.foldclosed(5), -1)
  check("the fold inside it, which the cursor has left, is closed again", vim.fn.foldclosed(3), 3)
  vim.cmd("normal! k") -- (onto that closed fold: its first line)
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("a move of the cursor within the visited fold keeps it open", { vim.fn.line("."), vim.fn.foldclosed(2) }, {
    3,
    -1,
  })
  vim.cmd("normal! j")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  key("n") -- `two line 2`, outside any fold
  check("n moves on", vim.api.nvim_win_get_cursor(0)[1], 8)
  check("the fold left behind closes again", vim.fn.foldclosed(2), 2)
  vim.cmd("normal! 2Gzo")
  check("its inner fold is closed again too", vim.fn.foldclosed(3), 3)
  vim.cmd("normal! 2Gzc8G")
  key("n") -- `three line 2`, inside the last fold
  check("n into a fold opens it", vim.fn.foldclosed(11), -1)
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {}) -- fed keys do not reach the loop that fires it
  check("leaving closes it again", vim.fn.foldclosed(10), 10)
  key("G")
  key("n") -- wraps to `one deep 2`
  vim.cmd("normal! A!") -- an edit inside the visited fold
  local counted = #require("crease.search").visiting(vim.api.nvim_get_current_win())
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("an edited fold stays open", vim.fn.foldclosed(4), -1)
  check("and from the edit on it no longer counts as closed", counted, 0)
  check("'foldopen' no longer opens on search", vim.opt.foldopen:get().search, nil)

  -- n and N go the way of the last search, as Vim's own do
  local search = require("crease.search")
  local function line()
    return vim.fn.line(".")
  end
  local function fresh()
    vim.cmd("silent! bwipeout!")
    vim.fn.writefile({ "a 1", "    b 2", "    c 2", "d 1", "    e 2", "    f 2", "g 1" }, "way.txt")
    vim.cmd.edit("way.txt")
    vim.cmd("normal! zR")
    vim.cmd("normal! 5Gzc")
    assert(vim.fn.foldclosedend(5) == 6, "no fold of the lines 5..6")
  end
  fresh()
  vim.api.nvim_win_set_cursor(0, { 7, 0 })
  key("?2$<CR>")
  vim.wait(200, function()
    return vim.fn.foldclosed(6) == -1
  end, 10)
  local way = { line() }
  check("? is followed as / is: the fold its match is in opens", vim.fn.foldclosed(6), -1)
  key("n")
  way[2] = line()
  key("n")
  way[3] = line()
  check("after ?, n goes on backwards, as Vim's own", way, { 6, 5, 3 })
  check("and the fold it left is closed again", vim.fn.foldclosed(5), 5)
  vim.cmd("normal! m'")
  vim.api.nvim_exec2([[lua require("crease.search").motion("N")]], { output = true })
  check("and N forwards, into the fold again, which opens", { line(), vim.fn.foldclosed(5) }, { 5, -1 })

  -- the count typed goes with the key
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("3n")
  check("3n: the third match, in the fold, which opens", { line(), vim.fn.foldclosed(5) }, { 5, -1 })
  -- a search that finds nothing visits nothing: the fold the cursor is on
  -- stays closed
  fresh()
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  pcall(key, "/zzz<CR>")
  vim.wait(100, function()
    return vim.fn.foldclosed(5) == -1
  end, 10)
  check("a search that finds nothing, from a closed fold: the fold stays closed", vim.fn.foldclosed(5), 5)

  -- a pattern that is not found is said as Vim says it
  local said = {}
  local notify = vim.notify
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.notify = function(msg, level)
    said[#said + 1] = { msg, level }
  end
  vim.fn.setreg("/", "zzz")
  key("n")
  vim.notify = notify
  check("a pattern that is not found: Vim's error, as Vim words it", said, {
    { "E486: Pattern not found: zzz", vim.log.levels.ERROR },
  })

  -- A visit outlives the server's first answer: the folds are built anew
  -- then, and what counts as closed is closed again, the visited fold with
  -- it. It is opened again under the cursor.
  local standin = dofile(here .. "/server.lua")
  local server = standin.new()
  server.ranges = standin.ranges({ { 1, 4 }, { 2, 3 }, { 9, 10 } })
  server.held = true
  vim.filetype.add({ extension = { sfx = "standinft" } })
  server.enable({ "standinft" })
  vim.cmd("silent! bwipeout!")
  vim.fn.writefile(vim.fn.readfile("search.txt"), "visit.sfx")
  vim.cmd.edit("visit.sfx")
  vim.cmd("normal! zR")
  vim.cmd("normal! 3Gzc")
  vim.cmd("normal! 2Gzc")
  assert(vim.fn.foldclosedend(2) == 5 and not require("crease.ranges").has(0), "the file is not folded by indentation")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("/2$<CR>")
  vim.wait(200, function()
    return vim.fn.foldclosed(4) == -1
  end, 10)
  local before = { line(), vim.fn.foldclosed(4) }
  server.held = false
  server.release()
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(50)
  check("the server's first answer during a visit: the fold is open under the cursor still", {
    before,
    require("crease.ranges").has(0),
    line(),
    vim.fn.foldclosed(4),
  }, { { 4, -1 }, true, 4, -1 })
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  local left = { vim.fn.foldclosed(2) }
  vim.cmd("normal! 2Gzo")
  left[2] = vim.fn.foldclosed(3)
  check("and leaving closes it, and the fold inside it", left, { 2, 3 })
  vim.cmd("silent! bwipeout!")

  -- Two folds side by side inside one closed fold, a match in each: each
  -- is open while the cursor is in it, the one around them for as long as
  -- the cursor is in either, and all three are closed when it has left.
  vim.fn.writefile(
    { "top", "    a", "        a1", "        a2 x", "    b", "        b1", "        b2 x", "end" },
    "pair.txt"
  )
  vim.cmd.edit("pair.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 3Gzc")
  vim.cmd("normal! 6Gzc")
  vim.cmd("normal! 2Gzc")
  assert(vim.fn.foldclosedend(2) == 7, "no fold of the lines 2..7")
  local function inside()
    return { line(), vim.fn.foldclosed(2), vim.fn.foldclosed(3), vim.fn.foldclosed(6) }
  end
  vim.fn.setreg("/", "x$")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("n")
  check(
    "a match in the first of two folds inside a closed one: that one and the outer open",
    inside(),
    { 4, -1, -1, 6 }
  )
  key("n")
  check("n to the match in the second: the first is closed again, the second open, the outer open still", inside(), {
    7,
    -1,
    3,
    -1,
  })
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  local after = { vim.fn.foldclosed(2) }
  vim.cmd("normal! 2Gzo")
  after[2], after[3] = vim.fn.foldclosed(3), vim.fn.foldclosed(6)
  check("and the cursor gone from all three: all three closed", after, { 2, 3, 6 })
  vim.cmd("silent! bwipeout!")

  -- two windows on one file, a visit in each: each window's own
  fresh()
  vim.cmd("split")
  local lower = vim.fn.win_getid(vim.fn.winnr("#"))
  local upper = vim.api.nvim_get_current_win()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  vim.api.nvim_set_current_win(lower)
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  local function closed_in(win)
    return vim.api.nvim_win_call(win, function()
      return vim.fn.foldclosed(5)
    end)
  end
  check(
    "a visit in one window: open there, closed in the other window on the file, and kept while that window is left",
    {
      closed_in(upper),
      closed_in(lower),
      #search.visiting(upper),
    },
    { -1, 5, 1 }
  )
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  vim.cmd("normal! gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check(
    "a visit in the other, left: closed there, the first window's still open",
    { closed_in(lower), closed_in(upper) },
    {
      5,
      -1,
    }
  )
  vim.api.nvim_set_current_win(upper)
  vim.cmd("normal! gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("and the first window's left in its turn: closed", closed_in(upper), 5)
  vim.cmd("only")

  -- the file read again from disk during a visit: the text is another, the
  -- visit is over, and nothing is said
  fresh()
  vim.o.autoread = true
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  local lines = vim.fn.readfile("way.txt")
  lines[1] = "a 1 changed"
  vim.fn.writefile(lines, "way.txt")
  vim.uv.fs_utime("way.txt", os.time() + 10, os.time() + 10)
  vim.cmd("silent checktime")
  vim.wait(500, function()
    return vim.fn.getline(1) == "a 1 changed"
  end, 10)
  vim.cmd("normal! gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("a file read again during a visit: the visit is over, with no error", {
    vim.fn.getline(1),
    #search.visiting(vim.api.nvim_get_current_win()),
    vim.v.errmsg,
  }, { "a 1 changed", 0, "" })
  vim.cmd("silent! bwipeout!")

  -- The keys a stock user searches with, mapped as the help file says
  -- (the fixture has n, * and # on the same function).
  for _, lhs in ipairs({ "N", "g*", "g#" }) do
    vim.keymap.set("n", lhs, function()
      search.motion(lhs)
    end)
  end
  vim.keymap.set({ "n", "o" }, "gn", function()
    search.motion("gn")
  end)
  local function star()
    vim.cmd("silent! bwipeout!")
    vim.fn.writefile({
      "alpha one",
      "    beta alpha",
      "    gamma",
      "alpha two",
      "    delta",
      "    alpha three",
      "omega alphabet",
      "",
    }, "star.txt")
    vim.cmd.edit("star.txt")
    vim.cmd("normal! zR")
    vim.cmd("normal! 5Gzc")
    vim.cmd("normal! 2Gzc")
    assert(vim.fn.foldclosedend(2) == 3 and vim.fn.foldclosedend(5) == 6, "no folds of the indented lines")
  end
  local function at()
    local c = vim.api.nvim_win_get_cursor(0)
    return { c[1] .. ":" .. c[2], vim.fn.foldclosed(2), vim.fn.foldclosed(5) }
  end
  local function visited()
    return #search.visiting(vim.api.nvim_get_current_win())
  end
  star()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local stars = {}
  for _, keys in ipairs({ "*", "*", "*", "#", "2#" }) do
    key(keys)
    stars[#stars + 1] = at()
  end
  check("*, *, *, #, 2#: each fold is open while its match is the cursor's, and one passed over stays closed", stars, {
    { "2:9", -1, 5 },
    { "4:0", 2, 5 },
    { "6:4", 2, -1 },
    { "4:0", 2, 5 },
    { "1:0", 2, 5 },
  })
  key("N")
  local turned = { at() }
  key("n")
  turned[2] = at()
  check("after #, N goes forwards into the fold and n back out of it", turned, { { "2:9", -1, 5 }, { "1:0", 2, 5 } })
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  local parts = {}
  for _, keys in ipairs({ "g*", "g*" }) do
    key(keys)
    parts[#parts + 1] = at()
  end
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  for _, keys in ipairs({ "g#", "g#" }) do
    key(keys)
    parts[#parts + 1] = at()
  end
  check("g* twice, and g# twice from `alpha` again, which take a part of a word: followed the same", parts, {
    { "6:4", 2, -1 },
    { "7:6", 2, 5 },
    { "2:9", -1, 5 },
    { "1:0", 2, 5 },
  })
  -- what Vim says of a search that cannot go on is said as Vim says it
  local words = {}
  local notify_was = vim.notify
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.notify = function(msg, level)
    words[#words + 1] = { msg, level }
  end
  vim.o.wrapscan = false
  vim.fn.setreg("/", "alpha")
  vim.api.nvim_win_set_cursor(0, { 7, 6 })
  key("n")
  vim.o.wrapscan = true
  vim.api.nvim_win_set_cursor(0, { 8, 0 })
  key("*")
  vim.notify = notify_was
  check("n at the last match with 'nowrapscan', and * on an empty line: Vim's errors", words, {
    { "E385: Search hit BOTTOM without match for: alpha", vim.log.levels.ERROR },
    { "E348: No string under cursor", vim.log.levels.ERROR },
  })
  -- / in Visual mode is followed as in Normal mode
  star()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local selecting
  --- Keys that leave Visual mode on, what follows them in a session, and
  --- what is to be seen then: all inside the one call (an Ex command, as
  --- the one that keeps the screen clear is, ends Visual mode as it ends).
  local function selects(keys)
    feeding = vim.api.nvim_replace_termcodes(keys, true, false, true)
    function _G.crease_test_select()
      vim.api.nvim_feedkeys(feeding, "x", false)
      vim.api.nvim_exec_autocmds("CursorMoved", {})
      vim.wait(200, function()
        return vim.fn.foldclosed(2) == -1
      end, 10)
      selecting = { vim.api.nvim_get_mode().mode, at(), visited() }
    end
    vim.api.nvim_exec2("lua crease_test_select()", { output = true })
  end
  selects("v/gamma<CR>")
  key("<Esc>")
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("v, then / to a match in a closed fold: the fold opens for the selection, and closes when it is left", {
    selecting,
    at(),
  }, { { "v", { "3:4", -1, 5 }, 1 }, { "1:4", 2, 5 } })
  -- / as the motion of an operator moves nothing: no visit
  star()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("y/gamma<CR>")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  t.wait(50)
  check("y, then / to a match in a closed fold: Vim's own, the fold closed, nothing visited, nothing awaited", {
    at(),
    visited(),
    require("crease.folds").opening(vim.api.nvim_get_current_win()),
  }, { { "1:0", 2, 5 }, 0, false })
  -- gn, mapped the same way: the fold opens for the selection, and as the
  -- motion of an operator the match is changed and the fold left open,
  -- as Vim leaves it where `search` is in 'foldopen'
  star()
  vim.fn.setreg("/", "alpha")
  vim.api.nvim_win_set_cursor(0, { 1, 6 })
  selects("gn")
  local chosen = selecting
  key("<Esc>")
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("gn to a match in a closed fold: the fold opens for the selection, and closes when it is left", {
    chosen,
    at(),
  }, { { "v", { "2:13", -1, 5 }, 1 }, { "1:8", 2, 5 } })
  vim.api.nvim_win_set_cursor(0, { 1, 6 })
  key("dgn")
  check("dgn: the match is taken, not the fold, and the fold is left open", {
    vim.fn.getline(2),
    vim.fn.line("$"),
    vim.fn.foldclosed(2),
    visited(),
  }, { "    beta ", 8, -1, 0 })
  -- from a fold line with the caret on it
  local caret = require("crease.caret")
  local function with_caret(lnum, col)
    star()
    vim.api.nvim_win_set_cursor(0, { lnum, col })
    caret.refresh()
    assert(caret.state(vim.api.nvim_get_current_win()) ~= nil and caret.hidden() ~= nil, "no caret on the fold")
  end
  -- (Vim's own search goes on from the end of a closed fold the cursor is
  -- in: a match hidden in the caret's own fold is not the next one, and
  -- is come to only by going round the file)
  local from_caret = {}
  local tries = {
    { 5, 4, "alpha", "n" },
    { 5, 4, "alpha", "/alpha<CR>" },
    { 2, 4, "gamma", "n" },
    { 2, 4, "gamma", "/gamma<CR>" },
  }
  for _, try in ipairs(tries) do
    with_caret(try[1], try[2])
    vim.fn.setreg("/", try[3])
    key(try[4])
    vim.api.nvim_exec_autocmds("CursorMoved", {})
    t.wait(50)
    from_caret[#from_caret + 1] = { at(), caret.state(vim.api.nvim_get_current_win()) == nil, caret.hidden() == nil }
  end
  check(
    "n and / from a caret, past its fold or round the file into it: the caret is gone, the cursor shown",
    from_caret,
    {
      { { "7:6", 2, 5 }, true, true },
      { { "7:6", 2, 5 }, true, true },
      { { "3:4", -1, 5 }, true, true },
      { { "3:4", -1, 5 }, true, true },
    }
  )
  -- a match on a closed fold's own first line opens the fold too
  star()
  vim.fn.setreg("/", "beta")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("n")
  check("a match on a closed fold's first line: the fold opens for the visit", { at(), visited() }, {
    { "2:4", -1, 5 },
    1,
  })
  vim.cmd("silent! bwipeout!")
  for _, lhs in ipairs({ "N", "g*", "g#" }) do
    vim.keymap.del("n", lhs)
  end
  vim.keymap.del({ "n", "o" }, "gn")

  -- switched off: nothing of it is left, and the function is Vim's own key
  local function has_search()
    return vim.list_contains(vim.opt.foldopen:get(), "search")
  end
  local function listening()
    return #vim.api.nvim_get_autocmds({ group = "crease_search" })
  end
  check("switched on: `search` is out of 'foldopen', and the plugin listens", { has_search(), listening() > 0 }, {
    false,
    true,
  })
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  local visited = #search.visiting(vim.api.nvim_get_current_win())
  require("crease").setup({ search = { visit = false } })
  check("switched off in the middle of a visit: 'foldopen' has `search` back, nothing listens, no fold is visited", {
    visited,
    has_search(),
    listening(),
    require("crease.folds").visiting,
    #search.visiting(vim.api.nvim_get_current_win()),
  }, { 1, true, 0, nil, 0 })
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  check("and n into a closed fold is Vim's own: no visit", {
    line(),
    vim.fn.foldclosed(5),
    #search.visiting(vim.api.nvim_get_current_win()),
  }, { 5, 5, 0 })
  -- (given back only if it was taken)
  local foldopen = vim.o.foldopen
  vim.o.foldopen = "block,mark"
  require("crease").setup()
  require("crease").setup({ search = { visit = false } })
  check("a 'foldopen' that had no `search` gets none when the visit is switched off", vim.o.foldopen, "block,mark")
  vim.o.foldopen = foldopen
  require("crease").setup()
  check("switched on again", { has_search(), listening() > 0 }, { false, true })
end)
