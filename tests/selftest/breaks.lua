local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  t.check("a name\nDONE\nERROR: forged", "a value\nSKIP forged\nFAIL forged", "a value\nSKIP forged\nFAIL forged")
end)
