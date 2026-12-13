-- What a buffer's syntax tree adds to its servers' folds: the regions a
-- language's queries capture (crease.languages), runs of comment lines,
-- and whether those regions fold a file of the language by themselves.
-- Read once for a text, and kept on the buffer's state.
local M = {}

local api = vim.api
local config = require("crease.config")
local languages = require("crease.languages")

--- The row a node ends on, from the row and the column its range ends
--- at (both from 0): a node that ends at column 0 ends on the row before.
---@param e integer
---@param ecol integer
---@return integer
local function last_row(e, ecol)
  return ecol == 0 and e - 1 or e
end

--- The rows each node spans, 0-based and sorted.
---@param nodes TSNode[]
local function rows_of(nodes)
  local out = {}
  for _, node in ipairs(nodes) do
    local s, _, e, ecol = node:range()
    out[#out + 1] = { s = s, e = last_row(e, ecol) }
  end
  table.sort(out, function(a, b)
    return a.s < b.s
  end)
  return out
end

--- The rows each match of the query spans, from the first row of what it
--- captures as `@from` to the last of what it captures as `@to`.
local function spanned_rows(buf, parser, lang, query_text)
  local ok, query = pcall(vim.treesitter.query.parse, lang, query_text)
  if not ok then
    return {}
  end
  local out = {}
  for _, tree in ipairs(parser:trees()) do
    for _, match in query:iter_matches(tree:root(), buf, 0, -1, { all = true }) do
      local from, to
      for id, nodes in pairs(match) do
        local node = type(nodes) == "table" and nodes[1] or nodes
        if query.captures[id] == "from" then
          from = node:range()
        elseif query.captures[id] == "to" then
          local _, _, e, ecol = node:range()
          to = last_row(e, ecol)
        end
      end
      if from and to then
        out[#out + 1] = { s = from, e = to }
      end
    end
  end
  return out
end

--- The rows of each section the nodes head: from a head's first row
--- through the last row of what follows it beside it in the tree, as far
--- as the next head (and not the comments over that one).
---@param order TSNode[] the heads, as they stand in the text
local function section_rows(order)
  local heads = {} ---@type table<string, true>
  for _, node in ipairs(order) do
    heads[node:id()] = true
  end
  local out = {}
  for _, head in ipairs(order) do
    local s, last, code = head:range(), nil, nil
    local after = head:next_named_sibling()
    while after and not heads[after:id()] do
      last = after
      code = after:type():find("comment") and code or after
      after = after:next_named_sibling()
    end
    -- (comments right over the next head are that head's: the section
    -- ends on what stands before them)
    last = after and code or last
    if last then
      local _, _, e, ecol = last:range()
      out[#out + 1] = { s = s, e = last_row(e, ecol) }
    end
  end
  return out
end

--- What a comment is called in a syntax tree: each language has some of
--- these and not the others.
local comments = {
  "comment",
  "line_comment",
  "block_comment",
  "multiline_comment",
  "doc_comment",
  "documentation_comment",
}

--- The text of a query for the language's comments, or false if it has
--- none of the names above: kept for each language.
local comment_texts = {} ---@type table<string, string|false>
local function comment_text(lang)
  if comment_texts[lang] == nil then
    local known = {}
    for _, name in ipairs(comments) do
      if pcall(vim.treesitter.query.parse, lang, ("(%s) @e"):format(name)) then
        known[#known + 1] = ("(%s)"):format(name)
      end
    end
    comment_texts[lang] = #known > 0 and ("[%s] @e"):format(table.concat(known, " ")) or false
  end
  return comment_texts[lang]
end

--- The runs of lines that are comments whole, two lines or more, one
--- under the other with no line between and beginning in one column: a
--- comment of several lines, or several of one line each (`//`, `--`,
--- `#`). A comment after code on
--- its line is no part of a run, nor is a first line that says what runs
--- the file (`#!`).
---@param nodes TSNode[] the tree's comments
local function comment_runs(buf, nodes)
  local found = {}
  for _, node in ipairs(nodes) do
    local s, scol, e, ecol = node:range()
    found[#found + 1] = { s = s, e = last_row(e, ecol), scol = scol, ecol = ecol }
  end
  table.sort(found, function(a, b)
    return a.s < b.s or (a.s == b.s and a.scol < b.scol)
  end)
  local lines = #found > 0 and api.nvim_buf_get_lines(buf, 0, -1, false) or {}
  local runs, run = {}, nil
  for _, c in ipairs(found) do
    local first = lines[c.s + 1] or ""
    local last = c.ecol == 0 and "" or (lines[c.e + 1] or ""):sub(c.ecol + 1)
    local whole = first:sub(1, c.scol):match("^%s*$") and last:match("^%s*$")
    if whole and not (c.s == 0 and first:sub(1, 2) == "#!") then
      -- (one under the other: beginning in the same column. A deeper
      -- comment may end a block that the one under it stands outside.)
      if run and c.s == run.e + 1 and c.scol == run.scol then
        run.e = c.e
      elseif not (run and c.s <= run.e) then -- (not a comment inside the one before)
        run = { s = c.s, e = c.e, scol = c.scol }
        runs[#runs + 1] = run
      end
    end
  end
  return vim.tbl_filter(function(r)
    return r.e > r.s
  end, runs)
end

--- What one walk of a tree reads, in the order it is added: a
--- language's comments, and what its `nodes`, `sections` and `runs`
--- capture. (Its `spans` are read from whole matches, which a walk by
--- captures does not hand out whole: they are read by a walk of their
--- own.)
local kinds = { "comments", "nodes", "sections", "runs" }

--- How many patterns a query's text holds; none where it is no query of
--- the language's by itself. (A query says of its patterns only which
--- predicates each has, by its number: so a pattern with one is put
--- after them, and its number read. By itself first: a text that ends
--- where a pattern should follow is a query once one follows.) Kept for
--- a language and a text.
local counts = {} ---@type table<string, integer|false>
---@return integer?
local function patterns_in(lang, text)
  local name = lang .. "\0" .. text
  if counts[name] == nil then
    local alone = pcall(vim.treesitter.query.parse, lang, text)
    local ok, query = pcall(vim.treesitter.query.parse, lang, text .. '\n((_) @crease (#eq? @crease ""))')
    local last = 0
    for pattern in pairs(alone and ok and query.info.patterns or {}) do
      last = math.max(last, pattern)
    end
    counts[name] = alone and ok and last - 1 or false
  end
  return counts[name] or nil
end

--- The queries that are read with, by language and text: Neovim keeps a
--- query for its text only as long as somebody holds it.
local held = {} ---@type table<string, vim.treesitter.Query>

--- One query of all that a walk reads from a tree of the language: every
--- pattern of each text, one text after another, and by a pattern's
--- number which of `kinds` it is of. A text that is no query of the
--- language's by itself is left out, as it finds nothing by itself. None
--- where nothing is to be read.
---@param spec table the language's supplement, or an empty table
---@return vim.treesitter.Query?, string[]?
local function reading(lang, spec)
  local texts = {
    comments = comment_text(lang) or nil,
    nodes = spec.nodes,
    sections = spec.sections,
    runs = spec.runs and spec.runs.query,
  }
  local all, of = {}, {}
  for _, kind in ipairs(kinds) do
    local count = texts[kind] and patterns_in(lang, texts[kind]) or 0
    if count > 0 then
      all[#all + 1] = texts[kind]
      for _ = 1, count do
        of[#of + 1] = kind
      end
    end
  end
  local text = table.concat(all, "\n")
  local ok, query = pcall(vim.treesitter.query.parse, lang, text)
  if #all > 0 and ok then
    held[lang .. "\0" .. text] = query
    return query, of
  end
end

--- How many matches a walk may have under way at once. With every
--- pattern in one query they share what each query had to itself, and a
--- match that waits for its node's end while many others are found is
--- dropped where the room runs out.
local room = 65535

--- The nodes one walk of the buffer's trees captures for the language,
--- by their kind, each kind in the order its nodes stand in the text.
--- (One walk for all of them: a walk costs by the tree's size, whatever
--- it is to find.)
---@param spec table the language's supplement, or an empty table
---@return table<string, TSNode[]>
local function walk(buf, parser, lang, spec)
  local found = { comments = {}, nodes = {}, sections = {}, runs = {} }
  local query, of = reading(lang, spec)
  for _, tree in ipairs(query and of and parser:trees() or {}) do
    for _, node, _, match in query:iter_captures(tree:root(), buf, nil, nil, { match_limit = room }) do
      local _, pattern = match:info()
      local nodes = found[of[pattern]]
      nodes[#nodes + 1] = node
    end
  end
  return found
end

--- Whether the buffer is in a language whose regions, read from its
--- syntax tree, fold it by themselves: no server's ranges with them.
function M.alone(buf)
  if not config.options.sources.treesitter then
    return false
  end
  -- (asked of the language by its name first: no parser is made for a
  -- buffer only to learn that its language is none of these)
  local filetype = vim.bo[buf].filetype
  local lang = filetype ~= "" and vim.treesitter.language.get_lang(filetype) or nil
  local spec = languages.supplement(lang, filetype)
  if not (spec ~= nil and spec.alone == true) then
    return false
  end
  local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
  return ok and parser ~= nil
end

--- Add to `out` each of `rows` that is more than one line, as a range
--- that is whole: it is not grown. (A node ends on its closer as it
--- is, and a run of lines has none.)
---@param out lsp.FoldingRange[]
---@param rows { s: integer, e: integer }[]
---@param kind? string the fold kind they are given, if any
local function add_whole(out, rows, kind)
  for _, r in ipairs(rows) do
    if r.e > r.s then
      out[#out + 1] = { startLine = r.s, endLine = r.e, kind = kind, whole = true }
    end
  end
end

--- What the buffer's syntax tree adds to its servers' folds, as ranges
--- that run through their closers: read once for a text.
---@param st crease.State the buffer's: what is read is kept on it
local function treesitter_ranges(buf, st)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
  if not ok or not parser then
    return {}
  end
  local lang = parser:lang()
  local spec, off = languages.supplement(lang, vim.bo[buf].filetype)
  if off then
    return {}
  end
  -- (what a tree adds follows from the text, the language whose tree it
  -- is and that language's queries: it is read once for a text, however
  -- many answers come for it. A file just opened is answered for twice,
  -- and every server by itself.)
  local tick, had = api.nvim_buf_get_changedtick(buf), st.added
  if had and had.tick == tick and had.lang == lang and had.spec == spec then
    return had.ranges
  end
  -- (the comments are the language's own tree's: where nothing else is
  -- asked of it, the languages inside it are left unparsed)
  parser:parse(spec ~= nil)
  local own = spec or {}
  local found = walk(buf, parser, lang, own)
  local out = {}
  add_whole(out, comment_runs(buf, found.comments), "comment")
  add_whole(out, rows_of(found.nodes))
  if own.spans then
    add_whole(out, spanned_rows(buf, parser, lang, own.spans))
  end
  add_whole(out, section_rows(found.sections))
  if own.runs then
    local runs, run = {}, nil
    for _, r in ipairs(rows_of(found.runs)) do
      if run and r.s == run.e + 1 then
        run.e = r.e
      else
        run = { s = r.s, e = r.e }
        runs[#runs + 1] = run
      end
    end
    add_whole(out, runs, own.runs.kind)
  end
  st.added = { tick = tick, lang = lang, spec = spec, ranges = out }
  return out
end

M.treesitter_ranges = treesitter_ranges

return M
