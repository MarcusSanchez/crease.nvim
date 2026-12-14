-- a warning notified while the health check itself runs: said all the
-- same, though the check runs in silence
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  -- (the health check is run as it is, and something notifies before its
  -- command has returned)
  local cmd = vim.cmd
  vim.cmd = setmetatable({}, {
    __index = cmd,
    __call = function(_, command)
      cmd(command)
      if command == "checkhealth crease" then
        vim.cmd = cmd
        vim.notify("said while the checks run", vim.log.levels.WARN)
      end
    end,
  })
  lib.health()
  t.check("one", 1, 1)
end)
