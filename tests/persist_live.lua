-- Folds kept for a file whose folds come from a server: the server answers
-- some time after the file is shown, and until then the window has other
-- folds, among which a fold kept may find nothing to close. Staged on the
-- stand-in server.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")
local standin = dofile(here .. "/server.lua")
lib.run(function(t)
  local check = t.check
  local ranges = require("crease.ranges")
  local folds = require("crease.folds")
  local persist = require("crease.persist")
  require("crease").setup()
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local path = dir .. "/kept.sfx"
  local state = vim.fn.stdpath("state") .. "/crease/" .. path:gsub("[/\\:]", "%%") .. ".json"
  -- By its indentation the file has the folds 2..3 and 6..7. The server
  -- names 1..4 and 5..8 (a line short of each closer, as servers do), and
  -- 6..7 as well: that one is there before it answers and after.
  local text = { "fn a() {", "\tx", "\ty", "}", "let t = (", "\t1,", "\t2,", ");" }
  local server = standin.new()
  --- What the server sends, for the text with `above` lines added on top.
  local function sends(above)
    above = above or 0
    return standin.ranges({ { above, 2 + above }, { 4 + above, 6 + above }, { 5 + above, 6 + above } })
  end
  local all = "1..4 5..8 6..7"
  server.ranges = sends()
  vim.filetype.add({ extension = { sfx = "standinft" } })
  server.enable({ "standinft" })

  local function spans(list)
    local out = {}
    for _, r in ipairs(list or {}) do
      out[#out + 1] = (r[1] or r.start) .. ".." .. (r[2] or r.stop)
    end
    return table.concat(out, " ")
  end
  local function known()
    return ranges.has(0) and spans(ranges.ranges(0)) or "none"
  end
  --- What is kept for the file.
  local function kept()
    if vim.fn.filereadable(state) == 0 then
      return "nothing"
    end
    return spans(vim.json.decode(table.concat(vim.fn.readfile(state), "\n")))
  end
  --- Let the server answer, and wait for its folds.
  local function answer()
    server.held = false
    vim.wait(2000, function()
      server.release()
      return ranges.has(0)
    end, 10)
    t.wait(30)
  end
  --- The file shown, the server not answering: `closed` (a fold of the
  --- server's) is kept for it and still waits for the server.
  local function waiting(closed)
    vim.fn.delete(state) -- (what an earlier case kept would be closed again here)
    vim.fn.writefile(text, path)
    vim.cmd.edit(vim.fn.fnameescape(path))
    answer()
    assert(known() == all, "the server's folds are " .. known())
    vim.cmd("normal! zR")
    assert(folds.close_exact(closed[1], closed[2]), "the fold did not close")
    persist.save(0)
    assert(kept() == spans({ closed }), "kept: " .. kept())
    vim.cmd("bwipeout!")
    server.held = true
    vim.cmd.edit(vim.fn.fnameescape(path))
    t.wait(400)
  end
  local function done()
    answer()
    vim.cmd("bwipeout!")
  end

  waiting({ 5, 8 })
  check("before the server answers, the fold kept has nothing to close", {
    known(),
    vim.fn.foldlevel(6),
    spans(folds.closed(0)),
  }, { "none", 1, "" })
  persist.save(0)
  check("left before the server has answered: the fold still waiting for it stays kept", kept(), "5..8")
  answer()
  check("the server answers: the fold kept is closed among its folds", {
    known(),
    spans(folds.closed(0)),
  }, { all, "5..8" })
  persist.save(0)
  check("and is kept as a closed fold is", kept(), "5..8")
  vim.cmd("normal! zR")
  persist.save(0)
  check("opened by hand after that, it is no longer kept", kept(), "nothing")
  done()

  -- a fold still waiting follows its text, as a closed one does
  waiting({ 5, 8 })
  vim.api.nvim_buf_set_lines(0, 0, 0, false, { "// above" })
  persist.save(0)
  check("a fold still waiting whose text has moved is kept where the text is", kept(), "6..9")
  done()
  waiting({ 5, 8 })
  vim.api.nvim_buf_set_lines(0, 5, 6, false, { "\t9," })
  persist.save(0)
  check("a fold still waiting whose text has changed is no longer kept", kept(), "nothing")
  done()

  -- something closed meanwhile is kept beside it
  waiting({ 5, 8 })
  vim.cmd("normal! 2Gzc")
  check("a fold of the folds there meanwhile, closed by hand", spans(folds.closed(0)), "2..3")
  persist.save(0)
  check("is kept beside the one still waiting", kept(), "5..8 2..3")
  done()

  -- A fold that is among the folds there before the server answers is
  -- closed again at once. For a while after that the folds are watched:
  -- treesitter's first passes rebuild them and open everything, so a
  -- rebuild puts the folds kept back, and what was opened by hand in that
  -- while cannot be told from it.
  waiting({ 6, 7 })
  check("a fold among the folds there meanwhile is closed again at once", spans(folds.closed(0)), "6..7")
  vim.cmd("normal! zR")
  answer()
  t.wait(700)
  check("while the folds are watched, a rebuild closes it again", { known(), spans(folds.closed(0)) }, { all, "6..7" })
  done()
  -- once the watch is over, what was opened by hand stays open
  waiting({ 6, 7 })
  vim.cmd("normal! zR")
  t.wait(2500)
  answer()
  t.wait(700)
  persist.save(0)
  check("the watch over, a fold opened by hand stays open when the server answers, and at a save", {
    known(),
    spans(folds.closed(0)),
  }, { all, "" })
  done()
  -- and an edit ends the watch: the folds are the user's from then on
  waiting({ 6, 7 })
  vim.cmd("normal! zR")
  server.ranges = sends(1)
  vim.api.nvim_buf_set_lines(0, 0, 0, false, { "// above" })
  answer()
  check("after an edit the server answers for the new text", known(), "2..5 6..9 7..8")
  persist.save(0)
  check("after an edit, a save does not close what was opened by hand", spans(folds.closed(0)), "")
  t.wait(700)
  check("and neither does the watch", spans(folds.closed(0)), "")
  server.ranges = sends()
  done()

  -- A fold kept inside another: the outer one closed first, the inner one
  -- cannot be reached, and waits. (No server here: indentation folds.)
  local nested = dir .. "/nested.txt"
  local lines = { "a", "\tb", "\t\tc", "\t\td", "\te", "f" }
  vim.fn.writefile(lines, nested)
  local function entry(start, stop)
    return {
      start = start,
      stop = stop,
      head = lines[start],
      hash = vim.fn.sha256(table.concat(lines, "\n", start, stop)),
    }
  end
  state = vim.fn.stdpath("state") .. "/crease/" .. nested:gsub("[/\\:]", "%%") .. ".json"
  vim.fn.mkdir(vim.fn.fnamemodify(state, ":h"), "p")
  vim.fn.writefile({ vim.json.encode({ entry(2, 5), entry(3, 4) }) }, state)
  vim.cmd.edit(vim.fn.fnameescape(nested))
  t.wait(400)
  check("the outer fold is closed; the inner one is out of reach", spans(folds.closed(0)), "2..5")
  persist.save(0)
  check("the inner one is kept as waiting, and written first", kept(), "3..4 2..5")
  vim.cmd("normal! 2Gzo")
  vim.cmd("normal! 3Gzc")
  check("the outer one opened, the inner one closed by hand", spans(folds.closed(0)), "3..4")
  persist.save(0)
  check("it is kept once, as a closed fold", kept(), "3..4")
  vim.cmd("normal! zR")
  persist.save(0)
  check("and opened, it is no longer kept", kept(), "nothing")
  vim.cmd("bwipeout!")
  -- written inner first, both are closed again
  vim.fn.writefile({ vim.json.encode({ entry(3, 4), entry(2, 5) }) }, state)
  vim.cmd.edit(vim.fn.fnameescape(nested))
  t.wait(400)
  vim.cmd("normal! 2Gzo")
  check("written inner first, the inner one is closed inside the outer one", spans(folds.closed(0)), "3..4")
  vim.cmd("bwipeout!")
end)
