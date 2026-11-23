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
  vim.cmd("normal! k")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("and so does a move of the cursor within it", { vim.fn.line("."), vim.fn.foldclosed(4) }, { 4, -1 })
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
