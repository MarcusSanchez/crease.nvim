-- The fold line: a closed fold's first line coloured as when it is open
-- (treesitter captures or Vim's own syntax, whichever colours the buffer,
-- and whatever extmarks colour it: rainbow brackets, semantic tokens),
-- then ` ... ` and the closing bracket from its last
-- line, so a folded block reads `func main() { ... }`. The dots and that
-- bracket are only drawn: the real lines are untouched.
--
-- Every chunk of the line remembers the buffer position its text comes
-- from, so the line can be read as cells (M.cells): one for each character,
-- standing for a position in the buffer or for text that is only drawn.
local M = {}

--- The caret cell to draw in a fold line, if any: (win, buf, first line)
--- -> cell index. Set by whoever keeps a caret on fold lines.
---@type fun(win: integer, buf: integer, start: integer): integer?
M.caret = nil

--- Set to a function returning labels to draw over a fold line's cells
--- (`{ [cell] = { text, highlight } }`, a cell one past the end allowed):
--- jump labels, for one.
---@type (fun(win: integer, buf: integer, start: integer): table<integer, string[]>?)?
M.labels = nil

local languages = require("crease.languages")
local ranges = require("crease.ranges")

--- Buffers that were found to have no parser, each with the filetype it
--- had then. Neovim keeps no note of a parser it did not find, and looks
--- through the whole runtimepath again each time it is asked: a
--- millisecond and more, for every fold line of a language that only a
--- server knows.
local unparsed = {} ---@type table<integer, string>

local text_set ---@type table? what `CreaseText` was last set to here

