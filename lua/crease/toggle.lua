-- Folds made and commanded. The rest of the plugin asks here for the
-- making of a fold (crease.fold.make), for the fold commands a key is
-- mapped to (crease.fold.commands), and for what is put right after a
-- fold command of Vim's own (crease.fold.settle).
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
