-- an error notified by something else as the health check's report is
-- made: said all the same, as a warning is. (Where the report is whole
-- when its command returns, Neovim says the notice itself a moment after;
-- where it is waited for, the library says it when the wait is over.)
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  vim.schedule(function()
    vim.notify("an error said as the report is made", vim.log.levels.ERROR)
  end)
  lib.health()
  t.check("one", 1, 1)
end)
