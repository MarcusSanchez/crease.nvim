-- What is held for each buffer a server folds: its folds as the server
-- gave them, normalised; who has each line two of them share; the fold
-- levels worked out from both.
local M = {}

local api = vim.api
local normalise = require("crease.normalise")

---@class crease.State
---@field ranges crease.Range[]? the server's ranges, normalised; neighbours may share a line. Among them the folds made of a run of a chain's branches (`joined`), for as long as one is closed
---@field joins boolean? whether a fold made of a run of branches is among the ranges
---@field owners table<integer, "start"|"end"> who gets a shared row: the range starting or the one ending there
---@field levels table<integer, { [1]: integer, [2]: string? }>? row -> level and ">" where a fold starts, from the resolved ranges
---@field moved true? lines have come or gone since the levels were worked out
---@field answers table<integer, lsp.FoldingRange[]> each server's last answer, by client id, as far as usable; moved with the lines since
---@field edits integer how many changes the text has seen: an answer asked for before the last one is for another text
---@field asking table<integer, integer>? by client id, the text (as `edits` counts them) a server is about to be asked about again
---@field added { tick: integer, lang: string, spec: table, ranges: lsp.FoldingRange[] }? what the syntax tree adds to the servers' folds, for the text it was read from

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

--- The folds Vim is to hold: every shared row dealt to one of the two
--- ranges that have it.
---@return crease.Range[]
local function resolved(st)
  return normalise.resolve(live(st), st.owners)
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
M.resolved = resolved

return M
