-- Fold shapes in Rust, with rust-analyzer: a fold hides its closing
-- bracket, and wrapped parameters keep their `) -> R {`.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

require("crease").setup()
lib.suite({ server = "rust_analyzer", dir = "rust", file = "src/lib.rs", timeout = 120000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  -- (this suite deletes files whose buffers it has loaded. A later Neovim
  -- watches the file of a loaded buffer where 'autoread' is on, and says
  -- when it is no more: not here)
  vim.o.autoread = false
  -- (what a fold line goes on with after a bracket is asked of the syntax
  -- tree: these are the shapes with rust-analyzer and a parser both)
  if not vim.treesitter.language.add("rust") then
    lib.skip("no treesitter parser for rust")
  end
  check("folds come from rust-analyzer", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  -- (a file beside the crate's own: rust-analyzer folds it all the same)
  vim.fn.writefile({
    "use std::{", --                                          1
    "    collections::HashMap,", --                           2
    "    fmt,", --                                            3
    "};", --                                                  4
    "", --                                                    5
    "/// Doc comment line one", --                            6
    "/// Doc comment line two", --                            7
    "pub struct Core {", --                                   8
    "    tracker: u8,", --                                    9
    "    groups: Vec<u8>,", --                               10
    "}", --                                                  11
    "", --                                                   12
    "impl Core {", --                                        13
    "    fn poll(&mut self) -> Result<u8, fmt::Error> {", -- 14
    "        Ok(self.tracker)", --                           15
    "    }", --                                              16
    "", --                                                   17
    "    fn send(", --                                       18
    "        &mut self,", --                                 19
    "        channel: u8,", --                               20
    "        speed: u8,", --                                 21
    "    ) -> Result<(), fmt::Error> {", --                  22
    "        let groups: Vec<State> = self", --              23
    "            .groups", --                                24
    "            .iter()", --                                25
    "            .map(|g| State {", --                       26
    "                mac: *g,", --                           27
    "                online: true,", --                      28
    "            })", --                                     29
    "            .collect();", --                            30
    "        if channel > 0 {", --                           31
    "            self.tracker = speed;", --                  32
    "        } else {", --                                   33
    "            self.tracker = 0;", --                      34
    "        }", --                                          35
    "        match channel {", --                            36
    "            0 => {", --                                 37
    "                self.tracker = 1;", --                  38
    "            }", --                                      39
    "            _ => {}", --                                40
    "        }", --                                          41
    "        println!(", --                                  42
    '            "{} {}",', --                               43
    "            channel,", --                               44
    "            speed", --                                  45
    "        );", --                                         46
    "        let arr = [", --                                47
    "            1,", --                                     48
    "            2,", --                                     49
    "        ];", --                                         50
    "        Ok(())", --                                     51
    "    }", --                                              52
    "}", --                                                  53
    "", --                                                   54
    "struct State {", --                                     55
    "    mac: u8,", --                                       56
    "    online: bool,", --                                  57
    "}", --                                                  58
    "", --                                                   59
    "fn cond(x: Option<u8>) -> u8 {", --                     60
    "    if x", --                                           61
    "        .map(|v| v + 1)", --                            62
    "        .is_some()", --                                 63
    "    {", --                                              64
    "        return 1;", --                                  65
    "    }", --                                              66
    "    0", --                                              67
    "}", --                                                  68
    "", --                                                   69
    "use std::fmt::Debug;", --                               70
    "use std::fmt::Display;", --                             71
  }, "src/probe.rs")
  vim.cmd.edit("src/probe.rs")
  check("the file's folds come from rust-analyzer", s.ranges(30000), true)

  -- a run of `use` items is what rust-analyzer calls imports: folded as
  -- the file opens, reading `use ...`
  check("a run of use items is folded as the file opens", s.span(70), "70..71")
  check("the imports' fold line", s.text(70), "use ...")
  s.fold(27) -- `mac: *g,` in the struct literal inside the closure
  check("a toggle in a struct literal inside a closure folds it, closer included", s.span(27), "26..29")
  check("its fold line", s.text(26), "            .map(|g| State { ... })")
  vim.cmd("normal! zR")
  s.fold(18)
  check("a toggle on a wrapped signature folds the parameters through `) -> R {`", s.span(18), "18..22")
  check("the parameters' fold line", s.text(18), "    fn send( ... ) -> Result<(), fmt::Error> {")
  check("the body stays open under it", vim.fn.foldclosed(23), -1)
  s.fold(51) -- `Ok(())`, in the body and in nothing smaller
  check("a toggle in the body while the parameters are folded: the whole function", s.span(51), "18..52")
  check("the whole function's fold line", s.text(18), "    fn send( ... ) -> Result<(), fmt::Error> { ... }")
  vim.cmd("normal! zR")
  s.fold(51)
  check("a toggle in the body alone folds the body from `) -> R {`", s.span(51), "22..52")
  check("the body's fold line", s.text(22), "    ) -> Result<(), fmt::Error> { ... }")
  check("the parameters stay open above it", vim.fn.foldclosed(18), -1)
  vim.cmd("normal! zR")
  s.fold(32)
  check("an if branch folds through its `} else {` line", s.span(32), "31..33")
  check("the if branch's fold line", s.text(31), "        if channel > 0 { ... } else {")
  check("the else body stays open under it", vim.fn.foldclosed(34), -1)
  s.fold(34)
  check("a toggle in the else while the if is folded: the whole chain", s.span(34), "31..35")
  check("the whole chain's fold line", s.text(31), "        if channel > 0 { ... } else { ... }")
  vim.cmd("normal! zR")
  s.fold(34)
  check("a toggle in the else alone folds the else branch", s.span(34), "33..35")
  check("the else's fold line", s.text(33), "        } else { ... }")
  check("the if body stays open above it", vim.fn.foldclosed(32), -1)
  s.fold(32)
  check("a toggle in the if while the else is folded: the whole chain", s.span(32), "31..35")
  vim.cmd("normal! zR")
  s.fold(43)
  check("wrapped macro arguments fold through `);`", s.span(43), "42..46")
  check("the macro's fold line", s.text(42), "        println!( ... );")
  vim.cmd("normal! zR")
  s.fold(62) -- inside a condition wrapped over three lines before its `{`
  check("a toggle in a wrapped condition folds the condition through its `{`", s.span(62), "61..64")
  check("the condition's fold line", s.text(61), "    if x ... {")
  check("the body stays open under it", vim.fn.foldclosed(65), -1)
  s.fold(65)
  check("a toggle in the body while the condition is folded: the whole if", s.span(65), "61..66")
  check("the whole if's fold line shows the condition elided, then the body", s.text(61), "    if x ... { ... }")
  vim.cmd("normal! zR")
  s.fold(65)
  check("a toggle in the body alone folds the body from its `{`", s.span(65), "64..66")
  check("the body's fold line", s.text(64), "    { ... }")
  check("the condition stays open above it", vim.fn.foldclosed(62), -1)

  vim.cmd("normal! zR")
  vim.cmd("buffer src/lib.rs")
  vim.fn.delete("src/probe.rs")

  -- shapes the checks above do not have: a chain of calls, a match that is
  -- a value, a macro's brackets, a where clause and the body under it, a
  -- run of doc comments, a module
  vim.fn.writefile({
    "fn pick(target: &str) -> Option<&'static str> {", --  1
    "    let name = target", --                            2
    "        .trim()", --                                  3
    "        .to_string();", --                            4
    "    let found = match name.as_str() {", --            5
    '        "a" => Some("x"),', --                        6
    "        _ => None,", --                               7
    "    };", --                                           8
    "    let list = vec![", --                             9
    "        1,", --                                      10
    "        2,", --                                      11
    "    ];", --                                          12
    "    found", --                                       13
    "}", --                                               14
    "", --                                                15
    "fn bound<T>(value: T) -> T", --                      16
    "where", --                                           17
    "    T: Clone,", --                                   18
    "    T: Default,", --                                 19
    "{", --                                               20
    "    value.clone()", --                               21
    "}", --                                               22
    "", --                                                23
    "/// One", --                                         24
    "/// Two", --                                         25
    "mod inner {", --                                     26
    "    pub fn f() {}", --                               27
    "    pub fn g() {}", --                               28
    "}", --                                               29
  }, "src/more.rs")
  vim.cmd.edit("src/more.rs")
  check("the second file's folds come from rust-analyzer", s.ranges(30000), true)
  s.shape("a chain of calls, which nothing closes", 3, "2..4", "    let name = target ...")
  s.shape("a match that is a value", 6, "5..8", "    let found = match name.as_str() { ... };")
  s.shape("a macro's square brackets", 10, "9..12", "    let list = vec![ ... ];")
  s.shape(
    "a function with a lifetime in its signature",
    13,
    "1..14",
    "fn pick(target: &str) -> Option<&'static str> { ... }"
  )
  local pieces = s.pieces(1)
  check("its closing brace is dim, the apostrophe of the lifetime notwithstanding", pieces[#pieces], {
    "}",
    "CreaseEllipsis",
  })
  s.shape("a where clause", 18, "17..19", "where ...")
  s.shape("the body under a where clause, from its own brace", 21, "20..22", "{ ... }")
  s.shape("a run of doc comments", 24, "24..25", "/// One ...")
  s.shape("a module", 27, "26..29", "mod inner { ... }")
  vim.cmd("normal! zR")
  vim.cmd("buffer src/lib.rs")
  vim.fn.delete("src/more.rs")

  -- rust-analyzer and no parser for Rust, as on a Neovim with nothing
  -- added but the server: where a bracket closes cannot be asked of a
  -- syntax tree, and the folds inside the fold say it
  vim.treesitter.language.register("crease_test_none", "rust")
  vim.fn.writefile({
    "fn send(", --                  1
    "    a: u8,", --                2
    ") -> u8 {", --                 3
    "    if a > 0 {", --            4
    "        1", --                 5
    "    } else {", --              6
    "        0", --                 7
    "    }", --                     8
    "}", --                         9
  }, "src/bare.rs")
  vim.cmd.edit("src/bare.rs")
  check("without a parser: treesitter colours nothing, rust-analyzer folds", {
    s.ranges(30000),
    vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] ~= nil,
  }, { true, false })
  s.shape("without a parser: the parameters", 2, "1..3", "fn send( ... ) -> u8 {")
  s.shape("without a parser: one branch", 5, "4..6", "    if a > 0 { ... } else {")
  vim.cmd("normal! zR")
  s.fold(5)
  s.fold(7)
  check("without a parser: the whole chain", s.span(5) .. " " .. s.text(4), "4..8     if a > 0 { ... } else { ... }")
  vim.cmd("normal! zR")
  s.fold(2)
  s.fold(9) -- (its last line: in the body and in nothing smaller)
  check("without a parser: the whole function", s.span(2) .. " " .. s.text(1), "1..9 fn send( ... ) -> u8 { ... }")
  vim.treesitter.language.register("rust", "rust")
  vim.cmd("normal! zR")
  vim.cmd("buffer src/lib.rs")
  vim.fn.delete("src/bare.rs")

  -- a real file: the standard library's fmt module, whatever version of
  -- Rust is here. It has ifs of three branches and more, which
  -- rust-analyzer answers whole and branch by branch. Every fold it gives
  -- closes on exactly its lines, and its fold line stands for what is in
  -- the buffer
  local sysroot = vim.fn.executable("rustc") == 1 and vim.trim(vim.fn.system({ "rustc", "--print", "sysroot" })) or ""
  local source = sysroot .. "/lib/rustlib/src/rust/library/core/src/fmt/mod.rs"
  if vim.fn.filereadable(source) == 0 then
    t.skip("no Rust standard library source at " .. source)
    return
  end
  vim.fn.writefile(vim.fn.readfile(source), "src/real.rs")
  vim.cmd.edit("src/real.rs")
  check("the real file's folds come from rust-analyzer", s.ranges(60000), true)
  local line, folds, ranges = require("crease.line"), require("crease.window.folds"), require("crease.ranges")
  local buf = vim.api.nvim_get_current_buf()
  local wrong, count = {}, 0
  for _, r in ipairs(ranges.ranges(0)) do
    local first, last = r[1], r[2]
    count = count + 1
    vim.cmd("normal! zR")
    local from, to = ranges.fold(buf, vim.api.nvim_get_current_win(), first - 1, last - 1)
    if not (from == first and to == last and folds.close_exact(from, to)) then
      wrong[#wrong + 1] = ("%d..%d does not close as itself"):format(first, last)
    end
    vim.list_extend(wrong, s.unsound(buf, first, last))
  end
  check("a real file: every fold closes on its own lines and reads as what is in the buffer", {
    count > 300,
    wrong,
    vim.tbl_keys(require("crease.guard").errors),
  }, { true, {}, {} })
  vim.cmd("normal! zR")
  vim.cmd("buffer src/lib.rs")
  vim.fn.delete("src/real.rs")

  -- a chain through a branch whose condition wraps before its brace (a
  -- shape of the cc crate's lib.rs)
  vim.fn.writefile({
    "pub fn pick(a: bool, b: bool, c: bool) -> i32 {", -- 1
    "    let x = if a {", --                              2
    "        1", --                                       3
    "    } else if b", --                                 4
    "        || c", --                                    5
    "    {", --                                           6
    "        2", --                                       7
    "    } else {", --                                    8
    "        3", --                                       9
    "    };", --                                         10
    "    x", --                                          11
    "}", --                                              12
  }, "src/chain.rs")
  vim.cmd.edit("src/chain.rs")
  check("the chain's file is folded by rust-analyzer", s.ranges(30000), true)
  s.shape(
    "a chain through a branch whose condition wraps before its brace",
    5,
    "4..10",
    "    } else if b ... { ... } else { ... };"
  )
  vim.cmd("normal! zR")
  vim.cmd("buffer src/lib.rs")
  vim.fn.delete("src/chain.rs")

  -- a function as rustfmt wraps a long one: parameters, a return type, a
  -- `where` clause, then its block
  vim.fn.writefile({
    "pub fn add<T>(", --                                1
    "    word: T,", --                                  2
    "    more: T,", --                                  3
    ") -> Result<usize, ()>", --                        4
    "where", --                                         5
    "    T: AsRef<str>,", --                            6
    "{", --                                             7
    "    let _ = (word.as_ref(), more.as_ref());", --   8
    "    Ok(1)", --                                     9
    "}", --                                            10
  }, "src/wrapped.rs")
  vim.cmd.edit("src/wrapped.rs")
  check("the wrapped function's file is folded by rust-analyzer", s.ranges(30000), true)
  local unclosed, unsound, count = s.sweep()
  check("wrapped parameters, a where clause and a block: every fold closes on its own lines", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  local all = {}
  for _, r in ipairs(require("crease.ranges").ranges(0)) do
    all[#all + 1] = r[1] .. ".." .. r[2]
  end
  check(
    "its folds: the function, its head down to the block, the parameters, the where clause, the block",
    table.concat(all, " "),
    "1..10 1..7 1..4 5..6 7..10"
  )
  vim.cmd("normal! zR")
  vim.cmd("buffer src/lib.rs")
  vim.fn.delete("src/wrapped.rs")
end)
