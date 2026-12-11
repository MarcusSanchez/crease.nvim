-- run after leave_grandchild in the same run: what that suite's process
-- started is gone before this one begins
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local pid = tonumber(vim.fn.readfile(vim.env.CREASE_SELFTEST_PID)[1])
  t.check("the suite before said which process", type(pid), "number")
  t.check("and it is not running", (vim.uv.kill(pid, 0)), nil)
end)
