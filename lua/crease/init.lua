local M = {}

local config = require("crease.config")

--- Configure the plugin. Every option is optional; see |crease-options|.
---@param opts? table
function M.setup(opts)
  config.set(opts)
end

return M
