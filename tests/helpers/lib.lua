-- Shared scaffolding for the suites: a result log, PASS/FAIL checks, and
-- for the suites that run in the bench (tests/bench.lua) a body that runs
-- in a fixture project, once its language server is attached if it names
-- one.
local M = {}

---@class tests.Helpers
---@field log fun(s: string)
---@field check fun(name: string, got: any, want: any)
---@field checks integer how many checks have run
---@field skips integer how many times something was skipped
---@field skip fun(reason: string) say that part of the suite cannot run here, and go on
---@field wait fun(ms: integer) let that long pass, events being handled

--- The result log at `path` and the checks that write to it.
---@return tests.Helpers
function M.open(path)
  local logf = assert(io.open(path, "w"))
  local t = { checks = 0, skips = 0 } ---@type tests.Helpers
  -- one line each: the runner reads the log by what a line starts with, so
  -- a line break in a name or a value must not start a line of its own
  function t.log(s)
    logf:write((s:gsub("\n", "\\n")), "\n")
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
  function t.skip(reason)
    t.skips = t.skips + 1
    t.log("SKIP " .. reason)
  end
  function t.wait(ms)
    vim.wait(ms, function()
      return false
    end)
  end
  return t
end

---@class tests.ChildOpts
---@field init? string Lua source for its init.lua; the plugin is on its runtimepath already
---@field args? string[] the rest of its command line: the files to open
---@field cwd? string its working directory
---@field by_itself? boolean the plugin's script is read in it, as in anyone's Neovim: the plugin starts by itself there

---@class tests.Child
---@field lua fun(code: string, ...): any run Lua in it, with the arguments as `...`; what the code returns
---@field messages fun(): string what it has to say for itself: `:messages`
---@field typed fun(keys: string) type keys into it; it returns when they have been run
---@field forget fun(errors?: string[]) forget what it has said so far; a line that reads as an error and matches none of `errors` is raised
---@field stop fun(failing?: table<string, string>): integer quit it; its exit status. `failing`: what the plugin in it is expected to catch an error in as it leaves, each with a piece of the error's text

local children = {} ---@type tests.Child[]

