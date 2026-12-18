-- Searches and folds: a search's visit opens the fold it lands in only
-- while the cursor is in it (crease.search.visit), and while its matches
-- are highlighted every closed fold that hides one is open
-- (crease.search.unfold). What the rest of the plugin and its users ask of
-- either is asked here, and so are the cut of a pattern being typed and
-- what the command that lists a search's lines calls.
local M = {}

local matches = require("crease.search.matches")
local pattern = require("crease.search.pattern")
local unfold = require("crease.search.unfold")
local visit = require("crease.search.visit")

M.motion = visit.motion
M.visiting = unfold.visiting
M.matched = matches.matched
M.pattern = pattern.pattern

-- (the visit's setup sets the hook for the folds that count as closed to
-- this function of the unfolding's, where a visit or the unfolding is on.
-- It is given to the visit here: the unfolding asks for the visit, so the
-- visit cannot ask for it)
visit.visiting = unfold.visiting

function M.setup()
  local group = vim.api.nvim_create_augroup("crease_search", { clear = true })
  visit.setup(group, unfold.setup())
end

return M
