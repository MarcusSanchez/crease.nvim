-- A file changed on disk and read again by Neovim (`:checktime`, as
-- 'autoread' does it): the buffer stays, its text is another, and its
-- server is asked again. What was closed is closed again in the folds of
-- what was read, where the same fold is found there. Staged on the
-- stand-in server.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local ranges = require("crease.ranges")
  local folds = require("crease.window.folds")
  require("crease").setup()
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local server = standin.new()
  vim.filetype.add({ extension = { sfx = "standinft" } })
  server.enable({ "standinft" })

  -- Two blocks that read alike, and a third. The server names each a line
  -- short of its closer.
  local alike = { "if x {", "  y", "}", "" }
  local text = { "if x {", "  y", "}", "", "if x {", "  y", "}", "", "fn b() {", "  z", "}" }
  local rows = { { 0, 1 }, { 4, 5 }, { 8, 9 } }
  --- The rows `above` lines further down.
  local function moved(above, list)
    return vim.tbl_map(function(r)
      return { r[1] + above, r[2] + above }
    end, list or rows)
  end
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
  local function closed(win)
    return spans(folds.closed(win or 0))
  end
  local path
  --- A file of the text, shown, folded by the server.
  local function open(name, lines, answer)
    vim.cmd("silent only")
    path = dir .. "/" .. name
    vim.fn.writefile(lines or text, path)
    server.held = false
    server.ranges = standin.ranges(answer or rows)
    vim.cmd.edit(vim.fn.fnameescape(path))
    vim.bo.shiftwidth = 2 -- (so that indentation folds the file while its server is asked)
    vim.wait(2000, function()
      return ranges.has(0)
    end, 5)
    t.wait(30)
    assert(lines or known() == "1..3 5..7 9..11", name .. ": the server's folds are " .. known())
  end
  --- The file changed on disk to `lines`, read again by Neovim, and the
  --- server's answer for it (`answer`, rows) in.
  local function reread(lines, answer, meanwhile)
    local asked = #server.asked()
    -- (whether every fold stands where it stood: its first line and its
    -- last, each on its row, in what is read)
    local before, was = known(), vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local stands = before ~= "none"
    for s, e in before:gmatch("(%d+)%.%.(%d+)") do
      stands = stands and was[tonumber(s)] == lines[tonumber(s)] and was[tonumber(e)] == lines[tonumber(e)]
    end
    server.held = true
    server.ranges = standin.ranges(answer)
    vim.fn.writefile(lines, path)
    vim.cmd("silent checktime")
    vim.wait(2000, function()
      return #server.asked() > asked
    end, 5)
    t.wait(30)
    assert(vim.deep_equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), lines), "the file was not read again")
    assert(
      known() == (stands and before or "none"),
      ("while its server is asked the folds are %s (they %s where they stood)"):format(
        known(),
        stands and "stand" or "do not stand"
      )
    )
    if meanwhile then
      meanwhile()
    end
    server.held = false
    vim.wait(2000, function()
      server.release()
      return ranges.has(0)
    end, 10)
    t.wait(30)
  end
  local function with(above, lines)
    return vim.list_extend(vim.deepcopy(above), lines or text)
  end

  -- lines added above: every fold is further down
  open("moved.sfx")
  check("the second of two folds that read alike, closed", { folds.close_exact(5, 7), closed() }, { true, "5..7" })
  reread(with({ "// new", "// on disk" }), moved(2))
  check("lines added above: it is closed where it is now", { known(), closed() }, { "3..5 7..9 11..13", "7..9" })

  -- two windows, each with its own
  open("windows.sfx")
  local first = vim.api.nvim_get_current_win()
  vim.cmd("split")
  local second = vim.api.nvim_get_current_win()
  vim.cmd("normal! zR")
  folds.close_exact(9, 11)
  vim.api.nvim_win_call(first, function()
    folds.close_exact(1, 3)
  end)
  check("two windows on the file, a fold closed in each", { closed(first), closed(second) }, { "1..3", "9..11" })
  reread(with({ "// new" }), moved(1))
  check("each window has its own closed again", { closed(first), closed(second) }, { "2..4", "10..12" })

  -- a fold that reads like others is told by its place among them, and
  -- not at all when there are more or fewer of them than before
  open("more.sfx")
  folds.close_exact(5, 7)
  reread(with(alike), vim.list_extend({ { 0, 1 } }, moved(4)))
  check("one more that reads alike: which is which cannot be told, and it stays open", {
    known(),
    closed(),
  }, { "1..3 5..7 9..11 13..15", "" })

  -- the fold is the same if its first line and its length are
  open("renamed.sfx")
  folds.close_exact(9, 11)
  local renamed = vim.deepcopy(text)
  renamed[9] = "fn c() {"
  reread(renamed, rows)
  check("its first line changed on disk: it stays open", { known(), closed() }, { "1..3 5..7 9..11", "" })
  open("longer.sfx")
  folds.close_exact(9, 11)
  local longer = vim.deepcopy(text)
  table.insert(longer, 11, "  w")
  reread(longer, { { 0, 1 }, { 4, 5 }, { 8, 10 } })
  check("a line more in it on disk: it stays open", { known(), closed() }, { "1..3 5..7 9..12", "" })
  open("inside.sfx")
  folds.close_exact(9, 11)
  local inside = vim.deepcopy(text)
  inside[10] = "  zz"
  reread(inside, rows)
  check("another line inside it, the same first line and length: it is closed", closed(), "9..11")

  -- a fold closed by hand while the server has yet to answer stays
  -- closed, if the server has it
  local bodies = { "fn a() {", "  x", "  y", "}", "", "fn b() {", "  z", "  w", "}" }
  local function with_bodies(above)
    return { { above, 2 + above }, { 1 + above, 2 + above }, { 5 + above, 7 + above }, { 6 + above, 7 + above } }
  end
  open("meanwhile.sfx", bodies, with_bodies(0))
  check("a file of functions and their bodies", { known(), folds.close_exact(1, 4) }, { "1..4 2..3 6..9 7..8", true })
  reread(with({ "// new" }, bodies), with_bodies(1), function()
    -- (Vim carries a closed fold across by its place, onto whatever fold
    -- is there now: here the lines 3..4, of 1..4 that were closed)
    check("read again, its server yet to answer: nothing is closed by its place", {
      vim.fn.foldlevel(3),
      closed(),
    }, { 1, "" })
    vim.cmd("normal! 9Gzc")
    check("a fold of the folds there meanwhile, closed by hand", closed(), "8..9")
  end)
  check("it stays closed when the server answers, beside what was closed before", {
    known(),
    closed(),
  }, { "2..5 3..4 7..10 8..9", "2..5 8..9" })

  -- a fold closed inside a closed one: both are found again
  vim.cmd("normal! zR")
  check("a body closed, and the function around it closed", {
    folds.close_exact(3, 4),
    folds.close_exact(2, 5),
    closed(),
  }, { true, true, "2..5" })
  reread(with({ "// new", "// newer" }, bodies), with_bodies(2))
  local around = closed()
  vim.cmd("3foldopen")
  check("read again with a line more above: the function is closed where it is now, and its body inside it", {
    known(),
    around,
    closed(),
  }, { "3..6 4..5 8..11 9..10", "3..6", "4..5" })

  -- a chain closed with its branches closed inside it: the first branch
  -- begins on the chain's own line, and is closed inside it again. (The
  -- branches after it begin on a line the branch before holds: they are
  -- not found again, a known limit.)
  local chain = {
    "fn f() {",
    "  if a {",
    "    one",
    "  } else if b {",
    "    two",
    "    more",
    "  } else {",
    "    three",
    "  }",
    "}",
  }
  local branches = { { 0, 8 }, { 1, 2 }, { 3, 5 }, { 6, 7 } }
  open("chain.sfx", chain, branches)
  vim.cmd("normal! zM")
  local whole = spans(folds.closed(0, true))
  reread(with({ "// new" }, chain), moved(1, branches))
  check(
    "a chain closed with every branch inside it, read again: closed with its first branch (known limit: not the others)",
    {
      whole,
      spans(folds.closed(0, true)),
    },
    { "1..10 2..9 2..4 5..9 5..7 8..9", "2..11 3..10 3..5" }
  )

  -- read again with every fold where it was (a line changed inside a
  -- block, a line more at the end): nothing is opened and closed again
  -- while the server is asked
  open("stands.sfx")
  folds.close_exact(5, 7)
  local stood = vim.deepcopy(text)
  stood[6] = "  Y"
  stood[#stood + 1] = "// more"
  local asked_before = #server.asked()
  server.held = true
  server.ranges = standin.ranges(rows)
  vim.fn.writefile(stood, path)
  vim.cmd("silent checktime")
  vim.wait(2000, function()
    return #server.asked() > asked_before
  end, 5)
  t.wait(30)
  check("read again with every fold where it was: what is closed stays closed while the server is asked", {
    vim.fn.getline(6),
    known(),
    closed(),
  }, { "  Y", "1..3 5..7 9..11", "5..7" })
  server.held = false
  server.release()
  t.wait(100)
  check("and when it has answered", { known(), closed() }, { "1..3 5..7 9..11", "5..7" })

  -- a window in diff mode: its folds are diff's, the lines that are the
  -- same, and stay as diff made them
  local long = {}
  for i = 1, 30 do
    long[i] = "line " .. i
  end
  local other = vim.deepcopy(long)
  other[15] = "another 15"
  vim.fn.writefile(other, dir .. "/other.sfx")
  open("diff.sfx", long, { { 1, 3 } })
  vim.cmd("diffsplit " .. vim.fn.fnameescape(dir .. "/other.sfx"))
  vim.cmd("wincmd p")
  check("in diff mode the lines that are the same are folded away", {
    vim.wo.diff,
    vim.fn.expand("%:t"),
    closed(),
  }, { true, "diff.sfx", "1..8 22..30" })
  local changed = vim.deepcopy(long)
  changed[16] = "line 16, changed on disk"
  reread(changed, { { 1, 3 } })
  -- (line 16 differs now as well: six lines of context after it)
  check("read again in diff mode: the folds are diff's still, for the text as it is", closed(), "1..8 23..30")
  -- (and with the server's fold no longer where it was: its first line
  -- is another, and differs from the other file's as well)
  changed[2] = "line 2, changed on disk"
  reread(changed, { { 1, 3 } })
  check("read again with the server's fold not where it was: diff's folds are left to diff", closed(), "23..30")
  vim.cmd("diffoff!")
  vim.cmd("silent only")

  -- imports stay imports, whatever was added to them
  open("imports.sfx")
  server.ranges = standin.ranges({ { 0, 1, "imports" }, { 4, 5 }, { 8, 9 } })
  vim.api.nvim_buf_set_lines(0, 0, 0, false, {})
  vim.cmd("silent edit!")
  vim.wait(2000, function()
    return ranges.has(0) and closed() ~= ""
  end, 5)
  check("a fold of imports, closed as the file opened", closed(), "1..3")
  reread(with({ "if w {" }), { { 0, 2, "imports" }, { 5, 6 }, { 9, 10 } })
  check(
    "a line more among the imports on disk: they are closed still",
    { known(), closed() },
    { "1..4 6..8 10..12", "1..4" }
  )

  -- nothing closed, nothing closed after
  open("open.sfx")
  reread(with({ "// new" }), moved(1))
  check("with nothing closed, nothing is closed after", closed(), "")

  -- changed on disk a second time before the server has answered for the
  -- first (a tool that writes a file in two steps)
  -- (far enough that the fold is nowhere near its old place: Vim carries
  -- a closed fold across by its place)
  open("twice.sfx")
  folds.close_exact(9, 11)
  local function change(lines, answer)
    local asked = #server.asked()
    server.held = true
    server.ranges = standin.ranges(answer)
    vim.fn.writefile(lines, path)
    vim.cmd("silent checktime")
    vim.wait(2000, function()
      return #server.asked() > asked
    end, 5)
    t.wait(30)
    assert(vim.deep_equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), lines), "the file was not read again")
  end
  change(with({ "// one" }), moved(1))
  change(with({ "// one", "// two", "// three", "// four", "// five" }), moved(5))
  server.held = false
  vim.wait(2000, function()
    server.release()
    return ranges.has(0)
  end, 10)
  t.wait(30)
  check("changed on disk twice before the server answered: it is closed where it is now", {
    known(),
    closed(),
  }, { "6..8 10..12 14..16", "14..16" })

  -- none of this is persistence's: with that switched off it is the same
  require("crease").setup({ persist = { enabled = false } })
  open("off.sfx")
  folds.close_exact(5, 7)
  reread(with({ "// new", "// on disk" }), moved(2))
  check("with persistence switched off, the same", { known(), closed() }, { "3..5 7..9 11..13", "7..9" })
end)
