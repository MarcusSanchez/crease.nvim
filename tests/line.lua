-- The fold line as text: what a closed fold reads as, piece by piece, and
-- which buffer position each piece stands for. What it says, whatever
-- colours it: no parser, a stand-in server's folds, the tree for C and Lua.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local line = require("crease.line")
  local helpers = dofile(here .. "/helpers/line_helpers.lua")(t)
  local file, chunks, reads, piece = helpers.file, helpers.chunks, helpers.reads, helpers.piece
  local unsound = helpers.unsound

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
  -- a run whose first import wraps is a run all the same: no one line
  -- stands for it, the first no more than another
  file("txt", { "import {", "  a,", "  b,", '} from "x";', 'import c from "y";', "", "import (", '  "a"', ")" })
  check("a run of imports whose first one wraps in brackets reads as a run", reads(1, 5), "import ...")
  check("one import that wraps in brackets, and a block of them, keep their brackets", { reads(1, 4), reads(7, 9) }, {
    'import { ... } from "x";',
    "import ( ... )",
  })
  file("txt", { "from a import (", "  b,", ")", "import c" })
  check("a run that begins with a wrapped `from` and goes on with an `import`", reads(1, 4), "from ...")
  file("txt", { "import {", "  from,", "  type,", '} from "x";' })
  check(
    "a name inside one import that reads like the start of another is not one",
    reads(1, 4),
    'import { ... } from "x";'
  )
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

  -- closing tags, and what is not one --------------------------------------------------------

  file("txt", { "<div>", "  x", "</div>", "<a", "  href", "/>", "let bits = <<", "  1,", ">>" })
  check("a closing tag closes an element as a bracket closes a block", { reads(1, 3), reads(4, 6) }, {
    "<div> ... </div>",
    "<a ... />",
  })
  check("and is drawn as the tag it is, in one piece", piece(chunks(1, 3), "</div>"), { "CreaseText", 3, 0 })
  check("`>>` closes what `<<` opened, and is no tag", reads(7, 9), "let bits = << ... >>")
  -- (a tag's end keeps its own colour; a closer is dim, each of the two)
  check("as a closer and no tag's end, each `>` of it is dim", {
    piece(chunks(7, 9), ">"),
    piece(chunks(7, 9), ">", 2),
    piece(chunks(4, 6), "/>"),
  }, { { "CreaseEllipsis", 9, 0 }, { "CreaseEllipsis", 9, 1 }, { "CreaseText", 6, 0 } })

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
  local function served(lines, rows, extension)
    local b = file(extension or "txt", lines)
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
  -- (among the closers a line gone on with begins with, the brackets are
  -- dim and a string's quote is not: the quote that ends a template's
  -- string, after the brace of its last placeholder)
  known, over = served({ "foo(`${", "  x", "}`, function() {", "  y", "})" }, { { 0, 1 }, { 2, 3 } })
  check("no parser: a line gone on with begins with a brace and then a quote: the brace is dim, the quote is not", {
    known,
    reads(1, 5),
    piece(chunks(1, 5), "}"),
  }, { "1..5 1..3 3..5", "foo(`${ ... }`, function() { ... })", { "CreaseEllipsis", 3, 0 } })
  over()
  -- (and the comma or semicolon after a bracket that closes is dim with it)
  file("txt", { "t = {", "  {", "    1,", "  },", "}" })
  check("a comma after the bracket that closes a fold is dim, as the bracket is", {
    reads(2, 4),
    piece(chunks(2, 4), "}"),
    piece(chunks(2, 4), ","),
  }, { "  { ... },", { "CreaseEllipsis", 4, 2 }, { "CreaseEllipsis", 4, 3 } })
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
      "1..5 3..5 6..7",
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
    "use(() => { ... }, [])",
  })
  over()

  known, over = served({ "use(", "  a(", "    f = () => {", "      x", "    }))" }, { { 0, 4 }, { 1, 4 }, { 2, 3 } })
  check(
    "no parser: of two things that end on the last line, the one its first bracket closes",
    { known, reads(1, 5) },
    {
      "1..5 2..5 3..5",
      "use( ... f = () => { ... }))",
    }
  )
  over()
  -- three brackets opened on one line, each closed on a line of its own:
  -- the fold line goes on with each of those lines in turn, the innermost
  -- bracket's first
  known, over = served({ "a(b(c(", "  1", "), 2", "), 3", ")" }, { { 0, 1 }, { 0, 2 }, { 0, 3 } })
  check("no parser: of the folds that start on a line, the one that ends soonest", { known, reads(1, 5) }, {
    -- (each bracket's rest after the one inside it: 3..4, 4..5)
    "1..5 1..4 1..3 3..4 4..5",
    "a(b(c( ... ), 2), 3 ... )",
  })
  over()
  -- imports by the server's word, in a language whose word for them the
  -- fold line does not know: a run whose first item wraps
  known, over = served({ "use std::{", "    fmt,", "};", "use std::io;", "", "fn f() {}" }, { { 0, 3, "imports" } })
  check("a run the server calls imports, its first item wrapped: the word and dots", { known, reads(1, 4) }, {
    "1..4",
    "use ...",
  })
  over()
  -- a tag whose attributes wrap: the fold of its head ends on the line
  -- with its `>`, and that line is one to go on with
  known, over = served({ "<a", "  href", ">", "  text", "</a>" }, { { 0, 4 }, { 2, 4 } })
  check("no parser: a tag whose attributes wrap, by the folds", { known, reads(1, 5), reads(1, 3), reads(3, 5) }, {
    "1..5 1..3 3..5",
    "<a ... > ... </a>",
    "<a ... >",
    "> ... </a>",
  })
  over()
  -- a line gone on with begins by closing a bracket the line before left
  -- open in mid-line: that bracket is there to be seen, and its closer is
  -- no dimmer than it
  known, over = served({ "call(a,", "  b", ") {", "  body", "}" }, { { 0, 1 }, { 2, 3 } })
  check("no parser: the closer of a bracket that is not hidden keeps its colour on the line gone on with", {
    known,
    reads(1, 5),
    piece(chunks(1, 5), ") "),
    piece(chunks(1, 5), "{"),
  }, { "1..5 1..3 3..5", "call(a, ... ) { ... }", { "CreaseText", 3, 0 }, { "CreaseEllipsis", 3, 2 } })
  over()
  -- a head that wraps before the word that ends it (`if`, the condition,
  -- `then`, as a formatter writes a long one): the fold line goes on with
  -- that word's line, as it does with a brace on a line of its own
  known, over = served({ "if", "  a", "  and b", "then", "  x", "else", "  y", "end" }, { { 0, 4 }, { 5, 6 } }, "lua")
  check("lua: a condition wrapped before its then", { known, reads(1, 6), reads(1, 8), reads(6, 8) }, {
    "1..8 1..6 6..8",
    "if ... then ... else",
    "if ... then ... else ... end",
    "else ... end",
  })
  over()
  -- (a first line that ends in a string: the quote that closes it opens
  -- nothing, and the head goes on to its `then` all the same)
  known, over = served({ 'if k == "a"', '  or k == "b"', "then", "  x()", "end" }, { { 0, 3 } }, "lua")
  check("lua: a condition wrapped after a string, before its then", { known, reads(1, 5) }, {
    "1..5",
    'if k == "a" ... then ... end',
  })
  over()
  known, over = served(
    { "for _, v in", "  pairs(t)", "do", "  x", "end", "", "while", "  a", "do", "  y", "end" },
    { { 0, 3 }, { 6, 9 } },
    "lua"
  )
  check("lua: a loop's head wrapped before its do", { known, reads(1, 5), reads(7, 11) }, {
    "1..5 7..11",
    "for _, v in ... do ... end",
    "while ... do ... end",
  })
  over()
  known, over = served({ "if [ a ] &&", "   [ b ]", "then", "  x", "fi" }, { { 0, 3 } }, "sh")
  check("sh: a condition wrapped before its then", { known, reads(1, 5) }, { "1..5", "if [ a ] && ... then ... fi" })
  over()
  known, over = served(
    { "if a; then", "  x", "elif [ b ] &&", "     [ c ]", "then", "  y", "fi" },
    { { 0, 1 }, { 2, 5 } },
    "sh"
  )
  check("sh: an elif whose condition wraps before its then", { known, reads(3, 7) }, {
    "1..7 1..3 3..7",
    "elif [ b ] && ... then ... fi",
  })
  over()
  -- (where the word stands on the very next line nothing is hidden before
  -- it, and the head reads whole without it: no dots that hide nothing)
  known, over = served({ "while test $# -ne 0", "do", "  shift", "done" }, { { 0, 2 } }, "sh")
  check("sh: a `do` on the line right under its head is not gone on with", { known, reads(1, 4) }, {
    "1..4",
    "while test $# -ne 0 ... done",
  })
  over()
  -- (only the head's own line: the first one at its indent, not a block
  -- further down that happens to begin with the word)
  known, over = served({ "local t = f", "  .g()", "x = 1", "do", "  y()", "end" }, { { 0, 4 } }, "lua")
  check("lua: a line that opens no block does not go on with a `do` further down", { known, reads(1, 6) }, {
    "1..6",
    "local t = f ... end",
  })
  over()
  -- a branch that ends on a keyword: the folds say where, though the
  -- keyword stands at another indent than the line that opened the branch
  known, over = served({ "if a then", "  x", "  elseif b then", "  y", "end" }, { { 0, 1 }, { 2, 3 } }, "lua")
  check("by the folds: a branch goes on with the keyword that ends it, at whatever indent", { known, reads(1, 5) }, {
    "1..5 1..3 3..5",
    "if a then ... elseif b then ... end",
  })
  over()

  -- a chain of calls that ends in a block is one statement: the line the
  -- block opens on is the rest of it, and the fold is closed where it ends
  known, over = served({ "x = foo", "  .bar(() => {", "    y", "  });" }, { { 0, 3 }, { 1, 2 } })
  check("no parser: a chain of calls that ends in a block goes on with the last call", { known, reads(1, 4) }, {
    "1..4 2..4",
    "x = foo.bar(() => { ... });",
  })
  over()
  -- a condition that goes on after an operator, its brace on the last line of it
  known, over = served({ "if a &&", "  b {", "  x", "}" }, { { 0, 2 }, { 1, 2 } })
  check("no parser: a line that ends in an operator is carried on by the next", { known, reads(1, 4) }, {
    "1..4 2..4",
    "if a && b { ... }",
  })
  over()

  known, over = served({ "None =>", "  foo(a, {", "    x", "  })," }, { { 0, 3 }, { 1, 2 } })
  check("no parser: a match arm whose value begins on the next line", { known, reads(1, 4) }, {
    "1..4 2..4",
    "None => foo(a, { ... }),",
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
    "r = use(f(a, { ... }));"
  )
  file("lua", { "local x = foo", "  :bar(function()", "    return 1", "  end)", "y = 1" })
  check(
    "lua: a chain of calls that ends in a block goes on with the last call",
    reads(1, 4),
    "local x = foo :bar(function() ... end)"
  )
  file("c", { "if (a)", "    for (;;) {", "        f();", "    }", "g();" }, true)
  check("c: a statement under an if with no braces is no part of the if's line", reads(1, 4), "if (a) ...")
  file("c", { "if (a)", "{", "    f();", "}" }, true)
  check("c: a brace on a line of its own is the rest of the statement above it", reads(1, 4), "if (a) { ... }")

  -- `#endif` closes what `#if`, `#ifdef` or `#ifndef` opened, and nothing else
  file("txt", {
    "#ifdef DEBUG", --        1
    '    puts("debug");', --  2
    "#endif", --              3
    "#  ifndef A", --         4
    "int x;", --              5
    "#  else", --             6
    "int y;", --              7
    "#  endif /* A */", --    8
    "int f(void) {", --       9
    "    g();", --           10
    "#endif", --             11
    "#if A", --              12
    "int z;", --             13
    "# define B", --         14
  })
  check("a preprocessor conditional reads through its #endif", { reads(1, 3), reads(4, 8) }, {
    "#ifdef DEBUG ... #endif",
    "#  ifndef A ... #  endif /* A */",
  })
  -- (the word whole, as a closing keyword is: what closes the fold is
  -- `#  endif`, in the colours of its own line and none of it dim; the
  -- comment after it is no part of the closer)
  local word, after, dim = "", "", false
  for _, c in ipairs(chunks(4, 8)) do
    if c[3] == 8 then
      word, after = word .. (c[7] and c[1] or ""), after .. (c[7] and "" or c[1])
      dim = dim or c[2] == "CreaseEllipsis"
    end
  end
  check("the #endif is one closer, the word whole, and none of it dim", { reads(4, 8), word, after, dim }, {
    "#  ifndef A ... #  endif /* A */",
    "#  endif",
    " /* A */",
    false,
  })
  check(
    "an #endif closes nothing but a conditional, and no other `#` line closes one",
    { reads(9, 11), reads(12, 14) },
    {
      "int f(void) { ...",
      "#if A ...",
    }
  )

  -- a conditional's branches, where a server folds them: each reads
  -- through the directive that ends it, and the chain through them all
  known, over = served(
    { "#if A", "int a;", "#elif B", "int b;", "#else", "int c;", "#endif" },
    { { 0, 1 }, { 2, 3 }, { 4, 5 } }
  )
  check("the branches of a conditional, each through the directive that ends it, and their chains", {
    known,
    reads(1, 3),
    reads(3, 5),
    reads(5, 7),
    reads(3, 7),
    reads(1, 7),
  }, {
    "1..7 1..3 3..7 3..5 5..7",
    "#if A ... #elif B",
    "#elif B ... #else",
    "#else ... #endif",
    "#elif B ... #else ... #endif",
    "#if A ... #elif B ... #else ... #endif",
  })
  over()

  -- a last line that begins with a bracket is the line that opens the body
  -- only if it leaves that bracket open (`{` under a wrapped condition).
  -- One that closes what it opens is the end of the last statement inside
  file("txt", {
    "if name in self.old:", --                 1
    '    self.warn("%(name)s is old" %', --    2
    "               {'name': name})", --       3
    "int a[2][2] = {", --                      4
    "    {1, 2},", --                          5
    "    {3, 4}};", --                         6
    "if self", --                              7
    "    .ready()", --                         8
    "{", --                                    9
  })
  check(
    "a last line that begins with a bracket and leaves none open is not gone on with",
    { reads(1, 3), reads(4, 6) },
    {
      "if name in self.old: ...",
      "int a[2][2] = { ...",
    }
  )
  check("one that leaves its bracket open is the line that opens the body", reads(7, 9), "if self ... {")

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
  -- Nix opens a string of several lines with two quote marks and closes it
  -- with two: the first line leaves that string open, though each of its
  -- quote marks has a partner
  file("txt", { "script = ''", "  echo a", "'';", "x = ''", "y", "'z'", "s = '' a ''", "t", "'';" })
  check("two quote marks close the string two quote marks left open", { reads(1, 3), reads(4, 6), reads(7, 9) }, {
    "script = '' ... '';",
    "x = '' ...",
    "s = '' a '' ...",
  })
  -- (three quote marks are not two: an empty string on the first line
  -- opened nothing that Python's three would close)
  file("py", { "def f(x=''):", "    return '''", "text", "'''", "y = '''", "text", "'''" })
  check("three quote marks close what three opened, not what two did", { reads(1, 4), reads(5, 7) }, {
    "def f(x=''): ...",
    "y = ''' ... '''",
  })
  -- a fence of tildes closes as a fence of backticks does, and a line of
  -- tildes closes nothing but a fence
  file("txt", { "~~~sh", "echo a", "~~~", "## Notes", "text", "~~~", "```lua", "x()", "```" })
  check("a fence of tildes reads through its closing fence", { reads(1, 3), reads(4, 6), reads(7, 9) }, {
    "~~~sh ... ~~~",
    "## Notes ...",
    "```lua ... ```",
  })
  -- however many backticks a fence is of: four around a block that has a
  -- fence of three inside it, and no four close what is no fence
  file("txt", { "````md", "```lua", "x()", "```", "````", "## Notes", "text", "````" })
  check("a fence of four backticks reads through its closing fence", { reads(1, 5), reads(2, 4), reads(6, 8) }, {
    "````md ... ````",
    "```lua ... ```",
    "## Notes ...",
  })
  -- A comment at the end of a line the fold line shows, where something
  -- follows it there (the dots, or the line gone on with), is hidden with
  -- what the fold hides: after it the dots and the closer would read as
  -- part of the comment. The line then is its code, for its brackets too.
  file("lua", { "for _, v in ipairs(t) do -- the inner ones", "  x()", "end", "-- one", "-- two", "y()" })
  check("lua: a comment after the code of a fold's first line is not on the fold line", {
    reads(1, 3),
    piece(chunks(1, 3), "do"),
  }, { "for _, v in ipairs(t) do ... end", { "@keyword.repeat.lua", 1, 22 } })
  check("a first line that is a comment whole is that comment still", reads(4, 5), "-- one ...")
  file("go", {
    "func f() { // note", --            1
    "\tif a { // one", --              2
    "\t\tx()", --                     3
    "\t} else { // other", --          4
    "\t\ty()", --                     5
    "\t} // the end", --               6
    '\ts := "http://x" + g(', --    7
    "\t\t1,", --                      8
    "\t)", --                          9
    "} // f", --                       10
  })
  check("go: the brace before such a comment is the one the fold hides behind, dim with its closer", {
    reads(2, 4),
    piece(chunks(2, 4), "{"),
    piece(chunks(2, 4), "}"),
  }, { "    if a { ... } else { // other", { "CreaseEllipsis", 2, 6 }, { "CreaseEllipsis", 4, 1 } })
  -- (the fold's last line is shown to its end: nothing follows a comment there)
  check("go: the comment after what closes the fold is on the fold line, at its end", {
    reads(2, 6),
    reads(1, 10),
  }, { "    if a { ... } // the end", "func f() { ... } // f" })
  check("go: two slashes in a string are no comment", reads(7, 9), '    s := "http://x" + g( ... )')
  file("py", { "if x:  # why", "    y = 1  # because", "    z = 2", 'u = "a # b" + f(', "    1,", ")" })
  check("python: after a colon, and a # in a string is none", { reads(1, 3), reads(4, 6) }, {
    "if x: ...",
    'u = "a # b" + f( ... )',
  })
  -- what a line leaves open is asked of its code: a comment on it and
  -- the text of a string leave nothing open
  file("txt", { "int a[2][2] = {", "  {1, 2},", "  {3, 4}}; // don't" })
  check(
    "an apostrophe in a comment leaves nothing open: that last line opens no body",
    reads(1, 3),
    "int a[2][2] = { ..."
  )
  file("txt", { "x = 1 // don't", "y", "'z'" })
  check("nor is it a quote for the last line to close", reads(1, 3), "x = 1 ...")
  file("txt", { "call(a) // see (", "  b", "  c" })
  check("a bracket in a comment at a line's end hides nothing: the line's code is drawn, in one piece", {
    chunks(1, 3)[1],
    reads(1, 3),
  }, { { "call(a)", "CreaseText", 1, 0, "call(a)" }, "call(a) ..." })
  file("txt", { 'x = f("(", [', "  1", "])" })
  check("a bracket in a string is none: the closers pair with the brackets of the code", {
    reads(1, 3),
    piece(chunks(1, 3), "]"),
    piece(chunks(1, 3), ")"),
  }, { 'x = f("(", [ ... ])', { "CreaseEllipsis", 3, 0 }, { "CreaseText", 3, 1 } })
  -- and what a comment is, is the language's
  file("py", { "t = (", "  (1, 2),", "  (3, 4))  # see (" })
  check("python: an apostrophe in a comment leaves nothing open", { vim.bo.filetype, reads(1, 3) }, {
    "python",
    "t = ( ...",
  })
  file("py", { "x = 1  # don't", "y", "'z'", "call(a)  # see (", "  b", "  c" })
  -- (the comment's bracket is not cut off it and drawn dim: the comment is
  -- not on the fold line at all, and the call's own brackets are closed)
  check("python: nor is it a quote for the last line to close, nor a bracket there one that hides anything", {
    reads(1, 3),
    reads(4, 6),
    piece(chunks(4, 6), "("),
  }, { "x = 1 ...", "call(a) ..." })
  file("lua", { "t = {", "  {1, 2},", "  {3, 4}} -- see (" })
  check("lua: an apostrophe in a comment leaves nothing open", reads(1, 3), "t = { ...")
  file("sh", { "a=(", "  (1 2)", "  (3 4)) # see (" })
  check("sh: an apostrophe in a comment leaves nothing open", { vim.bo.filetype, reads(1, 3) }, { "sh", "a=( ..." })
  file("lua", { "if a then -- see (", "  x()", "else", "  y()", "end" })
  check(
    "lua: a bracket in a comment hides nothing, and the line goes on through its branches",
    reads(1, 5),
    "if a then ... else ... end"
  )
  -- (what looks like a comment inside a string that goes on past its
  -- line's end is the string's: the line is shown whole)
  file("py", { "def count(items):", '    """Return how many #items there are,', "    and nothing else.", '    """' })
  check("python: a `#` in a doc string of several lines is no comment: its first line is whole", {
    vim.bo.filetype,
    reads(2, 4),
  }, { "python", '    """Return how many #items there are, ... """' })
  file("js", { "const s = `one // not a comment", "two`;", "f(s);" })
  check(
    "javascript: nor are the slashes in a string between backticks that goes on",
    reads(1, 2),
    "const s = `one // not a comment ..."
  )
  -- (what a quote mark is, is the language's: an apostrophe in a name of
  -- Nix opens no string, and the bracket after it is one)
  file("nix", { "x' = f (", "  1", ");" })
  check(
    "nix: an apostrophe in a name is no quote: the bracket after it is hidden and closed",
    reads(1, 3),
    "x' = f ( ... );"
  )
  -- (a bracket inside a string that ends its line opens nothing)
  file("lua", { 'local s = "("', "x()", "y()" })
  check("lua: a line that ends in a string holding a bracket hides nothing", reads(1, 3), 'local s = "(" ...')
  file("py", { 'x = f("a")  # why', "  + 1", "y = 2" })
  check("python: after a string that ends on its line, a comment is one still", reads(1, 2), 'x = f("a") ...')
  -- (with a server's folds and no tree: a statement inside a fold that
  -- nothing closes is no part of the first line, whatever that line's
  -- comment holds)
  local held, let_go = served(
    { "when x:  # see (", "  a()", "  if y {", "    b()", "  }" },
    { { 0, 4 }, { 2, 3 } },
    "py"
  )
  check("python: an apostrophe in a comment is no bracket for the last line's to be inside", { held, reads(1, 5) }, {
    "1..5 3..5",
    "when x: ...",
  })
  let_go()
  -- a branch whose condition wraps before its brace: the walk goes on
  -- with the brace's line, the first below at the branch's indent, and
  -- through the rest of the chain (rust-analyzer's kind of rows)
  local chained, unchain = served(
    { "x = if a {", "  1", "} else if b", "  || c", "{", "  2", "} else {", "  3", "};" },
    { { 0, 8 }, { 0, 1 }, { 2, 8 }, { 4, 5 }, { 6, 7 } }
  )
  check("a branch whose condition wraps before its brace does not stop the walk through its chain", {
    reads(1, 9),
    reads(3, 9),
  }, { "x = if a { ... } else if b ... { ... } else { ... };", "} else if b ... { ... } else { ... };" })
  unchain()
  chained, unchain = served(
    { "x = if a {", "  1", "} else if b", "{", "  2", "};" },
    { { 0, 5 }, { 0, 1 }, { 2, 5 }, { 3, 4 } }
  )
  check("nor one whose brace is on the very next line", reads(1, 6), "x = if a { ... } else if b { ... };")
  unchain()
  file("txt", { "## Notes", "[a link](x) begins the next line", "(and a bracket this one)", "text" })
  check("a line of prose that begins with a bracket is no brace of a wrapped head", reads(1, 4), "## Notes ...")
  -- with no tree, a bracket on a line of its own under a statement is the
  -- rest of that statement, a body's brace. Not where it stands deeper
  -- than the statement with lines at its own indent before it: then it is
  -- one of several things inside (the set a `let` ends in, after `in`)
  chained, unchain = served(
    { "f = a:", "  let", "    x = 1;", "  in", "  {", "    y = x;", "  };" },
    { { 0, 6 }, { 1, 6 }, { 4, 6 } }
  )
  check(
    "a set after `in`, one of the lines of a lambda's body, is no part of the lambda's line",
    reads(1, 7),
    "f = a: ..."
  )
  unchain()
  chained, unchain = served({ "if (a)", "  {", "    x;", "  }", "y;" }, { { 0, 2 }, { 1, 2 } })
  check("a brace set deeper right under its statement is that statement's still", reads(1, 4), "if (a) { ... }")
  unchain()
  chained, unchain = served({ "fn f<T>(a: T) -> R", "where", "    T: X,", "{", "    a", "}" }, { { 0, 4 }, { 3, 4 } })
  check(
    "and so is a brace at its statement's indent, whatever lines stand between",
    reads(1, 6),
    "fn f<T>(a: T) -> R ... { ... }"
  )
  unchain()
  -- (declarations between a signature and its brace, as old C has them,
  -- stand at the brace's indent and the brace is the body's all the same:
  -- it stands no deeper than its statement)
  chained, unchain = served({ "int f(a, b)", "int a;", "int b;", "{", "  return a;", "}" }, { { 0, 4 }, { 3, 4 } })
  check("a brace after declarations at its own indent is its function's still", reads(1, 6), "int f(a, b) ... { ... }")
  unchain()
  -- a quote mark opens a string only where it is one of the language's:
  -- an apostrophe in prose, or a lifetime's, is none for a last line to
  -- close
  file("md", { "## Don't panic", "", "Some text.", "'Tis the season.", '## 12" single', "text", '"quoted" it ends' })
  check("prose has no strings: an apostrophe or a quotation mark in a heading opens none", {
    vim.bo.filetype,
    reads(1, 4),
    reads(5, 7),
  }, { "markdown", "## Don't panic ...", '## 12" single ...' })
  file("rs", { "fn f<'a>(x: &'a str) -> T {", "    x", "'b: loop {}" })
  check("nor does a lifetime's quote", reads(1, 3), "fn f<'a>(x: &'a str) -> T { ...")
  -- a tag's `>` closes the tag the fold's first line opened, whatever
  -- line the fold line stands on by then
  chained, unchain = served(
    { "<Button onClick={() => {", "    go();", "  }}", '  kind="x"', ">", "  Save", "</Button>" },
    { { 0, 5 }, { 0, 1 }, { 0, 3 }, { 0, 6 }, { 0, 4 } },
    "tsx"
  )
  check(
    "a tag's `>` is shown though the fold line has gone on past the tag's first line",
    reads(1, 5),
    "<Button onClick={() => { ... }} ... >"
  )
  unchain()
  -- (a fold that ends on the line opening a body, with dots in it already,
  -- has none before that line where it is the very next)
  chained, unchain = served(
    { "static int insert(", "    struct node **head,", "    int value", ")", "{", "    return 0;", "}" },
    { { 0, 2 }, { 4, 5 }, { 0, 5 } }
  )
  check(
    "a head with dots in it already has none before the very next line, the one that opens the body",
    reads(1, 5),
    "static int insert( ... ) {"
  )
  unchain()
  -- dots stand for lines that are hidden. Where the line a fold line goes
  -- on with is the very next one, nothing is hidden between the two: a
  -- blank stands for the line break, and nothing after an opening bracket
  local braced, unbrace = served({ "void f()", "{", "  x();", "}" }, { { 0, 2 }, { 1, 2 } })
  check("a brace on the line after its signature follows it with no dots between", { braced, reads(1, 4) }, {
    "1..4 2..4",
    "void f() { ... }",
  })
  unbrace()
  file("txt", { "if self", "{", "  x", "}" })
  check(
    "a fold of two lines that ends on the line opening the body keeps its dots: it is a fold",
    reads(1, 2),
    "if self ... {"
  )
  -- what follows a closing tag on its line is shown, as what follows a
  -- closing bracket is
  file("txt", { "return <div>", "  text", "</div>;", "{open && <>", "  x", "</>}", "<a", "  b", ">c</a>" })
  check("what follows a closing tag on the last line is shown with it", {
    reads(1, 3),
    reads(4, 6),
    reads(7, 9),
  }, { "return <div> ... </div>;", "{open && <> ... </>}", "<a ... >c</a>" })
  -- a tag whose `>` ends its last attribute's line: the closers before
  -- the `>` end the tag with it, whatever opened them
  local tagged, untag = served(
    { "<button", '  className="b"', "  onClick={() => {", "    go();", "  }}>", "  text", "</button>" },
    { { 0, 5 }, { 1, 3 }, { 2, 3 } },
    "tsx"
  )
  check("a tag that ends behind its last attribute's closers reads through them", {
    tagged,
    reads(1, 5),
    reads(3, 5),
    reads(5, 7),
  }, { "1..7 1..5 3..5 5..7", "<button ... }}>", "  onClick={() => { ... }}>", "  }}> ... </button>" })
  untag()
  -- (and only a tag: under a line that opens none, closers and a `>` are a
  -- type's, of a statement inside the fold)
  tagged, untag = served(
    { "when x:", "  a()", "  type T = Promise<{", "    b: number;", "  }>" },
    { { 0, 4 }, { 2, 3 } }
  )
  check("closers and a `>` under a line that opens no tag end no tag", { tagged, reads(1, 5) }, {
    "1..5 3..5",
    "when x: ...",
  })
  untag()
  -- (a last line that starts with a name which begins as a closing word
  -- does: no closer)
  file("lua", { "x = function()", "  y()", "end_of_it()" })
  check("lua: a name that begins with `end` closes nothing on the fold line", reads(1, 3), "x = function() ...")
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

  check("every piece that names a place in the buffer holds the text that is there", unsound, {})
end)
