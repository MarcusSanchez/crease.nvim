-- an error raised while the health check's report is waited for: the wait
-- is in silence, and what was raised is raised all the same
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  -- (the health check is run as it is; the wait that follows it raises)
  local cmd, wait = vim.cmd, vim.wait
  vim.cmd = setmetatable({}, {
    __index = cmd,
    __call = function(_, command)
      cmd(command)
      if command == "checkhealth crease" then
        vim.cmd = cmd
        vim.wait = function()
          vim.wait = wait
          error("raised while the report is waited for", 0)
        end
      end
    end,
  })
  lib.health()
  t.check("one", 1, 1)
end)
