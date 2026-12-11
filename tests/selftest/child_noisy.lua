-- a child Neovim with an error in a callback, which shows nowhere but in
-- its own messages; the body never asks
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local child = lib.child()
  child.lua("vim.schedule(function() error('raised in the child') end) vim.wait(30, function() return false end)")
  t.check("one", 1, 1)
end)
