-- Fold shapes in Rust, with rust-analyzer: a fold hides its closing
-- bracket, and wrapped parameters keep their `) -> R {`.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
lib.suite({ server = "rust_analyzer", dir = "rust", file = "src/lib.rs", timeout = 120000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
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
end)
