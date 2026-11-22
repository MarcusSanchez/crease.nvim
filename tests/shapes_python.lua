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
  vim.cmd("normal! zR")

  --- A Python file of the lines beside the fixture, shown, folded by treesitter.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.folded(), name .. ": no folds from treesitter")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer main.py")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: a function whose last statement
  -- is a call that wraps (no bracket of that call's closes the function),
  -- a decorator, async, match, a class with wrapped bases, a comprehension
  -- that wraps, a block whose last line begins with a bracket, a main guard
  local buf = file("more.py", {
    "import os", --                                        1
    "", --                                                 2
    "", --                                                 3
    "@decorator", --                                       4
    "def wrapped_call():", --                              5
    "    value = compute(", --                             6
    "        1,", --                                       7
    "        2,", --                                       8
    "    )", --                                            9
    "    return os.path.join(", --                        10
    '        "a",', --                                    11
    '        "b",', --                                    12
    "    )", --                                           13
    "", --                                                14
    "", --                                                15
    "async def fetch(url):", --                           16
    "    async with session() as s:", --                  17
    "        return await s.get(url)", --                 18
    "", --                                                19
    "", --                                                20
    "def choose(n):", --                                  21
    "    match n:", --                                    22
    "        case 0:", --                                 23
    '            return "zero"', --                       24
    "        case _:", --                                 25
    '            return "other"', --                      26
    "", --                                                27
    "", --                                                28
    "class Base(", --                                     29
    "    Parent,", --                                     30
    "    metaclass=Meta,", --                             31
    "):", --                                              32
    "    items = [", --                                   33
    "        x * 2", --                                   34
    "        for x in range(3)", --                       35
    "    ]", --                                           36
    "", --                                                37
    "    def last(self):", --                             38
    "        if self.items:", --                          39
    '            return self.warn("empty %s" %', --       40
    '                             {"a": 1})', --          41
    "        while True:", --                             42
    "            break", --                               43
    "        else:", --                                   44
    "            pass", --                                45
    "", --                                                46
    "", --                                                47
    'if __name__ == "__main__":', --                      48
    "    wrapped_call()", --                              49
  })
  check("the file is folded by treesitter, with no ranges from a server", {
    ranges.has(buf),
    vim.fn.foldlevel(5) > 0,
  }, { false, true })
  s.shape("a function whose last statement is a call that wraps", 5, "5..13", "def wrapped_call(): ...")
  s.shape("a call that wraps", 7, "6..9", "    value = compute( ... )")
  s.shape("a returned call that wraps", 11, "10..13", "    return os.path.join( ... )")
  s.shape("an async function", 16, "16..18", "async def fetch(url): ...")
  s.shape("an async with", 18, "17..18", "    async with session() as s: ...")
  s.shape("a match", 22, "22..26", "    match n: ...")
  s.shape("a case is no fold of its own to treesitter: the match", 24, "22..26", "    match n: ...")
  s.shape("a class's bases that wrap", 30, "29..32", "class Base( ... ):")
  s.shape("a comprehension that wraps", 34, "33..36", "    items = [ ... ]")
  s.shape("a method", 38, "38..45", "    def last(self): ...")
  s.shape("a block whose last line begins with a bracket", 39, "39..41", "        if self.items: ...")
  s.shape("a while with an else", 43, "42..45", "        while True: ...")
  s.shape("a main guard", 49, "48..49", 'if __name__ == "__main__": ...')
  local _, unsound, count = s.sweep()
  check("every fold line of the file reads as what is in the buffer", { count > 8, unsound }, { true, {} })
  done(buf, "more.py")
end)
