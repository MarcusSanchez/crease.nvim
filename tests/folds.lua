-- crease.window.folds: the closed folds of a window, closing one by its exact
-- lines, and carrying the closed ones across a rebuild. On indent folds,
-- which need nothing but text.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local folds = require("crease.window.folds")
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

  -- A closed fold whose parent starts on the same line (2..4 in 2..6): a
  -- miss that touches it must not leave the parent closed in its place.
  indent({ 0, 2, 2, 2, 1, 1, 0 })
  folds.close_exact(2, 4)
  check("a miss at a closed fold leaves its parent open", { folds.close_exact(1, 3), closed() }, { false, "2..4" })
  check("the parent itself still closes", { folds.close_exact(2, 6), closed() }, { true, "2..6" })

  -- Against Vim's own account of which folds there are (the runs of lines
  -- at least so deep), on random structures: from everything open, every
  -- pair of lines closes that fold and no other, or nothing; with some
  -- folds closed already, a miss leaves the window as it was.
  local function existing(count)
    local set, deepest = {}, 0
    for line = 1, count do
      deepest = math.max(deepest, vim.fn.foldlevel(line))
    end
    for depth = 1, deepest do
      local from
      for line = 1, count + 1 do
        local deep = line <= count and vim.fn.foldlevel(line) >= depth
        if deep and not from then
          from = line
        elseif not deep and from then
          set[from .. ":" .. (line - 1)] = true
          from = nil
        end
      end
    end
    return set
  end
  math.randomseed(7)
  local wrong = {}
  for structure = 1, 40 do
    local levels, level = {}, 0
    for line = 1, 12 do
      -- every other structure steps a level at a time; the rest jump, so
      -- folds within folds can share their first or last line
      level = structure % 2 == 0 and math.random(0, 3) or math.max(0, math.min(3, level + math.random(-1, 1)))
      levels[line] = level
    end
    indent(levels)
    local exists = existing(#levels)
    local function note(what, s, e, got)
      if #wrong < 5 then
        wrong[#wrong + 1] = ("%s: levels %s, close_exact(%d, %d): %s"):format(what, table.concat(levels), s, e, got)
      end
    end
    for s = 1, #levels - 1 do
      for e = s + 1, #levels do
        vim.cmd("normal! zR")
        local did, after = folds.close_exact(s, e), keys()
        local should = exists[s .. ":" .. e] == true
        if did ~= should or after ~= (should and (s .. ":" .. e) or "") then
          note("from open", s, e, ("%s, closed %s"):format(tostring(did), after))
        end
      end
    end
    local all = vim.tbl_keys(exists)
    table.sort(all)
    for _ = 1, 6 do
      vim.cmd("normal! zR")
      for _, key in ipairs(all) do
        local s, e = key:match("(%d+):(%d+)")
        if math.random() < 0.35 and tonumber(e) > tonumber(s) then
          folds.close_exact(tonumber(s), tonumber(e))
        end
      end
      local before = keys()
      local s = math.random(1, #levels - 1)
      local e = math.random(s + 1, #levels)
      local did, after = folds.close_exact(s, e), keys()
      local shown = vim.fn.foldclosed(s) == s and vim.fn.foldclosedend(s) == e
      if (not did and after ~= before) or (did and not (shown and exists[s .. ":" .. e])) then
        note("with " .. before .. " closed", s, e, ("%s, closed %s"):format(tostring(did), after))
      end
    end
  end
  check("close_exact closes that fold or nothing, on 40 random structures", wrong, {})
  indent(nested)
  folds.close_exact(9, 10)
  folds.close_exact(2, 6)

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
  -- (another buffer with the same lines and the same folds, so that a
  -- restore that did not look would have something to close)
  local other = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(other, 0, -1, false, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  vim.api.nvim_win_set_buf(first, other)
  vim.bo[other].shiftwidth = 2
  vim.cmd("normal! zX")
  vim.cmd("normal! zR")
  check("another buffer with the same folds", { folds.close_exact(9, 10), closed(first) }, { true, "9..10" })
  vim.cmd("normal! zR")
  folds.restore(buf, snapshot)
  check("a window that shows another buffer is passed over", closed(first), "")
  vim.api.nvim_win_set_buf(first, buf)
  check("nothing to restore is no error", pcall(folds.restore, buf, nil), true)

  -- 0 is the current buffer, and none of this moves the cursor: not a
  -- close, not a miss that closes and reopens another fold on its way
  indent(nested)
  folds.close_exact(2, 6)
  check("snapshot(0) is the current buffer's", spans(folds.snapshot(0)[first]), "2..6")
  local zero = folds.snapshot(0)
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(first, { 5, 4 })
  folds.restore(0, zero)
  check("restore(0, ...) closes in it", closed(first), "2..6")
  check("with the cursor where it was, inside the fold", vim.api.nvim_win_get_cursor(first), { 5, 4 })
  vim.cmd("normal! zR")
  check(
    "a miss leaves the cursor too",
    { folds.close_exact(2, 5), vim.api.nvim_win_get_cursor(first) },
    { false, { 5, 4 } }
  )

  -- a window in another tab page is reached like any other
  folds.close_exact(8, 11)
  vim.cmd("tabnew")
  local elsewhere = vim.api.nvim_get_current_win()
  local across = folds.snapshot(buf)
  check("a snapshot reaches a window in another tab page", spans(across[first]), "8..11")
  vim.api.nvim_win_call(first, function()
    vim.cmd("normal! zR")
  end)
  folds.restore(buf, across)
  check("and so does restore", closed(first), "8..11")
  check("without leaving the window it was called from", vim.api.nvim_get_current_win(), elsewhere)
  vim.cmd("tabclose")

  -- folding switched off in the window
  vim.cmd("normal! zR")
  vim.wo.foldenable = false
  -- (Vim keeps which folds are closed and shows, and reports, none)
  local options_set = 0
  local watch = vim.api.nvim_create_autocmd("OptionSet", {
    callback = function()
      options_set = options_set + 1
    end,
  })
  check("with 'nofoldenable' a fold is closed all the same, and nothing shows", {
    folds.close_exact(2, 6),
    vim.fn.foldclosed(2),
    closed(first),
  }, { true, -1, "2..6" })
  check(
    "lines that are no fold close nothing there either",
    { folds.close_exact(2, 5), closed(first) },
    { false, "2..6" }
  )
  vim.api.nvim_del_autocmd(watch)
  check("and the option is left alone, and not seen to be set", { vim.wo.foldenable, options_set }, { false, 0 })
  vim.wo.foldenable = true
  check("with folding switched on again, that fold and no other is closed", {
    vim.fn.foldclosed(2),
    closed(first),
  }, { 2, "2..6" })
  vim.cmd("normal! zR")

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

  -- folds closed inside closed ones: seen, and closed again
  vim.cmd("silent only")
  indent({ 0, 1, 2, 3, 3, 2, 1, 0, 1, 1 })
  local function deep()
    return spans(folds.closed(0, true))
  end
  folds.close_exact(4, 5)
  folds.close_exact(3, 6)
  folds.close_exact(2, 7)
  check("three folds one inside another, all closed: the outermost alone is in sight", closed(), "2..7")
  check("looked into, all three are found, each after the one that holds it", deep(), "2..7 3..6 4..5")
  check("and are left as they were: closed, each inside the other", {
    closed(),
    (function()
      vim.cmd("2foldopen")
      local second = closed()
      vim.cmd("3foldopen")
      return { second, closed() }
    end)(),
  }, { "2..7", { "3..6", "4..5" } })
  vim.cmd("normal! zR")
  folds.close_exact(2, 7)
  folds.close_all({ { start = 4, stop = 5 } })
  local hidden = closed()
  vim.cmd("2foldopen")
  vim.cmd("3foldopen")
  check("a fold of a list that a closed fold hides is closed inside it, and that one closed again", {
    hidden,
    closed(),
  }, { "2..7", "4..5" })
  vim.cmd("normal! zR")
  folds.close_all({
    { start = 2, stop = 7 },
    { start = 3, stop = 6 },
    { start = 9, stop = 10 },
    { start = 30, stop = 40 },
  })
  check(
    "a list of folds, one inside another and one that is no fold: those there are, closed",
    deep(),
    "2..7 3..6 9..10"
  )
  -- two folds that begin on one line, one inside the other (a line two
  -- levels deeper than the one before): the inner one, closed first,
  -- hides nothing of the outer one
  indent({ 0, 2, 2, 1, 1, 0, 3, 3, 2, 1, 0 })
  folds.close_exact(2, 3)
  folds.close_exact(2, 5)
  folds.close_exact(7, 8)
  folds.close_exact(7, 9)
  folds.close_exact(7, 10)
  local same = folds.closed(0, true)
  vim.cmd("normal! zR")
  folds.close_all(same)
  check("a list with folds that begin on the line of the fold round them: every one closed", {
    spans(same),
    deep(),
  }, { "2..5 2..3 7..10 7..9 7..8", "2..5 2..3 7..10 7..9 7..8" })
  -- (the outer one open and counting as closed, the inner one closed on
  -- its first line: both are found)
  vim.cmd("normal! zR")
  folds.close_exact(2, 3)
  folds.visiting = function()
    return { { start = 2, stop = 5 } }
  end
  check("a fold that counts as closed, a closed one inside it beginning on its line: both are found, the outer first", {
    spans(folds.closed(0)),
    deep(),
  }, { "2..5", "2..5 2..3" })
  folds.visiting = nil
  -- (and the inner one alone, where the outer one is closed and hides it)
  vim.cmd("normal! zR")
  folds.close_exact(2, 5)
  folds.close_all({ { start = 2, stop = 3 } })
  check(
    "a fold a closed one hides, beginning on its line: closed inside it, and that one closed again",
    deep(),
    "2..5 2..3"
  )
  indent({ 0, 1, 2, 3, 3, 2, 1, 0, 1, 1 })
  vim.cmd("normal! zR")
  folds.close_exact(3, 6)
  folds.close_exact(2, 7)
  vim.cmd("setlocal nofoldenable")
  check("with folding switched off they are found all the same, and it stays off", { deep(), vim.wo.foldenable }, {
    "2..7 3..6",
    false,
  })
  vim.cmd("setlocal foldenable")

  -- Two folds on the very same lines (the indentation two steps deeper at
  -- once), both closed: Vim tells them apart by nothing but how many times
  -- their lines open. Looked into, both are closed after.
  --- How many times line 2 opens before nothing is closed on it; and it
  --- is closed that many times again.
  local function closings()
    local count = 0
    while vim.fn.foldclosed(2) ~= -1 and count < 9 do
      vim.cmd("normal! 2Gzo")
      count = count + 1
    end
    for _ = 1, count do
      vim.cmd("normal! 2Gzc")
    end
    return count
  end
  indent({ 0, 2, 2, 3, 3, 2, 0 })
  vim.cmd("normal! zR")
  vim.cmd("normal! 4Gzc")
  vim.cmd("normal! 2Gzc")
  vim.cmd("normal! 2Gzc")
  assert(closed() == "2..6" and closings() == 2, "not two folds on the same lines, both closed")
  check(
    "two folds on the same lines, both closed, looked into: what is closed inside the inner one is found",
    deep(),
    "2..6 4..5"
  )
  check("and both are closed after, with the one inside them", { closings(), deep() }, { 2, "2..6 4..5" })
  -- one of the two closed, the other open: looked into, the lines open as
  -- often as before, and no more
  vim.cmd("normal! zR")
  vim.cmd("normal! 4Gzc")
  vim.cmd("normal! 2Gzc")
  assert(closings() == 1, "not one of the two alone closed")
  check("one of the two closed alone, looked into: one is closed after, not both", { deep(), closings() }, {
    "2..6 4..5",
    1,
  })
end)
