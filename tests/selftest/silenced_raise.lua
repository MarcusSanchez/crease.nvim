-- an error raised by a callback while a silenced command runs: Neovim
-- says nothing of it anywhere, and the suite fails all the same
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  vim.api.nvim_create_autocmd("WinClosed", {
    callback = function()
      error("raised as a window closed")
    end,
  })
  vim.cmd("split")
  vim.cmd("silent! only")
  t.check("the command has run", #vim.api.nvim_list_wins(), 1)
end)
