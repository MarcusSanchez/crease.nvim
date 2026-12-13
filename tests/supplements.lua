-- What treesitter adds to a thin server's folds, and the imports closing
-- when a file opens. C stands for the rest here: its parser comes with
-- Neovim, and clangd names neither `#include` runs nor preprocessor
-- conditionals. On the stand-in server. (The languages whose parsers have
-- to be installed are in tests/supplements_parsers.lua.)
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local crease = require("crease")
  local ranges = require("crease.ranges")
  local folds = require("crease.window.folds")
  crease.setup()
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local text = {
    "#include <stdio.h>", --        1  a run of three: 1..3, imports
    "#include <stdlib.h>", --       2
    '#include "mine.h"', --         3
    "", --                          4
    "#ifdef DEBUG", --              5  a conditional through its #endif: 5..9
    "#define LOG(x) puts(x)", --    6
    "#else", --                     7
    "#define LOG(x)", --            8
    "#endif", --                    9
    "", --                         10
    "#include <string.h>", --      11  one by itself is no run
    "", --                         12
    "int main(void) {", --         13  the one region the server names: 13..18
    "#if LEVEL > 1", --            14  14..16
    '  puts("high");', --          15
    "#endif", --                   16
    "  return 0;", --              17
    "}", --                        18
  }
  local MAIN = { 12, 16 } -- as a server sends it: 0-based, a line short of the closer
  local function spans(list)
    local out = {}
    for _, r in ipairs(list or {}) do
      out[#out + 1] = (r[1] or r.start) .. ".." .. (r[2] or r.stop)
    end
    return table.concat(out, " ")
  end
  local function known(buf)
    return ranges.has(buf or 0) and spans(ranges.ranges(buf or 0)) or "none"
  end
  local function closed(win)
    return spans(folds.closed(win or 0))
  end
  local function settle()
    t.wait(30)
  end
  local server ---@type tests.Server?
  local files = 0
  local function stop()
    local client = server and vim.lsp.get_client_by_id(server.client_id)
    if client then
      client:stop()
      vim.wait(2000, function()
        return vim.lsp.get_client_by_id(server.client_id) == nil
      end, 5)
      settle()
    end
    server = nil
  end
  --- A new file of `lines` named with `extension`, and a new server, not
  --- attached yet, that will answer `answer`.
  local function file(extension, answer, lines)
    stop()
    files = files + 1
    vim.cmd("silent only")
    vim.cmd.edit(vim.fn.fnameescape(("%s/supplements%d.%s"):format(dir, files, extension)))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines or text)
    vim.cmd("silent write")
    server = standin.new()
    server.ranges = standin.ranges(answer)
    return vim.api.nvim_get_current_buf()
  end
  --- The same, attached and answered.
  local function open(extension, answer, lines)
    local buf = file(extension, answer, lines)
    server.attach(buf)
    settle()
    return buf
  end

  -- what is added ------------------------------------------------------------------------------

  local buf = open("c", { MAIN })
  check("a C file is parsed", { vim.bo.filetype, vim.treesitter.get_parser(buf, nil, { error = false }) ~= nil }, {
    "c",
    true,
  })
  check(
    "to the server's one region treesitter adds the #include run and both conditionals",
    known(),
    "1..3 5..9 13..18 14..16"
  )
  check("the run is known as imports, nothing else has a kind", {
    ranges.kind(0, 1, 3),
    ranges.kind(0, 5, 9),
    ranges.kind(0, 14, 16),
    ranges.kind(0, 13, 18),
  }, { "imports" })
  check("and the imports are closed as the file opens, they alone", closed(), "1..3")
  vim.cmd("normal! zR")
  check("Vim holds every one of them as a fold", {
    folds.close_exact(5, 9),
    folds.close_exact(14, 16),
    folds.close_exact(13, 18),
    closed(),
  }, { true, true, true, "5..9 13..18" })
  vim.cmd("normal! zR")

  -- a region the server names as well is one fold, not two
  buf = open("c", { MAIN, { 13, 15 }, { 0, 2 } })
  check("regions the server names too are there once", known(), "1..3 5..9 13..18 14..16")

  -- another answer for the same text: the tree is not gone through again
  local parse, parsed = vim.treesitter.query.parse, 0
  vim.treesitter.query.parse = function(...)
    parsed = parsed + 1
    return parse(...)
  end
  require("crease.ranges.server").apply(buf, require("crease.ranges.state").states[buf])
  check("an answer for a text whose tree has been read: it is not read again, and the folds are the same", {
    parsed,
    known(),
  }, { 0, "1..3 5..9 13..18 14..16" })

  -- the server's answer changes, the text changes: treesitter is asked again
  local asked = #server.asked()
  vim.api.nvim_buf_set_lines(buf, 3, 3, false, { "#include <math.h>" })
  server.ranges = standin.ranges({ { 13, 17 } })
  vim.wait(2000, function()
    return #server.asked() > asked
  end, 5)
  settle()
  check("an #include added to the run: the run is a line longer after the next answer", {
    known(),
    ranges.kind(0, 1, 4),
  }, { "1..4 6..10 14..19 15..17", "imports" })
  check("and for the changed text the tree is read again", parsed > 0, true)
  vim.treesitter.query.parse = parse

  -- nothing from the server at all: the buffer is not the server's, and
  -- treesitter's own folds for C stay (its additions alone would leave
  -- `main` unfolded)
  buf = open("c", {})
  check("with no region from the server, the buffer keeps treesitter's own folds", {
    known(),
    vim.fn.foldlevel(15) > 0,
    vim.fn.foldlevel(17) > 0,
  }, { "none", true, true })

  -- no parser, nothing added
  buf = open("txt", { MAIN })
  check("the same text in a file with no parser: the server's region alone", known(), "13..18")

  -- a parser with nothing to add
  buf = open("lua", { { 0, 1 } }, { "local function f()", "  return 1", "end", "", "local t = {", "  1,", "}" })
  check("a parser the plugin has no regions for, and a text with no comments: the server's alone", known(), "1..3")

  -- a query the installed parser does not know (a grammar older or newer
  -- than the one it was written for): nothing is added, and nothing breaks
  local languages = require("crease.languages")
  local supplement = languages.supplement
  languages.supplement = function()
    return { nodes = "(no_such_node) @e", runs = { query = "(nor_this_one) @e", kind = "imports" } }
  end
  buf = open("c", { MAIN })
  languages.supplement = supplement
  check("a query its parser does not know adds nothing", known(), "13..18")

  -- runs of comment lines --------------------------------------------------------------------------

  -- (in any language with a parser: two lines or more that are comments
  -- whole, one under the other, are a region, whether the server names
  -- them or not)
  local commented = {
    "// one", --                     1  a run of three: 1..3
    "// two", --                     2
    "// three", --                   3
    "", --                           4
    "int f(void) {", --              5  the one region the server names: 5..18
    "  int a = 1; // after code", -- 6  a comment after code is no part of a run
    "  // inside one", --            7  a run of two: 7..8
    "  // inside two", --            8
    "  int b = 2;", --               9
    "  /* a block", --              10  one comment of three lines: 10..12
    "     of three", --             11
    "   */", --                     12
    "  int c = 3;", --              13
    "  // alone", --                14  one line is no run
    "  /* first */ int d = 4;", -- 15  nor is one before code
    "  /* in a line */", --         16  a comment of one line and the next: 16..17
    "  // and one under it", --     17
    "}", --                         18
    "// far", --                    19  a blank line between: no run
    "", --                          20
    "// apart", --                  21
  }
  local F = { 4, 16 }
  local function reads(lnum)
    return (vim.fn.foldtextresult(lnum):gsub("%s+$", ""))
  end
  buf = open("c", { F }, commented)
  check(
    "to the server's one region treesitter adds each run of lines that are comments whole",
    known(),
    "1..3 5..18 7..8 10..12 16..17"
  )
  check("a run is known as a comment, the function has no kind", {
    ranges.kind(0, 1, 3),
    ranges.kind(0, 7, 8),
    ranges.kind(0, 10, 12),
    ranges.kind(0, 16, 17),
    ranges.kind(0, 5, 18),
  }, { "comment", "comment", "comment", "comment" })
  check("no run is closed as the file opens", closed(), "")
  check("Vim holds each as a fold, and it reads as its first line with dots", {
    folds.close_exact(1, 3),
    folds.close_exact(7, 8),
    folds.close_exact(10, 12),
    folds.close_exact(16, 17),
    closed(),
    reads(1),
    reads(7),
    reads(10),
    reads(16),
  }, {
    true,
    true,
    true,
    true,
    "1..3 7..8 10..12 16..17",
    "// one ...",
    "  // inside one ...",
    "  /* a block ... */",
    "  /* in a line */ ...",
  })
  vim.cmd("normal! zR")

  -- a server that names them too (clangd stops a block comment a line
  -- short of its end)
  buf = open("c", { F, { 0, 2, "comment" }, { 6, 7, "comment" }, { 9, 10, "comment" } }, commented)
  check("runs the server names too are there once", known(), "1..3 5..18 7..8 10..12 16..17")
  -- (and one the server folds its own way is the server's: no second fold
  -- around it or inside it)
  buf = open("c", { F, { 0, 1, "comment" }, { 15, 16, "comment" } }, commented)
  check("a run the server folds otherwise is left as the server has it", known(), "1..2 5..18 7..8 10..12 16..17")

  -- (one under the other: comment lines that begin in different columns
  -- are no run. In a language of indentation the deeper one ends a block
  -- and the other stands outside it.)
  buf = open("c", { { 0, 3 } }, { "int g(void) {", "    // deep", "  // and less deep", "  return 0;", "}" })
  check("comment lines that begin in different columns are no run", known(), "1..5")
  -- (nor is a comment after code the first of a run, though the comment
  -- under it begins in its column)
  buf = open(
    "c",
    { { 0, 3 } },
    { "int g(void) {", "  int a = 1; // after code", "             // and on, in its column", "  return a;", "}" }
  )
  check("a comment after code and one under it in the same column are no run", known(), "1..5")

  -- (only a run: a region of another kind that holds a comment of the
  -- server's is added as ever)
  buf = open("c", { { 1, 2, "comment" } }, { "#ifdef A", "// one", "// two", "#endif", "int x;" })
  check("a conditional around a comment the server folds is added all the same", known(), "1..4 2..3")

  -- a language the plugin has no regions of its own for
  buf = open("lua", { { 5, 7 } }, {
    "-- one", --               1  a run: 1..2
    "-- two", --               2
    "", --                     3
    "--- three", --            4  and another: 4..5
    "--- four", --             5
    "local function f()", --   6  the server's: 6..8
    "  return 1 -- after", --  7
    "end", --                  8
  })
  check(
    "a parser the plugin has no regions for: its comment runs beside the server's regions",
    known(),
    "1..2 4..5 6..8"
  )

  -- (what a tree adds is one language's: the same text told to be in
  -- another language, neither with regions of the plugin's own, is read
  -- again)
  buf = open("lua", { { 3, 4 } }, { "-- one", "-- two", "", "local t = {", "  1,", "}" })
  local as_lua = known()
  vim.cmd("noautocmd setlocal filetype=vim")
  require("crease.ranges.server").apply(buf, require("crease.ranges.state").states[buf])
  check("a text read as Lua, then told to be Vim script: at its next answer the comments are read anew, and are none", {
    as_lua,
    known(),
  }, { "1..2 4..6", "4..6" })

  -- a line added to a run
  buf = open("c", { F }, commented)
  vim.api.nvim_buf_set_lines(buf, 3, 3, false, { "// four" })
  vim.wait(2000, function()
    return known():find("1..4", 1, true) ~= nil
  end, 5)
  check(
    "a comment line added under a run: the run is a line longer after the next answer",
    known():match("^%S+"),
    "1..4"
  )

  -- switched off with the language's other additions
  crease.setup({ languages = { c = { treesitter = false } } })
  buf = open("c", { F }, commented)
  check("the additions switched off for C: no run, the server's region alone", known(), "5..18")
  crease.setup()

  -- a case of a switch ---------------------------------------------------------------------------

  -- (clangd folds a case only where it has braces of its own)
  local switched = {
    "int f(int v) {", --         1  the server's: 1..19
    "  switch (v) {", --         2  and 2..17
    "  case 0:", --              3  3..5: a case with no braces
    '    puts("zero");', --      4
    "    break;", --             5
    "  case 1:", --              6  one line: no region
    "  case 2: {", --            7  7..10: the server's braces and the tree's case are one fold
    '    puts("two");', --       8
    "    break;", --             9
    "  }", --                   10
    "  case 3:", --             11  11..14: it ends on a brace of what is inside it
    "    if (v) {", --          12  the server's: 12..14
    '      puts("three");', --  13
    "    }", --                 14
    "  default:", --            15  15..16
    "    return 1;", --         16
    "  }", --                   17
    "  return 0;", --           18
    "}", --                     19
  }
  buf = open("c", { { 0, 17 }, { 1, 15 }, { 6, 8 }, { 11, 12 } }, switched)
  check(
    "each case of a switch is a region, with braces of its own or without",
    known(),
    "1..19 2..17 3..5 7..10 11..14 12..14 15..16"
  )
  check("Vim holds each as a fold, and it reads from its label", {
    folds.close_exact(3, 5),
    folds.close_exact(7, 10),
    folds.close_exact(11, 14),
    folds.close_exact(15, 16),
    reads(3),
    reads(7),
    reads(11),
    reads(15),
  }, { true, true, true, true, "  case 0: ...", "  case 2: { ... }", "  case 3: ...", "  default: ..." })
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  ranges.toggle()
  check("the fold key inside a case closes the case, not the switch", closed(), "3..5")
  vim.cmd("normal! zR")

  -- the imports closing ----------------------------------------------------------------------------

  crease.setup({ close_imports = false })
  buf = open("c", { MAIN })
  check("with close_imports off the imports are folds and are not closed", {
    known(),
    ranges.kind(0, 1, 3),
    closed(),
  }, { "1..3 5..9 13..18 14..16", "imports", "" })
  crease.setup()
  vim.cmd("enew")
  vim.cmd("buffer " .. buf)
  settle()
  check("switched on later, it closes nothing in a file that was open already", closed(), "")
  -- a buffer deleted and opened again is a file opened again
  local name = vim.api.nvim_buf_get_name(buf)
  stop()
  vim.cmd("bdelete " .. buf)
  vim.cmd.edit(vim.fn.fnameescape(name))
  server = standin.new()
  server.ranges = standin.ranges({ MAIN })
  server.attach(0)
  settle()
  check("deleted and opened again, the file has its imports closed", closed(), "1..3")

  -- other kinds a server names are folds like any other
  -- (the second is a region treesitter adds too: the server's word for it is kept)
  buf = open("c", { { 12, 16, "region" }, { 4, 8, "comment" } })
  check("a region or a comment by the server's word is not closed, the imports are", {
    ranges.kind(0, 13, 18),
    ranges.kind(0, 5, 9),
    closed(),
  }, { "region", "comment", "1..3" })

  -- a floating window on the buffer (a preview of it) is left open
  buf = file("c", { MAIN })
  local float = vim.api.nvim_open_win(buf, false, { relative = "editor", row = 1, col = 1, width = 40, height = 10 })
  server.attach(buf)
  settle()
  check("the imports close in the window, not in a floating window on the same buffer", {
    vim.wo[float].foldmethod,
    closed(),
    closed(float),
  }, { "expr", "1..3", "" })
  check(
    "the floating window has the folds, open",
    vim.api.nvim_win_call(float, function()
      return { vim.fn.foldlevel(2), vim.fn.foldlevel(6), vim.fn.foldlevel(15) }
    end),
    { 1, 1, 2 }
  )
  vim.api.nvim_win_close(float, true)

  -- shown only in a floating window when the server first answers: the
  -- imports close when a window proper shows the buffer
  buf = file("c", { MAIN })
  vim.cmd("enew")
  float = vim.api.nvim_open_win(buf, false, { relative = "editor", row = 1, col = 1, width = 40, height = 10 })
  server.attach(buf)
  settle()
  check("a buffer only a floating window shows: folded by its server, nothing closed", {
    known(buf),
    closed(float),
  }, { "1..3 5..9 13..18 14..16", "" })
  vim.api.nvim_win_close(float, true)
  vim.cmd("buffer " .. buf)
  settle()
  check("shown in a window proper, its imports close", closed(), "1..3")
  stop()

  -- what treesitter adds is the user's to say, by filetype -------------------------------------

  crease.setup({ languages = { c = { treesitter = false } } })
  open("c", { MAIN })
  check("switched off for C: the server's region alone", known(), "13..18")
  crease.setup({ languages = { c = { treesitter = { nodes = "(preproc_ifdef) @e" } } } })
  open("c", { MAIN })
  check("given anew for C: the conditional the query names, and no run of includes", known(), "5..9 13..18")
  crease.setup({ languages = { c = { treesitter = { nodes = "(no_such_node) @e" } } } })
  open("c", { MAIN })
  check("a query the parser does not know adds nothing, and is no error", known(), "13..18")
  -- (a text that is no query by itself, though it would be one with a
  -- pattern after it: it finds nothing, and what else is read of the tree
  -- is read all the same)
  crease.setup({
    languages = {
      c = {
        treesitter = {
          nodes = "(preproc_ifdef) @e field:",
          runs = { query = "(preproc_include) @e", kind = "imports" },
        },
      },
    },
  })
  open("c", { MAIN })
  check(
    "a query that ends where a pattern should follow adds nothing, and the includes are read beside it",
    known(),
    "1..3 13..18"
  )
  -- (a pattern that captures a node at its beginning and is whole only at
  -- its end, with hundreds of comments between: found all the same)
  local long = { "int f(int a) {", "  if (a) {" }
  for n = 1, 300 do
    long[#long + 1] = "    // " .. n
  end
  vim.list_extend(long, { "  } else {", "    return 0;", "  }", "}" })
  crease.setup({
    languages = {
      c = { treesitter = { nodes = "(if_statement condition: (_) consequence: (_) alternative: (else_clause)) @e" } },
    },
  })
  open("c", { { 0, 304 } }, long)
  check(
    "a region whose pattern waits for its end over three hundred comments is found",
    known(),
    "1..306 2..305 3..302"
  )
  -- (how many patterns a text holds is kept for a language: a text that is
  -- a query of one language's and none of another's is left out for that
  -- one alone, and what else is read of its tree is read)
  crease.setup({
    languages = {
      c = { treesitter = { nodes = "(preproc_ifdef) @e" } },
      lua = { treesitter = { nodes = "(preproc_ifdef) @e" } },
    },
  })
  open("c", { MAIN })
  local for_c = known()
  open("lua", { { 3, 4 } }, { "-- one", "-- two", "", "local t = {", "  1,", "}" })
  check("one text given to two languages and a query of the one alone: read for it, and the other's comments read", {
    for_c,
    known(),
  }, { "5..9 13..18", "1..2 4..6" })
  -- (setup() again with other queries while a file is open, and an answer
  -- for its text as it is: the tree is read by the queries there are now,
  -- and what the earlier ones added is not handed out for them)
  crease.setup({ languages = { c = { treesitter = { nodes = "(preproc_ifdef) @e" } } } })
  local kept = open("c", { MAIN })
  local by_the_first = known()
  crease.setup({
    languages = { c = { treesitter = { runs = { query = "(preproc_include) @e", kind = "imports" } } } },
  })
  require("crease.ranges.server").apply(kept, require("crease.ranges.state").states[kept])
  check("setup() again with other queries, then an answer for the same text: read by the queries there are now", {
    by_the_first,
    known(),
  }, { "5..9 13..18", "1..3 13..18" })
  crease.setup()
  open("c", { MAIN })
  check("and with setup() as it was, what is built in", known(), "1..3 5..9 13..18 14..16")
  -- (setup() does not ask again a server that has answered: a file that is
  -- open keeps its folds until its server next answers, and is folded
  -- then by what setup() was told last)
  crease.setup({ languages = { c = { treesitter = false } } })
  settle()
  check("a file that is open when setup() is told otherwise keeps its folds", known(), "1..3 5..9 13..18 14..16")
  local before = #server.asked()
  vim.api.nvim_buf_set_lines(0, -1, -1, false, { "" })
  vim.wait(2000, function()
    return #server.asked() > before
  end, 5)
  settle()
  check("until its text changes and its server answers again", known(), "13..18")
  crease.setup()
  stop()

  -- A language whose regions fold a file by themselves ----------------------------------------

  -- (C once more, told so by its user: no server at all here. The regions
  -- are read from the syntax tree as the file is read, and again a moment
  -- after each change; a span runs from one capture's first line to
  -- another's last.)
  local function by_itself(alone)
    return {
      languages = {
        c = {
          treesitter = {
            alone = alone,
            nodes = "(function_definition) @e",
            spans = "(if_statement consequence: (compound_statement) @to) @from",
            runs = { query = "(preproc_include) @e", kind = "imports" },
          },
        },
      },
    }
  end
  crease.setup(by_itself(true))
  vim.cmd("silent only")
  local own = dir .. "/alone.c"
  vim.fn.writefile({
    "#include <a.h>", --   1  a run: 1..2
    "#include <b.h>", --   2
    "", --                 3
    "int f(int a) {", --   4  the function: 4..11
    "  if (a) {", --       5  the if's first branch, a span: 5..7
    "    a = 1;", --       6
    "  } else {", --       7
    "    a = 2;", --       8
    "  }", --              9
    "  return a;", --     10
    "}", --               11
  }, own)
  vim.cmd.edit(vim.fn.fnameescape(own))
  settle()
  check("a file no server has: its regions are the syntax tree's, the span among them, and its imports are closed", {
    #vim.lsp.get_clients({ bufnr = 0 }),
    known(),
    closed(),
  }, { 0, "1..2 4..11 5..7", "1..2" })
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 6, 0 })
  ranges.toggle()
  check("it is folded by region: the key inside the branch closes the branch", {
    closed(),
    vim.trim(vim.fn.foldtextresult(5)),
  }, { "5..7", "if (a) { ... } else {" })
  vim.api.nvim_buf_set_lines(0, 2, 2, false, { "int g(void) {", "  return 1;", "}" })
  vim.wait(require("crease.ranges.listen").pause + 300, function()
    return false
  end)
  settle()
  check("lines put in above: the regions are read again by themselves, and what was closed is closed where it is now", {
    known(),
    closed(),
  }, { "1..2 3..5 7..14 8..10", "8..10" })
  -- (several changes one after another: one wait at a time, not one for
  -- each change, and the regions read once after the last)
  local before_them = vim.api.nvim_buf_line_count(0)
  local waits, defer = 0, vim.defer_fn
  vim.defer_fn = function(fn, ms)
    waits = waits + (ms == require("crease.ranges.listen").pause and 1 or 0)
    return defer(fn, ms)
  end
  for n = 1, 5 do
    vim.api.nvim_buf_set_lines(0, -1, -1, false, { "int h" .. n .. "(void) {", "  return 1;", "}" })
  end
  vim.wait(60, function()
    return false
  end)
  local meanwhile = known()
  vim.wait(require("crease.ranges.listen").pause + 300, function()
    return false
  end)
  vim.defer_fn = defer
  settle()
  check("five changes in a row: a wait, and one more for what came during it; the regions read when they are over", {
    waits,
    meanwhile,
    known(),
  }, {
    2,
    "1..2 3..5 7..14 8..10",
    "1..2 3..5 7..14 8..10 15..17 18..20 21..23 24..26 27..29",
  })
  vim.api.nvim_buf_set_lines(0, before_them, -1, false, {})
  vim.wait(require("crease.ranges.listen").pause + 300, function()
    return false
  end)
  settle()
  -- (a server that folds comes to the buffer and goes again: the file is
  -- folded by its own regions all the while, and what the server says
  -- of it is passed over. It folds one way whatever server is there.)
  -- (it names the else, which the tree's own queries here do not, and a
  -- comment that is none)
  local comer = standin.new()
  comer.ranges = standin.ranges({ { 9, 10 }, { 3, 4, "comment" } })
  comer.attach(vim.api.nvim_get_current_buf())
  settle()
  local with_it, asked_it = known(), #comer.asked() > 0
  -- (a change with that server there: it is asked for the new text, its
  -- answer is kept, and nothing is made of it. The folds are worked out
  -- once, from the regions, as with no server.)
  local normalise = require("crease.ranges.normalise")
  local worked, original, asked_before = 0, normalise.normalise, #comer.asked()
  normalise.normalise = function(...)
    worked = worked + 1
    return original(...)
  end
  vim.api.nvim_buf_set_lines(0, -1, -1, false, { "int k(void) {", "  return 1;", "}" })
  vim.wait(require("crease.ranges.listen").pause + 400, function()
    return false
  end)
  settle()
  normalise.normalise = original
  check("a change with that server there: it is asked again, and the folds are worked out once, from the regions", {
    #comer.asked() > asked_before,
    worked,
    known(),
  }, { true, 1, "1..2 3..5 7..14 8..10 15..17" })
  vim.api.nvim_buf_set_lines(0, before_them, -1, false, {})
  vim.wait(require("crease.ranges.listen").pause + 400, function()
    return false
  end)
  settle()
  -- (told no longer to fold the file by themselves while that server is
  -- there: what it said, kept all the while, folds the file at once, with
  -- the regions added to it: the else it named, a chain with the if, and
  -- its comment as it gave it. And they alone again, told so again.)
  crease.setup(by_itself(false))
  local with_its = known()
  crease.setup(by_itself(true))
  check("the regions told to fold it by themselves no longer, a server there: its ranges fold it at once", {
    with_its,
    known(),
  }, { "1..2 3..5 4..5 7..14 8..12 8..10 10..12", "1..2 3..5 7..14 8..10" })
  vim.lsp.get_client_by_id(comer.client_id):stop()
  vim.wait(2000, function()
    return vim.lsp.get_client_by_id(comer.client_id) == nil
  end, 5)
  settle()
  check("a server that folds comes and goes: the file is folded by its own regions alone, before and after", {
    asked_it,
    with_it,
    known(),
    ranges.has(0),
  }, { true, "1..2 3..5 7..14 8..10", "1..2 3..5 7..14 8..10", true })
  -- (a fold closed in such a file is kept with the file, and closed again
  -- when the file is next read: at its first rebuild, which waits for a
  -- window to show it, with the imports)
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 9, 0 })
  ranges.toggle()
  local left_closed = closed()
  vim.cmd("silent write | bwipeout")
  vim.cmd.edit(vim.fn.fnameescape(own))
  vim.wait(3000, function()
    return closed() == "1..2 8..10"
  end, 20)
  check("a fold closed in a file its tree folds, the file read again: closed again, beside the imports", {
    left_closed,
    closed(),
  }, { "8..10", "1..2 8..10" })
  vim.cmd("normal! zR")
  crease.setup({ languages = { c = { treesitter = { nodes = "(function_definition) @e" } } } })
  settle()
  check("told no longer to fold a file by themselves, the regions are none: Neovim's own folds", ranges.has(0), false)
  crease.setup()
  -- (a language is asked by its name whether its regions fold a file: no
  -- parser is made for a buffer only to learn that they do not)
  local made, parser_of = 0, vim.treesitter.get_parser
  vim.treesitter.get_parser = function(...)
    -- (Neovim's own fold expression asks for one, where it folds a file)
    made = made + (debug.traceback():find("crease/ranges/regions.lua", 1, true) and 1 or 0)
    return parser_of(...)
  end
  vim.fn.writefile({ "function! F()", "  return 1", "endfunction" }, dir .. "/plain.vim")
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/plain.vim"))
  settle()
  vim.treesitter.get_parser = parser_of
  check("a file in a language with no such regions: read and shown with no parser made for it by the plugin", {
    vim.bo.filetype,
    made,
    ranges.has(0),
  }, { "vim", 0, false })
end)