--- A second Neovim, started the way someone starts theirs: `init` is its
--- init.lua, read before the files named in `args`, which are read before
--- VimEnter. A suite's own Neovim has started long before its body runs;
--- what a plugin does during startup can only be seen in this one.
---
--- It is not quite a Neovim in a terminal: no screen is attached (nothing
--- is drawn, 80 columns by 24 lines, UIEnter never fires), it keeps no
--- shada file and no swap files, and `$NVIM` names the suite's Neovim.
---
--- It runs until `stop()`, or the end of the suite. Like the suite's own
--- Neovim it has to be silent and leave cleanly, or the suite fails: an
--- error in a callback there shows in its `:messages` and nowhere else.
---@param opts? tests.ChildOpts
---@return tests.Child
function M.child(opts)
  opts = opts or {}
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h") .. "/child" .. (#children + 1)
  vim.fn.mkdir(dir, "p")
  local init = dir .. "/init.lua"
  -- before the init it was given: the plugin on its runtimepath, and no
  -- swap files (a suite and its children open the same files)
  local before = ('vim.o.runtimepath = %q .. "," .. vim.o.runtimepath\nvim.o.swapfile = false'):format(
    (vim.env.CREASE_ROOT:gsub(",", "\\,"))
  )
  -- and the plugin kept from starting by itself, unless that is what the
  -- child is for: a suite starts it when it means to, by setup()
  if not opts.by_itself then
    before = before .. "\nvim.g.loaded_crease = true"
  end
  vim.fn.writefile(vim.split(before .. "\n" .. (opts.init or ""), "\n"), init)
  local cmd = { vim.v.progpath, "--clean", "--embed", "--headless", "-u", init }
  vim.list_extend(cmd, opts.args or {})
  local printed = {}
  local job = vim.fn.jobstart(cmd, {
    rpc = true,
    cwd = opts.cwd,
    on_stderr = function(_, data)
      printed[#printed + 1] = table.concat(data, "\n")
    end,
  })
  assert(job > 0, "could not start a child Neovim")
  -- it answers while it is still starting, if its init waits for something
  vim.wait(10000, function()
    return vim.rpcrequest(job, "nvim_get_vvar", "vim_did_enter") == 1
  end, 10)
  -- A file that a session given on the command line reads is announced,
  -- and Neovim 0.11 keeps that among the messages: it is no word of the
  -- child's own. (Anything else said while it started stays, and counts.)
  if opts.args then
    -- (read and set aside in one go in the child: nothing it says between
    -- the two is lost)
    vim.rpcrequest(
      job,
      "nvim_exec_lua",
      [[
        local startup = vim.trim(vim.api.nvim_exec2("messages", { output = true }).output)
        local files_only = startup ~= ""
        for _, line in ipairs(vim.split(startup, "\n")) do
          files_only = files_only and line:match('^".*" %d+L, %d+B$') ~= nil
        end
        if files_only then
          vim.cmd("messages clear")
        end
      ]],
      {}
    )
  end

  local child, status = {}, nil ---@type tests.Child, integer?
  function child.lua(code, ...)
    return vim.rpcrequest(job, "nvim_exec_lua", code, { ... })
  end
  --- Type keys, and return when they have been run. Keys that leave
  --- Neovim waiting for more (a count with no command, `r` with no
  --- character) are an error here, by name: the next request would never
  --- be answered.
  function child.typed(keys)
    vim.rpcrequest(job, "nvim_input", keys)
    -- (answered when the typeahead is used up, or at once where Neovim
    -- waits for a key in the middle of a command)
    if vim.rpcrequest(job, "nvim_get_mode").blocking then
      vim.rpcrequest(job, "nvim_input", "<C-c>")
      error(("typed %q: Neovim waits for more"):format(keys), 0)
    end
    -- (a step the keys put off has run by now; one that such a step puts
    -- off in turn may not have: a suite that needs it waits for it)
    child.lua("return 1")
  end
  --- Forget what the child has said so far, where all of it is expected.
  --- A line that reads as an error and matches none of `errors` (Lua
  --- patterns) is not: it is raised here, by its text.
  function child.forget(errors)
    for _, line in ipairs(vim.split(child.messages(), "\n")) do
      if line:find("^E%d+:") or line:find("[Ee]rror") or line:find("traceback") then
        local expected = false
        for _, pattern in ipairs(errors or {}) do
          expected = expected or line:find(pattern) ~= nil
        end
        if not expected then
          error("the child said an error nobody expected: " .. line, 0)
        end
      end
    end
    child.lua("vim.cmd('messages clear')")
  end
  function child.messages()
    return vim.trim(child.lua("return vim.fn.execute('messages')"))
  end
  function child.stop(failing)
    if not status then
      failing = failing or {}
      local said = child.messages()
      -- An error in an exit autocommand is said nowhere and stops the exit
      -- autocommands after it: the last one leaves a mark, as the suite's
      -- own Neovim does. With the mark goes what the plugin caught an
      -- error in as Neovim left (crease.guard): it says so later, and by
      -- then there is no later. What it had caught before is set aside
      -- first, since it keeps only the first error under each name. And
      -- what the child started is listed, to end whatever does not end
      -- with it.
      local left = dir .. "/left"
      local started = child.lua(
        [[
          local left = ...
          local guard = package.loaded["crease.guard"]
          local earlier = guard and guard.errors or {}
          if guard then
            guard.errors, guard.counts = {}, {}
          end
          vim.api.nvim_create_autocmd("VimLeave", {
            callback = function()
              local lines = { "left" }
              for what in pairs(earlier) do
                lines[#lines + 1] = "earlier\t" .. what
              end
              local now = package.loaded["crease.guard"]
              for what, err in pairs(now and now.errors or {}) do
                lines[#lines + 1] = "leaving\t" .. what .. "\t" .. tostring(err):match("^[^\n]*")
              end
              vim.fn.writefile(lines, left)
            end,
          })
          return vim.api.nvim_get_proc_children(vim.fn.getpid())
        ]],
        left
      )
      pcall(vim.rpcnotify, job, "nvim_command", "qall!")
      status = vim.fn.jobwait({ job }, 5000)[1]
      if status == -1 then
        vim.fn.jobstop(job)
      end
      for _, pid in ipairs(started) do
        pcall(vim.uv.kill, pid, "sigkill")
      end
      vim.wait(1000, function() -- until they are gone
        return not vim.iter(started):any(function(pid)
          return vim.uv.kill(pid, 0) == 0
        end)
      end, 10)
      local wrote = vim.trim(table.concat(printed, ""))
      if status == -1 then
        error("a child Neovim did not quit when told to", 0)
      elseif said ~= "" then
        error("a child Neovim had something to say: " .. said, 0)
      elseif wrote ~= "" then
        error("a child Neovim printed: " .. wrote, 0)
      elseif status ~= 0 then
        error("a child Neovim left with status " .. status, 0)
      elseif vim.fn.filereadable(left) == 0 then
        error("a child Neovim did not quit cleanly: an error in an exit autocommand stops the ones after it", 0)
      end
      -- what it caught as it left is to be what the suite expects, by name
      -- and by the error's text; what it had caught before, and the suite
      -- made it unsay, is to be among those names
      local caught, wrong = {}, false
      for _, line in ipairs(vim.list_slice(vim.fn.readfile(left), 2)) do
        local when, what, err = unpack(vim.split(line, "\t"))
        if when == "leaving" then
          caught[#caught + 1] = what .. ": " .. err
          wrong = wrong or not (failing[what] and err:find(failing[what], 1, true))
        elseif not failing[what] then
          error(
            ("the plugin in a child Neovim had caught an error in [%s] that the suite does not expect"):format(what),
            0
          )
        end
      end
      local expected = {}
      for what, text in pairs(failing) do
        expected[#expected + 1] = what .. ": " .. text
      end
      if wrong or #caught ~= #expected then
        table.sort(caught)
        table.sort(expected)
        error(
          ("the plugin in a child Neovim caught as it left [%s], and was expected to catch [%s]"):format(
            table.concat(caught, "; "),
            table.concat(expected, "; ")
          ),
          0
        )
      end
    end
    return status
  end
  children[#children + 1] = child
  return child
end

--- `:checkhealth crease` run to its end with nothing said: its report is
--- the current buffer after it. A later Neovim goes on with the checks
--- after the command has returned, and says that they are done when they
--- are, under no `:silent` of the command's: so the end is waited for
--- under one. (The report's buffer is closed to changes when it is whole.)
--- What is notified while the checks run or their end is waited for
--- would go unsaid under that `:silent`: it is kept, and said when the
--- wait is over, so that a suite which was to be silent still fails for
--- it.
function M.health()
  local said, notify = {}, vim.notify
  _G.crease_test_health = function()
    vim.notify = function(...)
      said[#said + 1] = { n = select("#", ...), ... }
    end
    vim.cmd("checkhealth crease")
    vim.wait(5000, function()
      return not vim.bo.modifiable
    end, 5)
  end
  local ok, err = pcall(vim.cmd, "silent lua crease_test_health()")
  vim.notify, _G.crease_test_health = notify, nil
  for _, args in ipairs(said) do
    notify(unpack(args, 1, args.n))
  end
  if not ok then
    error(err, 0)
  end
end

--- What a suite's body throws to end the suite there as skipped. Nothing
--- failed, but not everything was tested, and the runner says so; it does
--- the same for a suite that went on after a `t.skip()`.
---@param reason string
function M.skip(reason)
  error({ skip = reason }, 0)
end

--- Run a suite: its checks go to the log tests/run.sh named, then DONE,
--- or the error that stopped it, then QUIT once Neovim has left cleanly. A
--- suite that checked nothing has not passed.
---
--- A suite waits for what it starts: Neovim quits when the body returns,
--- and a timer due later never fires. An error outside the body (in a
--- callback, an autocommand, a mapping) does not stop it either; Neovim
--- prints such errors, and the runner fails a suite whose Neovim printed
--- anything.
---
--- The body runs once Neovim has started. A suite is loaded by a startup
--- command, which Neovim executes before VimEnter, with "vim_starting"
--- still set: not the editor anyone uses.
---@param body fun(t: tests.Helpers)
---@param deadline? integer ms before the suite is given up on (50000)
function M.run(body, deadline)
  -- a second body would start a second log over the first one's results
  assert(not M.running, "a suite file calls lib.run() or lib.suite() once")
  M.running = true
  local t = M.open(assert(vim.env.CREASE_LOG, "CREASE_LOG is not set: run the suites through tests/run.sh"))
  local function finish(line)
    t.log(line)
    -- Quitting shuts down the servers that are up. One that never answered
    -- its first request is not among them and would outlive the run, so
    -- the runner is told which processes this Neovim started, and ends
    -- what is left of them once Neovim has gone. (Ended from in here, a
    -- server dies under a Neovim still talking to it, and Neovim says so.)
    local children = assert(io.open(vim.env.CREASE_LOG .. ".children", "w"))
    children:write(table.concat(vim.api.nvim_get_proc_children(vim.fn.getpid()), " "), "\n")
    children:close()
    -- An error in an exit autocommand is printed nowhere, and it stops the
    -- exit autocommands after it. This one is the last, so the line it logs
    -- says that all of them ran; the runner looks for it.
    -- (And what the plugin catches an error in from here on, it says to
    -- nobody: it says so later, and by then there is no later.)
    local guard = package.loaded["crease.guard"]
    local before = vim.deepcopy(guard and guard.counts or {})
    vim.api.nvim_create_autocmd("VimLeave", {
      callback = function()
        local now = package.loaded["crease.guard"]
        for what, count in pairs(now and now.counts or {}) do
          if count ~= before[what] then
            t.log("ERROR: the plugin caught an error as Neovim left, in " .. what)
          end
        end
        t.log("QUIT")
      end,
    })
    vim.cmd("qall!")
  end
  local function start()
    vim.defer_fn(function()
      -- Where the suite stands as the deadline is seen, innermost first,
      -- by file and line. That is the wait it is in, or the first one
      -- after a call that let no event in: a deadline is not seen inside
      -- a call into a child Neovim, nor in any other that blocks (one
      -- that never comes back is the runner's to end). Listed are the
      -- files of Lua on the stack, by name: the suite's and this one.
      local at, suites = {}, false
      for level = 2, 60 do
        local info = debug.getinfo(level, "Sl")
        if not info or #at == 6 then
          break
        elseif info.source:find("%.lua$") and info.currentline > 0 then
          local file = info.source:match("[^/]*$")
          suites = suites or file ~= "lib.lua"
          at[#at + 1] = file .. ":" .. info.currentline
        end
      end
      -- (none of the suite's own: its body has returned, and what is left
      -- is the closing of what it started)
      local where = suites and (", seen at " .. table.concat(at, " < ")) or ", seen after its body had returned"
      finish(("ERROR: not finished after %d seconds%s"):format((deadline or 50000) / 1000, where))
    end, deadline or 50000)
    local ok, err = pcall(body, t)
    -- a child Neovim still running is stopped, and judged like one stopped
    -- by the body
    for _, child in ipairs(children) do
      local stopped, why = pcall(child.stop)
      if ok and not stopped then
        ok, err = false, why
      end
    end
    -- what the body's last step scheduled runs before the verdict
    vim.wait(20, function()
      return false
    end)
    if not ok and type(err) == "table" and err.skip then
      t.skip(err.skip)
      ok = true
    elseif ok and t.checks == 0 and t.skips == 0 then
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

--- A server's folding ranges as one string, in the server's own 0-based
--- rows: "2..4 imports, 9..11, ...", sorted.
---@param ranges lsp.FoldingRange[]
function M.answer(ranges)
  ranges = vim.deepcopy(ranges)
  table.sort(ranges, function(a, b)
    if a.startLine ~= b.startLine then
      return a.startLine < b.startLine
    elseif a.endLine ~= b.endLine then
      return a.endLine < b.endLine
    end
    return (a.kind or "") < (b.kind or "")
  end)
  local out = {}
  for _, r in ipairs(ranges) do
    out[#out + 1] = r.startLine .. ".." .. r.endLine .. (r.kind and (" " .. r.kind) or "")
  end
  return table.concat(out, ", ")
end

---@class tests.Suite : tests.Helpers
---@field fixtures string the run's copy of tests/fixtures, as a real path
---@field client? vim.lsp.Client the server, attached to the current buffer
---@field request fun(method: string, params: table): any the server's answer

---@class tests.SuiteOpts
---@field dir? string a fixture project, under tests/fixtures: the working directory
---@field file? string the file to open, relative to the project
---@field server? string a server's name in tests/bench.lua, to wait for
---@field timeout? integer ms to wait for the server to attach (30000)

--- Run a suite in the bench: the body runs in the runner's copy of the
--- fixtures, with `file` open and `server` attached to it if they are
--- named. A server that is not installed skips the suite; one that is and
--- does not attach fails it.
---@param opts tests.SuiteOpts
---@param body fun(t: tests.Suite)
function M.suite(opts, body)
  M.run(function(t)
    ---@cast t tests.Suite
    local fixtures = assert(vim.env.CREASE_FIXTURES, "CREASE_FIXTURES is not set: this suite needs tests/run.sh")
    t.fixtures = assert(vim.uv.fs_realpath(fixtures), "no fixtures at " .. fixtures)
    assert(
      t.fixtures ~= vim.uv.fs_realpath(vim.env.CREASE_ROOT .. "/tests/fixtures"),
      "the suite would run in the repository's own fixtures, not in a copy"
    )
    vim.cmd.cd(vim.fn.fnameescape(fixtures .. (opts.dir and ("/" .. opts.dir) or "")))
    if not opts.server then
      if opts.file then
        vim.cmd.edit(vim.fn.fnameescape(opts.file))
      end
      return body(t)
    end
    local config =
      assert(vim.lsp.config[opts.server], opts.server .. " is not configured: this suite needs tests/bench.lua")
    local cmd = config.cmd[1]
    if vim.fn.executable(cmd) == 0 then
      M.skip(cmd .. " is not installed")
    end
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
    -- (which server this run met, for whoever reads the log)
    t.log(("NOTE %s is %s"):format(cmd, (t.client.server_info or {}).version or "a server that names no version"))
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
