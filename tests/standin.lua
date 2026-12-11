-- The suites' own tools, checked before anything leans on them: the
-- stand-in language server (tests/helpers/server.lua) and the child Neovim
-- (lib.child).
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
local standin = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local folding = "textDocument/foldingRange"
  local events = {}
  vim.api.nvim_create_autocmd({ "LspAttach", "LspDetach", "LspNotify", "LspRequest" }, {
    callback = function(ev)
      local what = ev.event
      if ev.event == "LspNotify" then
        what = what .. " " .. ev.data.method
      elseif ev.event == "LspRequest" then
        what = what .. " " .. ev.data.request.type
      end
      events[#events + 1] = what
    end,
  })
  local function seen(pattern)
    return #vim.tbl_filter(function(event)
      return event:find(pattern, 1, true) ~= nil
    end, events)
  end
  local function settle() -- let Neovim be idle for a moment
    t.wait(20)
  end
  local function stop_all()
    for _, c in ipairs(vim.lsp.get_clients()) do
      c:stop()
    end
    vim.wait(2000, function()
      return #vim.lsp.get_clients() == 0
    end, 5)
  end

  -- the stand-in server -----------------------------------------------------------

  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/standin.txt"))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a {", "  b", "}", "c" })
  local buf = vim.api.nvim_get_current_buf()
  local params = { textDocument = vim.lsp.util.make_text_document_params(buf) }
  local server = standin.new("first")
  server.ranges = standin.ranges({ { 0, 1 }, { 5, 9, "imports" } })
  local client = assert(vim.lsp.get_client_by_id(server.attach(buf)))
  check("it attaches to a buffer as a language server does", {
    client.name,
    client.initialized,
    vim.lsp.buf_is_attached(buf, client.id),
    seen("LspAttach"),
  }, { "first", true, true, 1 })
  check("it says it folds", client:supports_method(folding, buf), true)
  server.capabilities.foldingRangeProvider = nil
  check(
    "what it said it can do is not changed by changing the table afterwards",
    client:supports_method(folding, buf),
    true
  )
  server.capabilities.foldingRangeProvider = true
  -- (Neovim announces a notification once it is idle again, not as it
  -- sends it)
  vim.wait(1000, function()
    return seen("LspNotify textDocument/didOpen") == 1
  end, 5)
  check("it is told the buffer is open", {
    #server.told("textDocument/didOpen"),
    seen("LspNotify textDocument/didOpen"),
  }, { 1, 1 })

  local reply = client:request_sync(folding, params, 1000, buf)
  check("it answers a folding request with the ranges it was given", reply and reply.result, {
    { startLine = 0, endLine = 1 },
    { startLine = 5, endLine = 9, kind = "imports" },
  })
  check("and records the request, with the buffer's changedtick", {
    #server.asked(),
    server.asked()[1].params.textDocument.uri,
    server.asked()[1].tick,
  }, { 1, vim.uri_from_bufnr(buf), vim.api.nvim_buf_get_changedtick(buf) })

  -- the changedtick is the asked-about buffer's, not the current one's
  vim.cmd.split(vim.fn.fnameescape(dir .. "/other.txt"))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "x", "y", "z" })
  vim.api.nvim_buf_set_lines(0, 0, 0, false, { "w" })
  local elsewhere = vim.api.nvim_buf_get_changedtick(0)
  client:request_sync(folding, params, 1000, buf)
  check("the changedtick recorded is that of the buffer asked about", {
    server.asked()[2].tick,
    server.asked()[2].tick ~= elsewhere,
  }, { vim.api.nvim_buf_get_changedtick(buf), true })
  vim.cmd("bwipeout!")

  -- an answer never arrives inside the call that asked, and Neovim counts
  -- the request complete before the answer is handled
  local got = {}
  events = {}
  client:request(folding, params, function(err, result, ctx)
    events[#events + 1] = "handled"
    got[#got + 1] = err and "error" or (#result .. " ranges for request " .. tostring(ctx.request_id ~= nil))
  end, buf)
  check("an answer does not arrive inside the request", #got, 0)
  settle()
  -- (Neovim says which request an answer is for from 0.12 on)
  check("it arrives once Neovim is idle, with the request's id where Neovim gives one", got, {
    "2 ranges for request " .. tostring(vim.fn.has("nvim-0.12") == 1),
  })
  check("Neovim counts the request complete before its answer is handled", {
    events[#events - 1],
    events[#events],
  }, { "LspRequest complete", "handled" })

  -- held answers: the suite says when, and in which order
  server.held = true
  got = {}
  local asked = #server.asked()
  client:request(folding, params, function(_, result)
    got[#got + 1] = "first:" .. #result
  end, buf)
  server.ranges = standin.ranges({ { 0, 1 } })
  client:request(folding, params, function(_, result)
    got[#got + 1] = "second:" .. #result
  end, buf)
  settle()
  check("a held answer waits", { got, server.waiting }, { {}, 2 })
  check("the requests are on record while their answers wait", #server.asked() - asked, 2)
  server.release(1)
  check(
    "release(1) sends the oldest, as the server knew things when asked",
    { got, server.waiting },
    { { "first:2" }, 1 }
  )
  server.release()
  check("release() sends the rest", { got, server.waiting }, { { "first:2", "second:1" }, 0 })
  server.release()
  check("release() with nothing held does nothing", { got, server.waiting }, { { "first:2", "second:1" }, 0 })

  -- ... even if the suite goes on to change the very table it had given
  got = {}
  local mine = standin.ranges({ { 0, 1 } })
  server.ranges = mine
  client:request(folding, params, function(_, result)
    got[#got + 1] = #result
  end, buf)
  mine[#mine + 1] = { startLine = 7, endLine = 9 }
  server.release()
  check("an answer is a copy of what the server was given, taken when it was asked", got, { 1 })

  -- the newer answer first
  got = {}
  client:request(folding, params, function()
    got[#got + 1] = "older"
  end, buf)
  client:request(folding, params, function()
    got[#got + 1] = "newer"
  end, buf)
  server.release_newest()
  check("release_newest() sends the newest ahead of the others", { got, server.waiting }, { { "newer" }, 1 })
  server.release()
  check("which still arrive", got, { "newer", "older" })

  -- dropped answers
  got = {}
  client:request(folding, params, function()
    got[#got + 1] = "dropped"
  end, buf)
  server.drop()
  settle()
  server.release()
  settle()
  check("a dropped answer never arrives, not at the next release either", { got, server.waiting }, { {}, 0 })

  -- a request the client takes back: the server answers with the error for that
  got = {}
  local _, request_id = client:request(folding, params, function(err, result)
    got[#got + 1] = { err and err.code, result }
  end, buf)
  client:cancel_request(request_id)
  server.release()
  settle()
  check("a held answer to a cancelled request is the server's error for that", {
    #server.told("$/cancelRequest"),
    got,
  }, { 1, { { -32800 } } })
  server.held = false

  -- an error for an answer, and no answer at all
  server.error = { code = -32603, message = "the server gave up" }
  reply = client:request_sync(folding, params, 1000, buf)
  check("an error is answered as an error", { reply.result, reply.err.message }, { nil, "the server gave up" })
  server.error = nil
  server.ranges = vim.NIL
  got = {}
  client:request(folding, params, function(err, result)
    got[#got + 1] = { err == nil, result == nil }
  end, buf)
  settle()
  check("a null answer arrives as nil, as from a real server", got, { { true, true } })
  server.ranges = standin.ranges({ { 0, 1 } })

  -- an edit: the server is told a moment later, not in the same breath
  local told = #server.told("textDocument/didChange")
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// above" })
  check("an edit is not reported to the server at once", #server.told("textDocument/didChange"), told)
  vim.wait(2000, function()
    return #server.told("textDocument/didChange") > told
  end, 5)
  check("but a moment later", #server.told("textDocument/didChange"), told + 1)

  -- two servers: each its own client, its own held answers
  local second, third = standin.new(), standin.new()
  check("servers get names of their own unless told", second.name ~= third.name, true)
  second.ranges = standin.ranges({ { 2, 3 } })
  second.attach(buf)
  check(
    "a second server is a second client",
    { second.client_id ~= server.client_id, #vim.lsp.get_clients({ bufnr = buf }) },
    { true, 2 }
  )
  local both
  vim.lsp.buf_request_all(buf, folding, params, function(results)
    both = results
  end)
  vim.wait(1000, function()
    return both ~= nil
  end, 5)
  check("two servers on a buffer both answer", {
    #both[server.client_id].result,
    #both[second.client_id].result,
  }, { 1, 1 })
  server.held, second.held = true, true
  both = nil
  vim.lsp.buf_request_all(buf, folding, params, function(results)
    both = results
  end)
  second.release()
  settle()
  check(
    "one server letting its answer go does not let the other's go",
    { both, server.waiting, second.waiting },
    { nil, 1, 0 }
  )
  server.release()
  settle()
  check("and the answers arrive together once both have", both ~= nil, true)
  server.held, second.held = false, false

  -- two servers of one name are still two (Neovim would make them one)
  local twin, other_twin = standin.new("twin"), standin.new("twin")
  twin.attach(buf)
  other_twin.attach(buf)
  check("two servers given the same name are two clients", twin.client_id ~= other_twin.client_id, true)
  vim.lsp.get_client_by_id(twin.client_id):stop()
  vim.lsp.get_client_by_id(other_twin.client_id):stop()
  vim.wait(2000, function()
    return #vim.lsp.get_clients({ name = "twin" }) == 0
  end, 5)

  -- a server that does not fold
  local plain = standin.new("plain")
  plain.capabilities.foldingRangeProvider = nil
  local unfolding = assert(vim.lsp.get_client_by_id(plain.attach(buf)))
  check("a server can be made not to fold", unfolding:supports_method(folding, buf), false)

  -- leaving: asked to, forced to, and without a word
  events = {}
  got = {}
  server.held = true
  client:request(folding, params, function()
    got[#got + 1] = "answered after the server left"
  end, buf)
  client:stop()
  vim.wait(2000, function()
    return vim.lsp.get_client_by_id(server.client_id) == nil
  end, 5)
  server.release()
  settle()
  check("a stopped server is gone, and what it held is never answered", {
    vim.lsp.get_client_by_id(server.client_id),
    seen("LspDetach"),
    got,
    server.waiting,
  }, { nil, 1, {}, 0 })
  -- an answer already on its way when the server goes does not arrive
  got = {}
  local leaving = assert(vim.lsp.get_client_by_id(second.client_id))
  leaving:request(folding, params, function()
    got[#got + 1] = "answered after the server left"
  end, buf)
  events = {}
  leaving:stop(true)
  vim.wait(2000, function()
    return vim.lsp.get_client_by_id(second.client_id) == nil
  end, 5)
  settle()
  check("so is one stopped by force, an answer on its way with it", {
    vim.lsp.get_client_by_id(second.client_id),
    seen("LspDetach"),
    got,
  }, { nil, 1, {} })
  local said, notify = {}, vim.notify
  vim.notify = function(message)
    said[#said + 1] = message
  end
  events = {}
  plain.crash(3)
  vim.wait(2000, function()
    return vim.lsp.get_client_by_id(plain.client_id) == nil
  end, 5)
  settle()
  vim.notify = notify
  check("a server that dies is gone too, and Neovim says how it went", {
    vim.lsp.get_client_by_id(plain.client_id),
    seen("LspDetach"),
    #said > 0 and said[1]:find("exit code 3", 1, true) ~= nil,
  }, { nil, 1, true })

  -- a server that takes its time to start
  local slow = standin.new("slow")
  slow.held = true
  local before = vim.uv.hrtime()
  slow.attach(buf)
  check("attach() does not wait for a server that is being held", (vim.uv.hrtime() - before) / 1e6 < 500, true)
  settle()
  local function started()
    local c = vim.lsp.get_client_by_id(slow.client_id)
    return c ~= nil and c.initialized == true
  end
  events = {}
  settle()
  check("a server whose first answer is held has not started for the buffer yet", {
    started(),
    seen("LspAttach"),
    slow.waiting,
  }, { false, 0, 1 })
  slow.release()
  vim.wait(2000, started, 5)
  settle()
  check("and has once that answer is let go", { started(), seen("LspAttach") }, { true, 1 })
  slow.held = false
  stop_all()

  -- started for a filetype, as a configuration names a real server
  local named = standin.new("named")
  named.enable({ "standinft" })
  vim.cmd("enew")
  vim.bo.filetype = "standinft"
  vim.wait(2000, function()
    return #vim.lsp.get_clients({ bufnr = 0, name = "named" }) == 1
  end, 5)
  check("enable() has Neovim start it for a filetype", #vim.lsp.get_clients({ bufnr = 0, name = "named" }), 1)
  vim.lsp.enable("named", false)
  stop_all()

  -- a child Neovim -------------------------------------------------------------------

  vim.fn.mkdir(dir .. "/project", "p")
  vim.fn.writefile({ "package main", "", "func main() {", "}" }, dir .. "/project/main.go")
  local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
  local child = lib.child({
    cwd = dir .. "/project",
    args = { "main.go" },
    init = ([[
      _G.order = { "init, started=" .. vim.v.vim_did_enter }
      vim.api.nvim_create_autocmd({ "BufReadPost", "FileType", "LspAttach", "VimEnter" }, {
        callback = function(ev)
          table.insert(_G.order, ev.event)
        end,
      })
      _G.server = dofile(%q).new("startup")
      _G.server.enable({ "go" })
    ]]):format(here .. "/helpers/server.lua"),
  })
  child.lua("vim.wait(2000, function() return #vim.lsp.get_clients({ bufnr = 0 }) == 1 end, 5)")
  -- (the server attaches after Neovim has started, as a real one does: its
  -- first answer cannot arrive inside the code that started it)
  check("a child Neovim reads its init, then its file, then starts", child.lua("return _G.order"), {
    "init, started=0",
    "BufReadPost",
    "FileType",
    "VimEnter",
    "LspAttach",
  })
  check("the plugin is on its runtimepath", child.lua("return type(require('crease').setup)"), "function")
  check(
    "code runs in it with arguments, and returns",
    child.lua("local a, b = ...; return { a + b, vim.fn.bufname() }", 2, 3),
    { 5, "main.go" }
  )
  check(
    "it runs where it was told to",
    child.lua("return vim.uv.fs_realpath(vim.fn.getcwd())"),
    vim.uv.fs_realpath(dir .. "/project")
  )
  check(
    "its directories are the suite's, not the machine's",
    child.lua("return vim.fn.stdpath('state')"):find(dir, 1, true) ~= nil,
    true
  )
  check(
    "it reads no configuration but its init, and keeps no shada or swap file",
    child.lua([[
    local config = vim.fn.stdpath("config")
    local on_path = vim.iter(vim.opt.runtimepath:get()):any(function(entry)
      return entry == config
    end)
    return { on_path, vim.o.shadafile, vim.o.swapfile }
  ]]),
    { false, "NONE", false }
  )
  local raised, why = pcall(child.lua, "error('raised in the child')")
  check(
    "an error in the code is an error here",
    { raised, tostring(why):find("raised in the child", 1, true) ~= nil },
    { false, true }
  )
  check(
    "a stand-in server attached to the file from its command line",
    child.lua("return #vim.lsp.get_clients({ bufnr = 0, name = 'startup' })"),
    1
  )
  local pid = child.lua("return vim.fn.getpid()")
  -- a process the child starts and does not end
  local stray = child.lua("return vim.system({ 'sleep', '30' }).pid")
  check("it has nothing to say for itself", child.messages(), "")
  check("stop() ends it, with status 0", child.stop(), 0)
  check(
    "it is gone, and so is what it started",
    { vim.uv.kill(pid, 0) ~= 0, vim.uv.kill(stray, 0) ~= 0 },
    { true, true }
  )

  -- an init that waits: the child answers before it has started
  child = lib.child({ init = "vim.wait(300, function() return false end)\n_G.after = vim.v.vim_did_enter" })
  check(
    "a child whose init takes its time is waited for",
    child.lua("return { _G.after, vim.v.vim_did_enter }"),
    { 0, 1 }
  )
  child.stop()

  -- children that go wrong, each in a way that shows nowhere else
  local function refused(code)
    local wrong = lib.child()
    wrong.lua(code)
    local stopped, reason = pcall(wrong.stop)
    return { stopped, (tostring(reason):gsub("^a child Neovim ", ""):gsub(":.*", "")) }
  end
  check(
    "an error in a child's callback",
    refused("vim.schedule(function() error('raised in a callback') end) vim.wait(30, function() return false end)"),
    { false, "had something to say" }
  )
  check("something a child prints", refused("io.stderr:write('printed by the child\\n')"), { false, "printed" })
  check(
    "an error while a child quits",
    refused("vim.api.nvim_create_autocmd('VimLeavePre', { callback = function() error('raised while leaving') end })"),
    { false, "did not quit cleanly" }
  )
  check(
    "a child that leaves with a status",
    refused("vim.api.nvim_create_autocmd('VimLeave', { callback = function() os.exit(4) end })"),
    { false, "left with status 4" }
  )
end)
