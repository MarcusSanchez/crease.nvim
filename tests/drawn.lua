-- The fold line as it is drawn: what is on the screen for a closed fold,
-- its colours and its scroll against the same line open, the caret and
-- the labels through the hooks, and what is drawn when it fails.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local s = dofile(here .. "/helpers/screen.lua")(t, standin)
  local check, crease, line, guard, ours = s.check, s.crease, s.line, s.guard, s.ours
  local file, folded, leave, fill, row = s.file, s.folded, s.leave, s.fill, s.row
  local whole, given, alike, scrolled, pieces = s.whole, s.given, s.alike, s.scrolled, s.pieces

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
  -- (a later Neovim writes the report after the command has returned)
  vim.wait(2000, function()
    return vim.api.nvim_buf_line_count(0) > 1
  end, 5)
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
  -- (a later Neovim writes the report after the command has returned)
  vim.wait(2000, function()
    return vim.api.nvim_buf_line_count(0) > 1
  end, 5)
  health = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  check(
    "and :checkhealth says there is nothing to show",
    health:find(
      "No errors in the fold expression, the fold line, the folds kept or what the plugin does as you type and move",
      1,
      true
    ) ~= nil,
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
end)
