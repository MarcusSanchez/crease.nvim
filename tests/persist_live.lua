-- Folds kept for a file whose folds come from a server: the server answers
-- some time after the file is shown, and until then the window has other
-- folds, among which a fold kept may find nothing to close. Staged on the
-- stand-in server.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local ranges = require("crease.ranges")
  local folds = require("crease.window.folds")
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
  local shown = 0 -- when the file was last shown, the server not answering
  local function waiting(closed, pause)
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
    shown = vim.uv.now() -- (before: the folds kept are closed again while the file is being shown)
    vim.cmd.edit(vim.fn.fnameescape(path))
    t.wait(pause or 400)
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
  -- treesitter's first passes rebuild them and open everything, and after
  -- such a rebuild the folds kept are put back. Staged here by a rebuild
  -- of indentation's folds: another 'shiftwidth' (other levels), and `zx`.
  local function closed()
    return spans(folds.closed(0))
  end
  local function rebuilt_open()
    vim.bo.shiftwidth = 4
    vim.cmd("normal! zx")
    assert(vim.fn.foldlevel(7) == 2 and closed() == "", "no rebuild that opens everything")
  end
  --- A check that tells something only while the watch has yet to look
  --- (first half a second after the folds were closed again).
  local function soon(name, got, want)
    if vim.uv.now() - shown > 400 then
      t.skip(name .. ": too slow to tell, the watch has looked by now")
    else
      check(name, got, want)
    end
  end
  waiting({ 6, 7 })
  check("a fold among the folds there meanwhile is closed again at once", closed(), "6..7")
  rebuilt_open()
  t.wait(700)
  check("while the folds are watched, a rebuild that opens everything is answered: closed again", closed(), "6..7")
  done()
  -- the same at a save that comes before the watch has looked, and once
  -- only: what is opened after it is the user's
  waiting({ 6, 7 }, 50)
  assert(closed() == "6..7", "not closed again at once")
  rebuilt_open()
  persist.save(0)
  soon("a save before the watch has looked puts it back", closed(), "6..7")
  vim.cmd("normal! zR")
  persist.save(0)
  soon("and a second save does not, once it was opened by hand", { closed(), kept() }, { "", "nothing" })
  done()
  -- The server's answer is no such rebuild: what is closed is carried
  -- across it. What was opened by hand before it stays open,
  waiting({ 6, 7 })
  vim.cmd("normal! zR")
  answer()
  t.wait(700)
  check("opened by hand, then the server answers while the folds are watched: it stays open", {
    known(),
    closed(),
  }, { all, "" })
  done()
  -- and what a rebuild opened just before it is put back first
  waiting({ 6, 7 }, 50)
  assert(closed() == "6..7", "not closed again at once")
  rebuilt_open()
  answer()
  soon("a rebuild that opens everything, then the server's answer before the watch has looked: closed", {
    known(),
    closed(),
  }, { all, "6..7" })
  done()
  -- once the watch is over, a rebuild is answered no more
  waiting({ 6, 7 })
  t.wait(2500)
  rebuilt_open()
  t.wait(700)
  persist.save(0)
  check("the watch over, a rebuild is not answered, by a look or at a save", closed(), "")
  done()
  -- and an edit ends the watch: the folds are the user's from then on
  waiting({ 6, 7 }, 50)
  assert(closed() == "6..7", "not closed again at once")
  vim.cmd("normal! 6Gzo") -- (not zR: that sets 'foldlevel', and deeper folds would come closed)
  vim.api.nvim_buf_set_lines(0, 0, 0, false, { "// above" })
  vim.bo.shiftwidth = 4
  vim.cmd("normal! zx")
  persist.save(0)
  soon("after an edit, a save answers no rebuild", closed(), "")
  t.wait(700)
  check("and neither does the watch", closed(), "")
  done()

  -- the options' own code failing as the server answers: caught, said
  -- once, and kept for :checkhealth
  local said, notify = {}, vim.notify
  vim.notify = function(message) ---@diagnostic disable-line: duplicate-set-field
    said[#said + 1] = message
  end
  require("crease").setup({
    persist = {
      skip_window = function()
        if vim.g.failing then
          error("the predicate's own")
        end
        return false
      end,
    },
  })
  waiting({ 5, 8 })
  vim.g.failing = true
  answer()
  t.wait(50)
  vim.g.failing = nil
  check("the options' predicate failing as the server answers: caught and kept, and said once", {
    vim.tbl_keys(require("crease.guard").errors),
    #said,
    (said[1] or ""):match("^crease: closing the folds kept failed") ~= nil,
  }, { { "closing the folds kept" }, 1, true })
  vim.notify = notify
  require("crease.guard").errors, require("crease.guard").counts = {}, {}
  require("crease").setup()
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
