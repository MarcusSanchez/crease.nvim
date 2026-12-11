-- Fold shapes in Python. No server folds it (ruff and pyright give no
-- folding ranges): the plugin folds it by the regions it reads from the
-- syntax tree. A run of imports reads `import ...`, one wrapped import
-- keeps its brackets, a block ends with no closer, and each branch of an
-- if, a try or a loop is a region by itself.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup()
vim.lsp.enable("ruff")
lib.suite({ server = "ruff", dir = "python", file = "main.py", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  if not vim.treesitter.language.add("python") then
    lib.skip("no treesitter parser for python")
  end
  t.wait(1500)
  local client = vim.lsp.get_clients({ bufnr = 0, name = "ruff" })[1]
  check("no server gives folds, and the file has the plugin's regions all the same, read from its syntax tree", {
    client ~= nil and client:supports_method("textDocument/foldingRange", 0),
    ranges.has(0),
  }, { false, true })
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")
  check(
    "the run of imports was closed as the file opened, and nothing else",
    { s.span(1), vim.fn.foldclosed(11), vim.fn.foldclosed(57) },
    { "1..6", -1, -1 }
  )

  s.shape("a run of imports", 2, "1..6", "import ...")
  s.shape("one import that wraps, inside the run", 4, "3..6", "from typing import ( ... )")
  s.shape("a run of comment lines", 10, "9..10", "# a comment ...")
  s.shape("a class, from its own line", 11, "11..54", "class Tree: ...")
  s.shape("a doc string", 13, "12..14", '    """Doc string ... """')
  s.shape("a method", 17, "16..18", "    def __init__(self, value: int) -> None: ...")
  s.shape("wrapped parameters", 21, "20..24", '    def insert( ... ) -> "Tree":')
  s.shape("the first branch of an if", 26, "25..27", "        if value < self.value: ...")
  s.shape("its elif, a region by itself", 29, "28..29", "        elif value == self.value: ...")
  s.shape("and its else", 34, "30..34", "        else: ...")
  s.shape("a call that wraps", 32, "31..33", "            node = Tree( ... )")
  s.shape("a for loop", 36, "35..36", "        for child in self.children: ...")
  s.shape("a while loop", 38, "37..38", "        while depth > 0: ...")
  s.shape("the body of a try", 40, "39..40", "        try: ...")
  s.shape("its except, a region by itself", 42, "41..42", "        except OSError as e: ...")
  s.shape("and its finally", 44, "43..44", "        finally: ...")
  s.shape("a with block", 46, "45..46", '        with open("x") as f: ...')
  s.shape("a dictionary", 48, "47..53", "        data = { ... }")
  s.shape("a function", 58, "57..60", "def main() -> Optional[Any]: ...")
  vim.cmd("normal! zR")

  -- One key, one branch: the three of an if closed read one under the
  -- other, and none hides that there are others. There is no fold of
  -- the statement as a whole: the region around a branch is the
  -- function's body.
  for _, line in ipairs({ 26, 29, 34 }) do
    s.fold(line)
  end
  check("the three branches of an if, each closed by its own key, read one under the other", {
    s.span(25) .. " " .. s.text(25),
    s.span(28) .. " " .. s.text(28),
    s.span(30) .. " " .. s.text(30),
  }, {
    "25..27         if value < self.value: ...",
    "28..29         elif value == self.value: ...",
    "30..34         else: ...",
  })
  vim.cmd("normal! zR")
  s.fold(29)
  vim.api.nvim_win_set_cursor(0, { 29, 0 })
  ranges.close()
  check("the region around a closed branch is the method's body: no fold of the if as a whole", {
    s.span(29),
    s.text(24),
  }, { "24..54", '    ) -> "Tree": ...' })
  vim.cmd("normal! zR")
  local regions = {}
  for _, r in ipairs(ranges.ranges(0)) do
    regions[r[1] .. ".." .. r[2]] = true
  end
  check("no region is an if, a try, a for or a while whole where it has other branches", {
    regions["25..34"] or false,
    regions["39..44"] or false,
    regions["25..27"] and regions["28..29"] and regions["30..34"] and regions["39..40"] and regions["41..42"],
  }, { false, false, true })

  -- A change: the regions are read again a moment after it, with no
  -- server to say so, and what was closed is closed still.
  local function every()
    local out = {}
    for _, r in ipairs(ranges.ranges(0)) do
      out[#out + 1] = r[1] .. ".." .. r[2]
    end
    table.sort(out)
    return table.concat(out, " ")
  end
  local as_read = every()
  s.fold(42)
  vim.api.nvim_buf_set_lines(
    0,
    24,
    24,
    false,
    { "        if depth:", "            depth = 0", "            depth += 1" }
  )
  t.wait(require("crease.ranges.listen").pause + 400)
  regions = {}
  for _, r in ipairs(ranges.ranges(0)) do
    regions[r[1] .. ".." .. r[2]] = true
  end
  check("lines typed in above: a new block is a region, the others have moved, the closed one is closed", {
    regions["25..27"] and regions["28..30"] and regions["31..32"] or false,
    s.span(45) .. " " .. s.text(44),
  }, { true, "44..45         except OSError as e: ..." })
  vim.cmd("silent undo")
  t.wait(require("crease.ranges.listen").pause + 400)
  vim.cmd("normal! zR")
  check("and undone: every region as it was", { every() == as_read, #as_read > 100 }, { true, true })

  -- Switched off, the file is Neovim's own to fold by its fold query (the
  -- whole if is one fold there); switched on again, the regions are back.
  require("crease").setup({ sources = { treesitter = false } })
  check("with `sources.treesitter` off there are no regions of the plugin's", ranges.has(0), false)
  require("crease").setup()
  t.wait(300)
  check("and with it on again there are", { ranges.has(0), #ranges.ranges(0) > 15 }, { true, true })
  vim.cmd("normal! zR")

  --- A Python file of the lines beside the fixture, shown, folded by its regions.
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
    "", --                                                50
    "", --                                                51
    "def noted(a):", --                                   52
    "    if a:", --                                       53
    "        x = 1", --                                   54
    "        # a note that ends the branch", --           55
    "    # and one over the elif, less deep", --          56
    "    elif a is None:", --                             57
    "        pass", --                                    58
    "    return 1", --                                    59
  })
  check("the file is folded by its regions, with no ranges from a server", {
    ranges.has(buf),
    vim.fn.foldlevel(5) > 0,
  }, { true, true })
  s.shape("a function whose last statement is a call that wraps", 5, "5..13", "def wrapped_call(): ...")
  s.shape("a call that wraps", 7, "6..9", "    value = compute( ... )")
  s.shape("a returned call that wraps", 11, "10..13", "    return os.path.join( ... )")
  s.shape("an async function", 16, "16..18", "async def fetch(url): ...")
  s.shape("an async with", 18, "17..18", "    async with session() as s: ...")
  s.shape("a match", 22, "22..26", "    match n: ...")
  s.shape("a case, a region by itself", 24, "23..24", "        case 0: ...")
  s.shape("a class's bases that wrap", 30, "29..32", "class Base( ... ):")
  s.shape("a comprehension that wraps", 34, "33..36", "    items = [ ... ]")
  s.shape("a method", 38, "38..45", "    def last(self): ...")
  s.shape("a block whose last line begins with a bracket", 39, "39..41", "        if self.items: ...")
  s.shape("a while with an else: its body", 43, "42..43", "        while True: ...")
  s.shape("and its else, by itself", 45, "44..45", "        else: ...")
  s.shape("a main guard", 49, "48..49", 'if __name__ == "__main__": ...')
  -- (two comment lines of different depths, the first a branch's last
  -- line: no run of the two, which would be a second branch to the if)
  s.shape("a branch whose last line is a comment, a less deep comment under it", 54, "53..55", "    if a: ...")
  s.shape("its elif", 58, "57..58", "    elif a is None: ...")
  s.fold(54)
  vim.api.nvim_win_set_cursor(0, { 54, 0 })
  ranges.close()
  check("closed once more from the closed branch: the function, and no fold of the two comments", s.span(52), "52..59")
  vim.cmd("normal! zR")
  local unclosed, unsound, count = s.sweep()
  check("every region of the file closes on its own lines, and its fold line reads as what is in the buffer", {
    count > 8,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "more.py")
end)
