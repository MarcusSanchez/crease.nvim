-- The caret on a closed fold: the motions walk the fold line as it is
-- drawn, and the real cursor follows to the buffer position each
-- character stands for. On gopls' folds, with the keys of someone who has
-- remapped much (tests/helpers/remapped.lua).
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

require("crease").setup()
lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  local line, caret = require("crease.line"), require("crease.caret")
  dofile(here .. "/helpers/remapped.lua")()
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
  local function moved()
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
  end

  -- the ends of the line, a count, and leaving the fold
  key("<S-h>")
  check("Shift-H: first cell", cursor() .. " " .. drawn(), "5:0 f")
  key("<S-l>")
  check("Shift-L: last cell", cursor() .. " " .. drawn(), "8:15 {")
  key("_")
  key("3l")
  check("3l counts cells", cursor() .. " " .. drawn(), "5:3 c")
  key("2h")
  check("and 2h back", cursor() .. " " .. drawn(), "5:1 u")
  key("2l")
  vim.cmd("normal! k")
  check("leaving the fold upward drops the caret", cursor() .. " " .. drawn(), "4:0 none")
  vim.cmd("normal! j")
  vim.api.nvim_win_set_cursor(win, { 5, 1 }) -- back onto the fold, at `u`
  key("l")
  check("l from `u`", cursor() .. " " .. drawn(), "5:2 n")
  -- onto the ` ... `: the fold opens where the hidden text begins
  vim.api.nvim_win_set_cursor(win, { 5, 6 })
  key("l")
  check("l from `(` onto the dots opens the fold", vim.fn.foldclosed(5), -1)
  check("cursor on the first hidden line", cursor(), "6:1")
  fold(6)
  vim.api.nvim_win_set_cursor(win, { 8, 0 }) -- the `)` right after the dots
  key("h")
  check("h from `)` onto the dots opens the fold", vim.fn.foldclosed(5), -1)
  check("cursor at the end of the last hidden line", cursor(), "7:6")

  -- Vim's cursor is hidden (a beam in the line's colour) while the caret shows
  fold(6)
  key("$")
  check("caret back", drawn(), "{")
  check("the cursor is hidden while the caret shows", vim.o.guicursor:match("n:ver1%-CreaseHiddenCursor$") ~= nil, true)
  local hl = vim.api.nvim_get_hl(0, { name = "CreaseHiddenCursor" })
  -- (the colour the fold line stands on: the cursor line's where that is
  -- drawn, else a closed fold's, else ordinary text's)
  local function ground(group)
    return vim.api.nvim_get_hl(0, { name = group, link = false }).bg
  end
  local stands_on = (vim.wo.cursorline and ground("CursorLine")) or ground("Folded") or ground("Normal")
  check("in the fold line's colour, both of it", { stands_on ~= nil, hl.bg == stands_on, hl.fg == stands_on }, {
    true,
    true,
    true,
  })
  vim.cmd("normal! k")
  moved()
  check("moving off the fold restores the cursor", vim.o.guicursor:find("CreaseHiddenCursor") == nil, true)
  check("restored to the value from before", caret.hidden(), nil)
  vim.cmd("normal! j")
  key("$")
  -- an edit elsewhere keeps the caret (its character still where it was);
  -- one that moves the character drops it
  check("caret back after the cursor-hide round trip", drawn(), "{")
  vim.api.nvim_buf_set_lines(buf, 9, 10, false, { "}", "" })
  check("an edit elsewhere keeps the caret", drawn(), "{")
  vim.api.nvim_buf_set_text(buf, 7, 0, 7, 0, { " " })
  check("an edit moving its character drops the caret", drawn(), "none")
  vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
  check("and shows the cursor", vim.o.guicursor:find("CreaseHiddenCursor") == nil, true)

  -- a line with two ` ... `: each opens only what it hides
  -- (the edits undone; gopls answers again)
  vim.api.nvim_buf_set_lines(buf, 7, 11, false, { ") (int, error) {", '\treturn a + b, errors.New("x")', "}" })
  vim.wait(10000, function()
    for _, r in ipairs(require("crease.ranges").ranges(buf) or {}) do
      if r[1] == 5 and r[2] == 10 then
        return true
      end
    end
    return false
  end, 50)
  t.wait(300)
  --- The whole function folded: `func h( ... ) (int, error) { ... }`.
  local function whole()
    vim.cmd("normal! zR")
    fold(6) -- parameters
    fold(9) -- body, over the folded parameters: the whole function
  end
  whole()
  check("the whole function is folded", s.span(5) .. " " .. s.text(5), "5..10 func h( ... ) (int, error) { ... }")
  vim.api.nvim_win_set_cursor(win, { 5, 6 }) -- `(`
  key("l")
  check("onto the first dots: the parameters open", vim.fn.foldclosed(6), -1)
  check("the body stays folded", s.span(9), "8..10")
  check("cursor on the first parameter", cursor(), "6:1")
  whole()
  vim.api.nvim_win_set_cursor(win, { 8, 15 }) -- `{`
  key("l")
  check("onto the second dots: the body opens", vim.fn.foldclosed(9), -1)
  check("the parameters stay folded", s.span(6), "5..8")
  check("cursor on the first body line", cursor(), "9:1")
  whole()
  vim.api.nvim_win_set_cursor(win, { 10, 0 }) -- the `}` after the second dots
  key("h")
  check(
    "back onto the second dots: the body opens, parameters folded",
    vim.fn.foldclosed(9) .. " " .. s.span(6),
    "-1 5..8"
  )
  check("cursor at the end of the last body line", cursor(), "9:29")

  -- `,d` closing a fold around the cursor gives it the caret
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(win, { 8, 5 })
  fold(8) -- the body, from its `) (int, error) {` line
  check(",d puts the caret where the cursor was", s.span(8) .. " " .. cursor() .. " " .. drawn(), "8..10 8:5 t")
  -- $ / Shift-L into hidden text: the fold line ends in a ` ... ` or the
  -- dim closer behind it, so the end is inside: that last run opens
  whole()
  vim.api.nvim_win_set_cursor(win, { 5, 0 })
  key("<S-l>")
  check("Shift-L on a line ending `{ ... }`: the body opens", vim.fn.foldclosed(9) .. " " .. s.span(6), "-1 5..8")
  check("cursor at the start of the body's content", cursor(), "9:1")
  vim.cmd("normal! zR")
  fold(15)
  vim.api.nvim_win_set_cursor(win, { 14, 0 })
  key("$")
  check(
    "$ on a line ending in dots: the fold opens, cursor at its content",
    vim.fn.foldclosed(14) .. " " .. cursor(),
    "-1 15:0"
  )
  vim.cmd("normal! zR")
  fold(6)
  vim.api.nvim_win_set_cursor(win, { 5, 0 })
  key("$")
  check("$ on a line ending in a real character: the caret", cursor() .. " " .. drawn(), "8:15 {")

  -- a long line scrolls the window sideways ('nowrap'): the fold line
  -- scrolls with it instead of sitting at column one, and the caret
  -- landing on it scrolls the view back so the caret is in view
  vim.wo.wrap = false -- (Vim's own default wraps, and nothing scrolls)
  vim.cmd("normal! zR")
  fold(6)
  vim.api.nvim_buf_set_lines(buf, 3, 4, false, { "// " .. ("x"):rep(300) })
  vim.api.nvim_win_set_cursor(win, { 4, 280 })
  moved()
  vim.cmd("redraw")
  check("the long line scrolled the window", { vim.wo.wrap, vim.fn.winsaveview().leftcol > 0 }, { false, true })
  check("the fold line scrolled with it", s.text(5), "")
  vim.cmd("normal! j") -- onto the fold
  moved()
  local leftcol = vim.fn.winsaveview().leftcol
  -- (the caret is on the fold line's last cell, 107 columns along: the
  -- least scroll that shows it puts it in the window's last column of 80)
  check("the caret is in view: the window scrolled back no further than it must, as Vim scrolls", {
    vim.api.nvim_win_get_width(0),
    leftcol,
  }, { 80, 27 })
  check(
    "the fold line is scrolled by that much",
    s.text(5),
    vim.fn.strcharpart("func h( ... ) (int, error) {", leftcol)
  )
  key("<S-h>") -- the caret to the first cell
  check("the caret at the start brings the view fully back", vim.fn.winsaveview().leftcol, 0)
  vim.wo.wrap = true
  vim.api.nvim_buf_set_lines(buf, 3, 4, false, { "" })
  assert(s.ranges(), "sig.go: no folds from gopls")

  -- Shift-L into a fold whose content starts with a closed fold: the caret
  -- lands on that fold line's first non-blank, not on column one
  vim.fn.writefile({
    "package main",
    "",
    "func outer() {",
    "\tif true {",
    '\t\tprintln("a")',
    "\t}",
    "}",
  }, "nest.go")
  vim.cmd.edit("nest.go")
  assert(s.ranges(), "nest.go: no folds from gopls")
  local nested = vim.api.nvim_get_current_buf()
  vim.cmd("normal! zR")
  fold(5) -- the if
  fold(3) -- the function, the if closed inside it
  check("the function is folded with the if closed inside", s.span(3) .. " " .. s.text(3), "3..7 func outer() { ... }")
  key("<S-l>")
  check("Shift-L opens the function", vim.fn.foldclosed(3), -1)
  check("the if stays folded", s.span(4), "4..6")
  check("the caret sits on the if line's first non-blank", cursor() .. " " .. drawn(), "4:1 i")
  vim.cmd("normal! zR")
  vim.cmd("buffer sig.go")
  vim.api.nvim_buf_delete(nested, { force = true })
  vim.fn.delete("nest.go")

  -- Off either end of the fold line: with Vim's own 'whichwrap' h and l
  -- stay where they are, as they do at the ends of any line;
  local whichwrap = vim.o.whichwrap
  check("Vim's own 'whichwrap' has neither h nor l", whichwrap:find("[hl]"), nil)
  vim.cmd("normal! zR")
  fold(6)
  vim.api.nvim_win_set_cursor(win, { 5, 0 })
  key("$")
  key("l")
  check("l at the end: the caret stays", cursor() .. " " .. drawn(), "8:15 {")
  key("<S-h>")
  key("h")
  check("h at the start: the caret stays", cursor() .. " " .. drawn(), "5:0 f")
  -- with h and l in it they go to the line above or below, and from
  -- those lines back onto the fold's last or first drawn character
  vim.opt.whichwrap:append("h,l")
  key("$")
  key("l")
  check("l off the end: the line below", cursor() .. " " .. drawn(), "9:0 none")
  key("h")
  check("h from there: back onto the fold's last cell", cursor() .. " " .. drawn(), "8:15 {")
  key("<S-h>")
  key("h")
  check("h off the start: the line above", cursor() .. " " .. drawn(), "4:0 none")
  key("l")
  check("l from there: onto the fold's first cell", cursor() .. " " .. drawn(), "5:0 f")
  key("3h")
  check("a count past the start wraps too", cursor(), "4:0")
  -- and from below a line that ends `{ ... }`, onto its dots: the body opens
  whole()
  vim.api.nvim_win_set_cursor(win, { 11, 0 })
  key("h")
  check(
    "h from below a `{ ... }` line: the body opens",
    vim.fn.foldclosed(9) .. " " .. s.span(6) .. " " .. cursor(),
    "-1 5..8 10:0"
  )

  -- a fold line ending in dots (a comment run): h from below opens it
  vim.cmd("normal! zR")
  fold(15)
  check("the comment run is folded", s.span(14) .. " " .. s.text(14), "14..15 // one ...")
  vim.api.nvim_win_set_cursor(win, { 16, 0 })
  key("h")
  check("h from below onto the dots opens the fold", vim.fn.foldclosed(14), -1)
  check("at the end of its last line", cursor(), "15:5")
  vim.o.whichwrap = whichwrap

  -- arriving from another line, the caret takes the column the cursor
  -- was heading for, and keeps it for the next vertical move
  whole()
  vim.api.nvim_win_set_cursor(win, { 3, 12 })
  moved()
  vim.cmd("normal! jj") -- onto the fold
  moved()
  check("arriving on the fold: the caret at that column", cursor() .. " " .. drawn(), "8:0 )")
  check("curswant kept at the drawn column", vim.fn.winsaveview().curswant, 12)
  vim.cmd("normal! j")
  moved()
  -- (the line below has nothing at that column: the cursor is at its
  -- end, and is heading for the column still)
  check("j off the fold keeps the column", { cursor(), vim.fn.winsaveview().curswant }, { "11:0", 12 })
  vim.cmd("normal! k")
  moved()
  check("k back: the same caret", cursor() .. " " .. drawn(), "8:0 )")
  vim.api.nvim_win_set_cursor(win, { 12, 0 })
  vim.cmd("normal! $")
  moved()
  vim.cmd("normal! kk")
  moved()
  check("arriving after $: the last cell", cursor() .. " " .. drawn(), "10:0 }")
  vim.api.nvim_win_set_cursor(win, { 3, 9 }) -- column 10 is in the ` ... `
  moved()
  vim.cmd("normal! jj")
  moved()
  check(
    "a column in the dots: the cell before them, nothing opens",
    cursor() .. " " .. drawn() .. " " .. vim.fn.foldclosed(5),
    "5:6 ( 5"
  )
  -- Word motions walk the fold line as it is drawn. The fixture's w, e and
  -- b go by search from one word of letters and digits to the next (w
  -- backwards) and pass the dots by; its W, E and B are Vim's own WORD
  -- motions (B, W and E), which open a ` ... ` they cross and go on inside.
  vim.cmd("normal! zR")
  fold(6)
  vim.api.nvim_win_set_cursor(win, { 8, 13 }) -- the `)` after `error`
  key("w") -- previous word start, punctuation skipped
  check("w: previous word start, `error`", cursor() .. " " .. drawn(), "8:8 e")
  local position = vim.lsp.util.make_position_params(win, "utf-8").position
  check("a hover or a diagnostic sees the caret's position", position.line .. ":" .. position.character, "7:8")
  key("w")
  check("w again: `int`", cursor() .. " " .. drawn(), "8:3 i")
  key("w")
  check("w over the ` ... `: passed by, `h` on the first line", cursor() .. " " .. drawn(), "5:5 h")
  check("the fold stays closed", vim.fn.foldclosed(5), 5)
  key("b") -- next word end
  check("b: next word end, `t` of int", cursor() .. " " .. drawn(), "8:5 t")
  vim.api.nvim_win_set_cursor(win, { 8, 0 }) -- `)`
  key("W") -- previous WORD start: `h(` is past the dots
  check("W across the dots opens the fold", vim.fn.foldclosed(5), -1)
  check("and lands on the previous WORD start inside, `int,` of `b int,`", cursor(), "7:3")
  fold(6)
  vim.api.nvim_win_set_cursor(win, { 5, 5 }) -- `h`
  key("E") -- next WORD start: the dots themselves
  check("E onto the dots opens the fold", vim.fn.foldclosed(5), -1)
  check("and lands on the next WORD start inside, `a`", cursor(), "6:1")
  fold(6)
  vim.api.nvim_win_set_cursor(win, { 8, 3 }) -- `int`
  key("B") -- next WORD end
  check("B: next WORD end, the `,` of `int,`", cursor() .. " " .. drawn(), "8:6 ,")
  vim.api.nvim_win_set_cursor(win, { 5, 0 })
  key("$")
  key("e") -- next word start: none left on the line, so the line below
  check("e past the last word: the line below the fold", cursor(), "9:1")
  check("the fold is still closed", s.span(5), "5..8")
  -- word motions go on past the line, into the buffer beyond the fold
  whole()
  vim.api.nvim_win_set_cursor(win, { 10, 0 }) -- the `}`
  key("e") -- next word start: nothing left on the line, `func` two lines down
  check("e past the fold's line: the next word in the buffer", cursor() .. " " .. vim.fn.foldclosed(5), "12:0 5")
  key("w") -- previous word start: back onto the fold line, its last word
  check("w back onto the fold: its last word", cursor() .. " " .. drawn(), "8:8 e")
  -- and from an open line a motion never lands inside a closed fold: it
  -- lands on the fold's line
  vim.api.nvim_win_set_cursor(win, { 12, 5 }) -- `g`
  key("w") -- previous word start: `func`, then `error` on the fold line
  key("w")
  check(
    "w from below a closed fold: onto its line",
    cursor() .. " " .. drawn() .. " " .. vim.fn.foldclosed(5),
    "8:8 e 5"
  )
  -- a WORD motion from below crosses the body's ` ... }` into the body
  vim.api.nvim_win_set_cursor(win, { 11, 0 }) -- the blank line after the function
  key("W") -- previous WORD start: the `}`, then across the dots
  check("W from below: the fold line's `}`", cursor() .. " " .. drawn(), "10:0 }")
  key("W")
  check(
    "W across the body's dots: the body opens, parameters folded",
    vim.fn.foldclosed(9) .. " " .. s.span(6),
    "-1 5..8"
  )
  check("on the body's last WORD start", cursor(), "9:15")
  whole()
  vim.api.nvim_win_set_cursor(win, { 3, 0 })
  key("b") -- next word end: `import`, `errors`, then the fold line's `func`
  key("b")
  key("b")
  check("b from above: onto the fold line's first word", cursor() .. " " .. drawn(), "5:3 c")
  vim.api.nvim_win_set_cursor(win, { 4, 0 })
  key("E") -- next WORD start: the fold line's `func`, then its `h(`
  check("E from above: the fold line's first WORD", cursor() .. " " .. drawn(), "5:0 f")
  key("E")
  check("E again: its second WORD", cursor() .. " " .. drawn(), "5:5 h")
  -- off a fold the motions are as they are anywhere: the fixture's w goes backwards
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(win, { 9, 10 })
  key("w")
  check("w on an open line: previous word start", cursor(), "9:8")

  -- x, X and r change the caret's character with the fold closed; insert
  -- mode opens the fold (as Vim does) and it is closed again after; v opens
  -- it to select from the caret
  --- The buffer's line 8 as it was, and gopls' answer for it in.
  local function restored()
    vim.api.nvim_buf_set_lines(buf, 7, 8, false, { ") (int, error) {" })
    vim.wait(10000, function()
      for _, range in ipairs(require("crease.ranges").ranges(buf) or {}) do
        if range[1] == 5 and range[2] == 8 then
          return true
        end
      end
      return false
    end, 50)
    t.wait(300)
  end
  local function idle()
    vim.api.nvim_exec_autocmds("SafeState", {}) -- what was opened is closed again once Vim is idle
  end
  vim.cmd("normal! zR")
  fold(6)
  vim.api.nvim_win_set_cursor(win, { 8, 5 }) -- the `t` of `(int, error)`
  key("l")
  check("caret on the comma", drawn(), ",")
  key("x")
  check(
    "x deletes it, fold closed, caret on the next character",
    vim.fn.getline(8) .. " " .. s.span(8) .. " " .. drawn(),
    ") (int error) { 5..8  "
  )
  key("X")
  check("X deletes the character before, caret stays", vim.fn.getline(8) .. " " .. drawn(), ") (in error) {  ")
  key("r,")
  check("r replaces it", vim.fn.getline(8) .. " " .. drawn() .. " " .. s.span(8), ") (in,error) { , 5..8")
  key("2x")
  check("a count", vim.fn.getline(8) .. " " .. drawn(), ") (inrror) { r")
  key("iX<Esc>") -- insert before the caret's `r`: `inXrror`
  idle()
  moved() -- (the fixture's Esc stays where the insert ended, after the X)
  check(
    "insert at the caret, then the fold is closed again",
    vim.fn.getline(8) .. " " .. s.span(8),
    ") (inXrror) { 5..8"
  )
  check("caret back, after the inserted character", cursor() .. " " .. drawn(), "8:6 r")
  key("v")
  check(
    "v opens the fold and selects from the caret",
    vim.api.nvim_get_mode().mode .. " " .. cursor() .. " " .. vim.fn.foldclosed(8),
    "v 8:6 -1"
  )
  key("<Esc>")
  idle()
  -- (fed keys leave the cursor a column off here, unlike typed ones: only
  -- the state is checked)
  check(
    "leaving visual mode: the fold closes again, caret back",
    s.span(8) .. " " .. (drawn() ~= "none" and "caret" or "none"),
    "5..8 caret"
  )
  key("viwy") -- a quick yank of the word under the caret
  idle()
  check("viwy: yanked", vim.fn.getreg('"'), "inXrror")
  check(
    "and the fold is closed again, caret at the word's start",
    s.span(8) .. " " .. cursor() .. " " .. drawn(),
    "5..8 8:3 i"
  )
  key("<Esc>")
  restored()
  -- on a chain fold (`func h( ... ) (int, error) { ... }`) the same: the
  -- folds opened for the selection or the insert close again, innermost
  -- first, and the folds not on the cursor's path keep their state
  whole()
  vim.api.nvim_win_set_cursor(win, { 8, 7 })
  key("l") -- caret on `e` of error
  key("viwy")
  idle()
  check("viwy on a chain fold: yanked", vim.fn.getreg('"'), "error")
  check(
    "and the chain is folded again with the same line",
    s.span(5) .. " " .. s.text(5) .. " " .. drawn(),
    "5..10 func h( ... ) (int, error) { ... } e"
  )
  key("iX<Esc>")
  idle()
  moved()
  check("insert on a chain fold: folded again", s.span(5) .. " " .. vim.fn.getline(8), "5..10 ) (int, Xerror) {")
  check("caret after the inserted character", drawn(), "e")
  -- x on a chain fold, and `.` after it: one character each, and the chain
  -- folded as it was
  key("x")
  key(".")
  check(
    "x and `.` on a chain fold: two characters, the chain folded again",
    s.span(5) .. " " .. vim.fn.getline(8) .. " " .. drawn(),
    "5..10 ) (int, Xror) { r"
  )
  -- (innermost first: with the outer one closed first, the ones inside
  -- it could not be reached)
  vim.cmd("normal! 5Gzo")
  check(
    "and inside the chain the parameters are closed and the body open, as they were",
    s.span(6) .. " " .. s.span(9),
    "5..8 -1..-1"
  )
  restored()

  -- off a fold the steps are Vim's own
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(win, { 9, 10 })
  key("$")
  check("$ on an open line", cursor(), "9:29")
  vim.cmd("buffer main.go")
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.fn.delete("sig.go")
end)
