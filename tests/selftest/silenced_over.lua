-- the same, with a silenced command of somebody's inside the first one
-- that fails after the callback has raised, and writes over what it left
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  vim.api.nvim_create_autocmd("WinClosed", {
    callback = function()
      error("raised as a window closed")
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    callback = function()
      vim.cmd("silent! 1foldclose")
    end,
  })
  vim.cmd("split")
  vim.cmd("silent! only")
  t.check("the command has run, and the last error is Vim's own", vim.v.errmsg:match("^E%d+") ~= nil, true)
end)
