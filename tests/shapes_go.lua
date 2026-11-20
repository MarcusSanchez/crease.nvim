-- Fold shapes in Go, with gopls: which lines a fold takes, closing bracket
-- and all, and what it reads as closed.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  vim.o.tabstop = 4
  --- A Go file of the lines beside the fixture, shown, its folds from gopls.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    vim.bo.tabstop = 4
    assert(s.ranges(), name .. ": no folds from gopls")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer main.go")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end
  check("folds come from gopls", s.ranges(), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  -- a function: the fold takes its closing brace
  local first = file("first.go", {
    "package main",
    "",
    "func foobar() {}",
    "",
    "func multi() {}",
    "",
    "func unused() {}",
    "",
    "func main() {",
    "\tfoobar()",
    "\tmulti()",
    "\tmulti()",
    "}",
  })
  s.fold(9)
  check("a toggle on func main folds through its closing brace", s.span(9), "9..13")
  check("the } line is inside the fold", vim.fn.getline(13), "}")
  check("the fold line reads as the function on one line", s.text(9), "func main() { ... }")
  -- the fold line keeps the open line's colours, and what extmarks colour
  -- on it (brackets in a colour each, as some plugins draw them)
  local ns = vim.api.nvim_create_namespace("crease_test_shapes")
  vim.api.nvim_set_hl(0, "CreaseTestBracket", { fg = "#ff8800" })
  vim.api.nvim_buf_set_extmark(first, ns, 8, 9, { end_col = 11, hl_group = "CreaseTestBracket", priority = 200 })
  local groups = s.groups(9)
  check("fold line: the func keyword is a keyword", (groups["func"] or ""):match("keyword") ~= nil, true)
  check("fold line: () in the colour an extmark gives it", groups["()"], "CreaseTestBracket")
  check("fold line: the { the fold hides behind is dim like the tail", groups["{"], "CreaseEllipsis")
  check("fold line: the dots are dim", groups[" ... "], "CreaseEllipsis")
  vim.api.nvim_buf_clear_namespace(first, ns, 0, -1)
  done(first, "first.go")

  -- a closer on the fold's last line that pairs with an opener visible on
  -- the first line keeps that opener's colour; only the hidden block's
  -- closer is dim: `x := g(1, func() int { ... })`
  local buf = file("lit.go", {
    "package main",
    "",
    "func g(int, func() int) int { return 0 }",
    "",
    "func f() {",
    "\tx := g(1, func() int {",
    "\t\treturn 2",
    "\t})",
    "\t_ = x",
    "}",
  })
  s.fold(6)
  check("a function literal as an argument reads right", s.text(6), "    x := g(1, func() int { ... })")
  local pieces = s.pieces(6)
  local n = #pieces
  check("the hidden block's } is dim", pieces[n - 1][1] .. "=" .. pieces[n - 1][2], "}=CreaseEllipsis")
  local opener
  for i, piece in ipairs(pieces) do
    if piece[1] == "g" and pieces[i + 1] and pieces[i + 1][1]:sub(1, 1) == "(" then
      opener = pieces[i + 1][2]
    end
  end
  check("the visible ( has a colour", opener ~= nil and opener ~= "CreaseEllipsis", true)
  check("its ) on the fold line takes the same", pieces[n][1] .. "=" .. pieces[n][2], ")=" .. tostring(opener))
  done(buf, "lit.go")

  -- a wrapped signature: the parameter list is a fold of its own, through
  -- its closing `) int {` line; the body that opens there folds from it
  buf = file("sig.go", { "package main", "", "func h(", "\ta int,", "\tb int,", ") int {", "\treturn a + b", "}" })
  s.fold(3)
  check("a toggle on the signature folds the parameters only", s.span(3), "3..6")
  check("the parameters' fold line", s.text(3), "func h( ... ) int {")
  local after, got = false, {}
  for _, piece in ipairs(s.pieces(3)) do
    if piece[1] == " ... " then
      after = true
    elseif after and (piece[1] == ")" or piece[1] == "{") then
      got[piece[1]] = piece[2]
    end
  end
  check("its ) is dim like the ( it pairs with", got[")"], "CreaseEllipsis")
  check("the { opening the visible body is not dim", got["{"] ~= nil and got["{"] ~= "CreaseEllipsis", true)
  s.fold(3)
  check("a toggle again opens the parameters", vim.fn.foldclosed(3), -1)
  s.fold(7)
  check("a toggle in the body folds the body only", s.span(7), "6..8")
  check("the body's fold line", s.text(6), ") int { ... }")
  check("the parameters stay open above it", vim.fn.foldclosed(3), -1)
  s.fold(3)
  check("the parameters over a folded body: the whole function", s.span(3), "3..8")
  check("the whole function's fold line", s.text(3), "func h( ... ) int { ... }")
  s.fold(3)
  check("opening the function keeps the body folded", s.span(6), "6..8")
  check("and the signature open", vim.fn.foldclosed(3), -1)
  done(buf, "sig.go")

  -- a closing line that goes on after its closers (`}, log)`) is in the
  -- fold, and the fold line shows the rest of it once
  buf = file("rest.go", {
    "package main",
    "",
    "func f() {",
    "\tsender, err := mail.New(mail.Config{",
    "\t\tDriver: 1,",
    "\t}, log)",
    "}",
  })
  s.fold(5)
  check("a toggle inside a composite literal folds through `}, log)`", s.span(5), "4..6")
  check("its fold line", s.text(4), "    sender, err := mail.New(mail.Config{ ... }, log)")
  done(buf, "rest.go")

  -- wrapped call arguments fold on their own, from inside them too
  buf = file("args.go", { "package main", "", "func f() {", "\tsrv := server.New(", "\t\tdb,", "\t\tenc,", "\t)", "}" })
  s.fold(6)
  check("a toggle inside wrapped arguments folds them through `)`", s.span(6), "4..7")
  check("the arguments' fold line", s.text(4), "    srv := server.New( ... )")
  done(buf, "args.go")

  -- an import block is folded when the file opens (gopls says it is imports)
  buf = file("imp.go", {
    "package main",
    "",
    "import (",
    '\t"context"',
    '\t"fmt"',
    ")",
    "",
    "var _ = fmt.Sprint(context.TODO())",
  })
  check("the imports are folded as the file opens", s.span(4), "3..6")
  check("the imports' fold line", s.text(3), "import ( ... )")
  check("the rest of the file is open", vim.fn.foldclosed(8), -1)
  -- a fold that appears after an edit comes out open: Vim makes it closed
  -- while another fold (the imports) is closed
  vim.fn.append(8, { "func g() {", "\tfmt.Print()", "}" })
  vim.wait(5000, function()
    return vim.fn.foldlevel(10) > 0
  end, 50)
  t.wait(300)
  check("a region added by an edit is open", vim.fn.foldclosed(9), -1)
  check("the imports stay folded", s.span(4), "3..6")
  done(buf, "imp.go")

  -- a folded error check reads as the one line it is, `{ return err }` dim
  buf = file("ret.go", {
    "package main",
    "",
    "func f() error {",
    "\tif err := g(); err != nil {",
    "\t\treturn err",
    "\t}",
    "\tif err := g(); err != nil {",
    '\t\treturn fmt.Errorf("g: %w", err)',
    "\t}",
    "\tif true {",
    "\t\treturn nil",
    "\t}",
    "\treturn nil",
    "}",
  })
  s.fold(5)
  check("a folded `return err` check is one line", s.text(4), "    if err := g(); err != nil { return err }")
  pieces = s.pieces(4)
  check(
    "`{ return err }` is one dim piece",
    pieces[#pieces][1] .. "=" .. pieces[#pieces][2],
    "{ return err }=CreaseEllipsis"
  )
  check("the condition keeps its colours", pieces[2][2] ~= "CreaseEllipsis", true)
  s.fold(8)
  check(
    "an error wrapped on its way back is one line too",
    s.text(7),
    '    if err := g(); err != nil { return fmt.Errorf("g: %w", err) }'
  )
  s.fold(11)
  check("a body that returns no error folds the usual way", s.text(10), "    if true { ... }")
  done(buf, "ret.go")

  -- a block comment folds with its closer: `/* ... */`
  buf = file("blk.go", { "package main", "", "/*", "Package doc", "spanning lines", "*/", "func f() {}" })
  s.fold(4)
  check("a block comment folds through its closer", s.span(4), "3..6")
  check("a block comment's fold line", s.text(3), "/* ... */")
  done(buf, "blk.go")

  -- a folded string of several lines closes its quote on the fold line
  buf = file("str.go", { "package main", "", "var q = `", "select 1", "`", "", "var r = []string{`", "a", '`, "b"}' })
  s.fold(3)
  check("a folded raw string shows its closing quote", s.text(3), "var q = ` ... `")
  pieces = s.pieces(3)
  local opening
  for i = #pieces - 2, 1, -1 do
    if pieces[i][1] == "`" then
      opening = pieces[i][2]
      break
    end
  end
  check(
    "both quotes dim like the dots",
    pieces[#pieces][1] .. "=" .. pieces[#pieces][2] .. " " .. tostring(opening),
    "`=CreaseEllipsis CreaseEllipsis"
  )
  done(buf, "str.go")
end)
