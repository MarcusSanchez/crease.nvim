-- The fold line's cells, one for each character drawn, and the pieces
-- 'foldtext' takes: the caret and the labels laid over them, and what
-- the window has scrolled past cut off. On chunks written by hand.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
lib.run(function(t)
  local check = t.check
  local line = require("crease.line")

  -- cells: one for each character drawn ---------------------------------------------------

  local function cells(chunks)
    local out = {}
    for _, c in ipairs(line.cells(chunks)) do
      out[#out + 1] = ("%s|%s|%s"):format(
        c.ch,
        c.hl,
        c.lnum and (c.lnum .. ":" .. c.col) or (c.col and "a column and no line" or "-")
      )
    end
    return out
  end
  check(
    "a cell for each character: where it stands in the buffer, or that it is only drawn",
    cells({
      { "if x {", "A", 3, 2, "if x {" },
      { " ... ", "D" },
      { "}", "D", 5, 1, "}" },
    }),
    {
      "i|A|3:2",
      "f|A|3:3",
      " |A|3:4",
      "x|A|3:5",
      " |A|3:6",
      "{|A|3:7",
      " |D|-",
      ".|D|-",
      ".|D|-",
      ".|D|-",
      " |D|-",
      "}|D|5:1",
    }
  )
  check(
    "a tab is as many cells as it is wide, each standing for the tab",
    cells({
      { "    a  b", "A", 1, 0, "\ta\t\tb" }, -- (tabs of two here: the widths are the chunk's)
    }),
    { " |A|1:0", " |A|1:0", "a|A|1:1", " |A|1:2", " |A|1:2", " |A|1:3", " |A|1:3", "b|A|1:4" }
  )
  check(
    "a character of several bytes is one cell, and the next stands after all of them",
    cells({
      { "h\195\169 {", "A", 1, 0, "h\195\169 {" },
      { "\195\169", "D" },
    }),
    { "h|A|1:0", "\195\169|A|1:1", " |A|1:3", "{|A|1:4", "\195\169|D|-" }
  )
  check(
    "a letter with an accent joined to it is one cell, and so is a flag of two code points",
    cells({
      { "e\204\129 \240\159\135\175\240\159\135\181 {", "A", 2, 4, "e\204\129 \240\159\135\175\240\159\135\181 {" },
    }),
    { "e\204\129|A|2:4", " |A|2:7", "\240\159\135\175\240\159\135\181|A|2:8", " |A|2:16", "{|A|2:17" }
  )
  check("no chunks, no cells", cells({}), {})

  -- render: the pieces 'foldtext' takes --------------------------------------------------------

  --- What render gives, each group by its name alone. (A group is handed
  --- to Vim over the group for ordinary text: checked below, by itself.)
  local function render(...)
    local out = line.render(...)
    for _, p in ipairs(out) do
      if type(p[2]) == "table" then
        assert(#p[2] == 2 and p[2][1] == "CreaseText", vim.inspect(p))
        p[2] = p[2][2]
      end
    end
    return out
  end

  -- cells:           1 2      3 4      5 6 7 8 9       10
  local abcd = { { "ab", "A", 1, 0, "ab" }, { "cd", "B", 1, 2, "cd" }, { " ... ", "D" }, { "}", "D", 3, 0, "}" } }
  local plain = { { "ab", "A" }, { "cd", "B" }, { " ... ", "D" }, { "}", "D" } }
  check("text and group only, as 'foldtext' takes them", render(abcd), plain)
  -- a group may set no colour for text (bold, italic, an underline, a
  -- syntax item with no look): the text then has ordinary text's colour
  -- in an open line, and has to have it here, not the fold's own
  check("each group is laid over the group for ordinary text, which itself is given alone", {
    line.render({ { "ab", "A", 1, 0, "ab" }, { "cd", "CreaseText", 1, 2, "cd" } }),
    line.render({ { "ab", "A" } }, 1),
    line.render({ { "ab", "A" } }, nil, 0, { [3] = { "z", "L" } }),
    -- (a chunk several groups colour comes with all of them, lowest first)
    line.render({ { "ab", "B", 1, 0, "ab", "A B" } }),
    line.render({ { "ab", "B", 1, 0, "ab", "A B" } }, 2),
  }, {
    { { "ab", { "CreaseText", "A" } }, { "cd", "CreaseText" } },
    { { "a", { "CreaseText", "CreaseCaret" } }, { "b", { "CreaseText", "A" } } },
    { { "ab", { "CreaseText", "A" } }, { "z", { "CreaseText", "L" } } },
    { { "ab", { "CreaseText", "A", "B" } } },
    { { "a", { "CreaseText", "A", "B" } }, { "b", { "CreaseText", "CreaseCaret" } } },
  })
  check("the caret is its cell drawn in the caret's group, the rest of the piece kept", {
    render(abcd, 3),
    render(abcd, 1),
    render(abcd, 10),
    render(abcd, 7),
  }, {
    { { "ab", "A" }, { "c", "CreaseCaret" }, { "d", "B" }, { " ... ", "D" }, { "}", "D" } },
    { { "a", "CreaseCaret" }, { "b", "A" }, { "cd", "B" }, { " ... ", "D" }, { "}", "D" } },
    { { "ab", "A" }, { "cd", "B" }, { " ... ", "D" }, { "}", "CreaseCaret" } },
    { { "ab", "A" }, { "cd", "B" }, { " .", "D" }, { ".", "CreaseCaret" }, { ". ", "D" }, { "}", "D" } },
  })
  check("a caret past the last cell, or none: nothing is drawn for it", {
    render(abcd, 11),
    render(abcd, 0),
    render(abcd, nil, 0),
  }, { plain, plain, plain })
  check("scrolled sideways: the columns to the left are not drawn", {
    render(abcd, nil, 3),
    render(abcd, nil, 4),
    render(abcd, nil, 6),
    render(abcd, nil, 10),
    render(abcd, nil, 99),
  }, {
    { { "d", "B" }, { " ... ", "D" }, { "}", "D" } },
    { { " ... ", "D" }, { "}", "D" } },
    { { ".. ", "D" }, { "}", "D" } },
    {},
    {},
  })
  -- x, a character two columns wide, y, a character with an accent joined to it, z
  local mixed = { { "x\230\151\165y", "A" }, { "e\204\129z", "B" } }
  check("a character two columns wide is two columns of scroll; cut in half, it is drawn `<`", {
    render(mixed, nil, 1),
    render(mixed, nil, 2),
    render(mixed, nil, 3),
  }, {
    { { "\230\151\165y", "A" }, { "e\204\129z", "B" } },
    { { "<", "NonText" }, { "y", "A" }, { "e\204\129z", "B" } },
    { { "y", "A" }, { "e\204\129z", "B" } },
  })
  check(
    "a caret on a character the window's edge cuts in half is not drawn",
    render(mixed, 2, 2),
    render(mixed, nil, 2)
  )
  check("what is joined to a character scrolls off with it", {
    render(mixed, nil, 4),
    render(mixed, nil, 5),
    render(mixed, 5),
  }, {
    { { "e\204\129z", "B" } },
    { { "z", "B" } },
    { { "x\230\151\165y", "A" }, { "e\204\129", "B" }, { "z", "CreaseCaret" } },
  })
  check("the caret keeps its cell when the line is scrolled, and is not drawn once scrolled off", {
    render(abcd, 4, 3),
    render(abcd, 3, 3),
  }, {
    { { "d", "CreaseCaret" }, { " ... ", "D" }, { "}", "D" } },
    { { "d", "B" }, { " ... ", "D" }, { "}", "D" } },
  })
  check("a label is its text in its group, in place of the cell's character", {
    render(abcd, nil, 0, { [2] = { "x", "L" } }),
    render(abcd, nil, 0, { [1] = { "x", "L" }, [4] = { "y", "M" } }),
    render(abcd, nil, 3, { [2] = { "x", "L" }, [10] = { "y", "M" } }),
  }, {
    { { "a", "A" }, { "x", "L" }, { "cd", "B" }, { " ... ", "D" }, { "}", "D" } },
    { { "x", "L" }, { "b", "A" }, { "c", "B" }, { "y", "M" }, { " ... ", "D" }, { "}", "D" } },
    { { "d", "B" }, { " ... ", "D" }, { "y", "M" } },
  })
  check(
    "a label under the caret: the label's text, in the caret's group",
    render(abcd, 3, 0, {
      [3] = { "x", "L" },
    }),
    { { "ab", "A" }, { "x", "CreaseCaret" }, { "d", "B" }, { " ... ", "D" }, { "}", "D" } }
  )
  check("a label on a character two columns wide takes both, so that what follows keeps its place", {
    render(mixed, nil, 0, { [2] = { "q", "L" } }),
    render(mixed, nil, 0, { [2] = { "qq", "L" } }),
  }, {
    { { "x", "A" }, { "q ", "L" }, { "y", "A" }, { "e\204\129z", "B" } },
    { { "x", "A" }, { "qq", "L" }, { "y", "A" }, { "e\204\129z", "B" } },
  })
  check("a label one past the last cell is drawn after the line, unless that place is scrolled off", {
    render(abcd, nil, 0, { [11] = { "z", "L" } }),
    render(abcd, nil, 10, { [11] = { "z", "L" } }),
    render(abcd, nil, 11, { [11] = { "z", "L" } }),
  }, { { { "ab", "A" }, { "cd", "B" }, { " ... ", "D" }, { "}", "D" }, { "z", "L" } }, { { "z", "L" } }, {} })
end)
