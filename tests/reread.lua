-- A file changed on disk and read again by Neovim (`:checktime`, as
-- 'autoread' does it): the buffer stays, its text is another, and its
-- server is asked again. What was closed is closed again in the folds of
-- what was read, where the same fold is found there. Staged on the
-- stand-in server.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")
local standin = dofile(here .. "/server.lua")
lib.run(function(t)
  local check = t.check
  local ranges = require("crease.ranges")
  local folds = require("crease.folds")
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
  local function open(name)
    vim.cmd("silent! only")
    path = dir .. "/" .. name
    vim.fn.writefile(text, path)
    server.held = false
    server.ranges = standin.ranges(rows)
    vim.cmd.edit(vim.fn.fnameescape(path))
    vim.wait(2000, function()
      return ranges.has(0)
    end, 5)
    t.wait(30)
    assert(known() == "1..3 5..7 9..11", name .. ": the server's folds are " .. known())
  end
  --- The file changed on disk to `lines`, read again by Neovim, and the
  --- server's answer for it (`answer`, rows) in.
  local function reread(lines, answer)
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
    assert(known() == "none", "the server's old folds are still there")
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
end)
