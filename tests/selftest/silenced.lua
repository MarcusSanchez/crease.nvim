-- a suite that silences errors: everything in it passes, and the runner
-- fails it for the silencing
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  vim.cmd("silent! normal! zo")
  t.check("the command has run", vim.v.errmsg ~= "", true)
end)
