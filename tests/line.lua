-- The fold line as text: what a closed fold reads as, piece by piece, and
-- which buffer position each piece stands for. Without a parser, and with
-- the two that come with Neovim (Lua and C).
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")
local standin = dofile(here .. "/server.lua")
lib.run(function(t)
  local check = t.check
  local line = require("crease.line")
  require("crease").setup()
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local files = 0
  --- A new file of the lines, named with the extension; tabs are 4 wide.
  --- `treesitter`: have treesitter colour it, where Neovim would not by itself.
  local function file(extension, lines, treesitter)
    files = files + 1
    vim.cmd.edit(vim.fn.fnameescape(("%s/line%d.%s"):format(dir, files, extension)))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.tabstop = 4
    if treesitter then
      vim.treesitter.start()
    end
    return vim.api.nvim_get_current_buf()
  end
  local unsound = {} -- chunks that do not stand for the buffer text they say they do
  --- The fold line for lines first..last of the current buffer: its chunks.
  local function chunks(first, last)
    local buf = vim.api.nvim_get_current_buf()
    local built = line.build(buf, first, last)
    local tab = string.rep(" ", vim.bo.tabstop)
    for index, c in ipairs(built) do
      if c[3] then
        local source = vim.api.nvim_buf_get_lines(buf, c[3] - 1, c[3], false)[1] or ""
        -- (the text is what stands there, each tab drawn as one blank or more)
        if
          source:sub(c[4] + 1, c[4] + #c[5]) ~= c[5] or not c[1]:match("^" .. vim.pesc(c[5]):gsub("\t", " +") .. "$")
        then
          unsound[#unsound + 1] = ("%s %d..%d, chunk %d: %s"):format(
            vim.fn.bufname(),
            first,
            last,
            index,
            vim.inspect(c)
          )
        end
      elseif not (c[1] == " ... " or c[1] == " ..." or c[1]:match("^{ return .* }$")) then
        -- (what has no place in the buffer is the dots, or Go's error check in one piece)
        unsound[#unsound + 1] = ("%s %d..%d, chunk %d has no place: %s"):format(
          vim.fn.bufname(),
          first,
          last,
          index,
          vim.inspect(c)
        )
      elseif c[4] or c[5] then
        unsound[#unsound + 1] = ("%s %d..%d, chunk %d has a column and no line"):format(
          vim.fn.bufname(),
          first,
          last,
          index
        )
      end
    end
    return built
  end
  --- The same as the text it shows.
  local function reads(first, last)
    local out = {}
    for _, c in ipairs(chunks(first, last)) do
      out[#out + 1] = c[1]
    end
    return table.concat(out)
  end
  --- The chunk whose text is `text`: its group, line and column.
  local function piece(built, text, nth)
    local seen = 0
    for _, c in ipairs(built) do
      if c[1] == text then
        seen = seen + 1
        if seen == (nth or 1) then
          return { c[2], c[3], c[4] }
        end
      end
    end
  end

  -- without a parser -----------------------------------------------------------------------

  file("txt", { "func main() {", "  x", "}" })
  check("a block reads as its first line, dots, and its closer", reads(1, 3), "func main() { ... }")
  check("as pieces: the line, the bracket the fold hides behind, the dots, the closer where it stands", chunks(1, 3), {
    { "func main() ", "CreaseText", 1, 0, "func main() " },
    { "{", "CreaseEllipsis", 1, 12, "{" },
    { " ... ", "CreaseEllipsis" },
    { "}", "CreaseEllipsis", 3, 0, "}" },
  })
  file("txt", { "x = f(", "  1", ");", "y = [", "  1,", "  2]", "z = {", "  1", "}," })
  check("a closer keeps the `;` or `,` after it", { reads(1, 3), reads(7, 9) }, { "x = f( ... );", "z = { ... }," })
  check("a last line that starts with no closer: dots and no more", reads(4, 6), "y = [ ...")
  file("txt", { "call(a, {", "  x", "})" })
  check("two closers on the last line, the second for a bracket in mid-line", reads(1, 3), "call(a, { ... })")
  check("the first dim as the bracket the fold hides behind, the second plain as the bracket it closes", {
    piece(chunks(1, 3), "}"),
    piece(chunks(1, 3), ")"),
  }, { { "CreaseEllipsis", 3, 0 }, { "CreaseText", 3, 1 } })
  file("txt", { "fn send(", "  a,", ") -> R {", "  body", "}" })
  check("a fold that ends on a line with more after its closer shows that too", reads(1, 3), "fn send( ... ) -> R {")
  check("where each piece of that last line stands", {
    piece(chunks(1, 3), ")"),
    piece(chunks(1, 3), " -> R {"),
  }, { { "CreaseEllipsis", 3, 0 }, { "CreaseText", 3, 1 } })
  check("and the fold from that line on reads from it", reads(3, 5), ") -> R { ... }")
  file("txt", { "if a &&", "   b", "{", "  x", "}" })
  check("a fold that ends on the line opening the body shows that line", reads(1, 3), "if a && ... {")
  file("txt", { "\tfoo(", "\t\ta", "\t)" })
  check("tabs are shown at their width, and stand for themselves", chunks(1, 3), {
    { "    foo", "CreaseText", 1, 0, "\tfoo" },
    { "(", "CreaseEllipsis", 1, 4, "(" },
    { " ... ", "CreaseEllipsis" },
    { ")", "CreaseEllipsis", 3, 1, ")" },
  })

  -- imports
  file("txt", { "import os", "import sys", "from a import b", "", "import (", '  "a"', '  "b"', ")" })
  check(
    "a run of import lines reads as the word and dots",
    { reads(1, 3), reads(1, 2) },
    { "import ...", "import ..." }
  )
  check("one import over several lines keeps its brackets", reads(5, 8), "import ( ... )")
  file("txt", { "from a import b", "from c import d" })
  check("a run that starts with `from`", reads(1, 2), "from ...")
  file("txt", { "import a,", "  b", "x = 1" })
  check("one import that wraps, with no bracket, is a line like any other", reads(1, 2), "import a, ...")
  -- by the server's word: Go's `import (` block is one, and keeps its brackets
  local block = file("txt", { "import (", '  "a"', '  "b"', ")", "", "x" })
  local go_server = standin.new()
  go_server.ranges = standin.ranges({ { 0, 2, "imports" } })
  go_server.attach(block)
  t.wait(30)
  check("a bracketed block the server calls imports keeps its brackets", {
    require("crease.ranges").kind(0, 1, 4),
    reads(1, 4),
  }, { "imports", "import ( ... )" })
  vim.lsp.get_client_by_id(go_server.client_id):stop()
  vim.wait(2000, function()
    return vim.lsp.get_client_by_id(go_server.client_id) == nil
  end, 5)
  t.wait(30)

  -- block comments
  file("txt", { "/**", " * doc", " */", "/* note", "   more */", "/* a */ {", "  x", "}" })
  check("a block comment closes with its `*/`", { reads(1, 3), reads(4, 5) }, { "/** ... */", "/* note ... */" })
  check("the `*/` stands where it is", piece(chunks(1, 3), "*/"), { "CreaseText", 3, 1 })
  check("a comment that ends on the first line is no block comment", reads(6, 8), "/* a */ { ... }")
  file("txt", { "/* a */ int x = f(", "  1); /* b */" })
  check("nor when the last line ends with a comment of its own", reads(1, 2), "/* a */ int x = f( ...")

  -- a language's own line: Go's error check
  file("go", {
    "\tif err != nil {",
    "\t\treturn err",
    "\t}",
    "\tif x {",
    "\t\treturn nil",
    "\t}",
    "\tif err != nil {",
    "\t\tlog(err)",
    "\t\treturn err",
    "\t}",
    "\tif err != nil {",
    "\t\treturn err",
    "",
    "\t}",
  })
  check("go: an error check reads as the one line it is", reads(1, 3), "    if err != nil { return err }")
  check("go: with the block as one dim piece", chunks(1, 3)[#chunks(1, 3)], { "{ return err }", "CreaseEllipsis" })
  check("go: a block that returns no error reads as any block", reads(4, 6), "    if x { ... }")
  check("go: and so does a longer one", reads(7, 10), "    if err != nil { ... }")
  check("go: or one of four lines, though its second is the return", reads(11, 14), "    if err != nil { ... }")
  require("crease").setup({ line = { go_error_check = false } })
  check(
    "go: with `line.go_error_check` off, an error check reads as any block",
    reads(1, 3),
    "    if err != nil { ... }"
  )
  require("crease").setup()
  check(
    "go: and as the one line again with it on, as it is unless said",
    reads(1, 3),
    "    if err != nil { return err }"
  )
  file("txt", { "\tif err != nil {", "\t\treturn err", "\t}" })
  check("the same lines in another language read as any block", reads(1, 3), "    if err != nil { ... }")

  -- Lua: keywords close, and the colours are the open line's --------------------------------

  local lua = file("lua", {
    "local function f(a)", --        1
    "  return a", --                 2
    "end", --                        3
    "if a then", --                  4
    "  x()", --                      5
    "elseif b then", --              6
    "  y()", --                      7
    "else", --                       8
    "  z()", --                      9
    "end", --                       10
    "local t = {", --               11
    "  1,", --                      12
    "}", --                         13
    "call(a, {", --                 14
    "  x = 1,", --                  15
    "})", --                        16
    "local function g(", --         17
    "  a,", --                      18
    "  b", --                       19
    ")", --                         20
    "  return a", --                21
    "end", --                       22
    "-- one", --                    23
    "-- two", --                    24
    "if a then", --                 25
    "  if b then", --               26
    "    x()", --                   27
    "  end", --                     28
    "  y()", --                     29
    "end", --                       30
    "call(g(1), {", --              31
    "  x = 1,", --                  32
    "})", --                        33
    "if a then", --                 34
    "  x()", --                     35
    "elseif b then", --             36
    "  x()", --                     37
    "elseif c then", --             38
    "  x()", --                     39
    "elseif d then", --             40
    "  x()", --                     41
    "elseif e then", --             42
    "  x()", --                     43
    "elseif f then", --             44
    "  x()", --                     45
    "elseif g then", --             46
    "  x()", --                     47
    "elseif h then", --             48
    "  x()", --                     49
    "end", --                       50
  })
  check("lua: a function reads through its `end`", reads(1, 3), "local function f(a) ... end")
  local built = chunks(1, 3)
  check("lua: the first line is in the colours it has when open", {
    piece(built, "local"),
    piece(built, "function"),
    piece(built, "f"),
  }, { { "@keyword.lua", 1, 0 }, { "@keyword.function.lua", 1, 6 }, { "@function.lua", 1, 15 } })
  check("lua: the `end` is drawn dim, letter by letter, each standing where it is", {
    piece(built, "e"),
    piece(built, "n"),
    piece(built, "d"),
  }, { { "CreaseEllipsis", 3, 0 }, { "CreaseEllipsis", 3, 1 }, { "CreaseEllipsis", 3, 2 } })
  check("lua: an if reads through every branch", reads(4, 10), "if a then ... elseif b then ... else ... end")
  check("lua: one branch alone", reads(6, 7), "elseif b then ...")
  check("lua: a table", reads(11, 13), "local t = { ... }")
  check("lua: the bracket a fold hides behind is dim, with its closer", {
    piece(chunks(11, 13), "{"),
    piece(chunks(11, 13), "}"),
  }, { { "CreaseEllipsis", 11, 10 }, { "CreaseEllipsis", 13, 0 } })
  built = chunks(14, 16)
  check("lua: two closers", reads(14, 16), "call(a, { ... })")
  check("lua: the closer of a bracket in mid-line has that bracket's colour", {
    piece(built, "("),
    piece(built, ")"),
  }, { { "@punctuation.bracket.lua", 14, 4 }, { "@punctuation.bracket.lua", 16, 1 } })
  check("lua: wrapped parameters, then the body", reads(17, 22), "local function g( ... ) ... end")
  check("lua: the parameters alone", reads(17, 20), "local function g( ... )")
  check("lua: the closer the line goes on with is drawn dim, as the bracket it closes", {
    piece(chunks(17, 22), "("),
    piece(chunks(17, 22), ")"),
  }, { { "CreaseEllipsis", 17, 16 }, { "CreaseEllipsis", 20, 0 } })
  check(
    "lua: the line goes on through six lines that close a block, and then to the fold's end",
    reads(34, 50),
    "if a then ... elseif b then ... elseif c then ... elseif d then ... elseif e then ... elseif f then"
      .. " ... elseif g then ... end"
  )
  check("lua: a block closed inside the fold, further in, does not go on the line", reads(25, 30), "if a then ... end")
  check("lua: a comment is a comment's colour, not the spell checker's mark", {
    reads(23, 24),
    chunks(23, 24)[1][2],
  }, { "-- one ...", "@comment.lua" })

  -- what else colours the open line: extmarks, by priority, if they set a colour
  local ns = vim.api.nvim_create_namespace("crease_test")
  vim.api.nvim_set_hl(0, "CreaseTestColour", { fg = "#ff0000" })
  vim.api.nvim_set_hl(0, "CreaseTestLine", { underline = true })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 15, { end_col = 16, hl_group = "CreaseTestColour", priority = 200 })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "CreaseTestLine", priority = 200 })
  built = chunks(1, 3)
  check("an extmark that sets a colour colours the fold line too; one that only underlines does not", {
    piece(built, "f"),
    piece(built, "local"),
  }, { { "CreaseTestColour", 1, 15 }, { "@keyword.lua", 1, 0 } })
  vim.api.nvim_set_hl(0, "CreaseTestOther", { fg = "#00ff00" })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 15, { end_col = 16, hl_group = "CreaseTestOther", priority = 100 })
  check("of two that colour the same place, the one with the higher priority wins", piece(chunks(1, 3), "f"), {
    "CreaseTestColour",
    1,
    15,
  })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(
    lua,
    ns,
    0,
    6,
    { end_row = 1, end_col = 2, hl_group = "CreaseTestColour", priority = 200 }
  )
  check(
    "an extmark that runs on into the next line colours the rest of this one",
    { piece(chunks(1, 3), "function"), piece(chunks(1, 3), "a") },
    { { "CreaseTestColour", 1, 6 }, { "CreaseTestColour", 1, 17 } }
  )
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  -- extmarks as Neovim draws them: by priority against treesitter's own, from
  -- wherever they begin, and not at all without an end
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 6, { hl_group = "CreaseTestColour", priority = 200 })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { virt_text = { { "x", "CreaseTestColour" } }, priority = 200 })
  check("an extmark with no end, or with no group, colours nothing", {
    piece(chunks(1, 3), "local"),
    piece(chunks(1, 3), "function"),
  }, { { "@keyword.lua", 1, 0 }, { "@keyword.function.lua", 1, 6 } })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "CreaseTestColour", priority = 95 })
  check("an extmark of lower priority than treesitter's stays under it", piece(chunks(1, 3), "local"), {
    "@keyword.lua",
    1,
    0,
  })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(
    lua,
    ns,
    2,
    2,
    { end_row = 3, end_col = 2, hl_group = "CreaseTestColour", priority = 200 }
  )
  check("an extmark begun on a line above colours this one from its start", piece(chunks(4, 10), "if"), {
    "CreaseTestColour",
    4,
    0,
  })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  vim.api.nvim_set_hl(0, "CreaseTestTerminal", { ctermfg = 9 })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "CreaseTestTerminal", priority = 200 })
  check("a group with a colour for terminals of 256 colours only is a colour", piece(chunks(1, 3), "local"), {
    "CreaseTestTerminal",
    1,
    0,
  })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  check("the buffer can be named as 0", line.build(0, 1, 3), line.build(lua, 1, 3))
  -- brackets in a colour each (rainbow brackets): a closer has the colour of
  -- the bracket it closes, which is not the nearest one that was opened
  vim.api.nvim_buf_set_extmark(lua, ns, 30, 4, { end_col = 5, hl_group = "CreaseTestColour", priority = 200 })
  vim.api.nvim_buf_set_extmark(lua, ns, 30, 6, { end_col = 7, hl_group = "CreaseTestOther", priority = 200 })
  check("a closer takes the colour of the bracket it closes, past one opened and closed on the line", {
    reads(31, 33),
    piece(chunks(31, 33), ")", 2),
  }, { "call(g(1), { ... })", { "CreaseTestColour", 33, 1 } })
  -- (the bracket is punctuation by treesitter and coloured by the mark: the closer is both)
  local closing
  for _, c in ipairs(chunks(31, 33)) do
    closing = (c[1] == ")" and c[3] == 33) and c or closing
  end
  check("with every group that colours that bracket, not the topmost alone", closing, {
    ")",
    "CreaseTestColour",
    33,
    1,
    ")",
    "@punctuation.bracket.lua CreaseTestColour",
  })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  -- a piece cut from a chunk keeps all of the chunk's groups
  local cut = file("lua", { "-- one   ", "-- two" })
  vim.api.nvim_buf_set_extmark(cut, ns, 0, 0, { end_col = 9, hl_group = "CreaseTestColour", priority = 200 })
  check("a line cut short of its blanks keeps every group it had", chunks(1, 2)[1], {
    "-- one",
    "CreaseTestColour",
    1,
    0,
    "-- one",
    "@comment.lua CreaseTestColour",
  })
  vim.api.nvim_buf_clear_namespace(cut, ns, 0, -1)
  vim.cmd("buffer " .. lua)

  -- C: brackets, with the syntax tree to say where each closes ---------------------------------

  -- (Neovim has a parser for C and does not colour C with it unless told to)
  file("c", {
    "int add(", --                    1
    "    int a,", --                  2
    "    int b", --                   3
    ") {", --                         4
    "    return a + b;", --           5
    "}", --                           6
    "/*", --                          7
    " * doc", --                      8
    " */", --                         9
    "if (a &&", --                   10
    "    b)", --                     11
    "{", --                          12
    "    f();", --                   13
    "}", --                          14
    "void g(int a,", --              15
    "       int b) {", --            16
    "    f();", --                   17
    "}", --                          18
  }, true)
  check("c: a wrapped signature and its body", reads(1, 6), "int add( ... ) { ... }")
  check("c: the signature alone, and the body alone", { reads(1, 4), reads(4, 6) }, { "int add( ... ) {", ") { ... }" })
  check("c: a block comment", { reads(7, 9), chunks(7, 9)[1][2] }, { "/* ... */", "@comment.c" })
  check("c: the line it goes on with has its closer and its bracket dim", {
    piece(chunks(1, 6), ")"),
    piece(chunks(1, 6), "{"),
  }, { { "CreaseEllipsis", 4, 0 }, { "CreaseEllipsis", 4, 2 } })
  check("c: a condition wrapped before its brace", reads(10, 14), "if (a && ... { ... }")
  check("c: the brace it goes on to is dim", piece(chunks(10, 14), "{"), { "CreaseEllipsis", 12, 0 })
  check("c: arguments wrapped before the brace", reads(15, 18), "void g(int a, ... int b) { ... }")
  -- a comment that starts in mid-line and ends on the next: each of its
  -- lines is a comment from where the comment is to where it stops
  file("c", { "int x = 1; /* a long note", " */", "int y;" }, true)
  check("c: a comment over two lines is in the comment's colour on both", {
    reads(1, 2),
    piece(chunks(1, 2), "/* a long note"),
    piece(chunks(1, 2), "*/"),
  }, { "int x = 1; /* a long note ... */", { "@comment.c", 1, 11 }, { "@comment.c", 2, 1 } })

  -- imports by the server's word
  local buf = file("c", { "#include <a.h>", "#include <b.h>", "", "int main(void) {", "    return 0;", "}" }, true)
  local server = standin.new()
  server.ranges = standin.ranges({ { 3, 4 } })
  server.attach(buf)
  t.wait(30)
  check("c: an #include run reads as the word and dots", {
    require("crease.ranges").kind(0, 1, 2),
    reads(1, 2),
    chunks(1, 2)[1],
  }, { "imports", "#include ...", { "#include", "@keyword.import.c", 1, 0, "#include" } })
  vim.lsp.get_client_by_id(server.client_id):stop()
  vim.wait(2000, function()
    return vim.lsp.get_client_by_id(server.client_id) == nil
  end, 5)
  t.wait(30)

  -- Vim's own syntax, where treesitter does not colour the buffer ----------------------------------

  local c = file("c", {
    "static int add(int a, const char *s) { /* note */", --  1
    "    return a + 1; // more", --                           2
    "}", --                                                   3
    "int main(void) {", --                                    4
    "    return 0;", --                                       5
    "}", --                                                   6
  })
  check("a C file on a Neovim as it comes: Vim's syntax colours it, treesitter does not", {
    vim.treesitter.highlighter.active[c] ~= nil,
    vim.bo.syntax,
  }, { false, "c" })
  built = chunks(1, 3)
  check("its fold line reads the same", { reads(1, 3), reads(4, 6) }, {
    "static int add(int a, const char *s) { /* note */ ... }",
    "int main(void) { ... }",
  })
  check("and is in the groups of Vim's syntax, where they stand", {
    piece(built, "static"),
    piece(built, "int"),
    piece(built, "int", 2),
    piece(built, "/*"),
    piece(built, " note "),
  }, {
    { "cStorageClass", 1, 0 },
    { "cType", 1, 7 },
    { "cType", 1, 15 },
    { "cCommentStart", 1, 39 },
    { "cComment", 1, 41 },
  })
  -- each cell against what Neovim itself says stands at that place: the
  -- innermost syntax item that has a look (`cParen` and `cBlock` have
  -- none: what is in them shows through)
  local differ, groups = {}, {}
  for index, cell in ipairs(line.cells(built)) do
    if cell.lnum == 1 and cell.ch ~= " " then
      local stack = vim.inspect_pos(c, 0, cell.col).syntax
      local group = "CreaseText"
      for depth = #stack, 1, -1 do
        if next(vim.api.nvim_get_hl(0, { name = stack[depth].hl_group, link = false })) then
          group = stack[depth].hl_group
          break
        end
      end
      groups[group] = true
      if cell.hl ~= group then
        differ[#differ + 1] = ("cell %d, %s: %s, open %s"):format(index, cell.ch, cell.hl, group)
      end
    end
  end
  check("every cell of the first line is in the group that colours it when open", { differ, vim.tbl_count(groups) }, {
    {},
    5,
  })
  check("what no syntax group colours is plain, the bracket the fold hides behind dim", {
    piece(chunks(4, 6), " main("),
    piece(chunks(4, 6), "{"),
    piece(chunks(4, 6), "}"),
  }, { { "CreaseText", 4, 3 }, { "CreaseEllipsis", 4, 15 }, { "CreaseEllipsis", 6, 0 } })
  -- where a bracket closes is still asked of the syntax tree, which nothing else keeps current here
  file("c", { "int add(", "    int a,", "    int b", ") {", "    return a + b;", "}" })
  check("a wrapped signature in a C file treesitter does not colour", {
    vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] ~= nil,
    reads(1, 6),
    piece(chunks(1, 6), "int"),
  }, { false, "int add( ... ) { ... }", { "cType", 1, 0 } })
  vim.cmd("buffer " .. c)
  -- extmarks colour a line treesitter does not colour, too (semantic tokens)
  vim.api.nvim_buf_set_extmark(c, ns, 0, 11, { end_col = 14, hl_group = "CreaseTestColour", priority = 125 })
  check("an extmark's colour is laid over Vim's syntax as over treesitter's", {
    piece(chunks(1, 3), "add"),
    piece(chunks(1, 3), "static"),
  }, { { "CreaseTestColour", 1, 11 }, { "cStorageClass", 1, 0 } })
  vim.api.nvim_buf_clear_namespace(c, ns, 0, -1)
  -- from another buffer's window: Vim answers about syntax for the current buffer only
  vim.cmd("new")
  check("a buffer that is not the current one is coloured by its own syntax", line.build(c, 1, 3)[1], {
    "static",
    "cStorageClass",
    1,
    0,
    "static",
  })
  vim.cmd("bwipeout!")
  -- treesitter told to colour the buffer, and told to stop
  vim.treesitter.start()
  check("once treesitter colours the buffer, the fold line is in its groups", {
    piece(chunks(1, 3), "static"),
    piece(chunks(1, 3), "add"),
  }, { { "@keyword.modifier.c", 1, 0 }, { "@function.c", 1, 11 } })
  vim.treesitter.stop()
  check(
    "and in Vim's again when it stops",
    { vim.bo.syntax, piece(chunks(1, 3), "static"), piece(chunks(1, 3), " add(") },
    {
      "c",
      { "cStorageClass", 1, 0 },
      { "CreaseText", 1, 10 },
    }
  )
  vim.bo.syntax = ""
  check("with no syntax either, the line is one flat piece", chunks(1, 3)[1], {
    "static int add(int a, const char *s) { /* note */",
    "CreaseText",
    1,
    0,
    "static int add(int a, const char *s) { /* note */",
  })
  vim.bo.syntax = "c"
  file("txt", { "call(a, {", "  x", "})" })
  vim.api.nvim_buf_set_extmark(0, ns, 0, 0, { end_col = 4, hl_group = "CreaseTestColour", priority = 125 })
  vim.api.nvim_buf_set_extmark(0, ns, 0, 4, { end_col = 5, hl_group = "CreaseTestOther", priority = 125 })
  check("a file nothing colours but extmarks: the closer of a bracket in mid-line takes that bracket's", {
    piece(chunks(1, 3), "call"),
    piece(chunks(1, 3), "("),
    piece(chunks(1, 3), ")"),
  }, { { "CreaseTestColour", 1, 0 }, { "CreaseTestOther", 1, 4 }, { "CreaseTestOther", 3, 1 } })
  vim.api.nvim_buf_clear_namespace(0, ns, 0, -1)

  -- closing tags, and what is not one --------------------------------------------------------

  file("txt", { "<div>", "  x", "</div>", "<a", "  href", "/>", "let bits = <<", "  1,", ">>" })
  check("a closing tag closes an element as a bracket closes a block", { reads(1, 3), reads(4, 6) }, {
    "<div> ... </div>",
    "<a ... />",
  })
  check("and is drawn as the tag it is, in one piece", piece(chunks(1, 3), "</div>"), { "CreaseText", 3, 0 })
  check("`>>` closes what `<<` opened, and is no tag", reads(7, 9), "let bits = << ... >>")

  -- lines indented with tabs: a place in the line is not a place in what is drawn ------------------

  file("txt", {
    "\timport a", --     1
    "\timport b", --     2
    "\t/*", --           3
    "\t * x", --         4
    "\t */", --          5
    "\t/*", --           6
    "\tx", --            7
    "\t*/", --           8
    "\t<div>", --        9
    "\t\tx", --         10
    "\t</div>", --      11
    "\tfn send(", --    12
    "\t\ta,", --        13
    "\t) -> R {", --    14
  })
  check("an import run indented with a tab", reads(1, 2), "    import ...")
  check("a block comment indented with tabs", { reads(3, 5), reads(6, 8) }, { "    /* ... */", "    /* ... */" })
  check("its `*/` stands where it is", piece(chunks(3, 5), "*/"), { "CreaseText", 5, 2 })
  check("a closing tag indented with a tab", { reads(9, 11), piece(chunks(9, 11), "</div>") }, {
    "    <div> ... </div>",
    { "CreaseText", 11, 1 },
  })
  check("what follows a closer on a line indented with a tab", reads(12, 14), "    fn send( ... ) -> R {")
  -- a tab is as wide as it is where it stands
  file("txt", { "a\tb = {", "\t1,", "}", "\ta\tb(", "\t1,", "\t)", "\230\151\165\tb {", "\t1", "}" })
  check("a tab after text reaches to the next tab stop, and no further", chunks(1, 3)[1], {
    "a   b = ",
    "CreaseText",
    1,
    0,
    "a\tb = ",
  })
  check("tabs of two widths on a line: two pieces, in each of which a tab has one width", {
    chunks(4, 6)[1],
    chunks(4, 6)[2],
    reads(4, 6),
  }, { { "    a", "CreaseText", 4, 0, "\ta" }, { "   b", "CreaseText", 4, 2, "\tb" }, "    a   b( ... )" })
  check("after a character two columns wide", chunks(7, 9)[1][1], "\230\151\165  b ")
  vim.bo.vartabstop = "2,6"
  check("tab stops of several widths", reads(4, 6), "  a     b( ... )")
  vim.bo.vartabstop = ""
  -- a line the fold line goes on with loses its indentation, however it is made up
  -- (a tab, a blank and a tab, two blanks and a tab: tabs of three widths, so three pieces)
  local indent = "\t \t  \t"
  file("lua", { indent .. "if a then", "x()", indent .. "else", "y()", indent .. "end" })
  check(
    "an indentation of several pieces is dropped whole from a line that is gone on with",
    reads(1, 5),
    string.rep(" ", 12) .. "if a then ... else ... end"
  )
  local buf = file("txt", { "/*", " x", " */  " })
  check("blanks after a block comment's end are not drawn, and are no cells", {
    reads(1, 3),
    #line.cells(line.build(buf, 1, 3)),
  }, { "/* ... */", 9 })

  -- what a fold line goes on with: by the folds inside the fold ---------------------------------

  -- A function's parameters end on the line its body starts on; an if's
  -- first branch on the line the next begins. The folds a server gives
  -- say so, parser or no parser. (A file with no parser here.)
  --- The file's lines, folded as a server would answer: pairs of 0-based rows.
  local function served(lines, rows)
    local b = file("txt", lines)
    local folder = standin.new()
    folder.ranges = standin.ranges(rows)
    folder.attach(b)
    vim.wait(2000, function()
      return require("crease.ranges").has(b)
    end, 5)
    local known = {}
    for _, r in ipairs(require("crease.ranges").ranges(b)) do
      known[#known + 1] = r[1] .. ".." .. r[2]
    end
    return table.concat(known, " "),
      function()
        vim.lsp.get_client_by_id(folder.client_id):stop()
        vim.wait(2000, function()
          return vim.lsp.get_client_by_id(folder.client_id) == nil
        end, 5)
        t.wait(30)
      end
  end
  local known, over = served({ "func h(", "  a int,", ") int {", "  return a", "}" }, { { 0, 1 }, { 2, 3 } })
  check(
    "no parser: a wrapped signature, by the folds the server gives",
    { known, reads(1, 5), reads(1, 3), reads(3, 5) },
    {
      "1..5 1..3 3..5",
      "func h( ... ) int { ... }",
      "func h( ... ) int {",
      ") int { ... }",
    }
  )
  check("no parser: the line it goes on with has its closer and its bracket dim", {
    piece(chunks(1, 5), ")"),
    piece(chunks(1, 5), "{"),
    piece(chunks(1, 5), " int "),
  }, { { "CreaseEllipsis", 3, 0 }, { "CreaseEllipsis", 3, 6 }, { "CreaseText", 3, 1 } })
  over()
  known, over = served(
    { "if a {", "  x", "} else if b {", "  y", "} else {", "  z", "}" },
    { { 0, 1 }, { 2, 3 }, { 4, 5 } }
  )
  check("no parser: a chain of three branches, each through the next one's first line", { reads(1, 7), reads(1, 3) }, {
    "if a { ... } else if b { ... } else { ... }",
    "if a { ... } else if b {",
  })
  over()
  known, over = served({ "if x", "  .y()", "{", "  z", "}" }, { { 0, 3 }, { 2, 3 } })
  check("no parser: a condition wrapped before its brace", { known, reads(1, 5), reads(1, 3) }, {
    "1..5 1..3 3..5",
    "if x ... { ... }",
    "if x ... {",
  })
  over()
  known, over = served({ "if x", "  .y()", "{", "  z", "} else {", "  w", "}" }, { { 0, 3 }, { 2, 3 }, { 4, 5 } })
  check(
    "no parser: a condition wrapped before its brace, and an else after",
    reads(1, 7),
    "if x ... { ... } else { ... }"
  )
  over()
  -- a fold that nothing closes, whose last statement is a block: the
  -- bracket on its last line closes that statement, not the fold
  known, over = served(
    { "case a:", "  x()", "  if b {", "    y()", "  }", "case c:", "  z()" },
    { { 0, 4 }, { 2, 3 }, { 5, 6 } }
  )
  check(
    "no parser: a clause that ends in a block is not closed by that block's bracket",
    { known, reads(1, 5), reads(3, 5) },
    {
      -- (1..3 is a fold the clause should not have: from its first line to
      -- the line its last statement begins on. Known, and for later.)
      "1..5 1..3 3..5 6..7",
      "case a: ...",
      "  if b { ... }",
    }
  )
  over()
  -- a bracket the first line leaves open, with a block inside it that
  -- ends on the last line: the fold line goes on with that block's line
  known, over = served({ "use(", "  () => {", "    x", "  }, [])" }, { { 0, 3 }, { 1, 2 } })
  check("no parser: a call left open whose last argument is a block", { known, reads(1, 4) }, {
    "1..4 2..4",
    "use( ... () => { ... }, [])",
  })
  over()

  known, over = served({ "use(", "  a(", "    f = () => {", "      x", "    }))" }, { { 0, 4 }, { 1, 4 }, { 2, 3 } })
  check(
    "no parser: of two things that end on the last line, the one its first bracket closes",
    { known, reads(1, 5) },
    {
      "1..5 1..3 2..5 3..5",
      "use( ... f = () => { ... }))",
    }
  )
  over()
  -- three brackets opened on one line, each closed on a line of its own:
  -- the fold line goes on with each of those lines in turn, the innermost
  -- bracket's first
  known, over = served({ "a(b(c(", "  1", "), 2", "), 3", ")" }, { { 0, 1 }, { 0, 2 }, { 0, 3 } })
  check("no parser: of the folds that start on a line, the one that ends soonest", { known, reads(1, 5) }, {
    "1..5 1..4 1..3 3..5 3..4 4..5",
    "a(b(c( ... ), 2 ... ), 3 ... )",
  })
  over()

  -- a chain of calls that ends in a block is one statement: the line the
  -- block opens on is the rest of it, and the fold is closed where it ends
  known, over = served({ "x = foo", "  .bar(() => {", "    y", "  });" }, { { 0, 3 }, { 1, 2 } })
  check("no parser: a chain of calls that ends in a block goes on with the last call", { known, reads(1, 4) }, {
    "1..4 2..4",
    "x = foo ... .bar(() => { ... });",
  })
  over()
  -- a condition that goes on after an operator, its brace on the last line of it
  known, over = served({ "if a &&", "  b {", "  x", "}" }, { { 0, 2 }, { 1, 2 } })
  check("no parser: a line that ends in an operator is carried on by the next", { known, reads(1, 4) }, {
    "1..4 2..4",
    "if a && ... b { ... }",
  })
  over()

  known, over = served({ "None =>", "  foo(a, {", "    x", "  })," }, { { 0, 3 }, { 1, 2 } })
  check("no parser: a match arm whose value begins on the next line", { known, reads(1, 4) }, {
    "1..4 2..4",
    "None => ... foo(a, { ... }),",
  })
  over()

  -- the same with a parser and no server: by the syntax tree
  file("c", {
    "switch (n) {", --        1
    "case 1:", --             2
    "    x();", --            3
    "    if (b) {", --        4
    "        y();", --        5
    "    }", --               6
    "default:", --            7
    "    z();", --            8
    "}", --                   9
    "r = use(", --           10
    "    f(a, {", --         11
    "        1,", --         12
    "    }));", --           13
  }, true)
  check("c: a clause that ends in a block is not closed by that block's bracket", reads(2, 6), "case 1: ...")
  check(
    "c: a call left open whose last argument ends on the last line goes on with it",
    reads(10, 13),
    "r = use( ... f(a, { ... }));"
  )
  file("lua", { "local x = foo", "  :bar(function()", "    return 1", "  end)", "y = 1" })
  check(
    "lua: a chain of calls that ends in a block goes on with the last call",
    reads(1, 4),
    "local x = foo ... :bar(function() ... end)"
  )
  file("c", { "if (a)", "    for (;;) {", "        f();", "    }", "g();" }, true)
  check("c: a statement under an if with no braces is no part of the if's line", reads(1, 4), "if (a) ...")
  file("c", { "if (a)", "{", "    f();", "}" }, true)
  check("c: a brace on a line of its own is the rest of the statement above it", reads(1, 4), "if (a) ... { ... }")

  -- what looks like a closer and closes nothing ---------------------------------------------------

  -- a quote, a backtick or a `>` closes what one of its kind opened; a `#` alone closes nothing
  file("txt", {
    "## Install", --          1
    "text", --                2
    "```", --                 3
    "## Notes", --            4
    "> quote", --             5
    "## Sub", --              6
    "`code` is here", --      7
    "## Said", --             8
    '"Quoted" words', --      9
    "def f():", --           10
    "    x", --              11
    "    # done", --         12
    "var q = `", --          13
    "text", --               14
    "`", --                  15
    'let s = r#"', --        16
    "text", --               17
    '"#;', --                18
    '"""', --                19
    "doc", --                20
    '"""', --                21
  })
  check("a last line that starts with a fence, a quotation mark, a `>` or a `#` is no closer by that", {
    reads(1, 3),
    reads(4, 5),
    reads(6, 7),
    reads(8, 9),
    reads(10, 12),
  }, { "## Install ...", "## Notes ...", "## Sub ...", "## Said ...", "def f(): ..." })
  file("txt", { "x = f(", "  a,", '"b")' })
  check("a quote on the last line does not close a bracket the first line left open", reads(1, 3), "x = f( ...")
  vim.cmd("bprevious")
  check("a quote closes the quote the first line left open", { reads(13, 15), reads(16, 18), reads(19, 21) }, {
    "var q = ` ... `",
    'let s = r#" ... "#;',
    '""" ... """',
  })
  -- a quote that ends a string on the first line opens nothing
  file("txt", { "import a from 'a'", "import b from 'b'", "x = 'a'", "  .y", "  .z" })
  check("imports that end in a quote are a run of imports", reads(1, 2), "import ...")
  check("a first line that ends in a string hides behind no bracket", chunks(3, 5)[1], {
    "x = 'a'",
    "CreaseText",
    3,
    0,
    "x = 'a'",
  })
  file("txt", { "import a", "x = 1", "import b" })
  check("imports with something else between them are no run", reads(1, 3), "import a ...")
  -- blanks at the end of a line are not part of what it says
  file("txt", { "foo {  ", "  x", "}", "\tbar(\t\t", "\t\tx", "\t)", "if a  ", "  b" })
  check("blanks after a line's last word or bracket are not drawn before the dots", {
    reads(1, 3),
    reads(4, 6),
    reads(7, 8),
  }, { "foo { ... }", "    bar( ... )", "if a ..." })

  -- a language inside another: each is coloured by its own rules, as in the open line
  local inside = file("lua", { 'vim.cmd("set number") f({', "  1,", "})" })
  local unlike, languages = {}, {}
  for index, cell in ipairs(line.cells(chunks(1, 3))) do
    if cell.lnum == 1 and cell.ch ~= " " and cell.col < 22 then
      local group = "CreaseText"
      for _, capture in ipairs(vim.inspect_pos(inside, 0, cell.col).treesitter) do
        if capture.capture ~= "spell" and capture.capture ~= "nospell" and capture.capture:sub(1, 1) ~= "_" then
          group = capture.hl_group
        end
      end
      languages[group:match("[^.]+$")] = true
      if cell.hl ~= group then
        unlike[#unlike + 1] = ("cell %d, %s: %s, open %s"):format(index, cell.ch, cell.hl, group)
      end
    end
  end
  check(
    "Vim script inside a Lua string is in Vim script's colours",
    { unlike, languages },
    { {}, { lua = true, vim = true } }
  )

  -- every group that colours a place, lowest first: a code span's backtick
  -- in a Markdown heading is the heading, the code, and a mark that hides
  -- it where hiding is on. Neovim lays each over the one before; the
  -- topmost alone has no colour here, and the backtick would lose its own
  local md = file("md", { "## Install with `lazy`", "text" })
  local apart, deepest = {}, 0
  for _, c in ipairs(line.build(md, 1, 2)) do
    for col = c[3] == 1 and c[4] or 0, c[3] == 1 and c[4] + #c[5] - 1 or -1 do
      local want = {}
      for _, capture in ipairs(vim.inspect_pos(md, 0, col).treesitter) do
        local name = capture.capture
        if name ~= "spell" and name ~= "nospell" and name:sub(1, 1) ~= "_" and want[#want] ~= capture.hl_group then
          want[#want + 1] = capture.hl_group
        end
      end
      deepest = math.max(deepest, #want)
      if (c[6] or c[2]) ~= (want[1] and table.concat(want, " ") or "CreaseText") then
        apart[#apart + 1] = ("column %d: %s, open %s"):format(col, c[6] or c[2], table.concat(want, " "))
      end
    end
  end
  check("a place several groups colour is given all of them, as Neovim itself lists them", {
    vim.treesitter.highlighter.active[md] ~= nil,
    apart,
    deepest >= 3,
  }, { true, {}, true })
  check("the topmost is the piece's group, the rest goes along", {
    line.build(md, 1, 2)[1],
    #line.build(md, 1, 2)[2][6] > #line.build(md, 1, 2)[2][2],
  }, { { "## Install with ", "@markup.heading.2.markdown", 1, 0, "## Install with " }, true })

  -- no parser for a language: found out once, not at every fold line
  file("txt", { "call(a, {", "  x", "})" })
  local asked, get_parser = 0, vim.treesitter.get_parser
  vim.treesitter.get_parser = function(...)
    asked = asked + 1
    return get_parser(...)
  end
  reads(1, 3)
  local first_time = asked
  reads(1, 3)
  reads(1, 3)
  check(
    "that a language has no parser is found out once for a buffer",
    { first_time > 0, asked - first_time },
    { true, 0 }
  )
  -- (what is remembered is the filetype that had no parser)
  vim.cmd("noautocmd setlocal filetype=lua")
  reads(1, 3)
  check("a buffer that has another filetype by now is asked again", asked > first_time, true)
  -- (and a file read again is asked again: a parser may have been installed since)
  file("txt", { "call(a, {", "  x", "})" })
  reads(1, 3)
  local before = asked
  reads(1, 3)
  vim.bo.filetype = vim.bo.filetype
  reads(1, 3)
  check("and one whose filetype is set again, to the same", { asked == before, vim.bo.filetype }, { false, "text" })
  vim.treesitter.get_parser = get_parser

  -- (last: it changes the Lua highlights of this Neovim) captures by their priority
  vim.treesitter.query.set("lua", "highlights", "(identifier) @high\n((identifier) @low (#set! priority 90))")
  file("lua", { "x = {", "  1,", "}" })
  check("of two captures the one of higher priority colours, whichever comes last", piece(chunks(1, 3), "x"), {
    "@high.lua",
    1,
    0,
  })

  check("every piece that names a place in the buffer holds the text that is there", unsound, {})
end)
