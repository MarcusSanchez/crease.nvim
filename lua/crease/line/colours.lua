-- A line as chunks in the colours it has when it is open: treesitter's
-- where treesitter colours the buffer, Vim's own syntax where it does
-- not, whatever extmarks colour laid over either by priority; its tabs
-- as wide as they are where they stand.
local M = {}

local tree = require("crease.line.tree")
local parsed = tree.parsed

---@class crease.line.Layer something that colours a stretch of a line
---@field [1] integer its priority: of two on one column the higher is seen, of two alike the later
---@field [2] integer first column (1-based byte)
---@field [3] integer last column
---@field [4] string highlight group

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

--- Whether treesitter colours the buffer when it is open. A parser alone
--- does not say so: Neovim comes with parsers for C and Markdown, and
--- colours those files by Vim's own syntax unless told otherwise.
local function treesitter_highlights(buf)
  local ok, active = pcall(function()
    return vim.treesitter.highlighter.active[buf] ~= nil
  end)
  return ok and active
end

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

--- The extmarks on a line, those that began above it too, as Neovim
--- gives them with their details.
local function marks_on(buf, lnum)
  return vim.api.nvim_buf_get_extmarks(buf, -1, { lnum - 1, 0 }, { lnum - 1, -1 }, { details = true, overlap = true })
end

--- Whether two readings of a line's extmarks would colour it alike: the
--- same marks in the same places, each with the group, the end and the
--- priority it had.
local function same_marks(a, b)
  if #a ~= #b then
    return false
  end
  for i = 1, #a do
    local x, y = a[i], b[i]
    local dx, dy = x[4], y[4]
    if x[1] ~= y[1] or x[2] ~= y[2] or x[3] ~= y[3] or dx.ns_id ~= dy.ns_id then
      return false
    elseif dx.hl_group ~= dy.hl_group or dx.end_row ~= dy.end_row or dx.end_col ~= dy.end_col then
      return false
    elseif dx.priority ~= dy.priority then
      return false
    end
  end
  return true
end

--- Add what extmarks colour on the line: rainbow brackets, a language
--- server's semantic tokens, another plugin's marks. Each has its own
--- priority, and may have begun on a line above. Only groups that set a
--- colour for text: an underline (a diagnostic) cannot blank one.
---@param layers crease.line.Layer[]
---@return table[] marks the extmarks read
local function extmarks(buf, lnum, line, layers)
  local marks = marks_on(buf, lnum)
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
  return marks
end

--- What colours the buffer's text when it is open: "treesitter", or the
--- name of Vim's syntax for it, or "" where nothing does.
---@return string
local function by(buf)
  if treesitter_highlights(buf) then
    return "treesitter"
  end
  return vim.g.syntax_on and vim.bo[buf].syntax or ""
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
---@return table[] marks the extmarks read on the line
local function highlighted(buf, lnum, line, dim)
  local hl = {} ---@type table<integer, string> column (1-based) -> groups
  local layers = {} ---@type crease.line.Layer[]
  if not captures(buf, lnum, line, layers) then
    syntax(buf, lnum, line, hl)
  end
  local marks = extmarks(buf, lnum, line, layers)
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
  return chunks, hl, marks
end

M.highlighted, M.marks_on, M.same_marks, M.by = highlighted, marks_on, same_marks, by

return M
