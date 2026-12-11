-- the same in a child Neovim
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local child = lib.child({
    init = [[
      vim.api.nvim_create_autocmd("WinClosed", {
        callback = function()
          error("raised as a window closed")
        end,
      })
    ]],
  })
  child.lua("vim.cmd('split') vim.cmd('silent only')")
  t.check("the command has run", child.lua("return #vim.api.nvim_list_wins()"), 1)
end)
