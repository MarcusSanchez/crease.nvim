-- The caret on a closed fold: the motions walk the fold line as it is
-- drawn, and the real cursor follows to the buffer position each
-- character stands for. On gopls' folds, with the keys of someone who has
-- remapped much (tests/remapped.lua).
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  local line, caret = require("crease.line"), require("crease.caret")
  dofile(here .. "/remapped.lua")()
  vim.fn.writefile({
    "package main",
    "",
    'import "errors"',
    "",
    "func h(",
    "\ta int,",
    "\tb int,",
    ") (int, error) {",
    '\treturn a + b, errors.New("x")',
    "}",
    "",
    "func g() {}",
    "",
    "// one",
    "// two",
    "var z = 1",
  }, "sig.go")
  vim.cmd.edit("sig.go")
  assert(s.ranges(), "sig.go: no folds from gopls")
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  vim.cmd("normal! zR")
  local function key(k)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(k, true, false, true), "x", false)
  end
  --- `,d` on a line.
  local function fold(l)
    vim.cmd(("normal! %dG"):format(l))
    key(",d")
  end
  local function cursor()
    local c = vim.api.nvim_win_get_cursor(win)
    return c[1] .. ":" .. c[2]
  end
  --- The caret's character in the closed fold at the cursor.
  local function drawn()
    local l = vim.api.nvim_win_get_cursor(win)[1]
    local first = vim.fn.foldclosed(l)
    if first == -1 then
      return "none"
    end
    local b = vim.api.nvim_get_current_buf()
    local pieces = line.render(line.build(b, first, vim.fn.foldclosedend(l)), caret.cell_at(win, b, first))
    for _, piece in ipairs(pieces) do
      -- (a piece's group, or its groups, the caret's laid over the text's)
      local groups = type(piece[2]) == "table" and piece[2] or { piece[2] }
      if vim.list_contains(groups, "CreaseCaret") then
        return piece[1]
      end
    end
    return "none"
  end
  fold(6)
  check("the parameters are folded", s.span(5), "5..8")
  -- the drawn line's cells stand for buffer positions on the first and last line
  local cells = {}
  for _, c in ipairs(line.cells(line.build(buf, 5, 8))) do
    cells[#cells + 1] = c.ch .. (c.lnum and (c.lnum .. "." .. c.col) or "")
  end
  check(
    "cells",
    table.concat(cells, " "),
    "f5.0 u5.1 n5.2 c5.3  5.4 h5.5 (5.6   . . .   )8.0  8.1 (8.2 i8.3 n8.4 t8.5 ,8.6  8.7 e8.8 r8.9 r8.10 o8.11 r8.12 )8.13  8.14 {8.15"
  )
  check("folding from a hidden line: the caret on the first cell", cursor() .. " " .. drawn(), "5:0 f")
  vim.api.nvim_win_set_cursor(win, { 5, 0 })
  key("$")
  check("$ lands on the `{` of the last line", cursor() .. " " .. drawn(), "8:15 {")
  check("the fold stays closed", vim.fn.foldclosed(8), 5)
  check("the fold line reads the same with the caret", s.text(5), "func h( ... ) (int, error) {")
  key("h")
  key("h")
  check("h h back onto `)`", cursor() .. " " .. drawn(), "8:13 )")
end)
