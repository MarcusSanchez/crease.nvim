-- raises as Neovim quits. Its check has QUIT in its name: the runner asks
-- for a line that is that word and no more
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  t.check("a name that says QUIT", 1, 1)
  vim.api.nvim_create_autocmd("VimLeavePre", {
    callback = function()
      error("raised while leaving")
    end,
  })
end)
