local M = {}

local config = require("crease.config")
local options = require("crease.options")
local ranges = require("crease.ranges")

--- Configure the plugin and switch it on. Every option is optional; see
--- |crease-options|.
---@param opts? table
function M.setup(opts)
  config.set(opts)
  options.apply()
  ranges.setup()
end

--- What 'foldexpr' calls: the fold level of line `lnum` (v:lnum if not
--- given) of the current buffer.
---@param lnum? integer
---@return string
function M.foldexpr(lnum)
  return ranges.foldexpr(lnum)
end

return M
