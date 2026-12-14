-- names the repository's own fixtures as the ones to run in, which the
-- runner never does: the library refuses them
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
vim.env.CREASE_FIXTURES = vim.env.CREASE_ROOT .. "/tests/fixtures"
lib.suite({}, function(t)
  t.check("unreachable", 1, 1)
end)
