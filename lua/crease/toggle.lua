-- Folds made and commanded: what the rest of the plugin asks of the
-- making of a fold (crease.fold.make), of the fold commands a key is
-- mapped to (crease.fold.commands) and of what is put right after a
-- fold command of Vim's own (crease.fold.settle) is asked here.
local M = {}

local commands = require("crease.fold.commands")
local making = require("crease.fold.make")
local settling = require("crease.fold.settle")

M.fold = making.fold
M.toggle, M.close = commands.toggle, commands.close
M.toggle_all, M.close_all = commands.toggle_all, commands.close_all
M.read, M.settle = settling.read, settling.settle
M.leftover, M.left = settling.leftover, settling.left

return M
