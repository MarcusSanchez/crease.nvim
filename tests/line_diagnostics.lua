-- A diagnostic on a closed fold: the fold line's text is underlined where
-- the open line's is, in its own colour still, the brackets drawn dim
-- too; and the dots carry the underline of the worst diagnostic that is
-- underlined in the lines they hide.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local line = require("crease.line")
  local helpers = dofile(here .. "/helpers/line_helpers.lua")(t)
  local file, chunks, reads = helpers.file, helpers.chunks, helpers.reads
  local unsound = helpers.unsound
  local severity = vim.diagnostic.severity
  local ns = vim.api.nvim_create_namespace("crease_test_diagnostics")

  --- The buffer's diagnostics, each `{ line, col, last line, end col,
  --- severity }`: lines counted from 1, columns from 0, the end left out.
  local function diagnosed(buf, list)
    local out = {}
    for _, d in ipairs(list) do
      out[#out + 1] = {
        lnum = d[1] - 1,
        col = d[2],
        end_lnum = d[3] - 1,
        end_col = d[4],
        severity = d[5] or severity.ERROR,
        message = "a diagnostic",
      }
    end
    vim.diagnostic.set(ns, buf, out)
  end
  --- The piece whose text is `text`, whole.
  local function whole(built, text, nth)
    local seen = 0
    for _, c in ipairs(built) do
      if c[1] == text then
        seen = seen + 1
        if seen == (nth or 1) then
          return c
        end
      end
    end
  end
  --- Every group on that piece, lowest first.
  local function groups(built, text, nth)
    local c = whole(built, text, nth)
    return c and (c[6] or c[2])
  end
  --- The pieces that stand for no place, each as its text and groups.
  local function drawn(built)
    local out = {}
    for _, c in ipairs(built) do
      if not c[3] then
        out[#out + 1] = c[1] .. "<" .. (c[6] or c[2]) .. ">"
      end
    end
    return table.concat(out)
  end
  local error_over, warn_over = "DiagnosticUnderlineError CreaseEllipsis", "DiagnosticUnderlineWarn CreaseEllipsis"

  local lua = file("lua", {
    "local function f(a)", --        1
    "  return a", --                 2
    "end", --                        3
    "local t = {", --                4
    "  1,", --                       5
    "  2,", --                       6
    "}", --                          7
    "call(g(1), {", --               8
    "  x = 1,", --                   9
    "})", --                        10
    "if a then", --                 11
    "  x()", --                     12
    "else", --                      13
    "  y()", --                     14
    "end", --                       15
  })

  -- on the text the fold line shows ------------------------------------------------------------

  local plain = groups(chunks(1, 3), "f")
  local text = reads(1, 3)
  diagnosed(lua, { { 1, 15, 1, 16 } })
  local built = chunks(1, 3)
  check("a diagnostic on a word of the fold's first line: the word in its colour, the underline over it", {
    whole(built, "f")[2],
    groups(built, "f"),
    { whole(built, "f")[3], whole(built, "f")[4] },
    reads(1, 3) == text,
  }, { "DiagnosticUnderlineError", plain .. " DiagnosticUnderlineError", { 1, 15 }, true })
  check("and the dots as they were: nothing it hides is underlined", drawn(built), " ... <CreaseEllipsis>")
  diagnosed(lua, { { 1, 16, 1, 19, severity.WARN } })
  check("one that ends where the first line does is no diagnostic of what is hidden", {
    groups(chunks(1, 3), ")"):match("%S+$"),
    drawn(chunks(1, 3)),
  }, { "DiagnosticUnderlineWarn", " ... <CreaseEllipsis>" })
  plain = groups(chunks(1, 3), "end")
  diagnosed(lua, { { 3, 0, 3, 3, severity.HINT } })
  built = chunks(1, 3)
  check("a diagnostic on the fold's last line: on what the fold line shows of it, and not on the dots", {
    groups(built, "end"),
    drawn(built),
  }, { plain .. " DiagnosticUnderlineHint", " ... <CreaseEllipsis>" })

  -- on the brackets drawn dim -------------------------------------------------------------------

  diagnosed(lua, { { 4, 10, 4, 11 } })
  built = chunks(4, 7)
  check("on the bracket a fold hides behind: dim still, and by that name, the underline under it", {
    whole(built, "{"),
    whole(built, "}"),
    drawn(built),
  }, {
    { "{", "CreaseEllipsis", 4, 10, "{", error_over },
    { "}", "CreaseEllipsis", 7, 0, "}" },
    " ... <CreaseEllipsis>",
  })
  diagnosed(lua, { { 7, 0, 7, 1 } })
  built = chunks(4, 7)
  check("on the bracket that closes the fold: the same, and the one it closes as it was", {
    whole(built, "}"),
    whole(built, "{")[6],
    drawn(built),
    reads(4, 7),
  }, { { "}", "CreaseEllipsis", 7, 0, "}", error_over }, nil, " ... <CreaseEllipsis>", "local t = { ... }" })
  -- (a closer in mid-line is drawn in the colour of the bracket it closes)
  diagnosed(lua, {})
  local bracket = groups(chunks(8, 10), "(")
  diagnosed(lua, { { 8, 4, 8, 5 } })
  built = chunks(8, 10)
  check("a diagnostic on a bracket in mid-line is not one on its closer, which has that bracket's colour alone", {
    groups(built, "("),
    groups(built, ")", 2),
    whole(built, ")", 2)[3],
  }, { bracket .. " DiagnosticUnderlineError", bracket, 10 })
  diagnosed(lua, { { 10, 1, 10, 2, severity.WARN } })
  built = chunks(8, 10)
  check("one on the closer is on the closer, over the colour it has", {
    groups(built, "("),
    groups(built, ")", 2),
    whole(built, ")", 2)[2],
  }, { bracket, bracket .. " DiagnosticUnderlineWarn", "DiagnosticUnderlineWarn" })

  -- in what the fold hides ----------------------------------------------------------------------

  diagnosed(lua, { { 2, 2, 2, 8, severity.WARN } })
  built = chunks(1, 3)
  check("a diagnostic in a hidden line: the three dots carry its underline, the blanks beside them none", {
    drawn(built),
    whole(built, "..."),
    reads(1, 3) == text,
  }, {
    " <CreaseEllipsis>...<" .. warn_over .. "> <CreaseEllipsis>",
    { "...", "CreaseEllipsis", nil, nil, nil, warn_over },
    true,
  })
  local cells, dim = line.cells(built), {}
  for _, c in ipairs(cells) do
    if c.ch == "." then
      dim[#dim + 1] = { c.hl, c.lnum }
    end
  end
  check("the dots are the dots to whatever asks the cells: no place, and their own group", dim, {
    { "CreaseEllipsis" },
    { "CreaseEllipsis" },
    { "CreaseEllipsis" },
  })
  local handed
  for _, piece in ipairs(line.render(built)) do
    handed = piece[1] == "..." and piece[2] or handed
  end
  check("what Vim is handed for them: the underline between the text's colour and the dots' own", handed, {
    "CreaseText",
    "DiagnosticUnderlineWarn",
    "CreaseEllipsis",
  })
  diagnosed(lua, { { 5, 2, 5, 3, severity.HINT }, { 6, 2, 6, 3, severity.WARN }, { 5, 2, 5, 3, severity.INFO } })
  check("of several kinds hidden, the worst", drawn(chunks(4, 7)):match("%.%.%.<(%S+)"), "DiagnosticUnderlineWarn")
  diagnosed(lua, { { 5, 2, 5, 3, severity.HINT }, { 6, 2, 6, 3, severity.ERROR }, { 6, 2, 6, 3, severity.WARN } })
  check("an error among them: the error's", drawn(chunks(4, 7)):match("%.%.%.<(%S+)"), "DiagnosticUnderlineError")
  diagnosed(lua, { { 5, 2, 5, 3, severity.ERROR }, { 6, 2, 6, 3, severity.HINT } })
  check("the worst comes first in the buffer, a lesser one after it: the worst still", {
    drawn(chunks(4, 7)):match("%.%.%.<(%S+)"),
  }, { "DiagnosticUnderlineError" })
  diagnosed(lua, { { 1, 6, 2, 4 } })
  built = chunks(1, 3)
  check("one that begins on the first line and runs on into what is hidden: on the text and on the dots", {
    groups(built, "function"):match("%S+$"),
    groups(built, "local"):find("Diagnostic", 1, true),
    drawn(built):match("%.%.%.<(%S+)"),
  }, { "DiagnosticUnderlineError", nil, "DiagnosticUnderlineError" })
  diagnosed(lua, { { 1, 0, 3, 3, severity.WARN } })
  built = chunks(1, 3)
  check("one over the whole fold: on every piece of it", {
    groups(built, "local"):match("%S+$"),
    groups(built, "end"):match("%S+$"),
    drawn(built):match("%.%.%.<(%S+)"),
  }, { "DiagnosticUnderlineWarn", "DiagnosticUnderlineWarn", "DiagnosticUnderlineWarn" })
  -- (a fold line with dots twice: each for the lines it hides)
  diagnosed(lua, { { 14, 2, 14, 3 } })
  check("of two runs of dots, the one that hides the diagnostic", {
    reads(11, 15),
    drawn(chunks(11, 15)),
  }, {
    "if a then ... else ... end",
    " ... <CreaseEllipsis> <CreaseEllipsis>...<" .. error_over .. "> <CreaseEllipsis>",
  })
  diagnosed(lua, { { 12, 2, 12, 3 } })
  check(
    "and the other, for a diagnostic under the first",
    drawn(chunks(11, 15)),
    " <CreaseEllipsis>...<" .. error_over .. "> <CreaseEllipsis> ... <CreaseEllipsis>"
  )
  diagnosed(lua, {})

  -- the shapes of their own ---------------------------------------------------------------------

  local run = file("txt", { "import a", "import b", "import c", "x" })
  check("an import run reads", reads(1, 3), "import ...")
  diagnosed(run, { { 2, 7, 2, 8 } })
  check(
    "a diagnostic on an import of the run: its dots",
    drawn(chunks(1, 3)),
    " <CreaseEllipsis>...<" .. error_over .. ">"
  )
  diagnosed(run, { { 1, 7, 1, 8, severity.WARN } })
  check(
    "on what the first line names, which the dots stand for too",
    drawn(chunks(1, 3)),
    " <CreaseEllipsis>...<" .. warn_over .. ">"
  )
  diagnosed(run, { { 1, 0, 1, 6 } })
  built = chunks(1, 3)
  check("on the word the run reads by: the word, and not the dots", {
    groups(built, "import"):match("%S+$"),
    drawn(built),
  }, { "DiagnosticUnderlineError", " ...<CreaseEllipsis>" })
  local open = file("txt", { "def f():", "    a", "    b", "x" })
  diagnosed(open, { { 3, 4, 3, 5, severity.HINT } })
  check("a fold nothing closes hides its last line too: a diagnostic there is the dots'", {
    reads(1, 3),
    drawn(chunks(1, 3)),
  }, { "def f(): ...", " <CreaseEllipsis>...<DiagnosticUnderlineHint CreaseEllipsis>" })
  -- (a blank that stands for a line break hides nothing)
  local broken = file("txt", { "f()", "{", "  a", "}", "x" })
  diagnosed(broken, { { 1, 0, 2, 1 } })
  built = chunks(1, 4)
  check("a diagnostic over a line break the fold line reads across: on the text either side, and no piece of its own", {
    reads(1, 4),
    drawn(built),
    whole(built, "{")[6],
  }, { "f() { ... }", " <CreaseEllipsis> ... <CreaseEllipsis>", error_over })
  local comment = file("txt", { "/* a", " b", " */", "x" })
  diagnosed(comment, { { 2, 1, 2, 2, severity.INFO } })
  check("a block comment's dots", {
    reads(1, 3),
    drawn(chunks(1, 3)):match("%.%.%.<(%S+)"),
  }, { "/* a ... */", "DiagnosticUnderlineInfo" })
  local go = file("go", { "if err != nil {", "\treturn err", "}", "x" })
  check("go's error check reads as its one line", reads(1, 3), "if err != nil { return err }")
  diagnosed(go, { { 2, 8, 2, 11 } })
  check(
    "a diagnostic on the line it draws in: the piece drawn for it carries the underline",
    whole(chunks(1, 3), "{ return err }"),
    { "{ return err }", "CreaseEllipsis", nil, nil, nil, error_over }
  )

  -- (a buffer Vim's own syntax colours, no syntax tree: the closer of a
  -- bracket in mid-line has that bracket's colour, with or without a
  -- diagnostic on the bracket)
  vim.cmd("syntax on")
  local json = file("json", { "[1, {", '  "x": 1', "}]", "2" })
  vim.bo[json].syntax = "json"
  local function closing()
    for _, c in ipairs(chunks(1, 3)) do
      if c[1] == "]" and c[3] == 3 then
        return c[6] or c[2]
      end
    end
  end
  local coloured = closing()
  diagnosed(json, { { 1, 0, 1, 1 } })
  check("coloured by Vim's syntax: a closer keeps its bracket's colour where a diagnostic is on the bracket", {
    coloured ~= nil and coloured ~= "CreaseText" and coloured ~= "CreaseEllipsis",
    closing() == coloured,
  }, { true, true })
  diagnosed(json, {})

  -- what has diagnostics underlined ---------------------------------------------------------------

  vim.api.nvim_set_current_buf(lua)
  diagnosed(lua, { { 2, 2, 2, 8 } })
  local under = drawn(chunks(1, 3))
  vim.diagnostic.config({ underline = false }, ns)
  local off = drawn(chunks(1, 3))
  vim.diagnostic.config({ underline = true }, ns)
  check("where diagnostics are not underlined, the dots are not: off, and on again", {
    under:match("%.%.%.<(%S+)"),
    off,
    drawn(chunks(1, 3)) == under,
  }, { "DiagnosticUnderlineError", " ... <CreaseEllipsis>", true })
  vim.diagnostic.config({ underline = { severity = severity.ERROR } }, ns)
  diagnosed(lua, { { 2, 2, 2, 8, severity.WARN } })
  local filtered = drawn(chunks(1, 3))
  vim.diagnostic.config({ underline = true }, ns)
  check("nor for a kind that is not: warnings left out of the underlines", filtered, " ... <CreaseEllipsis>")
  -- (a source whose diagnostics come to be underlined with no word of a
  -- diagnostic changed: a setting, as here, or Insert mode left)
  local late = vim.api.nvim_create_namespace("crease_test_diagnostics_late")
  diagnosed(lua, {})
  vim.diagnostic.config({ underline = false }, late)
  vim.diagnostic.set(
    late,
    lua,
    { { lnum = 1, col = 2, end_lnum = 1, end_col = 8, severity = severity.INFO, message = "late" } }
  )
  local unseen = drawn(chunks(1, 3))
  vim.diagnostic.config({ underline = true }, late)
  local seen = drawn(chunks(1, 3))
  vim.diagnostic.reset(late, lua)
  check("a source that comes to underline later, nothing said of a diagnostic changed: the dots have it then", {
    unseen,
    seen:match("%.%.%.<(%S+)"),
    drawn(chunks(1, 3)),
  }, { " ... <CreaseEllipsis>", "DiagnosticUnderlineInfo", " ... <CreaseEllipsis>" })
  -- (a mark that only underlines, of anything else: no diagnostic)
  diagnosed(lua, {})
  local other = vim.api.nvim_create_namespace("crease_test_other")
  vim.api.nvim_buf_set_extmark(lua, other, 1, 2, { end_col = 8, hl_group = "DiagnosticUnderlineError" })
  check(
    "the same group laid by something that is no diagnostic is nothing to the dots",
    drawn(chunks(1, 3)),
    " ... <CreaseEllipsis>"
  )
  vim.api.nvim_buf_clear_namespace(lua, other, 0, -1)

  -- a line that is kept ---------------------------------------------------------------------------

  local function said(first, last)
    local out = {}
    for _, c in ipairs(line.build(lua, first, last)) do
      out[#out + 1] = c[1] .. "<" .. (c[6] or c[2]) .. ">"
    end
    return table.concat(out)
  end
  local function fresh(first, last)
    line.forget()
    return said(first, last)
  end
  line.forget()
  local before, tick = said(1, 3), vim.api.nvim_buf_get_changedtick(lua)
  local kept = line.build(lua, 1, 3)
  diagnosed(lua, { { 2, 2, 2, 8, severity.WARN } })
  local after = said(1, 3)
  check("a diagnostic that comes in a hidden line with no change of text: the fold line has it", {
    vim.api.nvim_buf_get_changedtick(lua) == tick,
    line.build(lua, 1, 3) ~= kept,
    after:find("...<" .. warn_over .. ">", 1, true) ~= nil,
    after == fresh(1, 3),
  }, { true, true, true, true })
  kept = line.build(lua, 1, 3)
  check("built again with nothing changed: the very same", line.build(lua, 1, 3) == kept, true)
  diagnosed(lua, { { 2, 2, 2, 8, severity.ERROR } })
  check("it turns worse where it stands: the fold line follows", {
    said(1, 3):find("...<" .. error_over .. ">", 1, true) ~= nil,
    said(1, 3) == fresh(1, 3),
  }, { true, true })
  vim.diagnostic.enable(false, { bufnr = lua })
  local hidden = said(1, 3)
  vim.diagnostic.enable(true, { bufnr = lua })
  check("diagnostics switched off for the buffer, and on: gone, and back", {
    hidden,
    said(1, 3):find("...<" .. error_over .. ">", 1, true) ~= nil,
  }, { before, true })
  diagnosed(lua, {})
  check("it goes: the fold line is as it was", said(1, 3), before)
  line.forget()
  before = said(4, 7)
  diagnosed(lua, { { 7, 0, 7, 1 } })
  check("one that comes on the closing bracket, of a fold line kept: there", {
    said(4, 7):find("}<" .. error_over .. ">", 1, true) ~= nil,
    said(4, 7) == fresh(4, 7),
  }, { true, true })
  diagnosed(lua, {})
  check("and gone with it", said(4, 7), before)

  -- (what a fold line kept is held against: nothing, in a buffer no
  -- source has a diagnostic in, whatever other buffers have)
  local function asked(buf, first, last)
    local real, calls = vim.api.nvim_buf_get_extmarks, 0
    vim.api.nvim_buf_get_extmarks = function(b, space, ...)
      calls = calls + (space ~= -1 and 1 or 0)
      return real(b, space, ...)
    end
    local ok, err = pcall(line.build, buf, first, last)
    vim.api.nvim_buf_get_extmarks = real
    assert(ok, err)
    return calls
  end
  diagnosed(lua, { { 2, 2, 2, 8 } })
  diagnosed(open, {})
  line.build(lua, 1, 3)
  line.build(open, 1, 3)
  local clean = { asked(open, 1, 3), asked(lua, 1, 3) > 0 }
  diagnosed(open, { { 2, 4, 2, 5 } })
  line.build(open, 1, 3)
  clean[#clean + 1] = asked(open, 1, 3) > 0
  diagnosed(open, {})
  line.build(open, 1, 3)
  clean[#clean + 1] = asked(open, 1, 3)
  diagnosed(lua, {})
  check(
    "a kept line of a buffer with no diagnostic asks for no marks of theirs; with one it does; it gone, none again",
    {
      clean,
      drawn(line.build(open, 1, 3)),
    },
    { { 0, true, true, 0 }, " ...<CreaseEllipsis>" }
  )

  -- on the screen ---------------------------------------------------------------------------------

  local s = dofile(here .. "/helpers/screen.lua")(t, standin)
  local shown = s.folded("drawn.txt", { "one {", "  two", "  three", "}", "last" }, { { 0, 3 } })
  -- (no column for signs: a diagnostic would move the text along)
  vim.wo.signcolumn = "no"
  vim.cmd("normal! zM")
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  vim.api.nvim_set_hl(0, "DiagnosticUnderlineError", { underline = true, sp = "#ff0000" })
  vim.cmd("redraw")
  -- one { ... }: the bracket in column 5, the dots in 7 to 9, the closer in 11
  local row = s.row(1)
  local was = { vim.fn.screenattr(1, 1), vim.fn.screenattr(1, 7), vim.fn.screenattr(1, 6), vim.fn.screenattr(1, 11) }
  diagnosed(shown, { { 2, 2, 2, 5 } })
  vim.cmd("redraw")
  local hides = { vim.fn.screenattr(1, 1), vim.fn.screenattr(1, 7), vim.fn.screenattr(1, 6), vim.fn.screenattr(1, 11) }
  check("on the screen, a diagnostic in what a closed fold hides: the dots are drawn another way, and they alone", {
    row,
    s.row(1),
    hides[1] == was[1],
    hides[2] == was[2],
    { s.alike(1, 7, 8), s.alike(1, 7, 9) },
    hides[3] == was[3],
    hides[4] == was[4],
  }, { "one { ... }", "one { ... }", true, false, { true, true }, true, true })
  diagnosed(shown, { { 1, 0, 1, 3 } })
  vim.cmd("redraw")
  local first = { vim.fn.screenattr(1, 1), vim.fn.screenattr(1, 7), vim.fn.screenattr(1, 11) }
  check("one on the first line's word: the word another way, the dots as they were", {
    first[1] == was[1],
    { s.alike(1, 1, 2), s.alike(1, 1, 3) },
    first[2] == was[2],
    first[3] == was[3],
  }, { false, { true, true }, true, true })
  diagnosed(shown, { { 4, 0, 4, 1 } })
  vim.cmd("redraw")
  check("one on the closing bracket: the bracket another way, drawn as the dots are with one under them", {
    vim.fn.screenattr(1, 11) == was[4],
    vim.fn.screenattr(1, 11) == hides[2],
    vim.fn.screenattr(1, 1) == was[1],
  }, { false, true, true })
  diagnosed(shown, {})
  vim.cmd("redraw")
  check("all gone: the row as it was drawn at first", {
    vim.fn.screenattr(1, 1),
    vim.fn.screenattr(1, 7),
    vim.fn.screenattr(1, 6),
    vim.fn.screenattr(1, 11),
  }, was)

  -- a diagnostic of no width, one that ends on the next fold's first
  -- column, one that runs past the buffer's end; and one after characters
  -- of several bytes and of two cells
  local edge = file("lua", { "local function f(a)", "  return a", "end", "local t = {", "  1,", "  2,", "}", "x()" })
  diagnosed(edge, { { 2, 10, 2, 10 } })
  check(
    "a diagnostic of no width at a hidden line's end: the dots carry it",
    drawn(chunks(1, 3)),
    (" <CreaseEllipsis>...<%s> <CreaseEllipsis>"):format(error_over)
  )
  diagnosed(edge, { { 3, 0, 4, 0 } })
  check(
    "one from a fold's last line to the next fold's first column: on that last line, and nothing of the next fold",
    {
      drawn(chunks(1, 3)),
      drawn(chunks(4, 7)),
      groups(chunks(1, 3), "end"),
      groups(chunks(4, 7), "local"),
    },
    {
      " ... <CreaseEllipsis>",
      " ... <CreaseEllipsis>",
      "@keyword.function.lua DiagnosticUnderlineError",
      "@keyword.lua",
    }
  )
  diagnosed(edge, { { 6, 2, 99, 0 } })
  check(
    "one from a hidden line past the buffer's end: the dots of the fold it begins in",
    drawn(chunks(4, 7)),
    (" <CreaseEllipsis>...<%s> <CreaseEllipsis>"):format(error_over)
  )
  diagnosed(edge, {})
  -- (an e with an acute, a character two cells wide, a tab: six bytes before the word)
  local wide = file("txt", { "\195\169\230\188\162\tone {", "  two", "}", "x" })
  diagnosed(wide, { { 1, 6, 1, 9 } })
  local underlined = {}
  for _, c in ipairs(chunks(1, 3)) do
    if tostring(c[6] or c[2]):find("DiagnosticUnderline", 1, true) then
      underlined[#underlined + 1] = c[1]
    end
  end
  check(
    "a diagnostic after an accented letter, a wide character and a tab: under its own word alone",
    underlined,
    { "one" }
  )
  diagnosed(wide, {})

  check("every piece that names a place in the buffer holds the text that is there", unsound, {})
end)
