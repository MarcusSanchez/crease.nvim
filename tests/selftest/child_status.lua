-- a child Neovim that leaves with a status
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local child = lib.child()
  child.lua("vim.api.nvim_create_autocmd('VimLeave', { callback = function() os.exit(4) end })")
  t.check("one", 1, 1)
end)
