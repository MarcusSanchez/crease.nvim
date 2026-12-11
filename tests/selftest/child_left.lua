-- a child Neovim the body never stops; says which process it is
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local child = lib.child()
  vim.fn.writefile({ tostring(child.lua("return vim.fn.getpid()")) }, vim.env.CREASE_SELFTEST_PID)
  t.check("one", 1, 1)
end)
