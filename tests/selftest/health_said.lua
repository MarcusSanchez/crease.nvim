-- a notice from something else while the health check's report is made:
-- it is waited for in silence, and the notice is said all the same
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  vim.schedule(function()
    vim.notify("said while the report is made", vim.log.levels.WARN)
  end)
  lib.health()
  t.check("one", 1, 1)
end)
