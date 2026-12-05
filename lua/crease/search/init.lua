-- Searches and folds: a search opens a fold only while the cursor is in
-- it (crease.search.visit), and while its matches are highlighted every
-- closed fold that hides one is open (crease.search.unfold). What the
-- rest of the plugin and its users ask of either is asked here, and so
-- are the cut of a pattern being typed and what the command that lists
-- a search's lines calls.
local M = {}

local matches = require("crease.search.matches")
local pattern = require("crease.search.pattern")
local unfold = require("crease.search.unfold")
local visit = require("crease.search.visit")

M.motion = visit.motion
M.visiting = unfold.visiting
M.matched = matches.matched
M.pattern = pattern.pattern

-- (the visit's setup hands on the folds that count as closed, which the
-- unfolding knows of)
visit.visiting = unfold.visiting

function M.setup()
  local group = vim.api.nvim_create_augroup("crease_search", { clear = true })
  visit.setup(group, unfold.setup())
end

return M
