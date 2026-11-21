-- Fold shapes in Python, with treesitter: no server folds. A run of
-- imports reads `import ...`, one wrapped import keeps its brackets, and
-- a block ends with no closer.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup()
vim.lsp.enable("ruff")
lib.suite({ server = "ruff", dir = "python", file = "main.py", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  if not vim.treesitter.language.add("python") then
    lib.skip("no treesitter parser for python")
  end
  t.wait(1500)
  check("folds are treesitter's (no server ranges)", ranges.has(0), false)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  s.shape("a run of imports", 2, "1..6", "import ...")
  s.shape("one import that wraps, inside the run", 4, "3..6", "from typing import ( ... )")
  s.shape("a class, from its own line", 11, "11..54", "class Tree: ...")
  s.shape("a doc string", 13, "12..14", '    """Doc string ... """')
  s.shape("a method", 17, "16..18", "    def __init__(self, value: int) -> None: ...")
  s.shape("wrapped parameters", 21, "20..24", '    def insert( ... ) -> "Tree":')
  s.shape("an if with elif and else, which is one fold here", 26, "25..34", "        if value < self.value: ...")
  s.shape("a call that wraps", 32, "31..33", "            node = Tree( ... )")
  s.shape("a for loop", 36, "35..36", "        for child in self.children: ...")
  s.shape("a try with except and finally, which is one fold here", 40, "39..44", "        try: ...")
  s.shape("a with block", 46, "45..46", '        with open("x") as f: ...')
  s.shape("a dictionary", 48, "47..53", "        data = { ... }")
  s.shape("a function", 58, "57..60", "def main() -> Optional[Any]: ...")
end)
