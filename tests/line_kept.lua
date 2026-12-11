-- A fold line is built once for a text and its colours and handed out
-- again as long as both stand: when it is, and everything that has it
-- built anew.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local s = dofile(here .. "/helpers/screen.lua")(t, standin)
  local check, crease, line, file, folded = s.check, s.crease, s.line, s.file, s.folded

  --- The fold line of the lines, built: how many times a line of the
  --- buffer was read for it, and the line.
  local function built(buf, first, last)
    local real, reads = vim.api.nvim_buf_get_lines, 0
    vim.api.nvim_buf_get_lines = function(...)
      reads = reads + 1
      return real(...)
    end
    local ok, chunks = pcall(line.build, buf, first, last)
    vim.api.nvim_buf_get_lines = real
    assert(ok, chunks)
    return reads, chunks
  end
  --- A built line as one string: each piece's text and every group on it.
  local function said(chunks)
    local out = {}
    for _, c in ipairs(chunks) do
      out[#out + 1] = c[1] .. "<" .. (c[6] or c[2]) .. ">"
    end
    return table.concat(out)
  end
  local function now(buf, first, last)
    return said(line.build(buf, first, last))
  end
  --- The line as it is built with nothing kept: what any line handed out
  --- has to be equal to.
  local function fresh(buf, first, last)
    line.forget()
    return said(line.build(buf, first, last))
  end

  -- handed out again -------------------------------------------------------------------------

  local buf = file("kept.txt", { "one {", "  two", "  three {", "    four", "  }", "}", "last" })
  line.forget()
  local reads, first = built(buf, 1, 6)
  local again, second = built(buf, 1, 6)
  check("a fold line built a second time with nothing changed reads no line of the buffer, and is the very same", {
    reads > 0,
    again,
    second == first,
  }, { true, 0, true })
  local inner, third = built(buf, 3, 5)
  local inner_again, fourth = built(buf, 3, 5)
  local outer_again, fifth = built(buf, 1, 6)
  check("another fold of the buffer is built for itself, and then kept beside the first: each its own", {
    inner > 0,
    said(third) ~= said(first),
    { inner_again, fourth == third },
    { outer_again, fifth == first },
  }, { true, true, { 0, true }, { 0, true } })

  -- (a build that fails is an error each time, and nothing is kept of it)
  line.forget()
  local get_lines = vim.api.nvim_buf_get_lines
  vim.api.nvim_buf_get_lines = function()
    error("no lines today")
  end
  local failed = { pcall(line.build, buf, 1, 6) }
  local failed_again = { pcall(line.build, buf, 1, 6) }
  vim.api.nvim_buf_get_lines = get_lines
  check("a fold line whose building fails is an error, the same a second time; the cause gone, it is built", {
    failed[1],
    tostring(failed[2]):find("no lines today", 1, true) ~= nil,
    failed_again[1],
    tostring(failed_again[2]):find("no lines today", 1, true) ~= nil,
    said(line.build(buf, 1, 6)) == said(first),
  }, { false, true, false, true, true })

  -- the text --------------------------------------------------------------------------------

  local before = now(buf, 1, 6)
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "uno {" })
  local after = now(buf, 1, 6)
  check("the fold's first line changed: built anew, with the new text", {
    after ~= before,
    after:find("uno", 1, true) ~= nil,
    after == fresh(buf, 1, 6),
  }, { true, true, true })
  before = now(buf, 1, 6)
  vim.api.nvim_buf_set_lines(buf, 5, 6, false, { "} end" })
  after = now(buf, 1, 6)
  check("its last line changed: built anew", { after ~= before, after == fresh(buf, 1, 6) }, { true, true })
  vim.api.nvim_buf_set_lines(buf, 1, 1, false, { "  more" })
  check("a line added inside it: the fold is other lines now, and built for them", now(buf, 1, 7), fresh(buf, 1, 7))
  vim.cmd("silent undo")

  -- a colour laid on with no change of text ---------------------------------------------------

  local ns = vim.api.nvim_create_namespace("crease_test_kept")
  vim.api.nvim_set_hl(0, "KeptRed", { fg = "#ff0000" })
  vim.api.nvim_set_hl(0, "KeptBlue", { fg = "#0000ff" })
  before = now(buf, 1, 6)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local id = vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { end_col = 3, hl_group = "KeptRed" })
  after = now(buf, 1, 6)
  check("a colour laid on the fold's first line, the text untouched: the fold line has it", {
    vim.api.nvim_buf_get_changedtick(buf) == tick,
    after ~= before,
    after:find("KeptRed", 1, true) ~= nil,
    after == fresh(buf, 1, 6),
  }, { true, true, true, true })
  vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { id = id, end_col = 3, hl_group = "KeptBlue" })
  after = now(buf, 1, 6)
  check("the same mark given another colour where it stands: the fold line has that one", {
    after:find("KeptBlue", 1, true) ~= nil,
    after:find("KeptRed", 1, true) == nil,
    after == fresh(buf, 1, 6),
  }, { true, true, true })
  vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { id = id, end_col = 2, hl_group = "KeptBlue" })
  check("the same mark made a column shorter: the fold line follows", now(buf, 1, 6), fresh(buf, 1, 6))
  vim.api.nvim_buf_set_extmark(buf, ns, 0, 1, { id = id, end_col = 2, hl_group = "KeptBlue" })
  check("the same mark moved a column along: the fold line follows", now(buf, 1, 6), fresh(buf, 1, 6))
  vim.api.nvim_buf_del_extmark(buf, ns, id)
  check("taken off: gone from the fold line", now(buf, 1, 6), before)
  -- (two marks on the same text: the one with the higher priority is on
  -- top, and that may change where both stand)
  local low = vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { end_col = 3, hl_group = "KeptRed", priority = 100 })
  local high = vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { end_col = 3, hl_group = "KeptBlue", priority = 200 })
  local blue_on_top = now(buf, 1, 6)
  vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { id = low, end_col = 3, hl_group = "KeptRed", priority = 300 })
  local red_on_top = now(buf, 1, 6)
  check("two marks on the same text whose priorities change where they stand: the other one is on top", {
    blue_on_top:find("KeptRed KeptBlue", 1, true) ~= nil,
    red_on_top:find("KeptBlue KeptRed", 1, true) ~= nil,
    red_on_top == fresh(buf, 1, 6),
  }, { true, true, true })
  vim.api.nvim_buf_del_extmark(buf, ns, low)
  vim.api.nvim_buf_del_extmark(buf, ns, high)
  -- (on what the fold line shows of the fold's last line, after its closer)
  vim.api.nvim_buf_set_lines(buf, 5, 6, false, { "} end" })
  before = now(buf, 1, 6)
  local foot = vim.api.nvim_buf_set_extmark(buf, ns, 5, 2, { end_col = 5, hl_group = "KeptRed" })
  after = now(buf, 1, 6)
  check("a colour laid on the fold's last line, on text the fold line shows: the fold line has it", {
    vim.api.nvim_buf_get_lines(buf, 5, 6, false)[1],
    after ~= before,
    after:find("end<KeptRed>", 1, true) ~= nil,
    after == fresh(buf, 1, 6),
  }, { "} end", true, true, true })
  vim.api.nvim_buf_del_extmark(buf, ns, foot)
  -- (on any line of the fold: whatever the fold line shows of that line)
  local alike = {}
  for row = 0, 5 do
    now(buf, 1, 6)
    local mark = vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { end_col = 1, hl_group = "KeptRed" })
    alike[#alike + 1] = now(buf, 1, 6) == fresh(buf, 1, 6)
    vim.api.nvim_buf_del_extmark(buf, ns, mark)
    alike[#alike + 1] = now(buf, 1, 6) == fresh(buf, 1, 6)
  end
  check("a colour laid on each line of the fold in turn and taken off: always the line a fresh build makes", alike, {
    true,
    true,
    true,
    true,
    true,
    true,
    true,
    true,
    true,
    true,
    true,
    true,
  })
  -- (a line the fold line shows nothing of costs no build)
  line.forget()
  now(buf, 1, 6)
  local shown = line.build(buf, 1, 6)
  local hidden = vim.api.nvim_buf_set_extmark(buf, ns, 3, 0, { end_col = 1, hl_group = "KeptRed" })
  local none_read, handed = built(buf, 1, 6)
  check("a colour laid on a line the fold line shows nothing of: the line kept is handed out", {
    none_read,
    handed == shown,
  }, { 0, true })
  vim.api.nvim_buf_del_extmark(buf, ns, hidden)

  -- a group that comes to set a colour --------------------------------------------------------

  vim.api.nvim_set_hl(0, "KeptPlain", { bold = true })
  local plain = vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { end_col = 3, hl_group = "KeptPlain" })
  before = now(buf, 1, 6)
  vim.api.nvim_set_hl(0, "KeptPlain", { fg = "#00ff00" })
  vim.api.nvim_exec_autocmds("ColorScheme", {})
  after = now(buf, 1, 6)
  check("a group that sets no colour is not laid; given one by a colourscheme, it is", {
    before:find("KeptPlain", 1, true) == nil,
    after:find("KeptPlain", 1, true) ~= nil,
    after == fresh(buf, 1, 6),
  }, { true, true, true })
  -- KNOWN LIMIT, not the behaviour wanted. A group given a colour with
  -- no word to anybody (`:highlight`, nvim_set_hl() outside a
  -- colourscheme) is not seen by a fold line that is kept: nothing tells
  -- of it, and asking every group at every redraw is what the keeping
  -- saves. The line is right once it is built again.
  vim.api.nvim_set_hl(0, "KeptLate", { bold = true })
  vim.api.nvim_buf_del_extmark(buf, ns, plain)
  plain = vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { end_col = 3, hl_group = "KeptLate" })
  now(buf, 1, 6)
  vim.api.nvim_set_hl(0, "KeptLate", { fg = "#00ff00" })
  check("known limit: a group given a colour by hand shows on a kept fold line only when it is built again", {
    now(buf, 1, 6):find("KeptLate", 1, true) == nil,
    fresh(buf, 1, 6):find("KeptLate", 1, true) ~= nil,
  }, { true, true })
  vim.api.nvim_buf_del_extmark(buf, ns, plain)

  -- the options -----------------------------------------------------------------------------

  local tabbed = file("kept_tab.txt", { "a\tb {", "  two", "}", "last" })
  before = now(tabbed, 1, 3)
  vim.bo[tabbed].tabstop = 8
  after = now(tabbed, 1, 3)
  check("'tabstop' set: the tab in the fold line is as wide as it is now", {
    after ~= before,
    after == fresh(tabbed, 1, 3),
  }, { true, true })
  before = now(tabbed, 1, 3)
  vim.bo[tabbed].vartabstop = "3,7"
  after = now(tabbed, 1, 3)
  check("'vartabstop' set: likewise", { after ~= before, after == fresh(tabbed, 1, 3) }, { true, true })
  vim.bo[tabbed].vartabstop = ""
  -- (a character Vim may draw one column wide or two, a tab after it)
  local wide = file("kept_wide.txt", { "\194\177\tb {", "  two", "}", "last" })
  before = now(wide, 1, 3)
  vim.o.ambiwidth = "double"
  after = now(wide, 1, 3)
  check("'ambiwidth' set: the tab after a character that is two columns now is narrower", {
    after ~= before,
    after == fresh(wide, 1, 3),
  }, { true, true })
  vim.o.ambiwidth = "single"
  -- (and one that is an emoji to Vim or is not, by an option)
  local emoji = file("kept_emoji.txt", { "\240\159\135\166\tb {", "  two", "}", "last" })
  before = now(emoji, 1, 3)
  vim.o.emoji = false
  after = now(emoji, 1, 3)
  check("'emoji' set: the tab after a character that is one column now is wider", {
    after ~= before,
    after == fresh(emoji, 1, 3),
  }, { true, true })
  vim.o.emoji = true
  local kept_before = line.build(tabbed, 1, 3)
  crease.setup()
  local read_again, built_again = built(tabbed, 1, 3)
  check("setup() again: nothing kept is handed out", {
    read_again > 0,
    built_again ~= kept_before,
    said(built_again) == fresh(tabbed, 1, 3),
  }, { true, true, true })

  -- what colours the buffer --------------------------------------------------------------------

  -- (Neovim colours a Lua file by treesitter as it opens)
  local lua = file("kept.lua", { "local function f()", "  return 1", "end", "return f" })
  vim.treesitter.start(lua)
  local by_tree = now(lua, 1, 3)
  vim.treesitter.stop(lua)
  local by_syntax = now(lua, 1, 3)
  check("treesitter stopped on the buffer, the text untouched: the fold line is in the colours of Vim's syntax", {
    by_tree:find("@keyword", 1, true) ~= nil,
    by_syntax ~= by_tree,
    by_syntax:find("luaFunction", 1, true) ~= nil,
    by_syntax == fresh(lua, 1, 3),
  }, { true, true, true, true })
  vim.treesitter.start(lua)
  check("and started again: in treesitter's, as before", now(lua, 1, 3), by_tree)
  -- (a mark under treesitter's own colour, then over it: the mark's
  -- priority alone has changed)
  local under = vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { end_col = 5, hl_group = "KeptRed", priority = 50 })
  local below = now(lua, 1, 3)
  vim.api.nvim_buf_set_extmark(lua, ns, 0, 0, { id = under, end_col = 5, hl_group = "KeptRed", priority = 200 })
  local above = now(lua, 1, 3)
  check("a mark's priority changed where it stands, against treesitter's colour: the other is on top now", {
    below:find("local<KeptRed @keyword.lua>", 1, true) ~= nil,
    above:find("local<@keyword.lua KeptRed>", 1, true) ~= nil,
    above == fresh(lua, 1, 3),
  }, { true, true, true })
  vim.api.nvim_buf_del_extmark(lua, ns, under)
  vim.treesitter.stop(lua)
  now(lua, 1, 3)
  vim.cmd("syntax off")
  local flat = now(lua, 1, 3)
  check("Vim's syntax switched off: nothing colours the fold line", {
    flat ~= by_syntax,
    flat:find("luaFunction", 1, true) == nil,
    flat == fresh(lua, 1, 3),
  }, { true, true, true })
  vim.cmd("syntax on")
  vim.treesitter.stop(lua)
  check("and on again: its colours are back", now(lua, 1, 3), fresh(lua, 1, 3))
  check("which are colours", now(lua, 1, 3) ~= flat, true)
  local as_lua = now(lua, 1, 3)
  vim.bo[lua].syntax = "c"
  local as_c = now(lua, 1, 3)
  check("another syntax chosen for the buffer: the fold line is in its colours", {
    as_c ~= as_lua,
    as_c == fresh(lua, 1, 3),
  }, { true, true })
  vim.bo[lua].syntax = "lua"
  now(lua, 1, 3)
  vim.bo[lua].filetype = "text"
  check("the filetype set to another: the fold line is that filetype's", now(lua, 1, 3), fresh(lua, 1, 3))

  -- the folds -------------------------------------------------------------------------------

  local lines = { "fn send(", "  a,", ") -> R {", "  body", "}", "last" }
  local sent, server = folded("kept.sfx", lines, { { 0, 4 } })
  before = now(sent, 1, 5)
  tick = vim.api.nvim_buf_get_changedtick(sent)
  server.ranges = standin.ranges({ { 0, 4 }, { 0, 2 } })
  require("crease.ranges.server").ask(sent, vim.lsp.get_client_by_id(server.client_id))
  vim.wait(2000, function()
    return #(require("crease.ranges").ranges(sent) or {}) > 1
  end, 5)
  after = now(sent, 1, 5)
  check("a server's new answer, the text untouched: the fold line is built on the folds there are now", {
    vim.api.nvim_buf_get_changedtick(sent) == tick,
    #require("crease.ranges").ranges(sent) > 1,
    after == fresh(sent, 1, 5),
  }, { true, true, true })
  check("on the one fold the server gave first, and on the two", { before, after }, {
    "fn send<CreaseText>(<CreaseEllipsis> ... <CreaseEllipsis>}<CreaseEllipsis>",
    "fn send<CreaseText>(<CreaseEllipsis> ... <CreaseEllipsis>)<CreaseEllipsis> -> R <CreaseText>{<CreaseEllipsis> ... <CreaseEllipsis>}<CreaseEllipsis>",
  })
end)
