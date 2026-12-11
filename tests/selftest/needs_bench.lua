local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.suite({}, function(t)
  t.check("unreachable", 1, 1)
end)
