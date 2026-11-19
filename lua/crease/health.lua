-- :checkhealth crease
local M = {}

function M.check()
  vim.health.start("crease.nvim")
  if vim.fn.has("nvim-0.11") == 1 then
    vim.health.ok("Neovim " .. tostring(vim.version()))
  else
    vim.health.error("Neovim 0.11 or newer is required")
  end
end

return M
