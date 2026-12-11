-- a plain silent hides what a command says and no error: one raised by
-- a callback while the command runs stops the suite
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  vim.api.nvim_create_autocmd("WinClosed", {
    callback = function()
      error("raised as a window closed")
    end,
  })
  vim.cmd("split")
  vim.cmd("silent only")
  t.check("the command has run", #vim.api.nvim_list_wins(), 1)
end)
