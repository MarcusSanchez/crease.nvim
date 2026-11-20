-- The suites' own tools, checked before anything leans on them: the
-- stand-in language server (tests/server.lua) and the child Neovim
-- (lib.child).
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/lib.lua")
local standin = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/server.lua")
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

  -- the stand-in server -----------------------------------------------------------

  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/standin.txt"))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a {", "  b", "}", "c" })
  local buf = vim.api.nvim_get_current_buf()
  local params = { textDocument = vim.lsp.util.make_text_document_params(buf) }
  local server = standin.new()
  server.ranges = standin.ranges({ { 0, 1 }, { 5, 9, "imports" } })
  local client = assert(vim.lsp.get_client_by_id(server.attach(buf)))
  check("it attaches to a buffer as a language server does", {
    client.name,
    client.initialized,
    vim.lsp.buf_is_attached(buf, client.id),
    seen("LspAttach"),
  }, { "standin", true, true, 1 })
  check("it says it folds", client:supports_method(folding, buf), true)
  -- (Neovim announces a notification once it is idle again, not as it
  -- sends it)
  vim.wait(1000, function()
    return seen("LspNotify textDocument/didOpen") == 1
  end, 5)
  check(
    "it is told the buffer is open",
    { #server.told("textDocument/didOpen"), seen("LspNotify textDocument/didOpen") },
    { 1, 1 }
  )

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

  -- an answer never arrives inside the call that asked
  local got = {}
  client:request(folding, params, function(err, result)
    got[#got + 1] = err and "error" or #result
  end, buf)
  check("an answer does not arrive inside the request", #got, 0)
  t.wait(10)
  check("it arrives once Neovim is idle", got, { 2 })

  -- held answers: the suite says when, and in which order they exist
  server.held = true
  got = {}
  client:request(folding, params, function(_, result)
    got[#got + 1] = "first:" .. #result
  end, buf)
  server.ranges = standin.ranges({ { 0, 1 } })
  client:request(folding, params, function(_, result)
    got[#got + 1] = "second:" .. #result
  end, buf)
  t.wait(30)
  check("a held answer waits", { got, server.waiting }, { {}, 2 })
  events = {}
  server.release(1)
  check(
    "release(1) sends the oldest, as the server knew things when asked",
    { got, server.waiting },
    { { "first:2" }, 1 }
  )
  check("Neovim counts the request complete before its answer is handled", events, { "LspRequest complete" })
  server.release()
  check("release() sends the rest", { got, server.waiting }, { { "first:2", "second:1" }, 0 })
  client:request(folding, params, function()
    got[#got + 1] = "dropped"
  end, buf)
  server.drop()
  t.wait(20)
  check("a dropped answer never arrives", { got, server.waiting }, { { "first:2", "second:1" }, 0 })
  server.held = false

  -- an error for an answer
  server.error = { code = -32603, message = "the server gave up" }
  reply = client:request_sync(folding, params, 1000, buf)
  check("an error is answered as an error", { reply.result, reply.err.message }, { nil, "the server gave up" })
  server.error = nil

  -- an edit: the server is told a moment later, not in the same breath
  local told = #server.told("textDocument/didChange")
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// above" })
  check("an edit is not reported to the server at once", #server.told("textDocument/didChange"), told)
  vim.wait(2000, function()
    return #server.told("textDocument/didChange") > told
  end, 5)
  check("but a moment later", #server.told("textDocument/didChange"), told + 1)

  -- two servers on one buffer
  local second = standin.new("second")
  second.ranges = standin.ranges({ { 2, 3 } })
  second.attach(buf)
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

  -- a server that does not fold
  local plain = standin.new("plain")
  plain.capabilities.foldingRangeProvider = nil
  local unfolding = assert(vim.lsp.get_client_by_id(plain.attach(buf)))
  check("a server can be made not to fold", unfolding:supports_method(folding, buf), false)

  -- leaving
  events = {}
  for _, c in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
    c:stop()
  end
  vim.wait(2000, function()
    return #vim.lsp.get_clients() == 0
  end, 5)
  check("stopped servers are gone, each detached once", { #vim.lsp.get_clients(), seen("LspDetach") }, { 0, 3 })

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
  for _, c in ipairs(vim.lsp.get_clients()) do
    c:stop()
  end
  vim.wait(2000, function()
    return #vim.lsp.get_clients() == 0
  end, 5)

  -- a child Neovim -------------------------------------------------------------------

  vim.fn.writefile({ "package main", "", "func main() {", "}" }, dir .. "/main.go")
  local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
  local child = lib.child({
    cwd = dir,
    args = { "main.go" },
    init = ([[
      _G.order = { "init, started=" .. vim.v.vim_did_enter }
      vim.api.nvim_create_autocmd({ "BufReadPost", "FileType", "LspAttach", "VimEnter" }, {
        callback = function(ev)
          table.insert(_G.order, ev.event)
        end,
      })
      _G.server = dofile(%q).new()
      _G.server.enable({ "go" })
    ]]):format(here .. "/server.lua"),
  })
  -- (a server inside Neovim attaches at once, while Neovim is still
  -- starting; a real one answers `initialize` later, after VimEnter. A
  -- plugin has to cope with both, and this is the earlier one.)
  check("a child Neovim reads its init, then its file, then starts", child.lua("return _G.order"), {
    "init, started=0",
    "BufReadPost",
    "FileType",
    "LspAttach",
    "VimEnter",
  })
  check("the plugin is on its runtimepath", child.lua("return type(require('crease').setup)"), "function")
  check(
    "code runs in it with arguments, and returns",
    child.lua("local a, b = ...; return { a + b, vim.fn.bufname() }", 2, 3),
    { 5, "main.go" }
  )
  check(
    "its directories are the suite's, not the machine's",
    child.lua("return vim.fn.stdpath('state')"):find(dir, 1, true) ~= nil,
    true
  )
  check("an error in the code is an error here", {
    pcall(child.lua, "error('raised in the child')"),
  }, { false, child.lua("return 1") and select(2, pcall(child.lua, "error('raised in the child')")) })
  check(
    "a stand-in server attached to the file from its command line",
    child.lua("return #vim.lsp.get_clients({ bufnr = 0, name = 'standin' })"),
    1
  )
  local pid = child.lua("return vim.fn.getpid()")
  check("it has nothing to say for itself", child.messages(), "")
  check("stop() ends it, with status 0", child.stop(), 0)
  check("and it is gone", vim.uv.kill(pid, 0) ~= 0, true)

  -- one that goes wrong: an error in a callback shows nowhere but in its messages
  local noisy = lib.child()
  noisy.lua("vim.schedule(function() error('raised in a callback') end) vim.wait(30, function() return false end)")
  check(
    "an error in a child's callback is in its messages",
    noisy.messages():find("raised in a callback", 1, true) ~= nil,
    true
  )
  local stopped, why = pcall(noisy.stop)
  check(
    "and stop() refuses to pass over it",
    { stopped, why:find("had something to say", 1, true) ~= nil },
    { false, true }
  )
end)
