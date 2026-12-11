-- Fold shapes in C, with clangd: it stops a line short of every closer, a
-- block comment's ` */` among them, and folds no run of `#include` lines
-- and no preprocessor conditional. Those two are treesitter's to add.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup()
vim.lsp.enable("clangd")
lib.suite({ server = "clangd", dir = "c", file = "main.c", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  -- (the regions the server leaves out are treesitter's to add, and what
  -- a fold line goes on with is asked of the syntax tree: these are the
  -- shapes with clangd and a parser both)
  if not vim.treesitter.language.add("c") then
    lib.skip("no treesitter parser for c")
  end
  check("folds come from clangd", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  check("the #include run folds on open", s.span(2), "1..3")
  check("include run fold line", s.text(1), "#include ...")
  check("the rest of the file is open", vim.fn.foldclosed(9), -1)
  s.shape("a block comment", 6, "5..8", "/* ... */")
  s.shape("a struct", 10, "9..12", "struct node { ... };")
  s.shape("an enum", 15, "14..17", "enum color { ... };")
  s.shape("an array", 20, "19..23", "static const int table[] = { ... };")
  -- a wrapped signature: parameters and body fold apart
  vim.cmd("normal! zR")
  s.fold(26)
  check("wrapped parameters fold on their own", s.span(26), "25..28")
  check("parameters fold line", s.text(25), "static int insert( ... ) {")
  s.fold(26)
  s.fold(29)
  check("the body folds from the `) {` line", s.span(29), "28..70")
  check("body fold line", s.text(28), ") { ... }")
  check("the parameters stay open above it", vim.fn.foldclosed(25), -1)
  s.fold(26)
  check("parameters over a folded body: the whole function", s.span(26), "25..70")
  check("whole-function fold line", s.text(25), "static int insert( ... ) { ... }")
  -- an if / else if / else chain: each branch its own fold
  vim.cmd("normal! zR")
  s.fold(35)
  check("an if branch folds to its `} else if`", s.span(35), "34..36")
  check("if fold line", s.text(34), "    if (*head == NULL) { ... } else if (value < (*head)->value) {")
  vim.cmd("normal! zR")
  s.fold(37)
  check("an else-if branch folds to its `} else {`", s.span(37), "36..39")
  check("else-if fold line", s.text(36), "    } else if (value < (*head)->value) { ... } else {")
  s.fold(40)
  check("the else over a folded else-if: their chain", s.span(36), "36..42")
  check("the if branch above stays open", vim.fn.foldclosed(34), -1)
  s.fold(35)
  check("the if over the folded chain: the whole chain", s.span(34), "34..42")
  check(
    "whole chain fold line",
    s.text(34),
    "    if (*head == NULL) { ... } else if (value < (*head)->value) { ... } else { ... }"
  )
  s.shape("a case with no braces, from a line under its label", 45, "44..46", "    case 0: ...")
  s.shape("a switch, from its own line", 43, "43..51", "    switch (value) { ... }")
  s.shape("a clause that is a block", 48, "47..50", "    default: { ... }")
  s.shape("a for loop", 53, "52..54", "    for (int i = 0; i < value; i++) { ... }")
  s.shape("a while loop", 56, "55..57", "    while (value > 0) { ... }")
  s.shape("a do / while", 59, "58..60", "    do { ... } while (value < 3);")
  s.shape("wrapped arguments", 62, "61..65", "    printf( ... );")
  s.shape("a preprocessor conditional, which treesitter knows", 67, "66..68", "#ifdef DEBUG ... #endif")
  s.shape("a function, from a line of it that is in nothing smaller", 73, "72..76", "int main(void) { ... }")
  vim.cmd("normal! zR")

  -- what treesitter adds to the server's own folds: the things clangd has
  -- nothing for. A run of includes, whichever clangd; and the conditional,
  -- unless this clangd folds those itself (LLVM's 23 does, a line short of
  -- the `#endif`: the fold is then the server's, grown, and the same lines)
  local conditionals = false
  local answer = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  for _, r in ipairs(answer) do
    conditionals = conditionals or r.startLine == 65
  end
  check(
    "of the fixture's folds, these are treesitter's and not the server's",
    select(2, s.added()),
    conditionals and { "1..3", "44..46" } or { "1..3", "44..46", "66..68" }
  )

  --- A C file of the lines beside the fixture, shown, its folds from clangd.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.ranges(30000), name .. ": no folds from clangd")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer main.c")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: a header guard, a struct with a
  -- name after its brace, an array of arrays, a run of line comments, a
  -- brace on a line of its own, parameters and conditions that wrap with
  -- no line for their bracket, #elif and #else, a clause that is a block
  local buf = file("more.c", {
    "#ifndef MORE_H", --                       1
    "#define MORE_H", --                       2
    "", --                                     3
    "#include <stddef.h>", --                  4
    "", --                                     5
    "typedef struct {", --                     6
    "    int x;", --                           7
    "    union {", --                          8
    "        int i;", --                       9
    "        float f;", --                    10
    "    } v;", --                            11
    "} point_t;", --                          12
    "", --                                    13
    "static const int grid[2][2] = {", --     14
    "    {1, 2},", --                         15
    "    {3, 4},", --                         16
    "};", --                                  17
    "", --                                    18
    "// one", --                              19
    "// two", --                              20
    "// three", --                            21
    "static int", --                          22
    "add(int a, int b)", --                   23
    "{", --                                   24
    "    return a + b;", --                   25
    "}", --                                   26
    "", --                                    27
    "int clamp(int v,", --                    28
    "          int lo,", --                   29
    "          int hi)", --                   30
    "{", --                                   31
    "    if (v < lo &&", --                   32
    "        lo < hi) {", --                  33
    "        return lo;", --                  34
    "    } else if (v > hi ||", --            35
    "               hi < lo) {", --           36
    "        return hi;", --                  37
    "    } else {", --                        38
    "        return v;", --                   39
    "    }", --                               40
    "}", --                                   41
    "", --                                    42
    "#if defined(A)", --                      43
    "int a(void);", --                        44
    "#elif defined(B)", --                    45
    "int b(void);", --                        46
    "#else", --                               47
    "int c(void);", --                        48
    "#endif", --                              49
    "", --                                    50
    "int pick(int n) {", --                   51
    "    switch (n) {", --                    52
    "    case 0:", --                         53
    "        return 1;", --                   54
    "    case 1: {", --                       55
    "        int m = n;", --                  56
    "        return m;", --                   57
    "    }", --                               58
    "    default:", --                        59
    "        break;", --                      60
    "    }", --                               61
    "    for (;;) {", --                      62
    "        if (n)", --                      63
    "            break;", --                  64
    "    }", --                               65
    "    return 0;", --                       66
    "}", --                                   67
    "", --                                    68
    "#endif", --                              69
  })
  s.shape("a header guard: the whole file, through its #endif", 3, "1..69", "#ifndef MORE_H ... #endif")
  s.shape("a struct with a name after its brace", 7, "6..12", "typedef struct { ... } point_t;")
  s.shape("a union inside it", 9, "8..11", "    union { ... } v;")
  s.shape("an array of arrays", 15, "14..17", "static const int grid[2][2] = { ... };")
  s.shape("a run of line comments", 20, "19..21", "// one ...")
  s.shape("a body whose brace is on a line of its own", 25, "24..26", "{ ... }")
  s.shape("parameters that wrap with no line of their own for the bracket", 29, "28..29", "int clamp(int v, ...")
  s.shape("the body under them", 31, "31..41", "{ ... }")
  s.shape("a branch whose condition wraps", 34, "33..35", "        lo < hi) { ... } else if (v > hi ||")
  vim.cmd("normal! zR")
  s.fold(37)
  s.fold(39)
  check(
    "the branch after it, then the else: the two as a chain",
    s.span(37) .. " " .. s.text(36),
    "36..40                hi < lo) { ... } else { ... }"
  )
  if conditionals then
    -- (this clangd folds each branch: they are neighbours, and chain)
    s.shape(
      "one branch of a conditional, through the directive that ends it",
      44,
      "43..45",
      "#if defined(A) ... #elif defined(B)"
    )
    s.shape("its last branch", 48, "47..49", "#else ... #endif")
    vim.cmd("normal! zR")
    s.fold(44)
    s.fold(46)
    check(
      "a branch, then the next: the whole conditional",
      s.span(44) .. " " .. s.text(43),
      "43..49 #if defined(A) ... #elif defined(B) ... #else ... #endif"
    )
  else
    s.shape("a conditional with #elif and #else", 44, "43..49", "#if defined(A) ... #endif")
  end
  s.shape("a case with no braces, from its label", 53, "53..54", "    case 0: ...")
  s.shape("a switch, from its own line", 52, "52..61", "    switch (n) { ... }")
  s.shape("a clause that is a block", 56, "55..58", "    case 1: { ... }")
  s.shape("a loop with no condition", 63, "62..65", "    for (;;) { ... }")
  s.shape("a function", 66, "51..67", "int pick(int n) { ... }")
  local unclosed, unsound, count = s.sweep()
  check("every fold of the file closes on its own lines and reads as what is in the buffer", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "more.c")

  -- clangd and no parser for C: no include run and no conditional is
  -- treesitter's to add, and where a bracket closes is said by the folds
  -- inside the fold
  vim.treesitter.language.register("crease_test_none", "c")
  buf = file("bare.c", {
    "#include <stdio.h>", --        1
    "#include <stdlib.h>", --       2
    "", --                          3
    "static int insert(", --        4
    "    int *head,", --            5
    "    int value", --             6
    ") {", --                       7
    "    if (*head == 0) {", --     8
    "        *head = value;", --    9
    "    } else {", --             10
    "        *head += value;", --  11
    "    }", --                    12
    "    return 0;", --            13
    "}", --                        14
  })
  check("without a parser: treesitter colours nothing, clangd folds, and the includes are no fold", {
    vim.treesitter.highlighter.active[buf] ~= nil,
    ranges.has(buf),
    vim.fn.foldlevel(1),
  }, { false, true, 0 })
  s.shape("without a parser: the parameters", 5, "4..7", "static int insert( ... ) {")
  s.shape("without a parser: one branch", 9, "8..10", "    if (*head == 0) { ... } else {")
  vim.cmd("normal! zR")
  s.fold(9)
  s.fold(11)
  check(
    "without a parser: the whole chain",
    s.span(9) .. " " .. s.text(8),
    "8..12     if (*head == 0) { ... } else { ... }"
  )
  vim.cmd("normal! zR")
  s.fold(5)
  s.fold(13) -- (in the body and in nothing smaller)
  check("without a parser: the whole function", s.span(5) .. " " .. s.text(4), "4..14 static int insert( ... ) { ... }")
  vim.treesitter.language.register("c", "c")
  done(buf, "bare.c")

  -- a real file: one of clang's own headers, whatever version is here. It
  -- writes `extern "C"` as headers do, with a conditional around each of
  -- the block's two braces, which no block nests in. Every fold there is
  -- closes on exactly its lines, and its fold line stands for what is in
  -- the buffer
  --- The header where clangd keeps its own (it was installed by itself:
  --- `<its directory>/../lib/clang/<version>`), or where clang says.
  local function header(name)
    local dirs = {}
    local clangd = vim.uv.fs_realpath(vim.fn.exepath("clangd"))
    if clangd then
      vim.list_extend(dirs, vim.fn.glob(vim.fs.dirname(vim.fs.dirname(clangd)) .. "/lib/clang/*", true, true))
    end
    if vim.fn.executable("clang") == 1 then
      dirs[#dirs + 1] = vim.trim(vim.fn.system({ "clang", "-print-resource-dir" }))
    end
    for _, dir in ipairs(dirs) do
      if vim.fn.filereadable(dir .. "/include/" .. name) == 1 then
        return dir .. "/include/" .. name
      end
    end
  end
  local source = header("xmmintrin.h")
  if not source then
    t.skip("none of clang's own headers found, beside clangd or through clang")
    return
  end
  t.log("NOTE the real file is " .. source)
  buf = file("real.c", vim.fn.readfile(source))
  local count
  unclosed, unsound, count = s.sweep()
  check("a real file: every fold closes on its own lines and reads as what is in the buffer", {
    count > 100,
    unclosed,
    unsound,
    vim.tbl_keys(require("crease.guard").errors),
  }, { true, {}, {}, {} })
  done(buf, "real.c")
end)
