-- What treesitter adds to a thin server's folds in the languages whose
-- parsers have to be installed: JSX elements (the typescript and javascript
-- parsers), every bracketed region of Gleam, C++'s preprocessor. Each is
-- skipped where its parser is missing (CREASE_TEST_RUNTIME, see
-- tests/bench.lua). On the stand-in server, which answers what the real
-- one is known to leave out.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
local ranges = require("crease.ranges")
local folds = require("crease.window.folds")
local languages = require("crease.languages")

require("crease").setup()
lib.suite({}, function(t)
  local check = t.check
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local function spans(list)
    local out = {}
    for _, r in ipairs(list or {}) do
      out[#out + 1] = (r[1] or r.start) .. ".." .. (r[2] or r.stop)
    end
    return table.concat(out, " ")
  end
  local server ---@type tests.Server?
  --- A file of `lines`, and a server that answers `answer` for it. Whether
  --- the parser is there.
  local function open(name, parser, answer, lines)
    local client = server and vim.lsp.get_client_by_id(server.client_id)
    if client then
      client:stop()
      vim.wait(2000, function()
        return vim.lsp.get_client_by_id(server.client_id) == nil
      end, 5)
      t.wait(30)
    end
    server = nil
    if not vim.treesitter.language.add(parser) then
      t.skip("no " .. parser .. " parser")
      return false
    end
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/" .. name))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.cmd("silent write")
    server = standin.new()
    server.ranges = standin.ranges(answer)
    server.attach(0)
    t.wait(30)
    vim.cmd("normal! zR")
    return true
  end
  --- Every range is a fold Vim holds: it closes, by its own lines. (A
  --- range that starts on the line another ends on has that line only once
  --- it is folded: until then its fold starts a line later.)
  local function all_close()
    local all, failed = ranges.ranges(0), {}
    for _, r in ipairs(all) do
      local first = r[1]
      for _, other in ipairs(all) do
        if other[2] == r[1] and other[1] ~= r[1] then
          first = r[1] + 1
        end
      end
      vim.cmd("normal! zR")
      if not folds.close_exact(first, r[2]) then
        failed[#failed + 1] = first .. ".." .. r[2]
      end
    end
    vim.cmd("normal! zR")
    return failed
  end
  for _, parser in ipairs({ "tsx", "javascript", "typescript", "gleam", "c", "cpp" }) do
    local spec = languages.supplement(parser)
    if spec and vim.treesitter.language.add(parser) then
      check(parser .. ": the queries are ones its parser knows", {
        spec.nodes == nil or pcall(vim.treesitter.query.parse, parser, spec.nodes),
        spec.runs == nil or pcall(vim.treesitter.query.parse, parser, spec.runs.query),
      }, { true, true })
    elseif spec then
      t.skip("no " .. parser .. " parser: its queries are not tried")
    end
  end

  -- JSX: the server names the function and the parenthesised expression
  local jsx = {
    "export const App = () => {", --   1
    "  return (", --                   2
    "    <main>", --                   3  an element: 3..16
    "      <Hero", --                  4  one that closes itself: 4..7
    '        title="x"', --            5
    "        big", --                  6
    "      />", --                     7
    "      <p>", --                    8  8..10
    "        text", --                 9
    "      </p>", --                  10
    "      <a", --                    11  11..15, its opening tag 11..13, and so its body 13..15
    '        href="/"', --            12
    "      >", --                     13
    "        home", --                14
    "      </a>", --                  15
    "    </main>", --                 16
    "  );", --                        17
    "};", --                          18
  }
  local jsx_folds = "1..18 2..17 3..16 4..7 8..10 11..15 11..13 13..15"
  if open("app.tsx", "tsx", { { 0, 16 }, { 1, 15 } }, jsx) then
    check("tsx: a file of it is parsed as tsx", { vim.bo.filetype, vim.treesitter.get_parser(0):lang() }, {
      "typescriptreact",
      "tsx",
    })
    check(
      "tsx: elements, a self-closing one, a wrapped opening tag and the body after it",
      spans(ranges.ranges(0)),
      jsx_folds
    )
    check("tsx: Vim holds each as a fold", all_close(), {})
  end
  -- elements of one name inside one another, one of them closing itself
  -- over several lines: treesitter's regions run through their own closers
  -- and are taken no further
  local same = {
    "export const N = () => (", -- 1
    "  <div>", --                   2  2..10
    "    <div>", --                 3  3..9
    "      <div", --                4  4..7, which closes itself
    '        className="x"', --     5
    '        id="y"', --            6
    "      />", --                  7
    "      text", --                8
    "    </div>", --                9
    "  </div>", --                 10
    ");", --                       11
  }
  if open("same.tsx", "tsx", { { 0, 9 } }, same) then
    check(
      "tsx: elements of one name inside one another are each their own fold",
      spans(ranges.ranges(0)),
      "1..11 2..10 3..9 4..7"
    )
    check("tsx: and Vim holds each", all_close(), {})
  end
  if open("app.jsx", "javascript", { { 0, 16 }, { 1, 15 } }, jsx) then
    check("jsx: parsed as javascript", vim.treesitter.get_parser(0):lang(), "javascript")
    check("jsx: the same regions", spans(ranges.ranges(0)), jsx_folds)
  end
  if open("plain.js", "javascript", { { 0, 3 } }, { "function f() {", "  return [", "    1,", "  ];", "}" }) then
    check("javascript without JSX: nothing to add", spans(ranges.ranges(0)), "1..5")
  end

  -- Gleam: the server names the function from the line its signature ends on
  local gleam = {
    "pub fn main(", --      1  the function 1..13, its parameters 1..4
    "  a: Int,", --         2
    "  b: Int,", --         3
    ") -> Int {", --        4  the body, the server's: 4..13
    "  let x = [", --       5  a list 5..8
    "    1,", --            6
    "    2,", --            7
    "  ]", --               8
    "  case a {", --        9  a case 9..12
    "    1 -> b", --       10
    "    _ -> a + x", --   11
    "  }", --              12
    "}", --                13
  }
  if open("main.gleam", "gleam", { { 3, 11 } }, gleam) then
    check("gleam: the function, its parameters, a list and a case beside the server's body", {
      vim.treesitter.get_parser(0):lang(),
      spans(ranges.ranges(0)),
    }, { "gleam", "1..13 1..4 4..13 5..8 9..12" })
    check("gleam: Vim holds each as a fold", all_close(), {})
  end

  -- Runs of comment lines: where a first line says what runs the file,
  -- and where a comment has other names in the tree
  local script = {
    "#!/bin/sh", --  1  no part of the run under it
    "# one", --      2  2..3
    "# two", --      3
    "", --           4
    "f() {", --      5  the server's: 5..8
    "  # in", --     6  6..7
    "  # it", --     7
    "}", --          8
  }
  if open("run.sh", "bash", { { 4, 6 } }, script) then
    check("sh: the comment runs, and the line that says what runs the file is no part of one", {
      vim.treesitter.get_parser(0):lang(),
      spans(ranges.ranges(0)),
      ranges.kind(0, 2, 3),
    }, { "bash", "2..3 5..8 6..7", "comment" })
  end
  -- (the bench's rust-analyzer is kept off this file: it folds comments
  -- its own way, and the tree's runs are what is asked about here)
  vim.lsp.enable("rust_analyzer", false)
  local crate = {
    "//! About the crate", --      1  1..2
    "//! in two lines", --         2
    "", --                         3
    "/// Doc one", --              4  4..6: every kind of comment, one under the other
    "/// Doc two", --              5
    "// and a plain one", --       6
    "fn f() {", --                 7  the server's: 7..11
    "    let a = 1; // after", --  8  a comment after code is no part of a run
    "    // plain one", --         9  9..10
    "    // plain two", --        10
    "}", --                       11
    "", --                        12
    "/// alone", --               13  one line is no run, though its node ends on the next
    "const X: u8 = 1;", --        14
  }
  if open("lib.rs", "rust", { { 6, 9 } }, crate) then
    check("rust: runs of its line comments and of its doc comments", {
      #vim.lsp.get_clients({ bufnr = 0 }),
      spans(ranges.ranges(0)),
    }, { 1, "1..2 4..6 7..11 9..10" })
  end
  vim.lsp.enable("rust_analyzer")

  -- C++'s sections: `public:` and its like, with the members under it
  local class = {
    "class T {", --        1  the server's: 1..13
    "  int before;", --    2  what stands before the first is in no section
    "public:", --          3  3..7: through the last member before the next
    "  T();", --           4
    "  int f() {", --      5  the server's: 5..7
    "    return 1;", --    6
    "  }", --              7
    "  // of the family", -- 8  a comment over the next label is that label's, not this section's
    "protected:", --       9  nothing under it: no region
    "private:", --        10  10..12
    "  int a;", --        11
    "  int b;", --        12
    "};", --              13
    "struct S {", --      14  the server's: 14..18
    "  int x;", --        15
    "private:", --        16  16..17
    "  int y;", --        17
    "};", --              18
    "class D", --         19
    "    : public B<", -- 20  the same word in a list of bases heads no section
    "          int,", --  21
    "          int> {", -- 22  the server's: 22..24
    "  int v;", --        23
    "};", --              24
  }
  if open("tree.cpp", "cpp", { { 0, 11 }, { 4, 5 }, { 13, 16 }, { 21, 22 } }, class) then
    check(
      "c++: each section of a class or a struct is a region, and a base's `public` heads none",
      spans(ranges.ranges(0)),
      "1..13 3..7 5..7 10..12 14..18 16..17 22..24"
    )
    local function reads(lnum)
      return (vim.fn.foldtextresult(lnum):gsub("%s+$", ""))
    end
    check("c++: Vim holds each as a fold, and it reads from its label", {
      folds.close_exact(3, 7),
      folds.close_exact(10, 12),
      folds.close_exact(16, 17),
      reads(3),
      reads(10),
      reads(16),
    }, { true, true, true, "public: ...", "private: ...", "private: ..." })
    -- (what a walk reads of a tree is read by one: the comments and what
    -- the language's `nodes`, `sections` and `runs` capture, as one query.
    -- A walk costs by the tree's size, whatever it is to find. Counted
    -- with the tree parsed whole already: parsing walks it for the
    -- languages inside it.)
    local kinds = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(kinds, 0, -1, false, {
      "// one",
      "// two",
      "#include <a>",
      "#include <b>",
      "#ifdef X",
      "int x;",
      "#endif",
      "class K {",
      "public:",
      "  int a;",
      "  int b;",
      "private:",
      "  int c;",
      "  int d;",
      "};",
    })
    vim.api.nvim_buf_call(kinds, function()
      vim.cmd("noautocmd setlocal filetype=cpp")
    end)
    vim.treesitter.get_parser(kinds, "cpp"):parse(true)
    local walks, Query = 0, getmetatable(vim.treesitter.query.parse("cpp", "(comment) @e")).__index
    local captures, matches = Query.iter_captures, Query.iter_matches
    Query.iter_captures = function(...)
      walks = walks + 1
      return captures(...)
    end
    Query.iter_matches = function(...)
      walks = walks + 1
      return matches(...)
    end
    local added = {}
    for _, r in ipairs(require("crease.ranges.regions").treesitter_ranges(kinds, {})) do
      added[#added + 1] = r.startLine .. ".." .. r.endLine .. (r.kind and (" " .. r.kind) or "")
    end
    Query.iter_captures, Query.iter_matches = captures, matches
    vim.api.nvim_buf_delete(kinds, { force = true })
    check("cpp: its comments, nodes, sections and runs are read by one walk of the tree", { walks, added }, {
      1,
      { "0..1 comment", "4..6", "8..10", "11..13", "2..3 imports" },
    })
    vim.cmd("normal! zR")
    vim.api.nvim_win_set_cursor(0, { 11, 0 })
    ranges.toggle()
    check("c++: the fold key on a member closes its section, not the class", spans(folds.closed(0)), "10..12")
    vim.cmd("normal! zR")
  end

  -- (a section whose last member is a directive: the tree has a directive
  -- end where the next line begins, and the section ends on the
  -- directive's own line, not on the label after it)
  local directive = {
    "class E {", --        1  the server's: 1..7
    "public:", --          2  2..4
    "  int a;", --         3
    "#define LAST 1", --   4
    "private:", --         5  5..6
    "  int b;", --         6
    "};", --               7
  }
  if open("directive.cpp", "cpp", { { 0, 5 } }, directive) then
    check(
      "c++: a section whose last member is a directive ends on the directive's line",
      spans(ranges.ranges(0)),
      "1..7 2..4 5..6"
    )
  end

  -- C++: as C
  local cpp = {
    "#include <vector>", --     1  1..2, imports
    "#include <string>", --     2
    "", --                      3
    "#ifndef SIZE", --          4  4..6
    "#define SIZE 4", --        5
    "#endif", --                6
    "", --                      7
    "int main() {", --          8  the server's: 8..10
    "  return SIZE;", --        9
    "}", --                    10
  }
  if open("main.cpp", "cpp", { { 7, 8 } }, cpp) then
    check("c++: the #include run, as imports, and the conditional", {
      vim.treesitter.get_parser(0):lang(),
      spans(ranges.ranges(0)),
      ranges.kind(0, 1, 2),
    }, { "cpp", "1..2 4..6 8..10", "imports" })
    -- what a tree adds is kept for a text, and is another language's
    -- matter once the buffer is another language's: the same text told to
    -- be C (with no event, and no change of the text) is read by C's
    -- queries at the next answer
    -- (counted: the queries asked for that hold what C adds, by its text.
    -- Making a parser for the buffer reads queries of the language's own.)
    local for_c = require("crease.languages").supplement("c", "c")
    -- (by the language each is made for: C++ adds what C adds, by the
    -- same texts)
    local parse, parsed = vim.treesitter.query.parse, { c = 0, cpp = 0 }
    vim.treesitter.query.parse = function(lang, text)
      if text:find(for_c.nodes, 1, true) or (for_c.runs and text:find(for_c.runs.query, 1, true)) then
        parsed[lang] = (parsed[lang] or 0) + 1
      end
      return parse(lang, text)
    end
    local buf = vim.api.nvim_get_current_buf()
    local st = require("crease.ranges.state").states[buf]
    require("crease.ranges.server").apply(buf, st)
    local same_language = parsed.c + parsed.cpp
    vim.cmd("noautocmd setlocal filetype=c")
    require("crease.ranges.server").apply(buf, st)
    vim.treesitter.query.parse = parse
    check("c++, then the same text as C: the tree is not read again for C++, and is for C", {
      same_language,
      parsed.c > 0,
      parsed.cpp,
      spans(ranges.ranges(0)),
    }, { 0, true, 0, "1..2 4..6 8..10" })
    vim.cmd("noautocmd setlocal filetype=cpp")
  end
  -- a region of treesitter's that crosses a range of the server's is no
  -- fold: Vim holds no two that cross. (Staged: a range of the server's
  -- from inside a conditional to below it. Real headers come to it by
  -- themselves, with a conditional around nothing but a closing brace.)
  -- And a conditional the server folds itself, a line short of its
  -- `#endif`, is the fold treesitter gives, once
  local crossing = {
    "#ifdef A", --   1  1..4, which the server's range crosses
    "int a;", --     2
    "int b;", --     3  the server's: 3..5
    "#endif", --     4
    "int c;", --     5
    "int d;", --     6
    "", --           7
    "#ifdef B", --   8  8..10, and the server's: 8..9
    "int e;", --     9
    "#endif", --    10
  }
  if open("cross.c", "c", { { 2, 4 }, { 7, 8 } }, crossing) then
    check(
      "c: a conditional that a range of the server's crosses is no fold, and the one beside it is one fold",
      spans(ranges.ranges(0)),
      "3..5 8..10"
    )
    check("c: and Vim holds each", all_close(), {})
  end
end)
