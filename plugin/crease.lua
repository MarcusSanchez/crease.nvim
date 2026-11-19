-- Nothing happens here: the plugin starts in require("crease").setup().
if vim.g.loaded_crease then
  return
end
vim.g.loaded_crease = true

if vim.fn.has("nvim-0.11") == 0 then
  vim.notify("crease.nvim needs Neovim 0.11 or newer", vim.log.levels.ERROR)
end
