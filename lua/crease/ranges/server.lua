-- The conversation with a buffer's language servers: asking each for its
-- folding ranges, taking what can be used of an answer, adding what
-- treesitter knows and the server leaves out, and making folds of it all.
local M = {}

--- How long a server that had no answer yet is given before it is asked
--- again, in milliseconds: the first time, the second, and so on. After
--- the last it is left alone until the text changes.
M.again = { 250, 500, 1000, 2000, 4000, 8000 }

local api = vim.api
local guard = require("crease.guard")
local levels = require("crease.ranges.levels")
local normalise = require("crease.ranges.normalise")
local rebuild = require("crease.ranges.rebuild")
local regions = require("crease.ranges.regions")
local state = require("crease.ranges.state")
local states, relevel, typing = state.states, state.relevel, state.typing
local update = rebuild.update
local treesitter_ranges = regions.treesitter_ranges

-- (handed out here for the health check; `apply` asks for it by this
-- table too)
M.alone = regions.alone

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

--- What treesitter adds, put into `ranges`: beside the servers' folds,
--- or alone where a language's regions fold it by themselves. A run of
--- comment lines is a server's where a server folds any of its lines as
--- a comment: its way, and no second fold beside it.
---@param ranges lsp.FoldingRange[] the servers' (none where the regions fold alone), added to in place
local function add_treesitter(buf, st, ranges)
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
    add_treesitter(buf, st, ranges)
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
    shown[levels.key(r.s, r.e)] = r
  end
  local joined = vim.tbl_filter(function(r)
    return r.joined
  end, st.ranges or {})
  st.ranges = normalise.shallow(normalise.normalise(ranges, lines, vim.bo[buf].filetype))
  -- (a fold made of a run of a chain's branches is kept while the answer
  -- still has that run: one no window holds closed is dropped where a
  -- fold is next made, crease.fold.make)
  st.joins = false
  for _, j in ipairs(joined) do
    if state.run(st.ranges, j.s, j.e) then
      st.ranges[#st.ranges + 1], st.joins = j, true
    end
  end
  for _, r in ipairs(st.ranges) do
    local was = shown[levels.key(r.s, r.e)]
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
  local answered = guard.wrap("a server's answer", function(err, result)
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
        local asked_again = guard.wrap("a server asked again after it was busy", function()
          if st.asking[client.id] == edits then
            st.asking[client.id] = nil
          end
          if states[buf] == st and st.edits == edits and vim.lsp.buf_is_attached(buf, client.id) then
            ask(buf, client, (asked or 0) + 1)
          end
        end)
        vim.defer_fn(asked_again, wait)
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
  end)
  client:request("textDocument/foldingRange", params, answered, buf)
end

local function supports(client, buf)
  return client:supports_method("textDocument/foldingRange", buf)
end

M.apply, M.ask, M.supports = apply, ask, supports

return M
