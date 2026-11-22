-- :checkhealth crease
local M = {}

function M.check()
  vim.health.start("crease.nvim")
  if vim.fn.has("nvim-0.11") == 1 then
    vim.health.ok("Neovim " .. tostring(vim.version()))
  else
    vim.health.error("Neovim 0.11 or newer is required")
  end
  if require("crease.config").configured then
    vim.health.ok("setup() has been called")
  else
    vim.health.warn("setup() has not been called: nothing folds the plugin's way", {
      'Call require("crease").setup() from your configuration.',
    })
  end
  -- what Neovim would have swallowed
  local guard = require("crease.guard")
  local errors = guard.errors
  if next(errors) == nil then
    vim.health.ok("No errors in the fold expression, the fold line or the folds kept")
  end
  for what, err in pairs(errors) do
    vim.health.error(
      ("%s failed (%d times since Neovim started); the first time:"):format(what, guard.counts[what]),
      vim.split(err, "\n")
    )
  end
end

return M
