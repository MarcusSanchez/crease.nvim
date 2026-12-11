-- The fold line's colours: those the line has when it is open, from
-- treesitter (Lua, C, a language inside another), from Vim's own syntax,
-- from extmarks. With the parsers that come with Neovim.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local line = require("crease.line")
  local helpers = dofile(here .. "/helpers/line_helpers.lua")(t)
  local file, chunks, reads, piece = helpers.file, helpers.chunks, helpers.reads, helpers.piece
  local unsound = helpers.unsound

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
  -- (a word that closes is no bracket: it is not drawn dim behind the
  -- dots, as the bracket a fold hides behind is with its closer)
  check(
    "lua: the `end` is in the colour it has when the fold is open, standing where it is",
    piece(built, "end"),
    { "@keyword.function.lua", 3, 0 }
  )
  check("lua: a branch that ends where the next begins: its `else` is in its own colour too", {
    reads(4, 8),
    piece(chunks(4, 8), "else"),
  }, { "if a then ... elseif b then ... else", { "@keyword.conditional.lua", 8, 0 } })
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

  -- what else colours the open line: extmarks, by priority, if they set a
  -- colour or draw a line under the text or through it
  local ns = vim.api.nvim_create_namespace("crease_test")
  vim.api.nvim_set_hl(0, "CreaseTestColour", { fg = "#ff0000" })
  vim.api.nvim_set_hl(0, "CreaseTestLine", { underline = true })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 15, { end_col = 16, hl_group = "CreaseTestColour", priority = 200 })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "CreaseTestLine", priority = 200 })
  built = chunks(1, 3)
  check("an extmark that sets a colour colours the fold line too; one that only underlines is laid over the colour", {
    piece(built, "f"),
    built[1],
  }, { { "CreaseTestColour", 1, 15 }, { "local", "CreaseTestLine", 1, 0, "local", "@keyword.lua CreaseTestLine" } })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  vim.api.nvim_set_hl(0, "CreaseTestBack", { bg = "#000001" })
  vim.api.nvim_set_hl(0, "CreaseTestBold", { bold = true })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "CreaseTestBack", priority = 200 })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 6, { end_col = 14, hl_group = "CreaseTestBold", priority = 200 })
  check("one that sets a background alone, or bold alone, is not laid", {
    piece(chunks(1, 3), "local"),
    piece(chunks(1, 3), "function"),
  }, { { "@keyword.lua", 1, 0 }, { "@keyword.function.lua", 1, 6 } })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  vim.api.nvim_set_hl(0, "CreaseTestCurl", { undercurl = true, sp = "#ff0000" })
  vim.api.nvim_set_hl(0, "CreaseTestThrough", { strikethrough = true })
  vim.api.nvim_set_hl(0, "CreaseTestPlainTerminal", { cterm = { underline = true } })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "CreaseTestCurl", priority = 200 })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 6, { end_col = 14, hl_group = "CreaseTestThrough", priority = 200 })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 15, { end_col = 16, hl_group = "CreaseTestPlainTerminal", priority = 200 })
  built = chunks(1, 3)
  check("a curl under the text, a line through it, an underline for terminals of 256 colours only: each is laid", {
    built[1][6],
    piece(built, "function"),
    piece(built, "f"),
  }, { "@keyword.lua CreaseTestCurl", { "CreaseTestThrough", 1, 6 }, { "CreaseTestPlainTerminal", 1, 15 } })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  vim.api.nvim_set_hl(0, "CreaseTestGui", { underline = true, cterm = {} })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "CreaseTestGui", priority = 200 })
  check("an underline that is none in a terminal of 256 colours is one all the same", {
    vim.api.nvim_get_hl(0, { name = "CreaseTestGui" }).cterm == nil
      or next(vim.api.nvim_get_hl(0, { name = "CreaseTestGui" }).cterm) == nil,
    chunks(1, 3)[1][2],
  }, { true, "CreaseTestGui" })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  local others = {}
  for _, kind in ipairs({ "underdouble", "underdotted", "underdashed" }) do
    vim.api.nvim_set_hl(0, "CreaseTestKind", { [kind] = true })
    vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "CreaseTestKind", priority = 200 })
    line.forget()
    others[#others + 1] = chunks(1, 3)[1][2]
    vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  end
  check("and the other lines Neovim draws under text: doubled, dotted, dashed", others, {
    "CreaseTestKind",
    "CreaseTestKind",
    "CreaseTestKind",
  })
  -- (under treesitter's own colour by its priority: the colour is on top, the line under the text all the same)
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "CreaseTestLine", priority = 95 })
  check("one of lower priority than the colour is laid under it", chunks(1, 3)[1], {
    "local",
    "@keyword.lua",
    1,
    0,
    "local",
    "CreaseTestLine @keyword.lua",
  })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  -- (the bracket a fold hides behind, and its closer: dim by their topmost group)
  vim.api.nvim_set_hl(0, "CreaseTestBoth", { fg = "#0000ff", underline = true })
  vim.api.nvim_buf_set_extmark(lua, ns, 10, 10, { end_col = 11, hl_group = "CreaseTestBoth", priority = 200 })
  vim.api.nvim_buf_set_extmark(lua, ns, 12, 0, { end_col = 1, hl_group = "CreaseTestColour", priority = 200 })
  check("on a bracket drawn dim, a group that underlines is kept under the dim one; one that only colours is not", {
    chunks(11, 13)[#chunks(11, 13) - 2],
    chunks(11, 13)[#chunks(11, 13)],
  }, {
    { "{", "CreaseEllipsis", 11, 10, "{", "CreaseTestBoth CreaseEllipsis" },
    { "}", "CreaseEllipsis", 13, 0, "}" },
  })
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  -- (a bracket in mid-line coloured by such a group: its closer has that colour, as with any group that colours)
  vim.api.nvim_buf_set_extmark(lua, ns, 13, 4, { end_col = 5, hl_group = "CreaseTestBoth", priority = 200 })
  local closer
  for _, c in ipairs(chunks(14, 16)) do
    closer = (c[1] == ")" and c[3] == 16) and c or closer
  end
  check("a closer takes its bracket's colour from a group that colours and underlines", closer[2], "CreaseTestBoth")
  vim.api.nvim_buf_clear_namespace(lua, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 15, { end_col = 16, hl_group = "CreaseTestColour", priority = 200 })
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "CreaseTestLine", priority = 200 })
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
  -- What opens and what closes a fold, of whatever is no bracket: a
  -- string's quotes, a word, a directive, a fence. Each reads as it does
  -- on its own line when the fold is open. (Vim's own syntax colours
  -- most of these files; the groups are asked of the open line, whatever
  -- a syntax file calls them.)
  local colours = require("crease.line.colours")
  --- The pieces of a fold line that come from the buffer line `lnum` and
  --- are not in the groups that line has there when open.
  local function not_as_open(built, lnum)
    local open = {} -- 0-based column -> groups
    for _, c in ipairs((colours.highlighted(vim.api.nvim_get_current_buf(), lnum, vim.fn.getline(lnum)))) do
      for col = c[4], c[4] + #c[5] - 1 do
        open[col] = c[6] or c[2]
      end
    end
    local out = {}
    for _, c in ipairs(built) do
      if c[3] == lnum and (c[6] or c[2]) ~= open[c[4]] then
        out[#out + 1] = c[1] .. "=" .. (c[6] or c[2])
      end
    end
    return out
  end
  file("py", {
    "class Tree:", --                1
    '    """Doc string', --          2
    "    spanning lines.", --        3
    '    """', --                    4
    'usage = """', --                5
    "text", --                       6
    '"""', --                        7
    "call(a, '''", --                8
    "text", --                       9
    "''', 2)", --                   10
    "t = {", --                     11
    "    1,", --                    12
    "}", --                         13
    "f(a, '''", --                   14
    "text", --                      15
    "''')", --                       16
  })
  check("python: a folded docstring reads through its closing quotes, which are the string's: none dim", {
    reads(2, 4),
    not_as_open(chunks(2, 4), 4),
    piece(chunks(2, 4), '"""') ~= nil and piece(chunks(2, 4), '"""')[1] ~= "CreaseEllipsis",
  }, { '    """Doc string ... """', {}, true })
  check("python: quotes that open a string at a line's end are the string's, and so are the ones that close it", {
    reads(5, 7),
    not_as_open(chunks(5, 7), 5),
    not_as_open(chunks(5, 7), 7),
  }, { 'usage = """ ... """', {}, {} })
  check("python: the same inside a call, and what follows the closing quotes as it is", {
    reads(8, 10),
    not_as_open(chunks(8, 10), 8),
    not_as_open(chunks(8, 10), 10),
  }, { "call(a, ''' ... ''', 2)", {}, {} })
  check("python: a bracket the fold hides behind is dim still, with its closer", {
    not_as_open(chunks(11, 13), 11),
    not_as_open(chunks(11, 13), 13),
  }, { { "{=CreaseEllipsis" }, { "}=CreaseEllipsis" } })
  -- (a quote closes the string that is open and no bracket: the `)` after
  -- the quotes pairs with the `(` in mid-line, which is not hidden)
  check("python: a bracket after a string's closing quotes pairs with its own opener, and is not dim", {
    reads(14, 16),
    piece(chunks(14, 16), ")"),
  }, { "f(a, ''' ... ''')", { "CreaseText", 16, 3 } })
  file("go", { "var usage = `", "text", "`", "var t = []int{", "\t1,", "}" })
  check("go: a raw string's two quotes are the string's, a brace's two dim", {
    reads(1, 3),
    not_as_open(chunks(1, 3), 1),
    not_as_open(chunks(1, 3), 3),
    not_as_open(chunks(4, 6), 6),
  }, { "var usage = ` ... `", {}, {}, { "}=CreaseEllipsis" } })
  file("sh", { "if a; then", "  x", "fi", "for i in 1 2; do", "  x", "done" })
  check("sh: `fi` and `done` are in their own colours", {
    { reads(1, 3), reads(4, 6) },
    not_as_open(chunks(1, 3), 3),
    not_as_open(chunks(4, 6), 6),
  }, { { "if a; then ... fi", "for i in 1 2; do ... done" }, {}, {} })
  file("c", { "#ifdef A", "int x;", "#endif", "#if B", "int y;", "#else", "int z;", "#endif" }, true)
  check("c: the directive that ends a conditional is in its own colour", {
    { reads(1, 3), reads(4, 8) },
    not_as_open(chunks(1, 3), 3),
    not_as_open(chunks(4, 8), 8),
  }, { { "#ifdef A ... #endif", "#if B ... #endif" }, {}, {} })
  file("md", { "```lua", "x = 1", "```", "~~~", "y", "~~~" })
  check("markdown: the fence that closes a block of code reads as the one that opens it", {
    { reads(1, 3), reads(4, 6) },
    not_as_open(chunks(1, 3), 3),
    not_as_open(chunks(4, 6), 4),
    not_as_open(chunks(4, 6), 6),
  }, { { "```lua ... ```", "~~~ ... ~~~" }, {}, {}, {} })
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
  check("c: arguments wrapped before the brace", reads(15, 18), "void g(int a, int b) { ... }")
  -- (where the line gone on with is the very next, nothing is hidden: no
  -- dots, and after an opening bracket no blank either)
  file("c", { "int none(", ") {", "    return 1;", "}", "int one(", "    int a", ") {", "    return a;", "}" }, true)
  check("c: a bracket closed on the very next line has no dots in it; one closed two lines down has", {
    reads(1, 4),
    reads(5, 9),
  }, { "int none() { ... }", "int one( ... ) { ... }" })
  -- a closer has the colour of the bracket it closes, whatever a comment
  -- or a string on that line holds: an apostrophe, a bracket. (A brace
  -- before a comment at its line's end is the one the fold hides behind,
  -- the comment being no part of the fold line: dim, with its closer.)
  file("c", {
    "if (x) { // don't", --           1
    "    y();", --                    2
    "}", --                           3
    "if (x) { // do not", --          4
    "    y();", --                    5
    "}", --                           6
    'f("(", a, (', --                 7
    "    1", --                       8
    "));", --                         9
    'f("x", a, (', --                10
    "    1", --                      11
    "));", --                        12
  }, true)
  check("c: a closer after a comment with an apostrophe in it is coloured as after one with none", {
    piece(chunks(1, 3), "}")[1],
    piece(chunks(1, 3), "}")[1] == piece(chunks(4, 6), "}")[1],
  }, { "CreaseEllipsis", true })
  check("c: a closer after a string with a bracket in it is coloured as after one with none", {
    piece(chunks(7, 9), ")", 2)[1],
    piece(chunks(7, 9), ")", 2)[1] == piece(chunks(10, 12), ")", 2)[1],
  }, { "@punctuation.bracket.c", true })
  -- and what a comment is, is the language's: Lua's, coloured by its tree
  file("lua", { "local t = { -- see (", "  1,", "}", "local u = { -- it is", "  1,", "}" })
  check("lua: a closer after a comment with an apostrophe in it is coloured as after one with none", {
    piece(chunks(1, 3), "}")[1] ~= "CreaseText",
    piece(chunks(1, 3), "}")[1] == piece(chunks(4, 6), "}")[1],
  }, { true, true })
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
  -- (in several groups: five by the syntax file of Neovim 0.12, one more by a later one)
  check(
    "every cell of the first line is in the group that colours it when open",
    { differ, vim.tbl_count(groups) >= 5 },
    { {}, true }
  )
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
  vim.treesitter.start(md) -- (Neovim 0.12 does it for Markdown by itself, 0.11 does not)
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
