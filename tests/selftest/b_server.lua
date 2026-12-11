-- gopls as tests/selftest.sh arranges it: absent, or a program that
-- starts and never speaks
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.suite({ server = "gopls", dir = "go", file = "main.go", timeout = 1000 }, function(t)
  t.check("unreachable", 1, 1)
end)
