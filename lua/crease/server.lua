-- The conversation with a buffer's language servers: asking each for its
-- folding ranges, taking what can be used of an answer, adding what
-- treesitter knows and the server leaves out, and making folds of it all.
local M = {}

--- How long a server that had no answer yet is given before it is asked
--- again, in milliseconds: the first time, the second, and so on. After
--- the last it is left alone until the text changes.
M.again = { 250, 500, 1000, 2000, 4000, 8000 }

local api = vim.api
local config = require("crease.config")
local languages = require("crease.languages")
local normalise = require("crease.normalise")
local rebuild = require("crease.rebuild")
local state = require("crease.state")
local states, relevel, typing = state.states, state.relevel, state.typing
local update = rebuild.update

--- The rows each capture of the query spans, 0-based and sorted; a node
--- ending at column 0 ends on the row before.
local function captured_rows(buf, parser, lang, query_text)
  local ok, query = pcall(vim.treesitter.query.parse, lang, query_text)
  if not ok then
    return {}
  end
  local out = {}
  for _, tree in ipairs(parser:trees()) do
    for _, node in query:iter_captures(tree:root(), buf) do
      local s, _, e, ecol = node:range()
      if ecol == 0 then
        e = e - 1
      end
      out[#out + 1] = { s = s, e = e }
    end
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
          to = ecol == 0 and e - 1 or e
        end
      end
      if from and to then
        out[#out + 1] = { s = from, e = to }
      end
    end
  end
  return out
end

--- The rows of each section the query's captures head: from a capture's
--- first row through the last row of what follows it beside it in the
--- tree, as far as the next capture (and not the comments over that one).
local function section_rows(buf, parser, lang, query_text)
  local ok, query = pcall(vim.treesitter.query.parse, lang, query_text)
  if not ok then
    return {}
  end
  local heads, order = {}, {} ---@type table<string, true>, TSNode[]
  for _, tree in ipairs(parser:trees()) do
    for _, node in query:iter_captures(tree:root(), buf) do
      heads[node:id()], order[#order + 1] = true, node
    end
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
      out[#out + 1] = { s = s, e = ecol == 0 and e - 1 or e }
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

--- A query for the language's comments, or false if it has none of the
--- names above: kept for each language.
local comment_queries = {} ---@type table<string, vim.treesitter.Query|false>
local function comment_query(lang)
  if comment_queries[lang] == nil then
    local known = {}
    for _, name in ipairs(comments) do
      if pcall(vim.treesitter.query.parse, lang, ("(%s) @e"):format(name)) then
        known[#known + 1] = ("(%s)"):format(name)
      end
    end
    local ok, query = pcall(vim.treesitter.query.parse, lang, ("[%s] @e"):format(table.concat(known, " ")))
    comment_queries[lang] = #known > 0 and ok and query or false
  end
  return comment_queries[lang]
end

--- The runs of lines that are comments whole, two lines or more, one
--- under the other with no line between and beginning in one column: a
--- comment of several lines, or several of one line each (`//`, `--`,
--- `#`). A comment after code on
--- its line is no part of a run, nor is a first line that says what runs
--- the file (`#!`).
local function comment_runs(buf, parser, lang)
  local query = comment_query(lang)
  if not query then
    return {}
  end
  local found = {}
  for _, tree in ipairs(parser:trees()) do
    for _, node in query:iter_captures(tree:root(), buf) do
      local s, scol, e, ecol = node:range()
      if ecol == 0 then
        e = e - 1
      end
      found[#found + 1] = { s = s, e = e, scol = scol, ecol = ecol }
    end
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
  local out = {}
  for _, r in ipairs(comment_runs(buf, parser, lang)) do
    out[#out + 1] = { startLine = r.s, endLine = r.e, kind = "comment", whole = true }
  end
  local own = spec or {}
  if own.nodes then
    for _, r in ipairs(captured_rows(buf, parser, lang, own.nodes)) do
      if r.e > r.s then
        out[#out + 1] = { startLine = r.s, endLine = r.e, whole = true } -- (a node ends on its closer)
      end
    end
  end
  if own.spans then
    for _, r in ipairs(spanned_rows(buf, parser, lang, own.spans)) do
      if r.e > r.s then
        out[#out + 1] = { startLine = r.s, endLine = r.e, whole = true }
      end
    end
  end
  if own.sections then
    for _, r in ipairs(section_rows(buf, parser, lang, own.sections)) do
      if r.e > r.s then
        out[#out + 1] = { startLine = r.s, endLine = r.e, whole = true }
      end
    end
  end
  if own.runs then
    local runs, run = {}, nil
    for _, r in ipairs(captured_rows(buf, parser, lang, own.runs.query)) do
      if run and r.s == run.e + 1 then
        run.e = r.e
      else
        run = { s = r.s, e = r.e }
        runs[#runs + 1] = run
      end
    end
    for _, r in ipairs(runs) do
      if r.e > r.s then
        out[#out + 1] = { startLine = r.s, endLine = r.e, kind = own.runs.kind, whole = true }
      end
    end
  end
  st.added = { tick = tick, lang = lang, spec = spec, ranges = out }
  return out
end

--- What a server sent, as far as it can be used: rows that are whole
--- numbers, starting inside the buffer. A range that runs past the last
--- line ends on it. (The normaliser drops a range that ends before it
--- starts, and trusts the rest of what it is given.)
---@param sent any
---@param count integer the buffer's lines
---@return lsp.FoldingRange[]
local function usable(sent, count)
  local out = {}
  for _, r in ipairs(type(sent) == "table" and sent or {}) do
    local s, e = type(r) == "table" and r.startLine, type(r) == "table" and r.endLine
    local rows = type(s) == "number" and type(e) == "number" and s % 1 == 0 and e % 1 == 0
    if rows and s >= 0 and s < count then
      out[#out + 1] = {
        startLine = s,
        endLine = math.min(e, count - 1),
        kind = type(r.kind) == "string" and r.kind or nil,
      }
    end
  end
  return out
end

--- The servers' answers as they stand, made into the buffer's folds.
local function apply(buf, st)
  local ids = vim.tbl_keys(st.answers)
  table.sort(ids)
  -- (a language whose regions fold a file by themselves is folded by them
  -- alone: what a server says of it is passed over, and the file folds
  -- one way whatever server is there)
  local alone = M.alone(buf)
  local ranges = {}
  for _, id in ipairs(alone and {} or ids) do
    vim.list_extend(ranges, st.answers[id])
  end
  -- (what treesitter adds, it adds to a server's folds)
  if #ranges > 0 or alone then
    -- (a run of comment lines is the server's where the server folds any
    -- of its lines as a comment: its way, and no second fold beside it)
    local theirs = {} ---@type table<integer, true> the rows the server folds as comments
    for _, r in ipairs(ranges) do
      if r.kind == "comment" then
        for row = r.startLine, r.endLine do
          theirs[row] = true
        end
      end
    end
    for _, r in ipairs(treesitter_ranges(buf, st)) do
      local folded = false
      if r.kind == "comment" then
        for row = r.startLine, r.endLine do
          folded = folded or theirs[row] == true
        end
      end
      if not folded then
        ranges[#ranges + 1] = r
      end
    end
  end
  local first = st.levels == nil
  if #ranges == 0 then
    -- nothing from any server (taplo answers so): treesitter's folds
    -- stay, or come back if a server had folded the buffer until now
    st.ranges, st.levels, st.moved, st.owners = nil, nil, nil, {}
    if not first then
      update(buf)
    end
    return
  end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local shown = {} ---@type table<string, crease.Range> the ranges there were, by their rows
  for _, r in ipairs(st.ranges or {}) do
    shown[r.s .. ":" .. r.e] = r
  end
  local joined = vim.tbl_filter(function(r)
    return r.joined
  end, st.ranges or {})
  st.ranges = normalise.shallow(normalise.normalize(ranges, lines, vim.bo[buf].filetype))
  -- (a fold made of a run of a chain's branches is kept while the answer
  -- still has that run: the toggle drops one no window holds closed)
  st.joins = false
  for _, j in ipairs(joined) do
    if state.run(st.ranges, j.s, j.e) then
      st.ranges[#st.ranges + 1], st.joins = j, true
    end
  end
  for _, r in ipairs(st.ranges) do
    local was = shown[r.s .. ":" .. r.e]
    r.fresh = (was == nil or was.fresh) and true or nil -- not there before, or not shown to Vim yet
    r.head, r.tail = lines[r.s + 1], lines[r.e + 1]
  end
  -- A first answer while someone types is kept, and moved with the lines,
  -- but folds nothing yet: Vim rebuilds no folds until the typing ends,
  -- and what is closed then is to be closed after.
  if not (first and typing()) then
    relevel(st)
  end
  update(buf, first and st or nil)
end

--- Ask a server for the buffer's folding ranges. Each server is asked and
--- heard by itself: one that is slow or fails holds nobody else up, and
--- what it said before stands until it says something new.
local function ask(buf, client, asked)
  local st = states[buf]
  if not st or not api.nvim_buf_is_loaded(buf) then
    return
  end
  local edits = st.edits
  local params = { textDocument = vim.lsp.util.make_text_document_params(buf) }
  client:request("textDocument/foldingRange", params, function(err, result)
    if states[buf] ~= st or not api.nvim_buf_is_valid(buf) then
      return
    elseif not vim.lsp.buf_is_attached(buf, client.id) then
      return -- taken off the buffer since it was asked
    elseif st.edits ~= edits then
      return -- the text has changed since: the change's own request answers for it
    end
    -- Not an answer yet: null (rust-analyzer says it of a file opened
    -- while it loads its workspace, and has the folds a moment later), or
    -- an error that says the server was busy with a change. It is asked
    -- again in a while, once for a text however many answers say so (a
    -- file just opened is asked about twice); one that goes on saying so
    -- is taken at its word.
    local wait = M.again[(asked or 0) + 1]
    local busy = err and (err.code == -32801 or err.code == -32802)
    if wait and (busy or (not err and result == nil)) then
      st.asking = st.asking or {}
      -- (a retry that waits for a text that is gone will ask nothing, and
      -- does not stand in for this one)
      if st.asking[client.id] ~= edits then
        st.asking[client.id] = edits
        vim.defer_fn(function()
          if st.asking[client.id] == edits then
            st.asking[client.id] = nil
          end
          if states[buf] == st and st.edits == edits and vim.lsp.buf_is_attached(buf, client.id) then
            ask(buf, client, (asked or 0) + 1)
          end
        end, wait)
      end
      return
    elseif err then
      return -- cancelled, broken, or busy for too long
    end
    st.answers[client.id] = usable(result, api.nvim_buf_line_count(buf)) -- (no ranges at all is an answer too)
    -- (in a buffer its own regions fold, the answer is kept and nothing is
    -- made of it: the regions are read by themselves, a moment after
    -- each change)
    if not st.tree then
      apply(buf, st)
    end
  end, buf)
end

local function supports(client, buf)
  return client:supports_method("textDocument/foldingRange", buf)
end

M.apply, M.ask, M.supports = apply, ask, supports

return M
