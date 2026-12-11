local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.suite({ server = "nosuchserver", dir = "go", file = "main.go" }, function(t)
  t.check("unreachable", 1, 1)
end)
