-- The helpers the suites lean on: that the check on a fold line's pieces
-- notices what it is there to notice. Pieces as the builder makes them,
-- then tampered with one way at a time.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
lib.run(function(t)
  local pieces = dofile(here .. "/helpers/pieces.lua")
  local line = require("crease.line")
  require("crease").setup()
  vim.cmd.edit(vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h") .. "/helpers.txt")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "\tfoo(", "\t\ta,", "\t) + bar(", "\t\tb", "\t)" })
  vim.bo.tabstop = 4
  local buf = vim.api.nvim_get_current_buf()
  local function built()
    return line.build(buf, 1, 3)
  end
  --- How many faults are found in the pieces once they are changed.
  local function faults(change)
    local b = built()
    change(b)
    return #pieces(buf, 1, 3, b)
  end
  local text = {}
  for _, c in ipairs(built()) do
    text[#text + 1] = c[1]
  end
  t.check("the fold line the pieces are of", table.concat(text), "    foo( ... ) + bar(")
  t.check("as it is built it is sound", pieces(buf, 1, 3, built()), {})
  t.check("its first piece and its last have places, the first on the first line, the last on the last", {
    built()[1][3],
    built()[#built()][3],
  }, { 1, 3 })
  t.check("a piece drawn as something other than what it stands for is a fault", {
    faults(function(b)
      b[1][1] = (b[1][1]:gsub("o", "Q"))
    end) > 0,
  }, { true })
  t.check("a piece that says it stands where something else does is a fault", {
    faults(function(b)
      b[1][4] = b[1][4] + 1
    end) > 0,
  }, { true })
  t.check("a piece cut from a line above the piece before it is a fault, right though its own place is", {
    faults(function(b)
      b[#b] = { "foo", "CreaseText", 1, 1, "foo" }
    end) > 0,
  }, { true })
  t.check("a piece from a line outside the fold is a fault", {
    faults(function(b)
      b[#b] = { ")", "CreaseText", 5, 1, ")" }
    end) > 0,
  }, { true })
  t.check("a piece with no place that is no dots and no blank is a fault", {
    faults(function(b)
      table.insert(b, 2, { "x", "CreaseText" })
    end) > 0,
  }, { true })
  t.check("dots, the closing dots and a blank have no place and are no fault", {
    #pieces(buf, 1, 3, { { " ... ", "CreaseEllipsis" }, { " ...", "CreaseEllipsis" }, { " ", "CreaseEllipsis" } }),
  }, { 0 })

  -- the sweep of a file that treesitter folds: a fold on other lines than
  -- treesitter's own is a fault, though it closes as what it is
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  vim.cmd.edit(vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h") .. "/helpers.lua")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "local function a()", "  if x then", "    y()", "  end", "end" })
  vim.wait(5000, function()
    return vim.fn.foldlevel(3) == 2
  end, 10)
  local unclosed, unsound, count = s.sweep()
  t.check(
    "a file treesitter folds, swept as it is: two folds and no fault",
    { unclosed, unsound, count },
    { {}, {}, 2 }
  )
  vim.wo[0][0].foldexpr = "v:lua.vim.treesitter.foldexpr(v:lnum + 1)"
  vim.cmd("normal! zx")
  vim.wait(5000, function()
    return vim.fn.foldlevel(2) == 2
  end, 10)
  unclosed = s.sweep()
  t.check("with every fold a line too high the sweep finds fault", #unclosed > 0, true)
end)
