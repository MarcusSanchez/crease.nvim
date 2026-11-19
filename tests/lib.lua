-- Shared scaffolding for the suites: a result log and PASS/FAIL checks.
local M = {}

---@class tests.Helpers
---@field log fun(s: string)
---@field check fun(name: string, got: any, want: any)

--- The result log at `path` and the checks that write to it.
---@return tests.Helpers
function M.open(path)
  local logf = assert(io.open(path, "w"))
  local t = {} ---@type tests.Helpers
  function t.log(s)
    logf:write(s, "\n")
    logf:flush()
  end
  function t.check(name, got, want)
    local pass = vim.deep_equal(got, want)
    local function show(v)
      return type(v) == "table" and vim.inspect(v, { newline = " ", indent = "" }) or tostring(v)
    end
    if pass and type(want) == "table" then
      t.log("PASS " .. name) -- equal tables: nothing to compare by eye
    else
      t.log(("%s %s: %s (want %s)"):format(pass and "PASS" or "FAIL", name, show(got), show(want)))
    end
  end
  return t
end

--- Run a suite: its checks go to the log tests/run.sh named, then DONE,
--- or the error that stopped it. Neovim quits either way.
---@param body fun(t: tests.Helpers)
function M.run(body)
  local t = M.open(assert(vim.env.CREASE_LOG, "CREASE_LOG is not set: run the suites through tests/run.sh"))
  local ok, err = pcall(body, t)
  t.log(ok and "DONE" or ("ERROR: " .. tostring(err)))
  vim.cmd("qall!")
end

return M
