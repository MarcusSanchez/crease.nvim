-- A search does not unfold what it passes through: a match inside a
-- closed fold opens it for the visit only. On a file folded by
-- indentation, through the keys of the fixture.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.run(function(t)
  local check = t.check
  require("crease").setup()
  dofile(here .. "/helpers/remapped.lua")()
  vim.o.shiftwidth = 4 -- (the file's indent; Vim's own value is 8, and nothing would fold)
  -- (the visit is what a search does where its matches are not
  -- highlighted: with 'hlsearch' on, the folds of every match are open
  -- while they are, tests/unfold.lua)
  vim.o.hlsearch = false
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
  --- What Vim says of keys that fail: its error, as the message words it.
  local function refused(k)
    local ok, err = pcall(key, k)
    return ok and "" or (tostring(err):gsub("^.-Vim%(lua%):", ""))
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
  check("'foldopen' no longer opens on search", vim.list_contains(vim.opt.foldopen:get(), "search"), false)

  -- n and N go the way of the last search, as Vim's own do
  local search = require("crease.search")
  local function line()
    return vim.fn.line(".")
  end
  local function fresh()
    vim.cmd("silent bwipeout!")
    vim.fn.writefile({ "a 1", "    b 2", "    c 2", "d 1", "    e 2", "    f 2", "g 1" }, "way.txt")
    vim.cmd.edit("way.txt")
    vim.cmd("normal! zR")
    vim.cmd("normal! 5Gzc")
    assert(vim.fn.foldclosedend(5) == 6, "no fold of the lines 5..6")
  end
  fresh()
  vim.api.nvim_win_set_cursor(0, { 7, 0 })
  -- (keys fed here are run with no turn of the event loop: what the
  -- searches above put off is run first, so that this one is followed by
  -- its own)
  t.wait(20)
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
  local nothing = refused("/zzz<CR>")
  vim.wait(100, function()
    return vim.fn.foldclosed(5) == -1
  end, 10)
  check("a search that finds nothing, from a closed fold: the fold stays closed", { nothing, vim.fn.foldclosed(5) }, {
    "E486: Pattern not found: zzz",
    5,
  })

  -- a pattern that is not found is said as Vim says it, whatever it holds
  vim.fn.setreg("/", "zzz")
  check("a pattern that is not found: Vim's error, as Vim words it", refused("n"), "E486: Pattern not found: zzz")
  vim.fn.setreg("/", "Vim(normal):x")
  check(
    "and a pattern that reads like the start of an error is said whole",
    refused("n"),
    "E486: Pattern not found: Vim(normal):x"
  )

  -- A visit outlives the server's first answer: the folds are built anew
  -- then, and what counts as closed is closed again, the visited fold with
  -- it. It is opened again under the cursor.
  local standin = dofile(here .. "/helpers/server.lua")
  local server = standin.new()
  server.ranges = standin.ranges({ { 1, 4 }, { 2, 3 }, { 9, 10 } })
  server.held = true
  vim.filetype.add({ extension = { sfx = "standinft" } })
  server.enable({ "standinft" })
  vim.cmd("silent bwipeout!")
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
  vim.cmd("silent bwipeout!")

  -- (The same where the answer has a fold over the cursor that the visit
  -- did not have open, the fold closed by hand with every level open, and
  -- at fold level 0: the match is in view, and the visited fold is closed
  -- when the cursor has left. Beside each the same file with no search.
  -- What the answer puts INSIDE the visited fold is open at the end, as
  -- Vim made it in a fold that was open then; with no search it is so
  -- at any level but 0, where it is closed with the fold round it.)
  local visited = server.ranges
  local function answered(name, search, closing)
    server.ranges = standin.ranges({ { 1, 4 }, { 2, 3 } })
    server.held = true
    vim.fn.writefile({ "a", "    b", "    c", "    d 2", "    e", "g" }, name)
    vim.cmd.edit(name)
    vim.cmd(closing)
    assert(
      vim.fn.foldclosedend(2) == 5 and not require("crease.ranges").has(0),
      "the file is not folded by indentation"
    )
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    if search then
      key("/d 2$<CR>")
      vim.wait(200, function()
        return vim.fn.foldclosed(4) == -1
      end, 10)
    end
    local seen = { line(), vim.fn.foldclosed(4) }
    server.held = false
    server.release()
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    t.wait(50)
    vim.list_extend(seen, { require("crease.ranges").has(0), line(), vim.fn.foldclosed(4) })
    key("gg")
    vim.api.nvim_exec_autocmds("CursorMoved", {})
    seen[#seen + 1] = vim.fn.foldclosed(2) .. ".." .. vim.fn.foldclosedend(2)
    vim.cmd("normal! 2Gzo")
    seen[#seen + 1] = vim.fn.foldclosed(4) .. ".." .. vim.fn.foldclosedend(4)
    vim.cmd("silent bwipeout!")
    return seen
  end
  check(
    "the first answer during a visit, a fold of it round the cursor: the match in view, the visited fold closed on leaving",
    {
      answered("plain9.sfx", false, "normal! zR2Gzc"),
      answered("level9.sfx", true, "normal! zR2Gzc"),
      answered("plain.sfx", false, "normal! zM"),
      answered("level.sfx", true, "normal! zM"),
    },
    {
      { 1, 2, true, 1, 2, "2..5", "-1..-1" },
      { 4, -1, true, 4, -1, "2..5", "-1..-1" },
      { 1, 2, true, 1, 2, "2..5", "3..4" },
      { 4, -1, true, 4, -1, "2..5", "-1..-1" },
    }
  )
  -- (where the answer's folds are of other lines than the folds the
  -- visit opened: the match stays in view)
  server.ranges = standin.ranges({ { 1, 7 }, { 3, 5 } })
  server.held = true
  vim.fn.writefile({
    "package x",
    "func f() {",
    "    a := 1",
    "    if a > 0 {",
    "        b := 2",
    "        target()",
    "    }",
    "    c := 3",
    "}",
    "end",
  }, "other.sfx")
  vim.cmd.edit("other.sfx")
  vim.cmd("normal! zM")
  assert(not require("crease.ranges").has(0), "the server has answered")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("/target<CR>")
  vim.wait(200, function()
    return vim.fn.foldclosed(6) == -1
  end, 10)
  local shown = { line(), vim.fn.foldclosed(6) }
  server.held = false
  server.release()
  vim.wait(2000, function()
    return require("crease.ranges").has(0)
  end, 5)
  t.wait(50)
  check("the first answer during a visit, its folds of other lines than the visit's: the match is in view still", {
    shown,
    require("crease.ranges").has(0),
    line(),
    vim.fn.foldclosed(6),
  }, { { 6, -1 }, true, 6, -1 })
  vim.cmd("silent bwipeout!")
  server.ranges = visited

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
  vim.cmd("silent bwipeout!")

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
  local over = #search.visiting(vim.api.nvim_get_current_win()) -- (at once: before the cursor has left)
  vim.cmd("normal! gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("a file read again during a visit: the visit is over, with no error", {
    vim.fn.getline(1),
    over,
    #search.visiting(vim.api.nvim_get_current_win()),
    vim.v.errmsg,
  }, { "a 1 changed", 0, 0, "" })
  -- and read again by hand, the text as it was
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  local visiting = #search.visiting(vim.api.nvim_get_current_win())
  vim.cmd("silent edit!")
  check("a file read again by hand during a visit: the visit is over", {
    visiting,
    #search.visiting(vim.api.nvim_get_current_win()),
  }, { 1, 0 })
  vim.cmd("silent bwipeout!")

  -- a write is no edit: the visit goes on across it, and the fold it has
  -- open is still saved as closed
  fresh()
  vim.cmd("normal! ggA!") -- (an edit elsewhere, before the visit: the buffer has something to write)
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  vim.cmd("silent write")
  local across = #search.visiting(vim.api.nvim_get_current_win())
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("a write during a visit is no edit: the fold counts as closed still, and closes when it is left", {
    across,
    vim.fn.foldclosed(5),
  }, { 1, 5 })

  -- a window split from one with a visit takes the visit with the open
  -- fold, in the tab page and in a new one
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  local halves = {}
  for _, how in ipairs({ "split", "tab split" }) do
    vim.cmd(how)
    local taken = #search.visiting(vim.api.nvim_get_current_win())
    vim.cmd("normal! gg")
    vim.api.nvim_exec_autocmds("CursorMoved", {})
    halves[#halves + 1] = { taken, vim.fn.foldclosed(5) }
    vim.cmd(how == "split" and "close" or "tabclose")
    halves[#halves + 1] = vim.fn.foldclosed(5) -- (the window it was split from: open still)
  end
  check("a window split from one with a visit: the fold closes there too when it is left there", halves, {
    { 1, 5 },
    -1,
    { 1, 5 },
    -1,
  })
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})

  -- a search that fails with the cursor on a closed fold opens nothing
  fresh()
  vim.fn.setreg("/", "zzz")
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  pcall(key, "n")
  check("n with no match, on a closed fold: the fold stays closed, and nothing is visited", {
    vim.fn.foldclosed(5),
    #search.visiting(vim.api.nvim_get_current_win()),
  }, { 5, 0 })

  -- a visited fold closed by hand is no longer of the visit: opened again,
  -- it stays open
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  key("n") -- (line 6: closing the fold moves the cursor, as a session says)
  vim.cmd("normal! zc")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  vim.cmd("normal! zo")
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check(
    "a visited fold closed by hand and opened again is no longer of the visit: it stays open",
    vim.fn.foldclosed(5),
    -1
  )

  -- and so are the folds of the visit inside one closed by hand
  vim.cmd("silent bwipeout!")
  vim.fn.writefile({ "a 1", "    b 2", "        c x", "        d 2", "    e 2", "f 1" }, "inside.txt")
  vim.cmd.edit("inside.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 3Gzc")
  vim.cmd("normal! 2Gzc")
  vim.fn.setreg("/", "x$")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("n") -- line 3: both folds opened
  local both = #search.visiting(vim.api.nvim_get_current_win())
  vim.cmd("2foldclose") -- the outer one, the cursor in the inner
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  vim.cmd("2foldopen")
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("the outer of two visited folds closed by hand and opened again: neither is of the visit any more", {
    both,
    vim.fn.foldclosed(2),
    vim.fn.foldclosed(3),
  }, { 2, -1, -1 })
  -- a visited fold closed by hand where that moves no cursor, and the
  -- folds built anew with nothing closed again: it is not opened
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n") -- line 5, the fold's first
  vim.cmd("foldclose") -- (by a command, which no key tells of)
  vim.api.nvim_exec_autocmds("User", { pattern = "CreaseFolded", data = { buf = vim.api.nvim_get_current_buf() } })
  check(
    "folds built anew with nothing closed again: a visited fold closed by hand is not opened",
    vim.fn.foldclosed(5),
    5
  )
  -- another file shown in the window: the visit is over, and no fold of
  -- that file is closed for it
  fresh()
  vim.fn.writefile(vim.fn.readfile("way.txt"), "way2.txt")
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  vim.cmd("silent edit way2.txt") -- (its folds are open, as a file's are when it is first shown)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("another file shown in the window during a visit: the visit is over, and no fold of that file is closed", {
    #search.visiting(vim.api.nvim_get_current_win()),
    vim.fn.foldclosed(5),
  }, { 0, -1 })
  vim.cmd("silent bwipeout!")
  -- a visit whose text was changed is not taken by a window split from its
  -- window: the fold stays open there too
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  vim.cmd("normal! A!")
  vim.cmd("split")
  vim.cmd("normal! gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  local parted = vim.fn.foldclosed(5)
  vim.cmd("close")
  check("a window split from one whose visit is over (the text changed): the fold stays open there", parted, -1)

  -- a buffer written anew is no change of a visited fold whose lines read
  -- as they did: by a filter, by a formatter that sets every line, by one
  -- edit of the whole text. The fold is closed when the cursor leaves it.
  -- Each: the fold as the search opened it, and once the cursor has left.
  local function visited(change)
    fresh()
    vim.fn.setreg("/", "2$")
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    key("n")
    local opened = vim.fn.foldclosed(5)
    change(vim.api.nvim_get_current_buf())
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", {})
    return { opened, vim.fn.foldclosed(5) }
  end
  check("a visited fold, the buffer written anew with its text as it was: closed when the cursor leaves it", {
    visited(function()
      vim.cmd("silent %!cat")
    end),
    visited(function(buf)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    end),
    visited(function(buf)
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      local whole = { start = { line = 0, character = 0 }, ["end"] = { line = #lines, character = 0 } }
      vim.lsp.util.apply_text_edits({ { range = whole, newText = table.concat(lines, "\n") .. "\n" } }, buf, "utf-8")
    end),
  }, { { -1, 5 }, { -1, 5 }, { -1, 5 } })
  check("written anew with a line of the visited fold changed: it stays open; a line changed elsewhere: closed", {
    visited(function(buf)
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      lines[6] = "    f 2, and more"
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    end),
    visited(function(buf)
      vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "a 1, and more" })
    end),
  }, { { -1, -1 }, { -1, 5 } })
  -- (a change found to be none of the visit's has the buffer listened to
  -- again: a line of the fold changed after it ends the visit)
  check("written anew with the cursor still in the fold, and then a line of it changed: it stays open", {
    visited(function(buf)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
      vim.api.nvim_exec_autocmds("CursorMoved", {})
      vim.api.nvim_buf_set_lines(buf, 5, 6, false, { "    f 2, and more" })
    end),
  }, { { -1, -1 } })
  -- (a window split off takes the visit along, as it was read)
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  vim.cmd("split")
  vim.cmd("silent %!cat")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  local in_split = vim.fn.foldclosed(5)
  vim.cmd("close")
  check(
    "a window split from one with a visit, the buffer then filtered: its fold is closed as the cursor leaves it",
    in_split,
    5
  )
  -- (lines that went are not lines written anew: a visited fold deleted,
  -- with one that reads the same come into its place, is not taken for
  -- that one, which was open and is left open)
  vim.cmd("silent bwipeout!")
  vim.fn.writefile({ "a 1", "    b 2", "    c 2", "d 1", "    b 2", "    c 2", "g 1" }, "way.txt")
  vim.cmd.edit("way.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("n")
  local landed = { vim.fn.line("."), vim.fn.foldclosed(2) }
  vim.api.nvim_buf_set_lines(0, 1, 4, false, {})
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("a visited fold deleted, its like below come into its place: that one is left open", {
    landed,
    vim.fn.getline(2),
    vim.fn.foldclosed(2),
  }, { { 2, -1 }, "    b 2", -1 })

  -- (a visit in another file is none of it: that file read again ends
  -- its own visit, and the one here goes on)
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  vim.fn.writefile(vim.fn.readfile("way.txt"), "other.txt")
  vim.cmd("split other.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 5Gzc")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  local function visits_of_both()
    return {
      #search.visiting(vim.fn.win_getid(vim.fn.winnr("#"))),
      #search.visiting(vim.api.nvim_get_current_win()),
    }
  end
  local two = visits_of_both()
  vim.cmd("silent edit!")
  local one = visits_of_both()
  vim.cmd("silent bwipeout!")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("another file read again beside a visit: its own visit is over, the one here closes as the cursor leaves", {
    two,
    one,
    vim.fn.expand("%:t"),
    vim.fn.foldclosed(5),
  }, { { 1, 1 }, { 1, 0 }, "way.txt", 5 })

  -- the fold commands on a visited fold: closed by one and opened by one,
  -- it is in the user's hands
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  local ranges = require("crease.ranges")
  ranges.close()
  local shut = vim.fn.foldclosed(5)
  ranges.toggle()
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("a visited fold closed by the fold command and opened by it again: it stays open", {
    shut,
    vim.fn.foldclosed(5),
  }, { 5, -1 })

  -- When the folds are built anew for a server's first answer, only the
  -- visit's own folds are opened again, and only what is a fold still is
  -- of the visit.
  local function held(name, ranges)
    server.ranges = standin.ranges(ranges)
    server.held = true
    vim.cmd("silent bwipeout!")
    vim.fn.writefile(vim.fn.readfile("search.txt"), name)
    vim.cmd.edit(name)
    vim.cmd("normal! zR")
    vim.cmd("normal! 3Gzc")
    vim.cmd("normal! 2Gzc")
    assert(
      vim.fn.foldclosedend(2) == 5 and not require("crease.ranges").has(0),
      "the file is not folded by indentation"
    )
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
  end
  local function answer()
    server.held = false
    server.release()
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    t.wait(50)
  end
  local function typed(keys)
    key(keys)
    vim.api.nvim_exec_autocmds("CursorMoved", {})
    t.wait(50)
  end
  local function visit()
    return #search.visiting(vim.api.nvim_get_current_win())
  end
  held("inner.sfx", { { 1, 4 }, { 2, 3 }, { 9, 10 } })
  typed("/one line 2<CR>") -- in the outer fold only: the inner one stays closed
  local outer = { line(), vim.fn.foldclosed(2), vim.fn.foldclosed(3) }
  vim.cmd("normal! 3G") -- onto the closed inner fold
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  answer()
  check("a fold closed inside the visited one is closed still after the first answer, and not of the visit", {
    outer,
    require("crease.ranges").has(0),
    vim.fn.foldclosed(2),
    vim.fn.foldclosed(3),
    visit(),
  }, { { 5, -1, 3 }, true, -1, 3, 1 })
  -- folds built anew with nothing closed again (any later answer): no fold
  -- is opened, the visit's or another
  vim.cmd("silent bwipeout!")
  vim.fn.writefile(
    { "top", "    a", "        a1", "        a2 x", "    b", "        b1", "        b2 x", "end" },
    "later.txt"
  )
  vim.cmd.edit("later.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 3Gzc")
  vim.cmd("normal! 6Gzc")
  vim.cmd("normal! 2Gzc")
  assert(vim.fn.foldclosedend(2) == 7, "no fold of the lines 2..7")
  vim.fn.setreg("/", "x$")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("n") -- line 4: the outer fold and the first one inside it
  vim.cmd("normal! 6G") -- onto the second one inside, closed, and none of the visit's
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  vim.api.nvim_exec_autocmds("User", { pattern = "CreaseFolded", data = { buf = vim.api.nvim_get_current_buf() } })
  check("folds built anew with nothing closed again: the closed fold under the cursor is not opened", {
    vim.fn.foldclosed(2),
    vim.fn.foldclosed(3),
    vim.fn.foldclosed(6),
    visit(),
  }, { -1, 3, 6, 1 })
  held("hand.sfx", { { 1, 4 }, { 2, 3 }, { 9, 10 } })
  typed("/one line 2<CR>")
  vim.cmd("foldclose") -- closed by hand, the cursor in it (by a command, which no key tells of)
  answer()
  check("a visited fold closed by hand, then the first answer: it is not opened again", {
    vim.fn.foldclosed(2),
    visit(),
  }, { 2, 0 })
  held("other.sfx", { { 0, 3 } }) -- the server folds the lines 1..4 and nothing else
  typed("/2$<CR>")
  local was = visit()
  answer()
  check("the first answer with other folds: what is no fold any more is no longer of the visit, nor kept", {
    was,
    visit(),
    require("crease.window.folds").closed(vim.api.nvim_get_current_win()),
  }, { 2, 0, {} })
  -- a visit that has ended, the cursor then on another closed fold, and
  -- the first answer: nothing is opened
  server.ranges = standin.ranges({ { 1, 2 }, { 4, 5 } })
  server.held = true
  vim.cmd("silent bwipeout!")
  vim.fn.writefile({ "a 1", "    b 2", "    c x", "d 1", "    e 2", "    f 2", "g 1" }, "ended.sfx")
  vim.cmd.edit("ended.sfx")
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.cmd("normal! 5Gzc")
  assert(vim.fn.foldclosedend(2) == 3 and vim.fn.foldclosedend(5) == 6, "no folds of the indented lines")
  vim.fn.setreg("/", "x$")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("n")
  local during = { line(), vim.fn.foldclosed(3) }
  vim.cmd("normal! 5G")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  local ended = { vim.fn.foldclosed(2), vim.fn.foldclosed(5) }
  answer()
  check("a visit that has ended, then the first answer: the closed fold under the cursor stays closed", {
    during,
    ended,
    require("crease.ranges").has(0),
    vim.fn.foldclosed(5),
  }, { { 3, -1 }, { 2, 5 }, true, 5 })
  vim.cmd("silent bwipeout!")
  -- a visit of an inner fold with the outer one open, every fold closed
  -- (zM), and n round the file to the same match: the outer fold joins the
  -- visit after the inner one, and leaving closes both
  vim.fn.writefile({ "a 1", "    b 2", "        c x", "        d 2", "    e 2", "f 1" }, "order.txt")
  vim.cmd.edit("order.txt")
  vim.cmd("normal! zR")
  vim.cmd("normal! 3Gzc")
  assert(vim.fn.foldclosedend(3) == 4 and vim.fn.foldclosed(2) == -1, "no fold of the lines 3..4 alone")
  vim.fn.setreg("/", "x$")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("n")
  local first = { line(), vim.fn.foldclosed(3), visit() }
  vim.cmd("normal! zM")
  key("n")
  local round = { line(), vim.fn.foldclosed(2), vim.fn.foldclosed(3) }
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  local gone = { vim.fn.foldclosed(2) }
  vim.cmd("normal! 2Gzo")
  gone[2] = vim.fn.foldclosed(3)
  check("a fold that joins the visit after the one inside it: leaving closes both", { first, round, gone }, {
    { 3, -1, 1 },
    { 3, -1, -1 },
    { 2, 3 },
  })
  vim.cmd("silent bwipeout!")

  -- The keys a stock user searches with, mapped as the help file says
  -- (the fixture has n, * and # on the same function).
  for _, lhs in ipairs({ "N", "g*", "g#" }) do
    vim.keymap.set("n", lhs, function()
      search.motion(lhs)
    end)
  end
  for _, lhs in ipairs({ "n", "N" }) do -- (in Visual mode too)
    vim.keymap.set("x", lhs, function()
      search.motion(lhs)
    end)
  end
  for _, lhs in ipairs({ "gn", "gN" }) do
    vim.keymap.set({ "n", "x", "o" }, lhs, function()
      search.motion(lhs)
    end)
  end
  local function star()
    vim.cmd("silent bwipeout!")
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
  vim.o.wrapscan = false
  vim.fn.setreg("/", "alpha")
  vim.api.nvim_win_set_cursor(0, { 7, 6 })
  local bottom = refused("n")
  vim.o.wrapscan = true
  vim.api.nvim_win_set_cursor(0, { 8, 0 })
  check("n at the last match with 'nowrapscan', and * on an empty line: Vim's errors", { bottom, refused("*") }, {
    "E385: Search hit BOTTOM without match for: alpha",
    "E348: No string under cursor",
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
      local from = vim.fn.getpos("v")
      selecting = { vim.api.nvim_get_mode().mode, at(), visited(), from[2] .. ":" .. (from[3] - 1) }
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
  }, { { "v", { "3:4", -1, 5 }, 1, "1:0" }, { "1:4", 2, 5 } })
  -- a typed search followed when the cursor moved is not followed a second
  -- time by what was put off: by then the cursor may be elsewhere
  star()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("/gamma<CR>")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  vim.api.nvim_win_set_cursor(0, { 5, 0 }) -- (into the other closed fold, and nobody is told)
  t.wait(50)
  check("a search followed at the cursor's move is not followed again later", vim.fn.foldclosed(5), 5)
  -- a search that moves nothing (its one match is where the cursor is),
  -- and another window come to before what was put off: that window is
  -- not the search's, and nothing opens in it
  star()
  vim.cmd("split")
  vim.api.nvim_win_set_cursor(0, { 5, 0 }) -- (the other window's cursor, in a closed fold)
  vim.cmd("wincmd p")
  vim.api.nvim_win_set_cursor(0, { 7, 0 })
  key("/omega<CR><C-w>p")
  t.wait(50)
  check("a search that moved nothing, and another window come to at once: nothing is opened or visited there", {
    at(),
    visited(),
  }, { { "5:0", 2, 5 }, 0 })
  -- (nor after one that did jump)
  vim.cmd("wincmd p")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("/gamma<CR><C-w>p")
  t.wait(50)
  check("nor after a search that jumped into a closed fold of its own window", { at(), visited() }, {
    { "5:0", 2, 5 },
    0,
  })
  -- (two searches with no word of the cursor's move between them, the
  -- second in the other window: what was put off for the first leaves
  -- the second to its own, which opens the fold it landed in)
  vim.cmd("wincmd p")
  vim.api.nvim_win_set_cursor(0, { 7, 0 })
  key("/omega<CR><C-w>p/gamma<CR>")
  t.wait(50)
  check("two searches at once, the second in another window: the fold it landed in is opened there, for its visit", {
    at(),
    visited(),
  }, { { "3:4", -1, 5 }, 1 })
  vim.cmd("close")
  -- (Neovim takes away for good a reader of keys that raises: an error
  -- in whom the reader tells is kept under that one's name, and the keys
  -- go on being read)
  do
    local guard = require("crease.guard")
    local heard, sought, was_notify = 0, 0, vim.notify
    vim.notify = function() end
    require("crease.reader").tell("the suite", function()
      heard = heard + 1
      if heard == 1 then
        error("staged, as a key is read")
      end
    end, function()
      sought = sought + 1
      if sought == 1 then
        error("staged, as a search's key is read")
      end
    end)
    star()
    local read = { pcall(key, "zv"), pcall(key, "zv"), pcall(key, "zv") }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local searched = { pcall(key, "*"), (pcall(key, "*")) }
    t.wait(20)
    vim.notify = was_notify
    check("an error in whom a key read is told to: kept under that name, and the keys after it are read still", {
      read,
      heard > 1,
      (guard.errors["the suite, told of a fold command read"] or ""):find("staged", 1, true) ~= nil,
      searched,
      sought > 1,
      (guard.errors["the suite, told of a search of the word under the cursor"] or ""):find("staged", 1, true) ~= nil,
    }, { { true, true, true }, true, true, { true, true }, true, true })
    guard.errors["the suite, told of a search of the word under the cursor"] = nil
    guard.counts["the suite, told of a search of the word under the cursor"] = nil
    guard.errors["the suite, told of a fold command read"], guard.counts["the suite, told of a fold command read"] =
      nil, nil
    require("crease.reader").tell("the suite")
  end
  -- / as the motion of an operator moves nothing: no visit
  star()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  key("y/gamma<CR>")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  t.wait(50)
  check("y, then / to a match in a closed fold: Vim's own, the fold closed, nothing visited, nothing awaited", {
    at(),
    visited(),
    require("crease.window.folds").opening(vim.api.nvim_get_current_win()),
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
  }, { { "v", { "2:13", -1, 5 }, 1, "2:9" }, { "1:8", 2, 5 } })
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
  -- a search with an offset: the fold opened is the one the cursor comes
  -- to rest in, wherever the match is
  local offsets = {}
  for _, typed in ipairs({ "/gamma/e", "/alpha two/+1", "/gamma/+1" }) do
    star()
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    key(typed .. "<CR>")
    vim.api.nvim_exec_autocmds("CursorMoved", {})
    t.wait(50)
    offsets[#offsets + 1] = { at(), visited() }
  end
  check("a search with an offset: the fold the cursor comes to rest in opens, wherever the match is", offsets, {
    { { "3:8", -1, 5 }, 1 },
    { { "5:0", 2, -1 }, 1 },
    { { "4:0", 2, 5 }, 0 },
  })
  -- in Visual mode: ?, and n and gn and gN where they are mapped there
  local stretched = {}
  for _, try in ipairs({ { 4, 0, "v?gamma<CR>" }, { 1, 6, "vn" }, { 1, 6, "vgn" }, { 4, 0, "vgN" } }) do
    star()
    vim.fn.setreg("/", try[3] == "vn" and "gamma" or "alpha")
    vim.api.nvim_win_set_cursor(0, { try[1], try[2] })
    selects(try[3])
    stretched[#stretched + 1] = selecting
    key("<Esc>")
  end
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("v, then ?, n, gn or gN to a match in a closed fold: the selection stands, the fold open for it", {
    stretched,
    at(),
  }, {
    {
      { "v", { "3:4", -1, 5 }, 1, "4:0" },
      { "v", { "3:4", -1, 5 }, 1, "1:6" },
      { "v", { "2:13", -1, 5 }, 1, "1:6" },
      { "v", { "2:9", -1, 5 }, 1, "4:0" },
    },
    { "1:8", 2, 5 },
  })
  -- Neovim's own * in Visual mode searches for the selection and ends in
  -- Vim's own n, which no mapping reaches: followed all the same, by the
  -- key itself as it is read
  star()
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("viw*")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  t.wait(50)
  check("* in Visual mode, Neovim's own, which ends in Vim's own n: followed into a closed fold", {
    vim.api.nvim_get_mode().mode,
    at(),
    visited(),
  }, { "n", { "6:4", 2, -1 }, 1 })
  -- cgn, repeated: each `.` goes through the mapping again
  star()
  vim.fn.setreg("/", "alpha")
  vim.api.nvim_win_set_cursor(0, { 1, 6 })
  for _, keys in ipairs({ "cgnX<Esc>", ".", "." }) do
    key(keys)
    vim.api.nvim_exec_autocmds("CursorMoved", {})
  end
  check("cgn, and `.` twice: each match alone is changed, and the folds it was changed in stay open", {
    vim.fn.getline(2),
    vim.fn.getline(4),
    vim.fn.getline(6),
    vim.fn.line("$"),
    vim.fn.foldclosed(2),
    vim.fn.foldclosed(5),
    visited(),
  }, { "    beta X", "X two", "    X three", 8, -1, -1, 0 })
  -- a search given up, with the cursor on a closed fold: nothing is awaited
  star()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  key("/gamma<C-c>")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  local awaited = require("crease.window.folds").opening(vim.api.nvim_get_current_win())
  t.wait(50)
  check("a search given up on a closed fold: nothing is awaited, and the fold stays closed", {
    at(),
    visited(),
    awaited,
  }, { { "2:0", 2, 5 }, 0, false })
  vim.cmd("silent bwipeout!")
  for _, lhs in ipairs({ "N", "g*", "g#" }) do
    vim.keymap.del("n", lhs)
  end
  vim.keymap.del("x", "n")
  vim.keymap.del("x", "N")
  vim.keymap.del({ "n", "x", "o" }, "gn")
  vim.keymap.del({ "n", "x", "o" }, "gN")

  -- In a session of its own, with the keys typed: what fed keys cannot
  -- show. 'foldopen' acts on typed keys only, Vim stretches a Visual
  -- selection that ends in a closed fold as it goes round its loop, and an
  -- error stops what was typed ahead.
  local session = lib.child({
    init = [[
      vim.o.shiftwidth, vim.o.hlsearch = 4, false
      require("crease").setup()
      local search = require("crease.search")
      local function follow(modes, keys)
        for _, key in ipairs(keys) do
          vim.keymap.set(modes, key, function()
            search.motion(key)
          end)
        end
      end
      function Mapped()
        follow("n", { "*", "#", "g*", "g#" })
        follow({ "n", "x" }, { "n", "N" })
        follow({ "n", "x", "o" }, { "gn", "gN" })
      end
      Mapped()
      function Unmapped()
        for mode, keys in pairs({ n = { "*", "#", "g*", "g#", "n", "N", "gn", "gN" }, x = { "n", "N", "gn", "gN" }, o = { "gn", "gN" } }) do
          for _, key in ipairs(keys) do
            pcall(vim.keymap.del, mode, key)
          end
        end
      end
      function Fresh(lnum, col, pattern, visit, lines)
        vim.cmd("silent bwipeout!")
        require("crease").setup({ search = { visit = visit ~= false } })
        vim.fn.writefile(lines or {
          "alpha one",
          "    beta alpha",
          "    gamma",
          "alpha two",
          "    delta",
          "    alpha three",
          "omega alphabet",
          "",
        }, "typed.txt")
        vim.cmd.edit("typed.txt")
        vim.cmd("normal! zR")
        if not lines then
          vim.cmd("normal! 5Gzc")
          vim.cmd("normal! 2Gzc")
        end
        vim.fn.setreg("/", pattern or "")
        vim.api.nvim_win_set_cursor(0, { lnum, col })
      end
      function Seen()
        local c, v = vim.api.nvim_win_get_cursor(0), vim.fn.getpos("v")
        return {
          vim.api.nvim_get_mode().mode,
          c[1] .. ":" .. c[2],
          v[2] .. ":" .. (v[3] - 1),
          vim.fn.foldclosed(2),
          vim.fn.foldclosed(5),
          #search.visiting(vim.api.nvim_get_current_win()),
        }
      end
    ]],
  })
  --- Keys typed in the session after `Fresh` with the arguments given;
  --- what is seen when the session has done with them.
  local function typing(keys, ...)
    session.lua("vim.api.nvim_input('<Esc>')")
    session.lua("return 1")
    session.lua("Fresh(...)", ...)
    for _, k in ipairs(type(keys) == "table" and keys or { keys }) do
      session.lua("vim.api.nvim_input(...)", k)
      session.lua("return 1") -- (answered when what was typed has been run)
      t.wait(60) -- (and what the plugin put off)
    end
    return session.lua("return Seen()")
  end
  check("typed: v, then / or ? or n into a closed fold: the selection ends on the match, the fold open", {
    typing("v/gamma<CR>", 1, 0),
    typing("v?gamma<CR>", 4, 0),
    typing("vn", 1, 6, "gamma"),
  }, {
    { "v", "3:4", "1:0", -1, 5, 1 },
    { "v", "3:4", "4:0", -1, 5, 1 },
    { "v", "3:4", "1:6", -1, 5, 1 },
  })
  check("typed: / into a closed fold and away again: the fold is closed again", {
    typing("/gamma<CR>", 1, 0),
    typing({ "/gamma<CR>", "gg" }, 1, 0),
  }, { { "n", "3:4", "3:4", -1, 5, 1 }, { "n", "1:4", "1:4", 2, 5, 0 } })
  -- (a search whose window is left at once, by the keys typed after it or
  -- by a mapping that ends in them: the cursor's move is told in the
  -- search's own window before it is left, and the fold the search landed
  -- in is opened there for its visit; nothing in the window come to)
  local function left_at_once(keys)
    session.lua("vim.api.nvim_input('<Esc>')")
    session.lua("return 1")
    session.lua("Fresh(...)", 1, 0)
    session.lua("vim.cmd('split') vim.cmd('wincmd p')")
    session.lua("vim.api.nvim_input(...)", keys)
    session.lua("return 1")
    t.wait(60)
    local there = session.lua("return Seen()")
    session.lua("vim.cmd('wincmd p')")
    local own = session.lua("return Seen()")
    session.lua("vim.cmd('silent only')")
    return { { there[2], there[4], there[6] }, { own[2], own[4], own[6] } }
  end
  session.lua([[vim.keymap.set("n", "<F3>", "/gamma<CR><C-w>p") vim.keymap.set("n", "<F4>", "/omega<CR>/gamma<CR>")]])
  check("typed: a search and its window left at once, by hand and by a mapping: opened and visited in its own window", {
    left_at_once("/gamma<CR><C-w>p"),
    left_at_once("<F3>"),
  }, { { { "1:0", 2, 0 }, { "3:4", -1, 1 } }, { { "1:0", 2, 0 }, { "3:4", -1, 1 } } })
  check(
    "typed: two searches in one mapping: the fold the last one landed in is opened for its visit",
    typing("<F4>", 1, 0),
    {
      "n",
      "3:4",
      "3:4",
      -1,
      5,
      1,
    }
  )
  -- (a window closed with a visited fold open in it: Vim keeps the
  -- window's folds for its buffer and brings them back with it, and the
  -- visit's are closed first)
  session.lua("vim.api.nvim_input('<Esc>')")
  session.lua("return 1")
  session.lua("vim.o.hidden = true")
  session.lua("Fresh(...)", 1, 0)
  session.lua("vim.cmd('new') vim.cmd('wincmd p')")
  for _, k in ipairs({ "/gamma<CR>", ":quit<CR>", ":buffer typed.txt<CR>" }) do
    session.lua("vim.api.nvim_input(...)", k)
    session.lua("return 1")
    t.wait(60)
  end
  local shut = session.lua("return Seen()")
  session.lua("vim.cmd('silent only')")
  check("typed: a window closed with a visited fold open: its buffer comes back with the fold closed", {
    shut[4],
    shut[5],
    shut[6],
  }, { 2, 5, 0 })
  -- (but one the text was changed in is nobody's: it is left open)
  session.lua("Fresh(...)", 1, 0)
  session.lua("vim.cmd('new') vim.cmd('wincmd p')")
  for _, k in ipairs({ "/gamma<CR>", "x", ":quit<CR>", ":buffer typed.txt<CR>" }) do
    session.lua("vim.api.nvim_input(...)", k)
    session.lua("return 1")
    t.wait(60)
  end
  local edited = session.lua("return Seen()")
  session.lua("vim.cmd('silent only')")
  check("typed: the same with the text changed in the visited fold: it comes back open", {
    edited[4],
    edited[5],
    edited[6],
  }, { -1, 5, 0 })
  -- (closed by a call from another window, the cursor gone from it first;
  -- and with the text changed in the fold in the same breath, no idle
  -- moment between: a visit the text was changed in, left open)
  local function closed_from_elsewhere(change)
    session.lua("Fresh(...)", 1, 0)
    session.lua("vim.cmd('new') vim.cmd('wincmd p')")
    session.lua("vim.api.nvim_input(...)", "/gamma<CR>")
    session.lua("return 1")
    t.wait(60)
    session.lua(
      [[
      local visited = vim.api.nvim_get_current_win()
      if ... then
        vim.cmd("normal! x")
      end
      vim.cmd("wincmd p")
      vim.api.nvim_win_close(visited, false)
    ]],
      change
    )
    session.lua("vim.api.nvim_input(...)", ":buffer typed.txt<CR>")
    session.lua("return 1")
    t.wait(60)
    local seen = session.lua("return Seen()")
    session.lua("vim.cmd('silent only')")
    return { seen[4], seen[5], seen[6] }
  end
  check(
    "typed: a window with a visited fold open closed by a call from another: the fold closed; the text changed in it just before: open",
    { closed_from_elsewhere(false), closed_from_elsewhere(true) },
    { { 2, 5, 0 }, { -1, 5, 0 } }
  )
  -- (a visit that opened a fold and one inside it: the inner one is
  -- closed first, or it could not be closed at all)
  session.lua("Fresh(...)", 1, 0, "", true, { "top", "    a", "        deep", "        gamma", "    b", "end", "" })
  session.lua("vim.cmd('normal! 3Gzc') vim.cmd('normal! 2Gzc') vim.api.nvim_win_set_cursor(0, { 1, 0 })")
  session.lua("vim.cmd('new') vim.cmd('wincmd p')")
  for _, k in ipairs({ "/gamma<CR>", ":quit<CR>", ":buffer typed.txt<CR>" }) do
    session.lua("vim.api.nvim_input(...)", k)
    session.lua("return 1")
    t.wait(60)
  end
  local nested = session.lua([[
    local out = { vim.fn.foldclosed(2), vim.fn.foldclosedend(2) }
    vim.cmd("normal! 2Gzo")
    out[3], out[4] = vim.fn.foldclosed(3), vim.fn.foldclosedend(3)
    return out
  ]])
  session.lua("vim.cmd('silent only')")
  check(
    "typed: a window closed with a fold and the one inside it open for a visit: both closed again",
    nested,
    { 2, 5, 3, 4 }
  )
  session.lua("vim.o.hidden = false")
  local given_up = typing({ "/three", "<Esc>" }, 5, 4)
  local failed = typing("n", 5, 0, "zzz")
  local said = session.messages()
  session.forget({ "^E486: Pattern not found: zzz$" }) -- (the search that fails, asked for)
  check("typed: a search given up, and one that finds nothing, on a closed fold: the fold stays closed", {
    { given_up[4], given_up[5], given_up[6] },
    { failed[4], failed[5], failed[6] },
    said,
  }, { { 2, 5, 0 }, { 2, 5, 0 }, "E486: Pattern not found: zzz" })
  -- as the motion of an operator a search is Vim's own: what is left is
  -- what is left with the visit switched off
  local operators = {}
  local under = {
    { "y?beta<CR>", 4, 0 },
    { "d?beta<CR>", 4, 0 },
    { "c/gamma<CR>X<Esc>", 1, 6 },
    { "dn", 1, 0, "gamma" },
    { "yN", 4, 0, "gamma" },
  }
  for _, try in ipairs(under) do
    local with = typing(try[1], try[2], try[3], try[4])
    local text = session.lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)")
    local without = typing(try[1], try[2], try[3], try[4] or "", false)
    local stock = session.lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)")
    operators[#operators + 1] = { vim.deep_equal(with, without), vim.deep_equal(text, stock), with[6] }
  end
  check(
    "typed: y?, d?, c/, dn and yN into a closed fold are Vim's own: no fold is opened, nothing is visited",
    operators,
    {
      { true, true, 0 },
      { true, true, 0 },
      { true, true, 0 },
      { true, true, 0 },
      { true, true, 0 },
    }
  )
  -- with the visit switched off the function is the key: the fold is
  -- opened as 'foldopen' says, as for the key itself
  local off = typing("n", 1, 0, "gamma", false)
  session.lua("vim.keymap.del('n', 'n')")
  local own = typing("n", 1, 0, "gamma", false)
  session.lua("Mapped()")
  check("typed: with the visit off, n through the function is n itself: the fold is opened for good", { off, own }, {
    { "n", "3:4", "3:4", -1, 5, 0 },
    { "n", "3:4", "3:4", -1, 5, 0 },
  })
  -- an error stops what was typed ahead, also where vim.notify is not
  -- Neovim's own
  session.lua("vim.notify = function() end")
  local macro = { "foo a", "bar b", "foo c", "bar d", "baz e", "qux f" }
  session.lua("Fresh(...)", 1, 4, "foo", true, macro)
  session.lua("vim.fn.setreg('q', 'nx')")
  session.lua("vim.api.nvim_input('10@q')")
  session.lua("return 1")
  t.wait(60)
  local eaten = session.lua("return vim.fn.getline(1)")
  session.forget({ "^E486: Pattern not found: foo$" }) -- (the search that fails, asked for)
  check("typed: a macro stops at the search that fails, as at Vim's own", eaten, "oo a")
  -- With no key mapped: a search's jump is followed all the same, whoever
  -- made it, as long as it is Vim's own key in the end.
  session.lua("Unmapped()")
  check("typed, nothing mapped: n, N, * and # into a closed fold open it for the visit, and leaving closes it", {
    typing("n", 1, 0, "gamma"),
    typing("N", 4, 0, "gamma"),
    typing("*", 1, 0),
    typing("#", 4, 0),
    typing({ "n", "gg" }, 1, 0, "gamma"),
  }, {
    { "n", "3:4", "3:4", -1, 5, 1 },
    { "n", "3:4", "3:4", -1, 5, 1 },
    { "n", "2:9", "2:9", -1, 5, 1 },
    { "n", "2:9", "2:9", -1, 5, 1 },
    { "n", "1:4", "1:4", 2, 5, 0 },
  })
  check("typed, nothing mapped: a count passes a fold over; a part of a word; gn selects in the fold", {
    typing("2n", 1, 0, "alpha"),
    typing("g*", 4, 0),
    typing("gn", 1, 6, "alpha"),
  }, {
    { "n", "4:0", "4:0", 2, 5, 0 },
    { "n", "6:4", "6:4", 2, -1, 1 },
    { "v", "2:13", "2:9", -1, 5, 1 },
  })
  session.lua([[vim.keymap.set("n", "n", "'Nn'[v:searchforward].'zv'", { expr = true })]])
  local zv = { typing("n", 1, 0, "gamma"), typing({ "n", "gg" }, 1, 0, "gamma") }
  session.lua([[vim.keymap.set("n", "n", "nzz")]])
  local zz = { typing("n", 1, 0, "gamma"), typing({ "n", "gg" }, 1, 0, "gamma") }
  session.lua([[vim.keymap.del("n", "n")]])
  local visit = { { "n", "3:4", "3:4", -1, 5, 1 }, { "n", "1:4", "1:4", 2, 5, 0 } }
  check("typed: n mapped by another (an expression that ends in zv; nzz): followed the same", { zv, zz }, {
    visit,
    visit,
  })
  check("typed: Neovim's own * in Visual mode, which ends in n: followed", typing("viw*", 4, 0), {
    "n",
    "6:4",
    "6:4",
    2,
    -1,
    1,
  })
  -- a key that is another's argument is no search: f and n on a caret's
  -- fold line take the caret along it, and open nothing
  session.lua("Fresh(...)", 2, 0, "gamma", true, { "top", "    been gone", "    gamma", "end" })
  session.lua("vim.cmd('normal! 2Gzc'); vim.api.nvim_win_set_cursor(0, { 2, 0 }); require('crease.caret').refresh()")
  session.lua("vim.api.nvim_input('fn')")
  session.lua("return 1")
  t.wait(60)
  local argument = session.lua("return Seen()")
  check(
    "typed: fn on a closed fold's line is no search: the fold stays closed",
    { argument[2], argument[4], argument[6] },
    {
      "2:7",
      2,
      0,
    }
  )
  -- and where the key that takes the next one is somebody's mapping, which
  -- asks for that key itself, from a function of Vim's own script: what it
  -- reads is its own, and where it then puts the cursor is no search's jump
  session.lua("Fresh(...)", 1, 0, "gamma", true, { "top", "    been gone", "    gamma", "end" })
  session.lua("vim.cmd('normal! 2Gzc'); vim.api.nvim_win_set_cursor(0, { 1, 0 })")
  session.lua([[
    vim.cmd("function! Till()\n  call search(getcharstr(), 'W')\nendfunction")
    vim.cmd("nnoremap t <Cmd>call Till()<CR>")
  ]])
  session.lua("vim.api.nvim_input('tn')")
  session.lua("return 1")
  t.wait(60)
  local asked = session.lua("return Seen()")
  session.lua("vim.cmd('nunmap t'); vim.cmd('delfunction Till')")
  check(
    "typed: the n a mapping of t asks for, from a function of Vim's script, is no search: the fold it goes into stays closed",
    { asked[2], asked[4], asked[6] },
    { "2:7", 2, 0 } -- (the caret on the place it found, on the fold's line)
  )
  -- a search that moved nothing leaves nothing awaited: not for the next
  -- key (typed after it, or in one go with it), nor for a move of the
  -- cursor that no key made
  local unmoved = { typing({ "n", "k" }, 7, 0, "omega"), typing("nk", 7, 0, "omega") }
  typing("n", 7, 0, "omega")
  session.lua("vim.api.nvim_win_set_cursor(0, { 6, 0 })")
  session.lua("return 1")
  t.wait(60)
  unmoved[3] = session.lua("return Seen()")
  local nothing = {}
  for _, seen in ipairs(unmoved) do
    nothing[#nothing + 1] = { seen[4], seen[5], seen[6] }
  end
  check("typed: a search that moved nothing leaves nothing awaited: a closed fold come to next stays closed", nothing, {
    { 2, 5, 0 },
    { 2, 5, 0 },
    { 2, 5, 0 },
  })
  check("typed: zo on a visited fold ends the visit (it stays open); zv does not", {
    typing({ "/gamma<CR>", "zo", "gg" }, 1, 0),
    typing({ "/gamma<CR>", "zv", "gg" }, 1, 0),
  }, { { "n", "1:4", "1:4", -1, 5, 0 }, { "n", "1:4", "1:4", 2, 5, 0 } })
  -- and so do zO and zR, and a fold closed and opened again by za where
  -- that moves no cursor (the match on the fold's own first line)
  check("typed: zO, zR, and za twice on a visited fold: it is in the user's hands, and stays open", {
    typing({ "/gamma<CR>", "zO", "gg" }, 1, 0),
    typing({ "/gamma<CR>", "zR", "gg" }, 1, 0),
    typing({ "/beta<CR>", "za", "za", "gg" }, 1, 0),
  }, { { "n", "1:4", "1:4", -1, 5, 0 }, { "n", "1:4", "1:4", -1, -1, 0 }, { "n", "1:4", "1:4", -1, 5, 0 } })
  -- the other keys that jump by a search: on a word that is in a closed
  -- fold and after it
  local function word(keys, col)
    session.lua("vim.api.nvim_input('<Esc>')")
    session.lua("return 1")
    session.lua("Fresh(...)", 4, col, "word", true, { "top", "    word here", "    b", "end word" })
    session.lua("vim.cmd('normal! 2Gzc'); vim.api.nvim_win_set_cursor(0, { 4, ... })", col)
    session.lua("vim.api.nvim_input(...)", keys)
    session.lua("return 1")
    t.wait(60)
    local seen = session.lua("return Seen()")
    return { seen[1], seen[2], seen[4], seen[6] }
  end
  check("typed, nothing mapped: gd, gD, g# and gN to a word in a closed fold: followed", {
    word("gd", 4),
    word("gD", 4),
    word("g#", 4),
    word("gN", 0),
  }, { { "n", "2:4", -1, 1 }, { "n", "2:4", -1, 1 }, { "n", "2:4", -1, 1 }, { "v", "2:4", -1, 1 } })
  -- in a macro, and right after the q that ends a recording
  session.lua("Fresh(...)", 1, 0, "gamma")
  session.lua("vim.fn.setreg('q', 'n')")
  session.lua("vim.api.nvim_input('@q')")
  session.lua("return 1")
  t.wait(60)
  local replayed = session.lua("return Seen()")
  check("typed: n from a macro, and n after the q that ends a recording: followed", {
    replayed,
    typing({ "qq", "q", "n" }, 1, 0, "gamma"),
  }, { { "n", "3:4", "3:4", -1, 5, 1 }, { "n", "3:4", "3:4", -1, 5, 1 } })
  -- (and with the two in one breath, typed at once or as the keys of one
  -- mapping: nothing tells between them that Vim waits for a key, and the
  -- q that ends a recording takes no key after it)
  session.lua([[vim.keymap.set("n", "<F3>", "qn")]])
  check("typed: n straight after the q that ends a recording, in one breath and from one mapping: followed", {
    typing({ "qq", "qn" }, 1, 0, "gamma"),
    typing({ "qq", "<F3>" }, 1, 0, "gamma"),
  }, { { "n", "3:4", "3:4", -1, 5, 1 }, { "n", "3:4", "3:4", -1, 5, 1 } })
  -- (nor does a q in a register that is being run: Vim passes it over)
  check("typed: n after a q in a register that is being run: followed", {
    typing({ ":let @m = 'qn'<CR>", "@m" }, 1, 0, "gamma"),
  }, { { "n", "3:4", "3:4", -1, 5, 1 } })
  session.lua([[vim.keymap.del("n", "<F3>")]])
  -- (it is the q alone that takes none: while a recording runs a mark's
  -- name is the key's own as ever, and no jump of a search to follow. With
  -- `mark` out of 'foldopen': Vim opens no fold for the jump, and neither
  -- does a visit.)
  check("typed: while a recording runs, the n that names a mark is no search: its fold is not opened as for one", {
    typing({ ":3mark n<CR>", ":set foldopen-=mark<CR>", "qq", "'n", "q" }, 1, 0, "gamma"),
  }, { { "n", "2:0", "2:0", 2, 5, 0 } })
  session.lua([[vim.cmd("set foldopen+=mark")]])
  session.forget({ "^E486: Pattern not found: foo$" }) -- (the search that fails, asked for)
  session.stop()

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
  require("crease").setup({ search = { visit = false, unfold = false } })
  check("switched off in the middle of a visit: 'foldopen' has `search` back, nothing listens, no fold is visited", {
    visited,
    has_search(),
    listening(),
    require("crease.window.folds").visiting == nil and require("crease.window.folds").opening == nil,
    #search.visiting(vim.api.nvim_get_current_win()),
  }, { 1, true, 0, true, 0 })
  -- (the visit off alone: the folds ask the search still, for the folds a
  -- highlighted search has open)
  require("crease").setup({ search = { visit = false } })
  check(
    "the visit off alone: the folds ask the search for what a highlighted search unfolded, and nobody opens for a visit",
    {
      require("crease.window.folds").visiting == search.visiting,
      require("crease.window.folds").opening == nil,
    },
    { true, true }
  )
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  check("and n into a closed fold opens it as 'foldopen' says, for good: no visit", {
    line(),
    vim.fn.foldclosed(5),
    #search.visiting(vim.api.nvim_get_current_win()),
  }, { 5, -1, 0 })
  -- (given back only if it was taken)
  local foldopen = vim.o.foldopen
  vim.o.foldopen = "block,mark"
  require("crease").setup()
  require("crease").setup({ search = { visit = false } })
  check("a 'foldopen' that had no `search` gets none when the visit is switched off", vim.o.foldopen, "block,mark")
  fresh()
  vim.fn.setreg("/", "2$")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  key("n")
  check("and n into a closed fold then leaves it closed, as the key itself does", { line(), vim.fn.foldclosed(5) }, {
    5,
    5,
  })
  vim.o.foldopen = foldopen
  require("crease").setup()
  check("switched on again", { has_search(), listening() > 0 }, { false, true })

  -- Typed, in a session of its own: the other keys Vim opens a fold for
  -- under `search`, and the keys that take the next one.
  local session = lib.child({
    init = [[
      vim.o.shiftwidth, vim.o.hlsearch = 4, false
      require("crease").setup()
      function Fresh(lnum, col)
        vim.cmd("silent %bwipeout!")
        vim.fn.writefile({ "top", "    begin none", "    speling needle", "end" }, "spelt.txt")
        vim.cmd.edit("spelt.txt")
        vim.cmd("setlocal spell spelllang=en | normal! zR")
        vim.api.nvim_win_set_cursor(0, { 2, 0 })
        vim.cmd("foldclose")
        vim.api.nvim_win_set_cursor(0, { lnum, col })
        vim.fn.setreg("/", "needle")
        vim.cmd("messages clear")
      end
      function Seen()
        local c = vim.api.nvim_win_get_cursor(0)
        return ("%d:%d %s%s"):format(c[1], c[2], vim.fn.foldclosed(2) == -1 and "open" or "closed", vim.trim(vim.fn.execute("messages")))
      end
    ]],
  })
  local function after(lnum, col, ...)
    session.typed("<Esc>")
    session.lua("Fresh(...)", lnum, col)
    for _, keys in ipairs({ ... }) do
      session.typed(keys)
    end
    return session.lua("return Seen()")
  end
  check("typed: ]s and [s to a misspelled word in a closed fold are followed, and the fold closes behind them", {
    after(1, 0, "]s"),
    after(1, 0, "]s", "gg"),
    after(4, 0, "[s"),
    after(4, 0, "[s", "G"),
  }, { "3:4 open", "1:2 closed", "3:4 open", "4:2 closed" }) -- (gg and G keep the column)
  check("typed, on a fold line: the n that t, T and F look for is no search", {
    after(2, 0, "4l", "tn"),
    after(2, 0, "12l", "Fn"),
    after(2, 0, "12l", "Tn"),
  }, { "2:7 closed", "2:10 closed", "2:11 closed" })
  session.stop()
end)
