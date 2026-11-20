-- The fold line as it is drawn: its cells, the caret and the labels drawn
-- over it, what is on the screen, and which windows draw their folds this
-- way. (A Neovim with no interface draws nothing until it is told to.)
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")
local standin = dofile(here .. "/server.lua")
lib.run(function(t)
  local check = t.check
  local crease = require("crease")
  local line = require("crease.line")
  local guard = require("crease.guard")
  local ours, vims = require("crease.options").foldtext, "foldtext()"
  crease.setup()
  vim.o.columns, vim.o.lines = 60, 16
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local function path(name)
    return vim.fn.fnameescape(dir .. "/" .. name)
  end
  --- A file of the lines, shown in the current window; tabs are 4 wide.
  local function file(name, lines)
    vim.fn.writefile(lines, dir .. "/" .. name)
    vim.cmd.edit(path(name))
    vim.bo.tabstop = 4
    return vim.api.nvim_get_current_buf()
  end
  --- The same, folded as a stand-in server says: pairs of 0-based rows.
  local function folded(name, lines, pairs_of_rows)
    local buf = file(name, lines)
    local server = standin.new()
    server.ranges = standin.ranges(pairs_of_rows)
    server.attach(buf)
    vim.wait(2000, function()
      return require("crease.ranges").has(buf)
    end, 5)
    return buf, server
  end
  local function leave(server)
    vim.lsp.get_client_by_id(server.client_id):stop()
    vim.wait(2000, function()
      return vim.lsp.get_client_by_id(server.client_id) == nil
    end, 5)
    t.wait(30)
  end

  -- the screen
  local fill = "\194\183" -- what Vim pads a fold line with
  --- A row of the screen as text, without what pads it on the right.
  local function row(n)
    local out = {}
    for col = 1, vim.o.columns do
      out[#out + 1] = vim.fn.screenstring(n, col)
    end
    local text = table.concat(out)
    while text:sub(-#fill) == fill do
      text = text:sub(1, -#fill - 1)
    end
    return (text:gsub(" +$", ""))
  end
  --- A row of the screen, whole.
  local function whole(n)
    local out = {}
    for col = 1, vim.o.columns do
      out[#out + 1] = vim.fn.screenstring(n, col)
    end
    return table.concat(out)
  end
  --- What 'foldtext' is given for the closed fold at a line, as text,
  --- without the blanks it ends in.
  local function given(lnum)
    return (vim.fn.foldtextresult(lnum):gsub(" +$", ""))
  end
  --- Whether two places on the screen are drawn alike (colours and all).
  local function alike(r, col, other)
    return vim.fn.screenattr(r, col) == vim.fn.screenattr(r, other)
  end
  --- The window scrolled sideways so far, and drawn.
  local function scrolled(leftcol, lnum)
    vim.fn.winrestview({ lnum = lnum, col = leftcol + 2, leftcol = leftcol })
    vim.cmd("redraw")
    assert(vim.fn.winsaveview().leftcol == leftcol, "the window did not scroll to " .. leftcol)
  end
  --- What 'foldtext' is given for the closed fold at a line: the pieces.
  local function pieces(lnum)
    local got
    _G.crease_test_probe = function()
      got = crease.foldtext()
      return got
    end
    local was = vim.wo.foldtext
    vim.wo[0][0].foldtext = "v:lua.crease_test_probe()"
    vim.fn.foldtextresult(lnum)
    vim.wo[0][0].foldtext = was
    return got
  end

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
  check("a label one past the last cell is drawn after the line, unless that place is scrolled off", {
    render(abcd, nil, 0, { [11] = { "z", "L" } }),
    render(abcd, nil, 10, { [11] = { "z", "L" } }),
    render(abcd, nil, 11, { [11] = { "z", "L" } }),
  }, { { { "ab", "A" }, { "cd", "B" }, { " ... ", "D" }, { "}", "D" }, { "z", "L" } }, { { "z", "L" } }, {} })

  -- on the screen ------------------------------------------------------------------------------

  -- the same three lines twice, the first closed: a closed fold's line is
  -- to read, scroll and be coloured as the open line below it. Three
  -- characters in it are two columns wide.
  local wide = "\230\151\165\230\156\172\232\170\158"
  local head = "local s = '" .. wide .. "' .. f(1, {"
  local buf, server = folded("wide.lua", {
    head,
    "  1,",
    "})",
    head,
    "  1,",
    "})",
    "-- " .. string.rep("y", 150),
  }, { { 0, 2 }, { 3, 5 } })
  vim.wo.wrap = false
  vim.cmd("1foldclose")
  vim.cmd("redraw")
  check("the window draws its folds the plugin's way, and one fold is closed", {
    vim.wo.foldtext,
    vim.fn.foldclosedend(1),
    vim.fn.foldclosed(4),
  }, { ours, 3, -1 })
  check("the closed fold reads on the screen as the line builder says", {
    row(1),
    row(2),
    given(1),
  }, { head .. " ... })", head, head .. " ... })" })

  -- the rest of the row: Vim fills it with a character, a dot unless
  -- 'fillchars' names another
  local function last()
    local all = pieces(1)
    return all[#all]
  end
  check("the rest of a fold's row is blank: no fill character, the line is given blanks to end in", {
    whole(1):find(fill, 1, true),
    whole(1):match("%) +$") ~= nil,
    last(),
  }, { nil, true, { string.rep(" ", 60), "Folded" } })
  vim.cmd("set fillchars=fold:-")
  vim.cmd("redraw")
  -- (the line is 35 columns of the window's 60)
  check("a fill that was chosen is drawn to the end of the row, and no blanks are added", {
    #(whole(1):match("%)(%-+)$") or ""),
    last(),
    vim.fn.foldtextresult(1),
  }, { 25, { ")", { "CreaseText", "@punctuation.bracket.lua" } }, head .. " ... })" })
  vim.cmd("set fillchars& | setlocal fillchars=eob:~,fold:x")
  vim.cmd("redraw")
  check("one chosen for the window alone, too", { #(whole(1):match("%)(x+)$") or ""), last() }, {
    25,
    { ")", { "CreaseText", "@punctuation.bracket.lua" } },
  })
  vim.cmd("setlocal fillchars= | set fillchars=foldopen:v,foldclose:>")
  vim.cmd("redraw")
  check("other things 'fillchars' says about folds are no fill", { whole(1):find(fill, 1, true), last()[1] }, {
    nil,
    string.rep(" ", 60),
  })
  vim.cmd("set fillchars&")
  vim.cmd("redraw")
  check("as pieces of text and group, with no place in the buffer: what 'foldtext' takes", {
    pieces(1)[1],
    #pieces(1)[1],
  }, { { "local", { "CreaseText", "@keyword.lua" } }, 2 })

  -- colours: each cell of the first line is in the group Neovim itself
  -- names last for that place in the open line (the bracket the fold hides
  -- behind apart: it is drawn as the dots are)
  local differ, groups = {}, {}
  for index, c in ipairs(line.cells(line.build(buf, 1, 3))) do
    if c.lnum == 1 and c.ch ~= " " and c.col < #head - 1 then
      local group = "CreaseText"
      for _, capture in ipairs(vim.inspect_pos(buf, 0, c.col).treesitter) do
        if capture.capture ~= "spell" and capture.capture ~= "nospell" and capture.capture:sub(1, 1) ~= "_" then
          group = capture.hl_group
        end
      end
      groups[group] = true
      if c.hl ~= group then
        differ[#differ + 1] = ("cell %d, %s: %s, open %s"):format(index, c.ch, c.hl, group)
      end
    end
  end
  check("the first line has the colours it has when open", { differ, vim.tbl_count(groups) >= 5 }, { {}, true })
  -- (what the screen makes of a group cannot be read back, only whether
  -- two places are drawn alike)
  local width = vim.fn.strdisplaywidth(head) -- 28
  check("on the screen: one group is drawn one way, another group another way", {
    vim.fn.screenstring(1, 1) .. vim.fn.screenstring(1, 5) .. vim.fn.screenstring(1, 7),
    vim.fn.screenattr(1, 1) == vim.fn.screenattr(1, 5),
    vim.fn.screenattr(1, 1) == vim.fn.screenattr(1, 7),
  }, { "lls", true, false })
  check("the closer of the bracket in mid-line is drawn as that bracket is, not as the dots are", {
    vim.fn.screenstring(1, 24) .. vim.fn.screenstring(1, width + 6) .. vim.fn.screenstring(1, width + 7),
    alike(1, 24, width + 7),
    alike(1, 24, width + 6),
    alike(1, width + 2, width + 6),
  }, { "(})", true, false, true })

  -- sideways: at every column the closed fold shows what the open line
  -- shows, and then its own end
  local tail = " ... })"
  local off = {}
  for leftcol = 0, width + #tail + 1 do
    scrolled(leftcol, 7)
    local closed, open = row(1), row(2)
    local want = leftcol <= width and (open .. tail) or tail:sub(leftcol - width + 1)
    if closed ~= want then
      off[#off + 1] = ("%d: %s (the open line: %s)"):format(leftcol, closed, open)
    end
  end
  check("scrolled sideways, column by column, it shows what the open line shows", off, {})
  scrolled(6, 7)
  check("six columns in", { row(1), row(2) }, { head:sub(7) .. " ... })", head:sub(7) })
  scrolled(width + #tail, 7)
  check("scrolled past its end, the fold line is empty", { row(1), row(2), row(5) ~= "" }, { "", "", true })
  check("and so is what 'foldtext' is given, but for the blanks", vim.fn.foldtextresult(1), string.rep(" ", 60))
  scrolled(0, 1)

  -- two windows on the buffer, scrolled apart: each draws its own
  vim.cmd("split")
  vim.cmd("1foldclose")
  local upper, lower = vim.api.nvim_get_current_win(), vim.fn.win_getid(vim.fn.winnr("j"))
  scrolled(6, 7)
  check("a window scrolled sideways draws its fold lines scrolled, another on the same buffer does not", {
    row(vim.fn.win_screenpos(upper)[1]),
    row(vim.fn.win_screenpos(lower)[1]),
  }, { head:sub(7) .. " ... })", head .. " ... })" })
  vim.cmd("only")
  scrolled(0, 1)
  -- and a window that is not the current one, on another buffer
  vim.cmd("new")
  vim.bo.shiftwidth = 2
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a", "  b", "  c" })
  vim.cmd("2foldclose")
  vim.cmd("redraw")
  check("each window draws the folds of its own buffer, the current one or not", {
    row(vim.fn.win_screenpos(0)[1] + 1),
    row(vim.fn.win_screenpos(vim.fn.win_getid(vim.fn.winnr("j")))[1]),
  }, { "  b ...", head .. " ... })" })
  vim.cmd("bwipeout!")
  vim.wo.wrap = true

  -- the caret and the labels, through the hooks --------------------------------------------------

  -- the plugin's own groups
  local function groups()
    return {
      vim.api.nvim_get_hl(0, { name = "CreaseEllipsis" }),
      vim.api.nvim_get_hl(0, { name = "CreaseCaret" }),
    }
  end
  local defaults = {
    { default = true, link = "Comment" },
    { default = true, reverse = true, cterm = { reverse = true } },
  }
  check("the dots are drawn as comments are and the caret reversed, by default", groups(), defaults)
  vim.cmd("colorscheme habamax")
  check("a colourscheme clears every group: they are defined again", { vim.g.colors_name, groups() }, {
    "habamax",
    defaults,
  })
  vim.api.nvim_set_hl(0, "CreaseEllipsis", { fg = "#123456" })
  vim.cmd("doautocmd ColorScheme")
  crease.setup()
  check("a definition of the colourscheme's, or the user's, stands", groups(), { { fg = 0x123456 }, defaults[2] })
  vim.cmd("colorscheme default")
  check("until the next colourscheme", groups(), defaults)
  -- text that nothing colours: ordinary text's colour, on the fold's background
  local function text()
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    local group = vim.api.nvim_get_hl(0, { name = "CreaseText" })
    return { group.fg ~= nil and group.fg == normal.fg, group.bg, group.link }
  end
  local first = vim.api.nvim_get_hl(0, { name = "CreaseText" }).fg
  check("text nothing colours has ordinary text's colour and no background of its own", text(), { true })
  vim.cmd("colorscheme habamax")
  check("another colourscheme's ordinary text is another colour: it is worked out again", {
    text(),
    vim.api.nvim_get_hl(0, { name = "CreaseText" }).fg ~= first,
  }, { { true }, true })
  vim.api.nvim_set_hl(0, "CreaseText", { fg = "#654321" })
  vim.cmd("doautocmd ColorScheme")
  crease.setup()
  check("unless the group is somebody's own by then", vim.api.nvim_get_hl(0, { name = "CreaseText" }), {
    fg = 0x654321,
  })
  vim.cmd("hi clear")
  vim.api.nvim_set_hl(0, "Normal", {})
  vim.cmd("doautocmd ColorScheme")
  check("ordinary text in the terminal's own colour: there is no colour to name, and Folded's it is", {
    vim.api.nvim_get_hl(0, { name = "Normal" }),
    vim.api.nvim_get_hl(0, { name = "CreaseText" }),
  }, { {}, { link = "Folded" } })
  vim.cmd("colorscheme default")
  check("and ordinary text's again when it has one", text(), { true })
  -- ordinary text recoloured with nothing cleared (a `:highlight Normal` of one's own)
  vim.api.nvim_set_hl(0, "Normal", { fg = "#abcdef", bg = "#000000" })
  vim.cmd("doautocmd ColorScheme")
  check("ordinary text given another colour, and no group cleared: worked out again", {
    text(),
    vim.api.nvim_get_hl(0, { name = "CreaseText" }).fg,
  }, { { true }, 0xabcdef })
  vim.cmd("colorscheme default")
  -- Neovim's own colours follow 'background', and no colourscheme is loaded for that
  local dark = vim.api.nvim_get_hl(0, { name = "CreaseText" }).fg
  vim.o.background = "light"
  check("'background' changed: ordinary text is another colour, and so is this", {
    text(),
    vim.api.nvim_get_hl(0, { name = "CreaseText" }).fg ~= dark,
  }, { { true }, true })
  vim.o.background = "dark"
  check("and back", { text(), vim.api.nvim_get_hl(0, { name = "CreaseText" }).fg }, { { true }, dark })
  vim.cmd("redraw")
  vim.api.nvim_set_hl(0, "CreaseTestLabel", { underline = true })
  local asked = {}
  line.caret = function(win, b, start)
    asked[#asked + 1] = { win, b, start }
    return start == 1 and 7 or nil
  end
  -- (two windows, the fold closed in both: each is drawn, one of them not the current one)
  vim.cmd("split")
  vim.cmd("1foldclose")
  local other = vim.fn.win_getid(vim.fn.winnr("j"))
  vim.cmd("redraw!")
  table.sort(asked, function(x, y)
    return x[1] < y[1]
  end)
  local here_and_there = { vim.api.nvim_get_current_win(), other }
  table.sort(here_and_there)
  check("the caret hook is asked for the window being drawn, its buffer and the fold's first line", asked, {
    { here_and_there[1], buf, 1 },
    { here_and_there[2], buf, 1 },
  })
  vim.cmd("only")
  vim.cmd("redraw!")
  -- (the cells around `s` are blanks, drawn alike without a caret)
  check("its cell is drawn in the caret's group, and the line reads the same", {
    row(1),
    alike(1, 6, 8),
    alike(1, 6, 7),
    pieces(1)[3],
  }, { head .. " ... })", true, false, { "s", { "CreaseText", "CreaseCaret" } } })
  local labelled = {}
  line.labels = function(win, b, start)
    labelled[#labelled + 1] = { win, b, start }
    return start == 1 and { [1] = { "Z", "CreaseTestLabel" }, [7] = { "Y", "CreaseTestLabel" } } or nil
  end
  vim.cmd("redraw!")
  check("the labels hook is asked the same", labelled[1], { vim.api.nvim_get_current_win(), buf, 1 })
  check("labels are drawn over the line, the one under the caret in the caret's group", {
    row(1),
    alike(1, 1, 2),
    alike(1, 1, 7),
    pieces(1)[1],
    pieces(1)[4],
  }, {
    "Zocal Y" .. head:sub(8) .. " ... })",
    false,
    false,
    { "Z", { "CreaseText", "CreaseTestLabel" } },
    { "Y", { "CreaseText", "CreaseCaret" } },
  })
  line.caret, line.labels = nil, nil
  vim.cmd("redraw!")
  check("without the hooks the line is itself again", { row(1), alike(1, 1, 2) }, { head .. " ... })", true })

  -- an error inside the fold line -----------------------------------------------------------

  -- Neovim swallows it, and draws nothing for the fold. The plugin keeps
  -- the first one, says so once, and the fold is drawn as Vim draws it.
  local said, notify = {}, vim.notify
  vim.notify = function(message, how)
    said[#said + 1] = { message, how }
  end
  line.caret = function()
    error("no caret today")
  end
  vim.cmd("redraw!")
  check("a fold whose line fails is drawn as Vim draws it", {
    row(1),
    vim.fn.foldtextresult(1),
  }, { "+--  3 lines: " .. head, "+--  3 lines: " .. head })
  t.wait(20)
  check("it is said once, as an error that names the fold line and the cause", {
    #said,
    said[1] and said[1][1]:find("crease: the fold line failed", 1, true) ~= nil,
    said[1] and said[1][1]:find("no caret today", 1, true) ~= nil,
    said[1] and said[1][2],
  }, { 1, true, true, vim.log.levels.ERROR })
  vim.cmd("silent checkhealth crease")
  local health = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  check(":checkhealth shows it, with where it happened and how often", {
    health:find("the fold line failed", 1, true) ~= nil,
    health:find("no caret today", 1, true) ~= nil,
    guard.errors["the fold line"]:find("stack traceback", 1, true) ~= nil,
    guard.counts["the fold line"] > 1,
  }, { true, true, true, true })
  vim.cmd("bwipeout!")
  line.caret, vim.notify = nil, notify
  guard.errors, guard.counts = {}, {}
  vim.cmd("redraw!")
  check("the fold line is the plugin's again once the cause is gone", row(1), head .. " ... })")
  vim.cmd("silent checkhealth crease")
  health = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  check(
    "and :checkhealth says there is nothing to show",
    health:find("No errors in the fold expression or the fold line", 1, true) ~= nil,
    true
  )
  vim.cmd("bwipeout!")
  leave(server)

  -- colours without treesitter: a C file on a Neovim as it comes is
  -- coloured by Vim's own syntax. Its first line closed, over the same
  -- line open: any two coloured places drawn alike in one are drawn alike
  -- in the other. (The closed line has the fold's background, so the two
  -- rows cannot be compared place by place; and ordinary text has no
  -- look of its own in an open line, so it is left out and checked apart.)
  local signature = 'static char *s = "text"; /* note */ int f(void) {'
  buf, server = folded("syntax.c", {
    signature,
    "    return a + 1;",
    "}",
    signature,
    "    return a + 1;",
    "}",
  }, { { 0, 2 }, { 3, 5 } })
  vim.cmd("1foldclose")
  vim.cmd("redraw")
  local plain = signature:find("=", 1, true)
  local coloured, ordinary = {}, {}
  for col = 1, #signature - 1 do -- (the last column is the bracket the fold hides behind)
    if signature:sub(col, col) ~= " " then
      table.insert(alike(2, col, plain) and ordinary or coloured, col)
    end
  end
  local apart, looks = {}, {}
  for index, col in ipairs(coloured) do
    looks[vim.fn.screenattr(2, col)] = true
    for _, other in ipairs(vim.list_slice(coloured, index + 1)) do
      if alike(1, col, other) ~= alike(2, col, other) then
        apart[#apart + 1] = col .. " and " .. other
      end
    end
  end
  check("a C file with no treesitter colours: the closed line is drawn in the open line's colours", {
    vim.treesitter.highlighter.active[buf] ~= nil,
    row(1),
    row(2),
    apart,
    vim.tbl_count(looks) >= 3,
  }, { false, signature .. " ... }", signature, {}, true })
  local dim = {}
  for _, col in ipairs(ordinary) do
    if not alike(1, col, plain) or alike(1, col, #signature) then
      dim[#dim + 1] = col
    end
  end
  check("its ordinary text is drawn one way, and not as the bracket the fold hides behind", {
    signature:sub(ordinary[1], ordinary[1]),
    #ordinary > 5,
    dim,
  }, { "*", true, {} })
  leave(server)

  -- a syntax item with no colour of its own for text: bold alone. Open, it
  -- is ordinary text made bold; closed it has to be the same, and so drawn
  -- as a group that says both
  buf, server = folded("bold.txt", { "aaa bbb ccc {", "  x", "}" }, { { 0, 2 } })
  local ordinary_text = vim.api.nvim_get_hl(0, { name = "CreaseText" })
  vim.api.nvim_set_hl(0, "CreaseTestBold", { bold = true })
  vim.api.nvim_set_hl(0, "CreaseTestBoldText", { bold = true, fg = ordinary_text.fg, ctermfg = ordinary_text.ctermfg })
  vim.cmd("syntax match CreaseTestBold /aaa/")
  vim.cmd("syntax match CreaseTestBoldText /bbb/")
  vim.cmd("1foldclose")
  vim.cmd("redraw")
  check("text in a group that sets no colour for text is in ordinary text's colour, as when open", {
    line.build(buf, 1, 3)[1][2],
    line.build(buf, 1, 3)[3][2],
    row(1),
    alike(1, 1, 5),
    alike(1, 1, 9),
  }, { "CreaseTestBold", "CreaseTestBoldText", "aaa bbb ccc { ... }", true, false })
  leave(server)

  -- tabs: a tab is as wide as it is where it stands, in the fold line as
  -- in the line when it is open. Each line twice, the first closed.
  local tabbed = {
    { "\tif x {", "    if x {" },
    { "a\tb = {", "a   b = {" },
    { "\ta\tb = {", "    a   b = {" },
    { "ab\t\tc = {", "ab      c = {" },
    { "\230\151\165\tb = {", "\230\151\165  b = {" }, -- (after a character two columns wide)
    { " \tx = {", "    x = {" },
  }
  local lines, rows = {}, {}
  for n, pair in ipairs(tabbed) do
    vim.list_extend(lines, { pair[1], "\t1,", "}", pair[1], "\t1,", "}" })
    vim.list_extend(rows, { { 6 * n - 6, 6 * n - 4 }, { 6 * n - 3, 6 * n - 1 } })
  end
  vim.o.lines = 6 * #tabbed
  buf, server = folded("tabs.txt", lines, rows)
  for n = 1, #tabbed do
    vim.cmd((6 * n - 5) .. "foldclose")
  end
  --- For each line: the closed fold's row, and the open line's below it.
  local function pairs_of_rows()
    vim.cmd("redraw")
    local out = {}
    for n = 1, #tabbed do
      out[n] = { row(4 * n - 3), row(4 * n - 2) }
    end
    return out
  end
  local want = {}
  for n, pair in ipairs(tabbed) do
    want[n] = { pair[2] .. " ... }", pair[2] }
  end
  check("a tab is drawn as wide as it is where it stands, closed as open", pairs_of_rows(), want)
  vim.bo.vartabstop = "2,6"
  want = {}
  for n, pair in ipairs(pairs_of_rows()) do
    want[n] = { pair[2] .. " ... }", pair[2] }
  end
  check("with tab stops of several widths ('vartabstop') too", { pairs_of_rows(), pairs_of_rows()[3][2] }, {
    want,
    "  a     b = {",
  })
  vim.bo.vartabstop = ""
  local unsound, placed = {}, 0
  for n = 1, #tabbed do
    local first = 6 * n - 5
    for index, c in ipairs(line.cells(line.build(buf, first, first + 2))) do
      local there = c.lnum
        and vim.api.nvim_buf_get_lines(buf, c.lnum - 1, c.lnum, false)[1]:sub(c.col + 1, c.col + #c.ch)
      placed = placed + (c.lnum and 1 or 0)
      if c.lnum and there ~= c.ch and not (there == "\t" and c.ch == " ") then
        unsound[#unsound + 1] = ("the fold at %d, cell %d: %s"):format(first, index, vim.inspect(c))
      elseif not c.lnum and c.ch ~= " " and c.ch ~= "." then
        unsound[#unsound + 1] = ("the fold at %d, cell %d has no place: %s"):format(first, index, vim.inspect(c))
      end
    end
  end
  check("every cell of a built line names a place and holds what is there (a tab's cells the tab), but the dots", {
    unsound,
    placed > 60,
  }, { {}, true })
  check("and there is a cell for every column", #line.cells(line.build(buf, 19, 21)), #"ab      c = { ... }")
  leave(server)
  vim.o.lines = 16

  -- which windows draw their folds the plugin's way ------------------------------------------

  vim.cmd("silent only")
  file("b.txt", { "one", "  two", "  three", "four" })
  check("a window that folds a file the plugin's way; what the window starts every buffer with is not touched", {
    vim.wo.foldtext,
    vim.go.foldtext,
  }, { ours, vims })
  vim.cmd("split")
  check("a window split from it", vim.wo.foldtext, ours)
  vim.cmd("close")
  vim.cmd("help help")
  check("a help window is left with Vim's", { vim.bo.buftype, vim.wo.foldtext }, { "help", vims })
  vim.cmd("helpclose")

  -- a fold line chosen for the window in particular, as a filetype plugin would
  vim.filetype.add({ extension = { own = "own" } })
  local group = vim.api.nvim_create_augroup("crease_test_drawn", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "own",
    command = "setlocal foldtext=CreaseTestOwn()",
  })
  file("c.own", { "one", "  two", "  three", "four" })
  check("a window with a fold line of its own keeps it, and folds the plugin's way all the same", {
    vim.bo.filetype,
    vim.wo.foldtext,
    vim.wo.foldexpr == require("crease.options").foldexpr,
  }, { "own", "CreaseTestOwn()", true })
  -- one that the configuration gave every window
  vim.cmd("set foldtext=")
  file("d.txt", { "one", "  two", "  three", "four" })
  check("a fold line that every window was told to have gives way", { vim.wo.foldtext, vim.go.foldtext }, { ours, "" })
  vim.go.foldtext = vims

  -- folding another way, by hand: the fold line goes and comes with the folds
  file("e.txt", { "one", "  two", "  three", "four" })
  vim.cmd("setlocal foldmethod=indent")
  check("a window told to fold another way has Vim's fold line at once", { vim.wo.foldmethod, vim.wo.foldtext }, {
    "indent",
    vims,
  })
  vim.cmd("setlocal foldmethod=expr")
  check("and the plugin's when it folds the plugin's way again", vim.wo.foldtext, ours)
  -- not a file after all
  vim.cmd("enew")
  check("a new, empty buffer is a file to be", { vim.wo.foldmethod, vim.wo.foldtext }, { "expr", ours })
  vim.bo.buftype = "nofile"
  check("made into a scratch buffer, its window is given back, fold line and all", {
    vim.wo.foldmethod,
    vim.wo.foldtext,
  }, { "manual", vims })
  vim.cmd("bwipeout!")

  -- diff mode folds what did not change: no block of code
  vim.fn.writefile({ "same", "same", "same", "same", "same", "same", "same", "same", "left" }, dir .. "/left.txt")
  vim.fn.writefile({ "same", "same", "same", "same", "same", "same", "same", "same", "right" }, dir .. "/right.txt")
  local function both()
    local out = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      out[#out + 1] = vim.wo[win].foldmethod .. " | " .. vim.wo[win].foldtext
    end
    return out
  end
  vim.cmd("silent only")
  vim.cmd.edit(path("left.txt"))
  check("before a diff", both(), { "expr | " .. ours })
  vim.cmd("diffsplit " .. path("right.txt"))
  check("in diff mode the folds are diff's and the fold line Vim's, in both windows", both(), {
    "diff | " .. vims,
    "diff | " .. vims,
  })
  vim.cmd("redraw")
  check("and reads as Vim's", row(1):find("+--  2 lines: same", 1, true) ~= nil, true)
  vim.cmd("diffoff!")
  t.wait(20)
  check("diff mode left: the plugin's folds and fold line again", both(), { "expr | " .. ours, "expr | " .. ours })
  vim.cmd("silent only")

  -- Neovims started as people start theirs
  local setup = "require('crease').setup()\n"
  local reads = "return { vim.bo.buftype, vim.wo.foldmethod, vim.wo.foldtext }"
  local child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  check("setup() in the init: a file from the command line", child.lua(reads), { "", "expr", ours })
  child.lua("vim.cmd('split') vim.cmd('terminal true')")
  check("a terminal in a window split from it is left with Vim's", child.lua(reads), { "terminal", "manual", vims })
  -- Neovim's own colours, never a colourscheme loaded: 'background' recolours
  -- ordinary text and no ColorScheme event says so (a terminal found to
  -- be light, a moment after startup)
  local colours = [[
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    local text = vim.api.nvim_get_hl(0, { name = "CreaseText" })
    return { vim.g.colors_name == nil, text.fg ~= nil and text.fg == normal.fg, normal.fg }
  ]]
  local dark = child.lua(colours)
  child.lua("vim.o.background = 'light'")
  local light = child.lua(colours)
  check("with no colourscheme loaded, 'background' changed: uncoloured text follows ordinary text", {
    dark[1],
    dark[2],
    light[2],
    light[3] ~= dark[3],
  }, { true, true, true, true })
  child.stop()
  child = lib.child({ cwd = dir, args = { "b.txt" } })
  check("no setup(): Vim's", child.lua(reads), { "", "manual", vims })
  child.lua(setup)
  check("setup() called late: the window that is there", child.lua(reads), { "", "expr", ours })
  child.stop()
  child = lib.child({ cwd = dir, init = setup, args = { "-d", "left.txt", "right.txt" } })
  check("started in diff mode: Vim's", child.lua(reads), { "", "diff", vims })
  child.lua("vim.cmd('diffoff!')")
  check("and the plugin's once it is left", child.lua(reads), { "", "expr", ours })
  child.stop()

  -- the switches
  local count = 0
  --- How a file opened after setup(opts) folds and draws its folds.
  local function after(opts)
    crease.setup(opts)
    count = count + 1
    file("switch" .. count .. ".txt", { "one", "  two", "  three", "four" })
    return { vim.wo.foldmethod, vim.wo.foldtext }
  end
  check("`line.enabled` off: the folds, and Vim's fold line", after({ line = { enabled = false } }), { "expr", vims })
  check("`options.foldtext` off: the same", after({ options = { foldtext = false } }), { "expr", vims })
  check("`options` off: neither", after({ options = false }), { "manual", vims })
  -- any fold can be drawn, however it was made
  vim.cmd("setlocal foldtext=" .. ours)
  vim.cmd("2,3fold")
  check("the fold line set by hand draws a fold made by hand", given(2), "  two ...")
  vim.cmd("normal! zE")
  check("`options.foldexpr` off: neither", after({ options = { foldexpr = false } }), { "manual", vims })
  vim.cmd("setlocal foldmethod=expr foldexpr=" .. require("crease.options").foldexpr)
  vim.cmd("doautocmd BufWinEnter")
  check("but a window made to fold the plugin's way by hand gets the fold line with the folds", {
    vim.wo.foldmethod,
    vim.wo.foldtext,
  }, { "expr", ours })
  check("the defaults again", after(), { "expr", ours })
end)
