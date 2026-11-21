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
end)
