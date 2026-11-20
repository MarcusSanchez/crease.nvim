-- crease.folds: the closed folds of a window, closing one by its exact
-- lines, and carrying the closed ones across a rebuild. On indent folds,
-- which need nothing but text.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  local folds = require("crease.folds")
  local check = t.check

  --- Fill the current buffer with one line per level given, each indented
  --- to its level, and fold it by indent with every fold open.
  local function indent(levels)
    local lines = {}
    for i, level in ipairs(levels) do
      lines[i] = ("  "):rep(level) .. "line " .. i
    end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.shiftwidth = 2
    vim.wo.foldmethod = "indent"
    vim.wo.foldlevel = 99
    vim.cmd("normal! zX")
    vim.cmd("normal! zR")
  end
  local function spans(list)
    local out = {}
    for _, f in ipairs(list) do
      out[#out + 1] = f.start .. ".." .. f.stop
    end
    return table.concat(out, " ")
  end
  local function closed(win)
    return spans(folds.closed(win or 0))
  end
  local function keys(win)
    local out = vim.tbl_keys(folds.closed_set(win or 0))
    table.sort(out)
    return table.concat(out, " ")
  end

  -- four folds: 2..6 with 4..5 inside it, 8..11 with 9..10 inside it
  local nested = { 0, 1, 1, 2, 2, 1, 0, 1, 2, 2, 1, 0 }
  indent(nested)
  check("nothing is closed to begin with", closed(), "")

  -- close_exact
  check("an inner fold closes by its lines", folds.close_exact(4, 5), true)
  check("and only it", closed(), "4..5")
  check("its key", keys(), "4:5")
  check("closing it again changes nothing", { folds.close_exact(4, 5), closed() }, { true, "4..5" })
  check("the fold around a closed one closes too", folds.close_exact(2, 6), true)
  check("a closed fold hides the closed ones inside it", closed(), "2..6")
  vim.cmd("2foldopen")
  check("which are still closed when it opens", closed(), "4..5")
  vim.cmd("normal! zR")
  check("lines that are no fold: the start of one, the end of another", folds.close_exact(2, 5), false)
  check("lines around a fold", folds.close_exact(1, 7), false)
  check("lines inside a fold", folds.close_exact(2, 3), false)
  check("the whole buffer", folds.close_exact(1, 12), false)
  check("a line with no fold on it", folds.close_exact(7, 7), false)
  check("none of which closed anything", closed(), "")
  folds.close_exact(9, 10)
  folds.close_exact(2, 6)
  check("closed folds come in the order of their lines", closed(), "2..6 9..10")
  check(
    "a miss beside closed folds leaves them as they were",
    { folds.close_exact(8, 10), closed() },
    { false, "2..6 9..10" }
  )

  -- each window has its own
  local first = vim.api.nvim_get_current_win()
  vim.cmd("split")
  local second = vim.api.nvim_get_current_win()
  vim.cmd("normal! zR")
  folds.close_exact(8, 11)
  check("a window's closed folds are its own", { closed(first), closed(second) }, { "2..6 9..10", "8..11" })
  check("its keys too", { keys(first), keys(second) }, { "2:6 9:10", "8:11" })

  -- snapshot and restore
  local buf = vim.api.nvim_get_current_buf()
  local snapshot = folds.snapshot(buf)
  check(
    "a snapshot holds every window showing the buffer",
    { spans(snapshot[first]), spans(snapshot[second]) },
    { "2..6 9..10", "8..11" }
  )
  for _, win in ipairs({ first, second }) do
    vim.api.nvim_win_call(win, function()
      vim.cmd("normal! zR")
    end)
  end
  check("everything opened", { closed(first), closed(second) }, { "", "" })
  folds.restore(buf, snapshot)
  check("restore closes each window's folds again", { closed(first), closed(second) }, { "2..6 9..10", "8..11" })

  -- a rebuild that changed the structure: 2..6 is gone, 9..10 is still there
  vim.api.nvim_win_call(first, function()
    vim.cmd("normal! zR")
  end)
  vim.api.nvim_buf_set_lines(buf, 2, 3, false, { "line 3" }) -- line 3 loses its indent
  vim.api.nvim_win_call(first, function()
    vim.cmd("normal! zX")
    vim.cmd("normal! zR")
  end)
  folds.restore(buf, { [first] = snapshot[first] })
  check("restore closes what still exists and passes over what does not", closed(first), "9..10")

  -- windows that are gone, or show something else by now
  vim.api.nvim_win_close(second, true)
  check("a window closed since the snapshot is passed over", pcall(folds.restore, buf, snapshot), true)
  vim.api.nvim_win_call(first, function()
    vim.cmd("normal! zR")
  end)
  local other = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_win_set_buf(first, other)
  folds.restore(buf, snapshot)
  vim.api.nvim_win_set_buf(first, buf)
  check("so is a window that shows another buffer", closed(first), "")
  check("nothing to restore is no error", pcall(folds.restore, buf, nil), true)

  -- folds that are open for the moment and count as closed
  indent(nested)
  folds.close_exact(9, 10)
  folds.visiting = function(win)
    return win == first and { { start = 2, stop = 6 }, { start = 4, stop = 5 } } or {}
  end
  check("closed() counts the folds being visited, where they stand", closed(first), "2..6 4..5 9..10")
  check("closed_set() does not", keys(first), "9:10")
  folds.close_exact(2, 6)
  check("a visited fold that is closed after all is listed once", closed(first), "2..6 9..10")
  folds.visiting = nil
end)