--- The plugin's own highlight groups: `CreaseEllipsis` for what is drawn
--- and not in the buffer where it stands (the dots, the closer, the
--- bracket a fold hides behind), `CreaseCaret` for the caret, and
--- `CreaseText` for text that nothing colours: it is drawn as in an open
--- line, in the colour of ordinary text, on the fold's background.
--- (`Folded` has a colour of its own for text, a comment's grey in
--- Neovim's colours: a name no syntax group colours would be dimmer
--- closed than open, and dimmer than the keywords beside it.)
local function highlights()
  vim.api.nvim_set_hl(0, "CreaseEllipsis", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "CreaseCaret", { reverse = true, default = true })
  -- ordinary text's colour is worked out, not linked to (a link to Normal
  -- would bring Normal's background with it): so it is worked out again
  -- whenever this is run, unless the group is somebody else's by now.
  -- (Not set as a default: Vim puts a default link back when a
  -- colourscheme clears the groups, and it would then pass for a choice.)
  local now = vim.api.nvim_get_hl(0, { name = "CreaseText" })
  if next(now) == nil or vim.deep_equal(now, text_set) then
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    -- (ordinary text in the terminal's own colour: no colour to name)
    text_set = (normal.fg or normal.ctermfg) and { fg = normal.fg, ctermfg = normal.ctermfg } or { link = "Folded" }
    vim.api.nvim_set_hl(0, "CreaseText", text_set)
  end
end

--- Define the groups, now and after every change of colourscheme (which
--- clears them). A colourscheme's or a user's own definition stands.
function M.setup()
  highlights()
  local group = vim.api.nvim_create_augroup("crease_line", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = highlights })
  -- (Neovim's own colours follow 'background', and load no colourscheme for it)
  vim.api.nvim_create_autocmd("OptionSet", { group = group, pattern = "background", callback = highlights })
  -- (a parser may have been installed since: a file read again is asked again)
  vim.api.nvim_create_autocmd({ "FileType", "BufWipeout" }, {
    group = group,
    callback = function(ev)
      unparsed[ev.buf] = nil
    end,
  })
end

---@class crease.line.Chunk
---@field [1] string text as displayed (tabs expanded)
---@field [2] string highlight group
---@field [3] integer? buffer line the text comes from
---@field [4] integer? 0-based byte column it starts at there
---@field [5] string? the raw text there (tabs unexpanded)
---@field [6] string? every group that colours it, lowest first, where [2] is not the only one

---@class crease.line.Cell
---@field ch string
---@field hl string highlight group
---@field lnum integer? buffer line, nil for drawn text
---@field col integer? 0-based byte column

-- closer -> opener; quotes close themselves (multi-line strings fold too)
local pairs_of = { [")"] = "(", ["]"] = "[", ["}"] = "{", ['"'] = '"', ["'"] = "'", ["`"] = "`" }
local OPENERS = "[%({%[\"'`]"

--- How wide a tab is at a display column of the buffer's lines (0-based).
---@return fun(vcol: integer): integer
local function tab_widths(buf)
  local stop, var = vim.bo[buf].tabstop, vim.bo[buf].vartabstop
  if var == "" then
    return function(vcol)
      return stop - vcol % stop
    end
  end
  local stops = vim.tbl_map(tonumber, vim.split(var, ",")) -- (the last one goes on for ever)
  return function(vcol)
    local at, n = 0, 1
    while vcol >= at + stops[n] do
      at, n = at + stops[n], math.min(n + 1, #stops)
    end
    return at + stops[n] - vcol
  end
end

--- For one line, taken from its start: a function that adds the next
--- stretch of it to a list of chunks, with the groups that colour it
--- (lowest first, a blank between), its tabs drawn as wide as they are
--- where they stand. A stretch whose tabs differ in width is cut in two,
--- so in any one chunk every tab is as wide as the next (which is how
--- `slice`, `between` and `M.cells` find a tab's width again).
---@return fun(chunks: crease.line.Chunk[], raw: string, groups: string, col: integer)
local function expanding(buf, lnum)
  local width_at, vcol = tab_widths(buf), 0
  return function(chunks, raw, groups, col)
    local group = groups:match("%S+$")
    local under = group ~= groups and groups or nil
    local text, width, start, pos = "", nil, 1, 1
    for run, tab in raw:gmatch("([^\t]*)(\t?)") do
      text, pos = text .. run, pos + #run
      vcol = vcol + (run:find("[\128-\255]") and vim.fn.strdisplaywidth(run) or #run)
      if tab ~= "" then
        local w = width_at(vcol)
        if width and w ~= width then
          chunks[#chunks + 1] = { text, group, lnum, col + start - 1, raw:sub(start, pos - 1), under }
          text, start = "", pos
        end
        text, width, vcol, pos = text .. string.rep(" ", w), w, vcol + w, pos + 1
      end
    end
    if start <= #raw then
      chunks[#chunks + 1] = { text, group, lnum, col + start - 1, raw:sub(start), under }
    end
  end
end

--- The buffer's syntax tree, parsed, if there is a parser for it. (Asking
--- for a node parses nothing: the tree has to be current first.)
---@return vim.treesitter.LanguageTree? parser, TSTree? tree
local function parsed(buf, lnum)
  local filetype = vim.bo[buf].filetype
  if unparsed[buf] == filetype then
    return
  end
  local lang = vim.treesitter.language.get_lang(filetype)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, lang)
  if not (ok and parser) then
    unparsed[buf] = filetype
    return
  end
  return parser, parser:parse({ lnum - 1, lnum })[1]
end

--- The smallest named node at a place in the buffer (1-based line and
--- byte column), if the buffer has a parser.
---@return TSNode?
local function node_at(buf, lnum, col)
  if not parsed(buf, lnum) then
    return
  end
  local ok, node =
    pcall(vim.treesitter.get_node, { bufnr = buf, pos = { lnum - 1, col - 1 }, ignore_injections = true })
  return ok and node or nil
end

--- Whether treesitter colours the buffer when it is open. A parser alone
--- does not say so: Neovim comes with parsers for C and Markdown, and
--- colours those files by Vim's own syntax unless told otherwise.
local function treesitter_highlights(buf)
  local ok, active = pcall(function()
    return vim.treesitter.highlighter.active[buf] ~= nil
  end)
  return ok and active
end

---@class crease.line.Layer something that colours a stretch of a line
---@field [1] integer its priority: of two on one column the higher is seen, of two alike the later
---@field [2] integer first column (1-based byte)
---@field [3] integer last column
---@field [4] string highlight group

--- Add what treesitter's highlights queries capture on the line: the
--- buffer's own language, and any language inside it (Vim script in a
--- Lua string, the text of a Markdown line), each by its own query. A
--- capture has the priority its query gives it, or treesitter's usual.
---@param layers crease.line.Layer[]
---@return boolean whether treesitter is what colours the buffer
local function captures(buf, lnum, line, layers)
  if not treesitter_highlights(buf) then
    return false
  end
  local parser = parsed(buf, lnum)
  if not parser then
    return false
  end
  local colours = false
  parser:for_each_tree(function(tree, language)
    local query = vim.treesitter.query.get(language:lang(), "highlights")
    local root = tree:root()
    local first, _, last = root:range()
    if not query or first > lnum - 1 or last < lnum - 1 then
      return
    end
    colours = true
    for id, node, metadata in query:iter_captures(root, buf, lnum - 1, lnum) do
      local name = query.captures[id]
      -- captures that aren't highlights: `_`-prefixed helpers the queries
      -- use in predicates (`@_tag`, `@_jsx_attribute`), and the spell markers
      -- on comments and strings. The highlighter skips them too.
      if name:sub(1, 1) ~= "_" and name ~= "spell" and name ~= "nospell" then
        local srow, scol, erow, ecol = node:range()
        if srow < lnum - 1 then
          scol = 0
        end
        if erow > lnum - 1 then
          ecol = #line
        end
        local priority = tonumber(metadata.priority or (metadata[id] and metadata[id].priority))
        layers[#layers + 1] =
          { priority or 100, scol + 1, math.min(ecol, #line), "@" .. name .. "." .. language:lang() }
      end
    end
  end)
  return colours
end

--- Add what extmarks colour on the line: rainbow brackets, a language
--- server's semantic tokens, another plugin's marks. Each has its own
--- priority, and may have begun on a line above. Only groups that set a
--- colour for text: an underline (a diagnostic) cannot blank one.
---@param layers crease.line.Layer[]
local function extmarks(buf, lnum, line, layers)
  local marks = vim.api.nvim_buf_get_extmarks(
    buf,
    -1,
    { lnum - 1, 0 },
    { lnum - 1, -1 },
    { details = true, overlap = true }
  )
  local coloured = {} ---@type table<string, boolean>
  for _, mark in ipairs(marks) do
    local row, scol, details = mark[2], mark[3], mark[4]
    local group = details.hl_group
    -- (a mark with no end is a place, and colours nothing)
    if group and details.end_row and details.end_col then
      if coloured[group] == nil then
        local ok, def = pcall(vim.api.nvim_get_hl, 0, { name = group, link = false })
        coloured[group] = ok and (def.fg ~= nil or def.ctermfg ~= nil)
      end
      if coloured[group] then
        local first = row < lnum - 1 and 1 or scol + 1
        local last = details.end_row > lnum - 1 and #line or math.min(details.end_col, #line)
        layers[#layers + 1] = { details.priority or 4096, first, last, group }
      end
    end
  end
end

local syntax_names = {} ---@type table<integer, string|false> a syntax group's id -> its name

--- Give the line's columns the groups of Vim's own syntax, which is what
--- colours a buffer treesitter does not: on an install with no parsers
--- added, nearly every language.
---@param hl table<integer, string> column (1-based) -> group
local function syntax(buf, lnum, line, hl)
  if vim.bo[buf].syntax == "" then
    return
  end
  -- (Vim answers for the current buffer only)
  vim.api.nvim_buf_call(buf, function()
    for col = 1, #line do
      local id = vim.fn.synID(lnum, col, 1)
      if id ~= 0 then
        if syntax_names[id] == nil then
          local name = vim.fn.synIDattr(id, "name")
          syntax_names[id] = name ~= "" and name or false
        end
        hl[col] = syntax_names[id] or nil
      end
    end
  end)
end

--- A line as highlighted chunks: in the colours it has when it is open.
--- Those are treesitter's where treesitter colours the buffer, and Vim's
--- own syntax where it does not; with either, whatever extmarks colour.
--- A line nothing colours is one flat piece.
---@param dim? table<integer, boolean> 1-based columns drawn dim (the brackets the fold hides behind)
---@return crease.line.Chunk[] chunks, table<integer, string> hl per byte column: its groups, lowest first
local function highlighted(buf, lnum, line, dim)
  local hl = {} ---@type table<integer, string> column (1-based) -> groups
  local layers = {} ---@type crease.line.Layer[]
  if not captures(buf, lnum, line, layers) then
    syntax(buf, lnum, line, hl)
  end
  extmarks(buf, lnum, line, layers)
  -- laid on as the screen lays them: by priority, and of two alike the
  -- later one on top (an extmark over a capture)
  for index, layer in ipairs(layers) do
    layer[5] = index
  end
  table.sort(layers, function(x, y)
    return x[1] < y[1] or (x[1] == y[1] and x[5] < y[5])
  end)
  -- A column keeps every group laid on it, lowest first: Neovim draws
  -- them one over the other, each setting only what it sets, and the
  -- topmost may set no colour (a mark that hides a backtick, bold alone).
  for _, layer in ipairs(layers) do
    local group = layer[4]
    for col = layer[2], layer[3] do
      local under = hl[col]
      if not under then
        hl[col] = group
      elseif under ~= group and under:sub(-#group - 1) ~= " " .. group then
        hl[col] = under .. " " .. group
      end
    end
  end
  -- the opening bracket(s) the fold hides behind read as part of the drawn
  -- ` ... }` tail, so they take its colour rather than a rainbow one
  for col in pairs(dim or {}) do
    hl[col] = "CreaseEllipsis"
  end
  -- columns above are byte offsets into the real line; tabs are expanded
  -- per chunk afterwards so they display at their width
  local chunks, add = {}, expanding(buf, lnum)
  local from, cur = 1, hl[1]
  for col = 2, #line + 1 do
    if hl[col] ~= cur or col == #line + 1 then
      add(chunks, line:sub(from, col - 1), cur or "CreaseText", from - 1)
      from, cur = col, hl[col]
    end
  end
  return chunks, hl
end

--- A chunk's text from expanded byte i to j (to its end without j), with
--- its origin moved along: the raw text and its 0-based column, through
--- the tabs the expansion widened.
local function slice(c, i, j)
  local text, raw = c[1], c[5]
  j = j or #text
  local out = { text:sub(i, j), c[2] }
  if raw then
    local ntabs = select(2, raw:gsub("\t", ""))
    local width = ntabs > 0 and (#text - (#raw - ntabs)) / ntabs or 1
    local map, e = {}, 0 -- expanded byte -> raw byte
    for r = 1, #raw do
      for _ = 1, raw:sub(r, r) == "\t" and width or 1 do
        e = e + 1
        map[e] = r
      end
    end
    if map[i] then
      out[3], out[4], out[5] = c[3], c[4] + map[i] - 1, raw:sub(map[i], map[j] or #raw)
    end
  end
  out[6] = c[6]
  return out
end

--- Of a line's chunks, what stands in its columns `from` to `to` (1-based
--- bytes of the line itself, to its end without `to`). A place in the
--- line is not a place in what is drawn: a tab is one byte there and
--- several here.
---@param chunks crease.line.Chunk[] of one line, each with its place in it
---@return crease.line.Chunk[]
local function between(chunks, from, to)
  local out = {}
  for _, c in ipairs(chunks) do
    local raw = c[5]
    local first, last = c[4] + 1, c[4] + #raw -- the columns the chunk stands in
    if last >= from and first <= (to or last) then
      if first >= from and last <= (to or last) then
        out[#out + 1] = c
      else
        local ntabs = select(2, raw:gsub("\t", ""))
        local width = ntabs > 0 and (#c[1] - (#raw - ntabs)) / ntabs or 1
        --- How many bytes are drawn for the chunk's first `n`.
        local function drawn(n)
          return n + select(2, raw:sub(1, n):gsub("\t", "")) * (width - 1)
        end
        local i, j = math.max(from, first) - first + 1, math.min(to or last, last) - first + 1
        out[#out + 1] = slice(c, drawn(i - 1) + 1, drawn(j))
      end
    end
  end
  return out
end

--- Columns of the first line's openers still unmatched at its end, bottom
--- to top. The fold's closers on the last line pop these in order.
local function unmatched_openers(line)
  local stack = {}
  for col = 1, #line do
    local ch = line:sub(col, col)
    local top = stack[#stack] and line:sub(stack[#stack], stack[#stack])
    if pairs_of[ch] and top == pairs_of[ch] then
      stack[#stack] = nil -- closes the innermost opener (a quote closes itself)
    elseif ch:match(OPENERS) then
      stack[#stack + 1] = col
    end
  end
  return stack
end

--- The fold's last line split into its leading closers (`}`, `)`, `]`, a
--- string's closing quote, rust's `"#`, with a trailing `,`/`;`) and the
--- rest: `) -> Result<(), Error> {` is closers `)` plus the rest. Nil
--- closers when the line doesn't start with one.
local function closer(last, filetype)
  -- a closing tag closes an element the way `}` closes a block (a `>>`
  -- closes a bit array, not a tag)
  local tag = last:match("^%s*(</[%w%.%-_]*>)") or (not last:match("^%s*>>") and last:match("^%s*(/?>)"))
  if tag then
    return tag, last:sub(#last:match("^%s*") + #tag + 1)
  end
  -- so does a closing keyword (`end`, `fi`, an `elseif`) in the languages
  -- that have them
  local word = ranges.closing_keyword(last, filetype)
  if word then
    return word, last:sub(#last:match("^%s*") + #word + 1)
  end
  local closers, rest = last:match("^%s*([%)%]}>\"'`#]+[,;]?)(.*)$")
  if not closers then
    return nil, nil
  end
  if rest:match("^[,;]?%s*$") then
    return closers .. rest:gsub("%s+$", ""), ""
  end
  return closers, rest
end

--- Columns of the trailing opening brackets on a line (`func h(`, `x := {`).
local function trailing_openers(line)
  local cols, from = {}, line:find(OPENERS .. "+%s*$")
  if from then
    for col = from, #line do
      if line:sub(col, col):match(OPENERS) then
        cols[col] = true
      end
    end
    -- a quote that ends a string on this line opens nothing (`from 'a'`)
    local open = false
    for _, col in ipairs(unmatched_openers(line)) do
      open = open or cols[col] == true
    end
    if not open then
      return {}, nil
    end
  end
  return cols, from
end

--- The line holding the opener that the bracket at (lnum, col) closes,
--- via the treesitter node ending at that bracket; and whether that line
--- is the rest of the statement that line `from` begins (a condition's
--- brace, the last call of a chain) and not a statement of its own inside
--- it: nothing between the two in the tree begins a line.
---@return integer? opener, boolean? rest
local function opening_line(buf, lnum, col, from)
  local node = node_at(buf, lnum, col)
  if not node then
    return
  end
  while node do
    local erow, ecol = node:end_()
    if erow == lnum - 1 and ecol == col then
      break
    end
    node = node:parent()
  end
  if not node then
    return
  end
  local rest, above = true, node:parent()
  while above do
    local row, column = above:start()
    if row + 1 <= from then
      break
    end
    local text = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    if column == #text:match("^%s*") then
      rest = false -- (a statement that begins a line of its own: a clause's last, an if's only one)
      break
    end
    above = above:parent()
  end
  return node:start() + 1, rest
end

--- For a line that starts an opening tag whose attributes wrap (`<a`
--- without its `>`): the line the tag ends on, via treesitter.
local function tag_end_line(buf, lnum, line)
  local col = #line:match("^%s*") + 1
  if not line:match("^%s*<[%w%.%-_]*") or line:find(">", col, true) then
    return
  end
  local node = node_at(buf, lnum, col)
  if not node then
    return
  end
  local tags =
    { jsx_opening_element = true, jsx_self_closing_element = true, start_tag = true, self_closing_tag = true }
  while node and not tags[node:type()] do
    node = node:parent()
  end
  if not node then
    return
  end
  return node:end_() + 1
end

--- The 1-based line where the bracket at (lnum, col) is closed, per the
--- syntax tree: the bracket's parent node (parameters, arguments, a block)
--- ends on that line. nil when treesitter can't say.
local function closing_line(buf, lnum, col)
  local node = node_at(buf, lnum, col)
  if not node then
    return
  end
  -- get_node returns the smallest *named* node at the position: for `(`
  -- that's the parameter/argument list itself, for `{` the block: the
  -- bracketed node, which starts right at the bracket. Walk up while the
  -- node doesn't start there.
  while node do
    local srow, scol = node:start()
    if srow == lnum - 1 and scol == col - 1 then
      break
    end
    node = node:parent()
  end
  if not node then
    return
  end
  local erow = node:end_()
  return erow + 1
end

--- A line's chunks without its indent, to continue the fold line after
--- ` ... `.
local function trimmed(chunks)
  while chunks[1] and chunks[1][1]:match("^%s+$") do
    table.remove(chunks, 1)
  end
  if chunks[1] then
    chunks[1] = slice(chunks[1], #chunks[1][1]:match("^%s*") + 1)
  end
  return chunks
end

--- Columns of a continuation line drawn dim: its trailing openers (the
--- bracket the fold hides behind) and, when asked, its leading closers
--- (`) -> R {` after a hidden parameter list).
local function hidden_brackets(raw, with_leading)
  local dim = trailing_openers(raw)
  if with_leading then
    local indent = #raw:match("^%s*")
    local lead = #(raw:sub(indent + 1):match("^[%)%]}\"'`#]*") or "")
    for col = indent + 1, indent + lead do
      dim[col] = true
    end
  end
  return dim
end

---@class crease.line.Fold what the builder works on
---@field buf integer
---@field first integer 1-based first line
---@field last integer 1-based last line
---@field head string the first line's text
---@field foot string the last line's text
---@field filetype string
---@field line fun(lnum: integer): string
---@field chunks crease.line.Chunk[] the line being built

--- The dots, after what the line built so far says: the blanks it ends
--- in are not part of that.
local function dots(chunks, text)
  while chunks[#chunks] and chunks[#chunks][1]:match("^%s*$") do
    table.remove(chunks)
  end
  local last = chunks[#chunks]
  local kept = last and #last[1]:gsub("%s+$", "")
  if last and kept < #last[1] then
    chunks[#chunks] = slice(last, 1, kept)
  end
  chunks[#chunks + 1] = { text, "CreaseEllipsis" }
end

--- ` ... ` and the line, indent dropped, as the fold line's next segment.
local function continue_with(f, lnum, dim)
  dots(f.chunks, " ... ")
  vim.list_extend(f.chunks, trimmed(highlighted(f.buf, lnum, f.line(lnum), dim)))
end

--- A run of imports reads `import ...` / `use ...` / `#include ...`, as
--- JetBrains collapses it: no one line stands for the whole run. The
--- server says which folds are imports; a run treesitter folded (Python)
--- is import lines, a wrapped one's closer included. One wrapped import
--- keeps its `( ... )` shape, as do bracketed forms (`import (` to `)`).
---@param f crease.line.Fold
---@return crease.line.Chunk[]?
local function imports(f)
  local function is_import(line)
    return line:match("^%s*import%f[%W]") ~= nil or line:match("^%s*from%f[%W]") ~= nil
  end
  local function import_run()
    if not is_import(f.head) then
      return false
    end
    local statements = 1
    for lnum = f.first + 1, f.last do
      local line = f.line(lnum)
      if is_import(line) then
        statements = statements + 1
      elseif not (line:match("^%s*[%)}]") or line:match("^%s+%S")) then
        return false
      end
    end
    return statements > 1
  end
  if ranges.kind(f.buf, f.first, f.last) ~= "imports" and not import_run() then
    return
  end
  local keyword = f.head:match("^%s*(#?%a+)")
  if not keyword or select(2, trailing_openers(f.head)) then
    return
  end
  local want = #f.head:match("^%s*") + #keyword
  vim.list_extend(f.chunks, between((highlighted(f.buf, f.first, f.head)), 1, want))
  f.chunks[#f.chunks + 1] = { " ...", "CreaseEllipsis" }
  return f.chunks
end

--- A block comment closes with `*/` the way a block closes with `}`:
--- `/**` to `*/` reads `/** ... */`, `/* note` to `*/` reads `/* note ... */`.
---@param f crease.line.Fold
---@return crease.line.Chunk[]?
local function block_comment(f)
  local open = f.head:find("/*", 1, true)
  local close = f.foot:find("%*/%s*$")
  if not (open and close) or f.head:find("*/", open + 2, true) then
    return
  end
  vim.list_extend(f.chunks, (highlighted(f.buf, f.first, f.head)))
  dots(f.chunks, " ... ")
  -- (from the `*/` to the last thing on the line that is not a blank)
  vim.list_extend(f.chunks, between((highlighted(f.buf, f.last, f.foot)), close, #f.foot:gsub("%s+$", "")))
  return f.chunks
end

--- The line, at the same indent, that closes the keyword block line `l`
--- opens (for an `if ... then`, its `elseif` / `else` / `end`), if it comes
--- before the fold's last line.
local function keyword_closing_line(f, l, text)
  if not ranges.opens_block(text, f.filetype) then
    return
  end
  local indent = text:match("^%s*")
  for n = l + 1, f.last - 1 do
    local candidate = f.line(n)
    if candidate:match("^%s*") == indent and ranges.closing_keyword(candidate, f.filetype) then
      return n
    end
  end
end

--- Whether a line begins by closing or opening something: a bracket, a
--- tag's end, a closing keyword. A fold line goes on with such a line
--- (`) -> R {`, `} else {`, `{`, `elseif x then`), not with one that
--- begins a statement of its own.
local function continues(line, filetype)
  return line:match("^%s*[%)%]}%({%[]") ~= nil
    or line:match("^%s*/?>") ~= nil
    or ranges.closing_keyword(line, filetype) ~= nil
end

--- Walk the fold: the first line, then each line whose opener closes
--- *before* the fold's last line (a wrapped parameter list, a call
--- spanning lines, an if branch up to its `elseif`) followed by ` ... `
--- and the line that closes it, so that `fn send(`, `) -> R {`, `}` reads
--- `fn send( ... ) -> R { ... }`. Each segment's hidden brackets are dim:
--- the trailing openers, and the leading closers of a continuation.
--- Returns the last segment's line and text.
---@param f crease.line.Fold
local function walk(f)
  local lnum, line = f.first, f.head
  vim.list_extend(f.chunks, (highlighted(f.buf, lnum, line, (trailing_openers(line)))))
  for _ = 1, 6 do
    local hides = select(2, trailing_openers(line)) ~= nil
    local goes_on, dim
    -- The folds inside the fold say where this stretch of it ends: the
    -- parameters on the line the body starts on, a branch on the line
    -- the next begins. They are there whenever a server folds the
    -- buffer, parser or no parser. (Only a line that begins by closing
    -- or opening something is one to go on with: a fold may end where a
    -- statement inside it begins, and that is no part of this line.)
    local inside = ranges.inside(f.buf, lnum, f.last)
    if inside and continues(f.line(inside), f.filetype) then
      goes_on, dim = inside, hidden_brackets(f.line(inside), hides)
    elseif not hides then
      -- an opening tag whose attributes wrap: elide them up to its `>`, so
      -- `<a`, `>`, `</a>` reads `<a ... > ... </a>`
      local tag_end = tag_end_line(f.buf, lnum, line)
      if tag_end and tag_end > lnum and tag_end < f.last then
        continue_with(f, tag_end, {})
        lnum, line = tag_end, f.line(tag_end)
        break
      end
      -- a keyword block closed before the fold's end: the fold line goes
      -- on with the line that closes it, so a Lua if reads
      -- `if x then ... elseif y then ... else ... end`
      goes_on, dim = keyword_closing_line(f, lnum, line), {}
    else
      -- no fold says: the syntax tree, for where the bracket closes
      local closes_on = closing_line(f.buf, lnum, #line:gsub("%s+$", ""))
      if closes_on and closes_on < f.last and closes_on > lnum then
        goes_on, dim = closes_on, hidden_brackets(f.line(closes_on), true)
      end
    end
    if not goes_on then
      break
    end
    continue_with(f, goes_on, dim)
    lnum, line = goes_on, f.line(goes_on)
  end
  return lnum, line
end

--- Whether what the last line starts with closes anything the line before
--- the dots left open. A quote closes a quote of its kind and `>` a `<`;
--- a `#` by itself closes nothing. Without this a section of prose that
--- ends in a quotation, a code fence or a `>` reads as if it were closed
--- by it. (A bracket is taken at its word: what it closes may have been
--- opened on a line in between.)
local function closes(line, closers)
  local first = closers:sub(1, 1)
  if first == "#" then
    return false
  elseif first == ">" or closers:sub(1, 2) == "/>" then
    return line:find("<", 1, true) ~= nil
  elseif first == '"' or first == "'" or first == "`" then
    for _, col in ipairs(unmatched_openers(line)) do
      if line:sub(col, col) == first then
        return true
      end
    end
    return false
  end
  return true
end

--- The tail after the walk: ` ... ` and the last line's leading closers,
--- each coloured like the opener it pairs with on the head line (dim when
--- that opener is hidden), then whatever follows them on that line, so
--- a parameters-only fold reads `fn send( ... ) -> Result<(), Error> {`.
---@param f crease.line.Fold
---@param lnum integer the walk's last line
---@param line string and its text
local function tail(f, lnum, line)
  local closers, rest = closer(f.foot, f.filetype)
  if closers and not closes(line, closers) then
    closers, rest = nil, nil
  end
  local chunks = f.chunks

  -- The last line may close something this line did not open, opened on
  -- a line in between (the syntax tree says which, or the folds do: the
  -- smallest fold that ends there).
  --  - A condition wrapped over lines before its `{`, a brace on a line
  --    of its own, the last call of a chain: that line is the rest of the
  --    statement this line begins, and the fold line goes on with it.
  --    `if self`, `{`, `}` reads `if self ... { ... }`.
  --  - This line leaves a bracket of its own open (`use(`, `if (a &&`):
  --    what the last line closes is inside it, and the fold line goes on
  --    with the line that opens it. `use( ... () => { ... }, [])`.
  --  - Else it is a statement inside a fold that nothing closes (a case
  --    clause that ends in an if): the bracket is that statement's, and
  --    the fold reads `case x: ...`, as its neighbours do.
  local open = unmatched_openers(line)
  local innermost = open[#open] and line:sub(open[#open], open[#open])
  local ccol = f.foot:find("[%)%]}]")
  if closers and ccol and innermost ~= pairs_of[f.foot:sub(ccol, ccol)] then
    local opener, is_rest = opening_line(f.buf, f.last, ccol, lnum)
    if not opener then
      opener = select(2, ranges.inside(f.buf, lnum, f.last))
      -- (no tree to ask: a line that begins with a word begins a statement
      -- of its own, unless this line ends in what carries a statement on)
      is_rest = opener ~= nil
        and (
          not f.line(opener):match("^%s*[%w_]")
          or line:match("[&|,+%-*/=.\\]%s*$") ~= nil
          or line:match("=>%s*$") ~= nil
        )
    end
    if opener and opener > lnum and opener < f.last then
      if innermost or is_rest then
        continue_with(f, opener, hidden_brackets(f.line(opener), false))
        lnum, line = opener, f.line(opener)
      else
        closers, rest = nil, nil
      end
    end
  end

  -- a head fold ends on the line that opens the body (`{` alone under a
  -- wrapped condition): show it, so `if self`, `{` reads `if self ... {`
  if not closers and f.foot:match("^%s*[%({%[]") and f.last > lnum then
    continue_with(f, f.last, {})
    return chunks
  end

  dots(chunks, closers and " ... " or " ...")
  if not closers then
    return chunks
  end
  if closers:match("^[</>]") then
    -- a closing tag keeps its own colours (the one closer that isn't dim:
    -- `</main>` reads as the tag it is, not as punctuation)
    local indent = #f.foot:match("^%s*")
    vim.list_extend(chunks, between((highlighted(f.buf, f.last, f.foot)), indent + 1, indent + #closers))
    return chunks
  end
  local _, hl = highlighted(f.buf, lnum, line)
  local dim_from = select(2, trailing_openers(line))
  local openers = unmatched_openers(line)
  local indent = #f.foot:match("^%s*")
  for i = 1, #closers do
    local ch = closers:sub(i, i)
    local groups = "CreaseEllipsis"
    if pairs_of[ch] then
      local col = table.remove(openers)
      if col and not (dim_from and col >= dim_from) then
        groups = hl[col] or "CreaseText"
      end
    end
    local group = groups:match("%S+$")
    chunks[#chunks + 1] = { ch, group, f.last, indent + i - 1, ch, group ~= groups and groups or nil }
  end
  if rest and rest ~= "" then
    -- the remainder of the last line, highlighted in place; an opener it
    -- ends with (the `{` of `) -> R {`) starts something visible below the
    -- fold, so it keeps its colour. Chunks come with tabs expanded, so the
    -- indent is dropped by stripping blanks, not by counting its bytes.
    local skip, pos, started = #closers, 0, false -- the closers are already rendered
    for _, c in ipairs((highlighted(f.buf, f.last, f.foot, {}))) do
      if not started then
        c = slice(c, #c[1]:match("^%s*") + 1)
        started = c[1] ~= ""
      end
      if started then
        local text = c[1]
        if pos + #text > skip then
          chunks[#chunks + 1] = pos < skip and slice(c, skip - pos + 1) or c
        end
        pos = pos + #text
      end
    end
  end
  return chunks
end

--- The fold line for lines first_lnum..last_lnum of the buffer, as
--- chunks `{ text, group, lnum?, col?, raw? }`: text drawn from a buffer
--- line carries that line and the 0-based byte column it starts at (its
--- raw text too, tabs unexpanded); drawn text (` ... `, Go's
--- `{ return err }`) carries none. An import run and a block comment have
--- shapes of their own, and a language may have one (Go's error check);
--- everything else is the walk through the fold's segments and the tail.
---@return crease.line.Chunk[]
function M.build(buf, first_lnum, last_lnum)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  local function line_at(lnum)
    return vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1] or ""
  end
  local f = {
    buf = buf,
    first = first_lnum,
    last = last_lnum,
    head = line_at(first_lnum),
    foot = line_at(last_lnum),
    filetype = vim.bo[buf].filetype,
    line = line_at,
    chunks = {},
  }
  local own = languages.line(f.filetype)
  return imports(f) or block_comment(f) or (own and own(f, highlighted)) or tail(f, walk(f))
end

--- The text as Vim's characters, if it is not one to a byte: a letter
--- with the accents joined to it is one, and so is a flag of two code
--- points. They are the places a cursor can be.
---@return string[]? characters nil where every byte is a character
local function characters(text)
  return text:find("[\128-\255]") and vim.fn.split(text, [[\zs]]) or nil
end

--- The fold line's cells, one per displayed character: `ch`, and for a
--- character drawn from a buffer line the line and 0-based byte column it
--- stands for (each space of an expanded tab stands for the tab).
---@param chunks crease.line.Chunk[]
---@return crease.line.Cell[]
function M.cells(chunks)
  local cells = {}
  for _, c in ipairs(chunks) do
    local lnum, text = c[3], c[1]
    local raw, width = lnum and c[5] or text, 1
    if lnum then
      local ntabs = select(2, raw:gsub("\t", ""))
      width = ntabs > 0 and (#text - (#raw - ntabs)) / ntabs or 1
    end
    local parts, byte = characters(raw), 0
    for n = 1, parts and #parts or #raw do
      local ch = parts and parts[n] or raw:sub(n, n)
      local tab = lnum and ch == "\t"
      for _ = 1, tab and width or 1 do
        cells[#cells + 1] = { ch = tab and " " or ch, hl = c[2], lnum = lnum, col = lnum and c[4] + byte }
      end
      byte = byte + #ch
    end
  end
  return cells
end

--- A piece's groups (lowest first, a blank between) as they are handed
--- to Vim: a list, laid over the group for ordinary text. Vim draws a
--- fold line's text in `Folded`'s colour wherever the groups given set
--- none: bold alone, an underline, a syntax item with no look of its own.
--- In an open line such text has ordinary text's colour.
---@type table<string, string|string[]>
local over_text = setmetatable({ CreaseText = "CreaseText" }, {
  __index = function(known, groups)
    local all = { "CreaseText" }
    for group in groups:gmatch("%S+") do
      all[#all + 1] = group
    end
    known[groups] = all
    return all
  end,
})

--- The chunks as 'foldtext' takes them, `{ text, group }` only, with the
--- cell at index `cursor` (if any) drawn as the caret, and the first
--- `leftcol` columns dropped: Vim draws a fold line from column one however
--- far the window is scrolled sideways, so with 'nowrap' a folded line
--- stayed put while every real line scrolled away. A cell is a character,
--- and a character may be two columns wide: one cut in half by the
--- window's edge is drawn `<`, as Vim draws it in a line that is open.
---@param chunks crease.line.Chunk[]
---@param cursor integer?
---@param leftcol integer?
---@param labels table<integer, string[]>?
function M.render(chunks, cursor, leftcol, labels)
  local over = over_text
  -- what to draw differently, by cell: a label's text and highlight, the
  -- caret's highlight over the cell's own
  local marks = {} ---@type table<integer, { text: string?, hl: string }>
  for cell, l in pairs(labels or {}) do
    marks[cell] = { text = l[1], hl = l[2] }
  end
  if cursor then
    marks[cursor] = { text = marks[cursor] and marks[cursor].text, hl = "CreaseCaret" }
  end
  local marked = next(marks) ~= nil
  local skip = leftcol or 0 -- columns still to drop
  local out, seen = {}, 0 -- seen: the cells gone by
  for _, c in ipairs(chunks) do
    local text, group = c[1], c[6] or c[2]
    -- (nothing to drop and nothing to mark, as on most lines: the chunk as it is)
    local parts = (skip > 0 or marked) and characters(text) or nil
    local count = parts and #parts or #text
    local touched = skip > 0
    if marked and not touched then
      for cell = seen + 1, seen + count do
        if marks[cell] then
          touched = true
          break
        end
      end
    end
    if not touched then
      if text ~= "" then
        out[#out + 1] = { text, over[group] }
      end
    elseif not parts and skip >= count then
      skip = skip - count
    else
      local run = "" -- the chunk's unmarked characters, kept together
      for n = 1, count do
        local ch = parts and parts[n] or text:sub(n, n)
        local columns = #ch == 1 and 1 or vim.fn.strwidth(ch)
        if skip > 0 and skip >= columns then
          skip = skip - columns
        else
          local m = marks[seen + n]
          local drawn, hl = m and m.text or ch, m and m.hl
          if skip > 0 then -- two columns wide, and the window's edge between them
            drawn, hl, skip = string.rep("<", columns - skip), "NonText", 0
          end
          if hl then
            if run ~= "" then
              out[#out + 1] = { run, over[group] }
              run = ""
            end
            out[#out + 1] = { drawn, over[hl] }
          else
            run = run .. ch
          end
        end
      end
      if run ~= "" then
        out[#out + 1] = { run, over[group] }
      end
    end
    seen = seen + count
  end
  local past = skip == 0 and marks[seen + 1] -- a label after the line's last character
  if past and past.text then
    out[#out + 1] = { past.text, over[past.hl] }
  end
  return out
end

--- 'foldtext': the fold line of the fold being drawn, with the caret
--- where the `caret` hook says there is one in this window, scrolled
--- sideways as far as the window is.
function M.text()
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local chunks = M.build(buf, vim.v.foldstart, vim.v.foldend)
  local drawn = M.render(
    chunks,
    M.caret and M.caret(win, buf, vim.v.foldstart) or nil,
    vim.fn.winsaveview().leftcol,
    M.labels and M.labels(win, buf, vim.v.foldstart) or nil
  )
  -- Vim fills the rest of the row with a character of its own, a dot
  -- unless 'fillchars' names another. A line of code ends where it ends:
  -- the row is filled with blanks here, unless a fill was chosen.
  if not vim.o.fillchars:find("%f[%w]fold:") then
    drawn[#drawn + 1] = { string.rep(" ", vim.api.nvim_win_get_width(win)), "Folded" }
  end
  return drawn
end

return M
