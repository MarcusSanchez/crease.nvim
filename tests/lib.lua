-- Shared scaffolding for the suites: a result log, PASS/FAIL checks, and
-- for the server-backed suites a body that runs once a language server is
-- attached to a file of a fixture project.
local M = {}

---@class tests.Helpers
---@field log fun(s: string)
---@field check fun(name: string, got: any, want: any)
---@field checks integer how many checks have run
---@field wait fun(ms: integer) let that long pass, events being handled

--- The result log at `path` and the checks that write to it.
---@return tests.Helpers
function M.open(path)
  local logf = assert(io.open(path, "w"))
  local t = { checks = 0 } ---@type tests.Helpers
  function t.log(s)
    logf:write(s, "\n")
    logf:flush()
  end
  function t.check(name, got, want)
    t.checks = t.checks + 1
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
  function t.wait(ms)
    vim.wait(ms, function()
      return false
    end)
  end
  return t
end

--- What a suite's body throws to end the suite as skipped: nothing failed,
--- but nothing was tested either, and the runner says so.
---@param reason string
function M.skip(reason)
  error({ skip = reason }, 0)
end

--- Run a suite: its checks go to the log tests/run.sh named, then DONE,
--- or the error that stopped it (a suite that checked nothing has not
--- passed). Neovim quits either way.
---
--- The body runs once Neovim has started. A suite is loaded by a startup
--- command, which Neovim executes before VimEnter, with "vim_starting"
--- still set: not the editor anyone uses.
---@param body fun(t: tests.Helpers)
---@param deadline? integer ms before the suite is given up on (50000)
function M.run(body, deadline)
  local t = M.open(assert(vim.env.CREASE_LOG, "CREASE_LOG is not set: run the suites through tests/run.sh"))
  local function finish(line)
    t.log(line)
    -- every process this Neovim started ends with it: quitting shuts down
    -- the servers that are up, but one that never answered its first
    -- request is not among them and would outlive the run
    for _, pid in ipairs(vim.api.nvim_get_proc_children(vim.fn.getpid())) do
      pcall(vim.uv.kill, pid, "sigterm")
    end
    vim.cmd("qall!")
  end
  local function start()
    vim.defer_fn(function()
      finish(("ERROR: not finished after %d seconds"):format((deadline or 50000) / 1000))
    end, deadline or 50000)
    local ok, err = pcall(body, t)
    if not ok and type(err) == "table" and err.skip then
      t.log("SKIP " .. err.skip)
      ok = true
    elseif ok and t.checks == 0 then
      ok, err = false, "the suite ran no checks"
    end
    finish(ok and "DONE" or ("ERROR: " .. tostring(err)))
  end
  if vim.v.vim_did_enter == 1 then
    vim.schedule(start)
  else
    vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = vim.schedule_wrap(start) })
  end
end

---@class tests.Suite : tests.Helpers
---@field client vim.lsp.Client the server, attached to the current buffer
---@field request fun(method: string, params: table): any the server's answer

---@class tests.SuiteOpts
---@field server string the server's name in tests/bench.lua
---@field dir string the fixture project, under tests/fixtures
---@field file string the file to open, relative to the project
---@field timeout? integer ms to wait for the server to attach (30000)

--- Run a suite against a language server: the body runs with `file` open
--- in the runner's copy of the fixture project, the project as the working
--- directory and the server attached. A server that is not installed skips
--- the suite; one that is and does not attach fails it.
---@param opts tests.SuiteOpts
---@param body fun(t: tests.Suite)
function M.suite(opts, body)
  M.run(function(t)
    ---@cast t tests.Suite
    local fixtures = assert(vim.env.CREASE_FIXTURES, "CREASE_FIXTURES is not set: this suite needs tests/run.sh")
    local config =
      assert(vim.lsp.config[opts.server], opts.server .. " is not configured: this suite needs tests/bench.lua")
    local cmd = config.cmd[1]
    if vim.fn.executable(cmd) == 0 then
      M.skip(cmd .. " is not installed")
    end
    vim.cmd.cd(vim.fn.fnameescape(fixtures .. "/" .. opts.dir))
    vim.cmd.edit(vim.fn.fnameescape(opts.file))
    local function attached()
      return vim.lsp.get_clients({ bufnr = 0, name = opts.server })[1]
    end
    local timeout = opts.timeout or 30000
    vim.wait(timeout, function()
      return attached() ~= nil
    end, 50)
    t.client = attached()
      or error(("%s did not attach to %s within %d seconds"):format(cmd, opts.file, timeout / 1000), 0)
    function t.request(method, params)
      local res, err = t.client:request_sync(method, params, 10000, 0)
      if not res then
        error(("%s: no answer from %s (%s)"):format(method, cmd, tostring(err)), 0)
      elseif res.err then
        error(
          ("%s: %s answered error %s, %s"):format(method, cmd, tostring(res.err.code), tostring(res.err.message)),
          0
        )
      end
      return res.result
    end
    body(t)
  end, 150000)
end

return M
