-- What is held for each buffer folded by region (a server's, or its own
-- where they fold it alone): its folds as they were given, normalised;
-- who has each line two of them share; the fold levels worked out from
-- both.
local M = {}

local api = vim.api
local normalise = require("crease.ranges.normalise")

---@class crease.State
---@field ranges crease.Range[]? the server's ranges, normalised; neighbours may share a line. Among them the folds made of a run of a chain's branches (`joined`), for as long as one is closed
---@field joins boolean? whether a fold made of a run of branches is among the ranges
---@field tree true? the buffer is in a language whose regions, read from its syntax tree, fold it by themselves: they are read again after a change
---@field unshown true? those regions were read before a window showed the buffer the plugin's way: their first rebuild is owed
---@field waiting true? a reading of those regions is due, a moment after the last change
---@field owners table<integer, "start"|"end"> who gets a shared row: the range starting or the one ending there
---@field levels table<integer, { [1]: integer, [2]: string? }>? row -> level and ">" where a fold starts, from the resolved ranges
---@field moved true? lines have come or gone since the levels were worked out
---@field answers table<integer, lsp.FoldingRange[]> each server's last answer, by client id, as far as usable; moved with the lines since
---@field edits integer how many changes the text has seen: an answer asked for before the last one is for another text
---@field asking table<integer, integer>? by client id, the text (as `edits` counts them) a server is about to be asked about again
---@field added { tick: integer, lang: string, spec: crease.Supplement?, ranges: lsp.FoldingRange[] }? what the syntax tree adds to the servers' folds, for the text it was read from

local states = {} ---@type table<integer, crease.State>

--- The ranges that are folds as things stand. A fold made of a run of a
--- chain's branches (the first two of three, closed as one) begins
--- outside the range of the chain's last branches and ends inside it,
--- and Vim holds no two folds that cross: while the one is there, the
--- other is none.
---@return crease.Range[]
local function live(st)
  local joined = {}
  for _, r in ipairs(st.ranges) do
    joined[#joined + 1] = r.joined and r or nil
  end
  if #joined == 0 then
    return st.ranges
  end
  return vim.tbl_filter(function(r)
    for _, j in ipairs(joined) do
      if (r.s > j.s and r.s < j.e and r.e > j.e) or (r.s < j.s and r.e > j.s and r.e < j.e) then
        return false
      end
    end
    return true
  end, st.ranges)
end

--- Whether the rows s..e are a run of ranges each of which ends on the
--- line the next begins on: some branches of a chain, one after another.
--- A fold may be made of such a run (crease.fold.make makes it).
---@param ranges crease.Range[]
local function run(ranges, s, e)
  for _, x in ipairs(ranges) do
    if x.s == s and not x.joined and x.e < e and x.e > x.s then
      for _, y in ipairs(ranges) do
        if y.s == x.e and not y.joined and y.e > y.s and (y.e == e or run(ranges, y.s, e)) then
          return true
        end
      end
    end
  end
  return false
end

--- The folds Vim is to hold: every shared row dealt to one of the two
--- ranges that have it.
---@return crease.Range[]
local function resolved(st)
  return normalise.resolve(live(st), st.owners)
end

---@class crease.Chain the folds that share lines with one another, each with the next
---@field first integer the lines they span, 1-based
---@field last integer
---@field folds { start: integer, stop: integer }[] as Vim holds them

--- The chains among the buffer's folds: each set of ranges one of which
--- ends on the line another begins on (an if, its else ifs and its
--- else; the two folded together, where a fold was made of them).
---@return crease.Chain[]
local function chains(st)
  local ranges, dealt = live(st), {}
  normalise.resolve(ranges, st.owners, dealt)
  local from = {} ---@type table<integer, crease.Range[]> the ranges that begin on a row
  for _, r in ipairs(ranges) do
    if r.e > r.s then
      from[r.s] = from[r.s] or {}
      table.insert(from[r.s], r)
    end
  end
  -- each range that shares a line is led to one range of its chain
  local of = {} ---@type table<crease.Range, crease.Range>
  local function head(r)
    while of[r] ~= r do
      of[r] = of[of[r]]
      r = of[r]
    end
    return r
  end
  for _, r in ipairs(ranges) do
    for _, after in ipairs(r.e > r.s and from[r.e] or {}) do
      of[r], of[after] = of[r] or r, of[after] or after
      of[head(r)] = head(after)
    end
  end
  local out, by = {}, {} ---@type crease.Chain[], table<crease.Range, crease.Chain>
  for _, r in ipairs(ranges) do
    if of[r] then
      local chain = by[head(r)]
      if not chain then
        chain = { first = r.s + 1, last = r.e + 1, folds = {} }
        by[head(r)], out[#out + 1] = chain, chain
      end
      chain.first, chain.last = math.min(chain.first, r.s + 1), math.max(chain.last, r.e + 1)
      if dealt[r] then
        chain.folds[#chain.folds + 1] = { start = dealt[r].s + 1, stop = dealt[r].e + 1 }
      end
    end
  end
  return out
end

local function relevel(st)
  st.levels, st.moved = normalise.levels(resolved(st)), nil
end

--- The buffer's state, 0 meaning the current buffer.
local function state_of(buf)
  if not buf or buf == 0 then
    buf = api.nvim_get_current_buf()
  end
  return states[buf]
end

--- Vim rebuilds no folds in Insert or Replace mode, in any window.
local function typing()
  return api.nvim_get_mode().mode:match("^[iR]") ~= nil
end

M.states, M.of, M.relevel, M.typing = states, state_of, relevel, typing
M.resolved, M.run, M.chains = resolved, run, chains

return M
