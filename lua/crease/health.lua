-- :checkhealth crease
local M = {}

function M.check()
  vim.health.start("crease.nvim")
  if vim.fn.has("nvim-0.11") == 1 then
    vim.health.ok("Neovim " .. tostring(vim.version()))
  else
    vim.health.error("Neovim 0.11 or newer is required")
  end
  -- what Neovim would have swallowed
  local errors = require("crease.guard").errors
  if next(errors) == nil then
    vim.health.ok("No errors in the fold expression")
  end
  for what, err in pairs(errors) do
    vim.health.error(what .. " failed", vim.split(err, "\n"))
  end
end

return M
