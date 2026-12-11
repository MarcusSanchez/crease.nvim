local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.suite({ dir = "go", file = "main.go" }, function(t)
  t.check("the next suite sees the original", vim.fn.readfile("main.go")[1], "package main")
end)
