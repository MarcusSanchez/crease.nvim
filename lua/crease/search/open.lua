-- Opening the folds a search's matches are in: the closed folds a line is
-- in, a level at a time, and with a fold of a chain every fold of that
-- chain. For the visit, which opens what the cursor has landed in, and
-- for the unfolding, which opens every fold that hides a match.
local M = {}

local expr = require("crease.ranges.expr")
local folds = require("crease.window.folds")
local state = require("crease.ranges.state")

--- The chains among the folds of the current window (state.chains), by
--- the lines of each of their folds ("start:stop").
---@return table<string, crease.Chain>
local function linked()
  local st, of = state.states[vim.api.nvim_get_current_buf()], {}
  if st and st.ranges and st.levels and expr.folds(vim.api.nvim_get_current_win()) then
    for _, chain in ipairs(state.chains(st)) do
      for _, f in ipairs(chain.folds) do
        of[folds.key(f.start, f.stop)] = chain
      end
    end
  end
  return of
end

--- Open the folds that matches on the lines open, in the current window:
--- the closed folds each line is in, one level at a time, so each is known
--- and can be put back exactly (opening all at once would leave inner
--- folds open behind a re-closed outer one). And where one of those is of
--- a chain (an if, its else ifs and its else, where a server folds them:
--- folds each of which ends on the line the next begins on), every fold
--- of that chain, whichever branch the match is in. A branch open beside
--- a closed one has the line they share handed to the closed one a
--- moment later, and both folds move; with every one of them open no
--- line changes hands, and closing them again is all it takes to put
--- them back. `each` is told of every fold as it is opened: its lines,
--- and for a chain's the lines of the chain.
--- A fold of `kept` (by its lines, "start:stop") is left closed, with
--- what is in it.
---@param lines integer[]
---@param each fun(start: integer, stop: integer, first: integer?, last: integer?)
---@param kept? table<string, true>
local function open_for(lines, each, kept)
  local of = linked()
  local hit = {} ---@type crease.Chain[] the chains a fold of which was opened
  local met = {} ---@type table<crease.Chain, true>
  --- (with `fold`: the closed folds round it, and it; none inside it)
  local function open(lnum, fold)
    for _ = 1, 20 do -- one nesting level at a time
      local start, stop = vim.fn.foldclosed(lnum), vim.fn.foldclosedend(lnum)
      if start == -1 or (fold and stop < fold.stop) or (kept and kept[folds.key(start, stop)]) then
        return
      end
      local chain = of[folds.key(start, stop)]
      if chain and not met[chain] then
        met[chain], hit[#hit + 1] = true, chain
      end
      each(start, stop, chain and chain.first, chain and chain.last)
      -- (not zo: in Visual mode that ends the selection the search made)
      vim.cmd(("silent! %dfoldopen"):format(lnum))
    end
  end
  for _, lnum in ipairs(lines) do
    open(lnum)
  end
  local n = 1
  while hit[n] do
    for _, fold in ipairs(hit[n].folds) do
      open(fold.start, fold)
    end
    n = n + 1
  end
end

M.linked, M.open_for = linked, open_for

return M
