-- Fold shapes in Zig, with zls: it stops a line short of every closer,
-- and nests if / else chains inside both branches of an outer if / else,
-- the case in which a chain's fold must stop at its own `}` and not run
-- on to the outer `} else {`.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("zls")
lib.suite({ server = "zls", dir = "zig", file = "src/main.zig", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  -- (what a fold line goes on with after a bracket is asked of the syntax
  -- tree: these are the shapes with zls and a parser both)
  if not vim.treesitter.language.add("zig") then
    lib.skip("no treesitter parser for zig")
  end
  check("folds come from zls", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  s.fold(5)
  check("a struct folds through `};`", s.span(5), "4..15")
  check("the struct's fold line", s.text(4), "const Node = struct { ... };")
  vim.cmd("normal! zR")
  -- if / else chains nested in both branches of an if / else
  s.fold(23)
  check("an inner if branch folds to its `} else {`", s.span(23), "23..25")
  check("the inner if's fold line", s.text(23), "            if (node.left) |left| { ... } else {")
  s.fold(26)
  check("folding its else collapses the pair to the chain", s.span(23), "23..28")
  check("the chain stops at its own `}`, not the outer `} else {`", vim.fn.getline(29), "        } else {")
  check("the chain's fold line", s.text(23), "            if (node.left) |left| { ... } else { ... }")
  check("the outer if branch stays open", vim.fn.foldclosed(22), -1)
  s.fold(30)
  check("the sibling chain in the else branch folds on its own", s.span(30), "30..32")
  check("the first chain is untouched", s.span(23), "23..28")
  s.fold(27)
  check(
    "a toggle on the chain opens it, the inner if still folded",
    s.span(23) .. " " .. vim.fn.foldclosed(26),
    "23..25 -1"
  )
  vim.cmd("normal! zR")
  s.fold(22)
  check("the outer if branch folds to its `} else {`", s.span(22), "22..29")
  check("the outer if's fold line", s.text(22), "        if (value < node.value) { ... } else {")
  s.fold(36)
  check("the outer else over a folded if: the whole chain", s.span(22), "22..36")
  vim.cmd("normal! zR")
  -- a wrapped signature: parameters and body fold apart, like Go's
  s.fold(40)
  check("wrapped parameters fold on their own", s.span(40), "39..42")
  check("the parameters' fold line", s.text(39), "    pub fn describe( ... ) u32 {")
  s.fold(40) -- open them again
  s.fold(43)
  check("the body folds from the `) u32 {` line", s.span(43), "42..65")
  check("the body's fold line", s.text(42), "    ) u32 { ... }")
  check("the parameters stay open above it", vim.fn.foldclosed(39), -1)
  s.fold(40)
  check("parameters over a folded body: the whole function", s.span(40), "39..65")
  vim.cmd("normal! zR")
  s.fold(45)
  check("a switch folds through `};`", s.text(44), "        const total = switch (depth) { ... };")
  vim.cmd("normal! zR")
  s.fold(48)
  check("a labelled block prong folds through `},`", s.text(47), "            else => blk: { ... },")
  vim.cmd("normal! zR")
  s.fold(53)
  check("an array literal", s.text(52), "        const items = [_]u32{ ... };")
  vim.cmd("normal! zR")
  s.fold(57)
  check("wrapped arguments through `) catch 0;`", s.text(56), "        const sum = std.math.add( ... ) catch 0;")
  vim.cmd("normal! zR")
  s.fold(62)
  check("a while loop", s.text(61), "        while (depth > 0) { ... }")
  vim.cmd("normal! zR")
  s.fold(68)
  check("a doc comment run", s.text(68), "/// Doc comment one ...")
  vim.cmd("normal! zR")
  s.fold(80)
  check("a struct literal", s.text(79), "    const p = Point{ ... };")
  vim.cmd("normal! zR")
  s.fold(86)
  check("a for loop with captures", s.text(85), "    for (buf, 0..) |*b, i| { ... }")
  vim.cmd("normal! zR")
  s.fold(102)
  check("a test block", s.text(101), 'test "extras" { ... }')
  vim.cmd("normal! zR")

  --- A Zig file of the lines beside the fixture, shown, its folds from zls.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.ranges(30000), name .. ": no folds from zls")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer src/main.zig")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: an enum, a union with a function
  -- in it, a switch that is a value with a prong that is a block, an if of
  -- three branches, a catch with a block, errdefer, a while with a
  -- continue expression, comptime
  local buf = file("src/more.zig", {
    'const std = @import("std");', --                                      1
    "", --                                                                 2
    "const Kind = enum {", --                                              3
    "    small,", --                                                       4
    "    large,", --                                                       5
    "};", --                                                               6
    "", --                                                                 7
    "const Shape = union(enum) {", --                                      8
    "    circle: f32,", --                                                 9
    "    square: f32,", --                                                10
    "", --                                                                11
    "    fn area(self: Shape) f32 {", --                                  12
    "        return switch (self) {", --                                  13
    "            .circle => |r| blk: {", --                               14
    "                const pi = 3.14;", --                                15
    "                break :blk pi * r * r;", --                          16
    "            },", --                                                  17
    "            .square => |side| side * side,", --                      18
    "        };", --                                                      19
    "    }", --                                                           20
    "};", --                                                              21
    "", --                                                                22
    "fn rank(n: u32) Kind {", --                                          23
    "    if (n > 10) {", --                                               24
    "        return .large;", --                                          25
    "    } else if (n > 5) {", --                                         26
    "        return .large;", --                                          27
    "    } else {", --                                                    28
    "        return .small;", --                                          29
    "    }", --                                                           30
    "}", --                                                               31
    "", --                                                                32
    "fn parse(text: []const u8) !u32 {", --                               33
    "    const n = std.fmt.parseInt(u32, text, 10) catch |err| {", --     34
    '        std.debug.print("{}\\n", .{err});', --                       35
    "        return err;", --                                             36
    "    };", --                                                          37
    "    errdefer {", --                                                  38
    '        std.debug.print("failed\\n", .{});', --                      39
    "    }", --                                                           40
    "    var i: u32 = 0;", --                                             41
    "    while (i < n) : (i += 1) {", --                                  42
    "        if (i == 3) continue;", --                                   43
    "    }", --                                                           44
    "    return n;", --                                                   45
    "}", --                                                               46
    "", --                                                                47
    "comptime {", --                                                      48
    "    _ = rank(1);", --                                                49
    "}", --                                                               50
  })
  s.shape("an enum", 4, "3..6", "const Kind = enum { ... };")
  s.shape("a union, from a line of it that is in nothing smaller", 9, "8..21", "const Shape = union(enum) { ... };")
  s.shape("a function inside it", 12, "12..20", "    fn area(self: Shape) f32 { ... }")
  s.shape("a switch that is a value", 13, "13..19", "        return switch (self) { ... };")
  s.shape("a prong that is a labelled block", 15, "14..17", "            .circle => |r| blk: { ... },")
  s.shape("one branch of three", 25, "24..26", "    if (n > 10) { ... } else if (n > 5) {")
  vim.cmd("normal! zR")
  s.fold(25)
  s.fold(27)
  check(
    "if, then else if: the whole chain",
    s.span(25) .. " " .. s.text(24),
    "24..30     if (n > 10) { ... } else if (n > 5) { ... } else { ... }"
  )
  vim.cmd("normal! zR")
  s.fold(27)
  s.fold(29)
  check(
    "else if, then else: the last two",
    s.span(27) .. " " .. s.text(26),
    "26..30     } else if (n > 5) { ... } else { ... }"
  )
  s.shape("a catch with a block", 35, "34..37", "    const n = std.fmt.parseInt(u32, text, 10) catch |err| { ... };")
  s.shape("errdefer", 39, "38..40", "    errdefer { ... }")
  s.shape("a while with a continue expression", 43, "42..44", "    while (i < n) : (i += 1) { ... }")
  s.shape("comptime", 49, "48..50", "comptime { ... }")
  local ranges, line = require("crease.ranges"), require("crease.line")
  local wrong = {}
  for _, r in ipairs(ranges.ranges(0)) do
    for index, c in ipairs(line.build(buf, r[1], r[2])) do
      local there = c[3] and vim.api.nvim_buf_get_lines(buf, c[3] - 1, c[3], false)[1]:sub(c[4] + 1, c[4] + #c[5])
      if c[3] and there ~= c[5] then
        wrong[#wrong + 1] = ("%d..%d, piece %d is not what stands there: %s"):format(r[1], r[2], index, c[1])
      elseif not c[3] and not (c[1] == " ... " or c[1] == " ..." or c[1] == " ") then
        wrong[#wrong + 1] = ("%d..%d, piece %d has no place: %s"):format(r[1], r[2], index, c[1])
      end
    end
  end
  check("every fold line of the file stands for what is in the buffer", wrong, {})
  done(buf, "src/more.zig")

  -- zls and no parser for Zig, as on a Neovim with nothing added but the
  -- server: where a bracket closes cannot be asked of a syntax tree, and
  -- the folds inside the fold say it
  vim.treesitter.language.register("crease_test_none", "zig")
  buf = file("src/bare.zig", {
    "fn describe(", --             1
    "    depth: u32,", --          2
    ") u32 {", --                  3
    "    if (depth > 0) {", --     4
    "        return 1;", --        5
    "    } else {", --             6
    "        return 0;", --        7
    "    }", --                    8
    "}", --                        9
  })
  check("without a parser: treesitter colours nothing, zls folds", {
    vim.treesitter.highlighter.active[buf] ~= nil,
    ranges.has(buf),
  }, { false, true })
  s.shape("without a parser: the parameters", 2, "1..3", "fn describe( ... ) u32 {")
  s.shape("without a parser: one branch", 5, "4..6", "    if (depth > 0) { ... } else {")
  vim.cmd("normal! zR")
  s.fold(5)
  s.fold(7)
  check(
    "without a parser: the whole chain",
    s.span(5) .. " " .. s.text(4),
    "4..8     if (depth > 0) { ... } else { ... }"
  )
  vim.cmd("normal! zR")
  s.fold(2)
  s.fold(9) -- (its last line: in the body and in nothing smaller)
  check("without a parser: the whole function", s.span(2) .. " " .. s.text(1), "1..9 fn describe( ... ) u32 { ... }")
  vim.treesitter.language.register("zig", "zig")
  done(buf, "src/bare.zig")

  -- a real file: the standard library's path module, whatever version of
  -- Zig is here. Every fold zls gives for it closes on exactly its lines,
  -- and its fold line stands for what is in the buffer
  local env = vim.fn.executable("zig") == 1 and vim.fn.system({ "zig", "env" }) or ""
  -- (`zig env` says it as `.lib_dir = "..."`, and older ones as `"lib_dir": "..."`)
  local source = (env:match('lib_dir"?%s*[:=]%s*"([^"]+)"') or "") .. "/std/fs/path.zig"
  if vim.fn.filereadable(source) == 0 then
    t.skip("no Zig standard library source at " .. source)
    return
  end
  buf = file("src/real.zig", vim.fn.readfile(source))
  local folds = require("crease.folds")
  local count
  wrong, count = {}, 0
  for _, r in ipairs(ranges.ranges(0)) do
    local first, last = r[1], r[2]
    count = count + 1
    vim.cmd("normal! zR")
    local from, to = ranges.fold(buf, vim.api.nvim_get_current_win(), first - 1, last - 1)
    if not (from == first and to == last and folds.close_exact(from, to)) then
      wrong[#wrong + 1] = ("%d..%d does not close as itself"):format(first, last)
    end
    for index, c in ipairs(line.build(buf, first, last)) do
      local there = c[3] and vim.api.nvim_buf_get_lines(buf, c[3] - 1, c[3], false)[1]:sub(c[4] + 1, c[4] + #c[5])
      if c[3] and there ~= c[5] then
        wrong[#wrong + 1] = ("%d..%d, piece %d is not what stands there: %s"):format(first, last, index, c[1])
      elseif not c[3] and not (c[1] == " ... " or c[1] == " ..." or c[1] == " ") then
        wrong[#wrong + 1] = ("%d..%d, piece %d has no place: %s"):format(first, last, index, c[1])
      end
    end
  end
  check("a real file: every fold closes on its own lines and reads as what is in the buffer", {
    count > 300,
    wrong,
    vim.tbl_keys(require("crease.guard").errors),
  }, { true, {}, {} })
  done(buf, "src/real.zig")
end)
