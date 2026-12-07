local M = {}

-- An older Neovim lacks what the plugin stands on. None of it is loaded
-- there: setup() says so, and nothing is set up.
if vim.fn.has("nvim-0.11") == 0 then
  function M.setup()
    vim.notify("crease.nvim needs Neovim 0.11 or newer: nothing is set up", vim.log.levels.ERROR)
  end
  return M
end

local caret = require("crease.caret")
local config = require("crease.config")
local flash = require("crease.integrations.flash")
local guard = require("crease.guard")
local keys = require("crease.keys")
local line = require("crease.line")
local options = require("crease.window.options")
local persist = require("crease.persist")
local ranges = require("crease.ranges")
local search = require("crease.search")
local signs = require("crease.signs")

--- Configure the plugin and switch it on. Every option is optional; see
--- |crease-options|.
---@param opts? table
function M.setup(opts)
  config.set(opts)
  options.setup()
  ranges.setup()
  persist.setup()
  line.setup()
  caret.setup()
  search.setup()
  keys.setup()
  -- (after line.setup(): a handler of the signs' leans on the fold line's running first)
  signs.setup()
  flash.setup()
end

--- What 'foldexpr' calls: the fold level of line `lnum` (v:lnum if not
--- given) of the current buffer.
---@param lnum? integer
---@return string
function M.foldexpr(lnum)
  return ranges.foldexpr(lnum)
end

--- What 'foldtext' calls: the fold line of the closed fold being drawn
--- (v:foldstart to v:foldend), as chunks of text and highlight group. An
--- error in here would be swallowed by Neovim like one in the fold
--- expression: it is kept for :checkhealth, said once, and the fold is
--- drawn as Vim would draw it.
---@return string[][]|string
function M.foldtext()
  local ok, drawn = guard.try("the fold line", line.text)
  if ok then
    return drawn
  end
  return vim.fn.foldtext()
end

return M
