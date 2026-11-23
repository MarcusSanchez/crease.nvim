-- A search does not unfold what it passes through: a match inside a
-- closed fold opens it for the visit only. On a file folded by
-- indentation, through the keys of the fixture.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

lib.run(function(t)
  local check = t.check
  require("crease").setup()
  dofile(here .. "/remapped.lua")()
  require("crease.search").setup()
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
  key("gg")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  check("an edited fold stays open", vim.fn.foldclosed(4), -1)
  check("'foldopen' no longer opens on search", vim.opt.foldopen:get().search, nil)
end)
