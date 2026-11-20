-- A stand-in language server for the suites. It lives inside Neovim, says
-- it folds, answers `textDocument/foldingRange` with what the suite gave
-- it, and can hold its answers until the suite lets them go. With a real
-- server, which answer arrives before which edit is decided by timing; here
-- the suite decides.
local M = {}

---@class tests.Request
---@field id integer
---@field method string
---@field params table
---@field tick integer? the buffer's changedtick when the request was made, for a buffer with a name

---@class tests.Server
---@field name string
---@field capabilities table what `initialize` answers with
---@field ranges lsp.FoldingRange[]|vim.NIL what a folding request is answered with: the value this field had when the request arrived
---@field error table? answer folding requests with this error instead (`{ code = ..., message = ... }`)
---@field held boolean hold every answer until `release()`
---@field requests tests.Request[] the requests received, oldest first (not `initialize` or `shutdown`)
---@field notifications { method: string, params: table }[] the notifications received, oldest first
---@field waiting integer how many answers are being held

--- A server, not yet started. Attach it to a buffer with `attach()`, or
--- have Neovim start it for a filetype with `enable()`.
---@param name? string
---@return tests.Server
function M.new(name)
  local server = { ---@type tests.Server
    name = name or "standin",
    capabilities = {
      foldingRangeProvider = true,
      textDocumentSync = { openClose = true, change = 2 },
    },
    ranges = {},
    held = false,
    requests = {},
    notifications = {},
    waiting = 0,
  }
  local held = {} ---@type fun()[] the answers being held, oldest first
  local next_id, closing, exited = 0, false, nil

  --- What Neovim calls to start the server: its `cmd`.
  function server.cmd(dispatchers)
    local rpc = {}
    function rpc.request(method, params, callback, notify_reply_callback)
      next_id = next_id + 1
      local id = next_id
      if method == "initialize" then
        callback(nil, { capabilities = server.capabilities })
        return true, id
      elseif method == "shutdown" then
        callback(nil, nil)
        return true, id
      end
      -- (a buffer with no name has no address a server could know it by)
      local uri = params and params.textDocument and params.textDocument.uri
      local buf = uri and uri ~= "file://" and vim.fn.bufnr(vim.uri_to_fname(uri)) or -1
      server.requests[#server.requests + 1] = {
        id = id,
        method = method,
        params = params,
        tick = buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_changedtick(buf) or nil,
      }
      -- the answer is what the server knew when it was asked
      local err, result = nil, nil
      if method == "textDocument/foldingRange" then
        err, result = server.error, vim.deepcopy(server.ranges)
        if err then
          result = nil
        end
      end
      local function answer()
        if closing then
          return
        end
        if notify_reply_callback then
          notify_reply_callback(id)
        end
        callback(err, result)
      end
      if server.held then
        held[#held + 1] = answer
        server.waiting = #held
      else
        vim.schedule(answer) -- never inside the call that asked
      end
      return true, id
    end
    function rpc.notify(method, params)
      if method == "exit" then
        exited = exited or dispatchers.on_exit(0, 0) or true
        return true
      end
      server.notifications[#server.notifications + 1] = { method = method, params = params }
      return true
    end
    function rpc.is_closing()
      return closing
    end
    function rpc.terminate()
      closing = true
    end
    return rpc
  end

  --- Let held answers go, oldest first: `count` of them, or all.
  function server.release(count)
    for _ = 1, count or #held do
      local answer = table.remove(held, 1)
      if answer then
        answer()
      end
    end
    server.waiting = #held
  end

  --- Drop held answers without sending them: the oldest `count`, or all.
  function server.drop(count)
    for _ = 1, count or #held do
      table.remove(held, 1)
    end
    server.waiting = #held
  end

  --- Start the server for a buffer (0 for the current one) and wait until
  --- it is attached. Returns the client's id.
  function server.attach(buf)
    buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
    local id = assert(vim.lsp.start({ name = server.name, cmd = server.cmd }, { bufnr = buf }))
    vim.wait(2000, function()
      local client = vim.lsp.get_client_by_id(id)
      return client ~= nil and client.initialized == true and vim.lsp.buf_is_attached(buf, id)
    end, 5)
    server.client_id = id
    return id
  end

  --- Have Neovim start the server for buffers of these filetypes, the way
  --- a configuration names a real one.
  function server.enable(filetypes)
    vim.lsp.config(server.name, { cmd = server.cmd, filetypes = filetypes })
    vim.lsp.enable(server.name)
  end

  --- The requests received for a method (folding ranges, if none is named).
  function server.asked(method)
    method = method or "textDocument/foldingRange"
    return vim.tbl_filter(function(request)
      return request.method == method
    end, server.requests)
  end

  --- The notifications received for a method.
  function server.told(method)
    return vim.tbl_filter(function(notification)
      return notification.method == method
    end, server.notifications)
  end

  return server
end

--- Folding ranges from pairs of 0-based rows: `{ 0, 3 }`, or
--- `{ 5, 9, "imports" }` for one with a kind.
---@return lsp.FoldingRange[]
function M.ranges(pairs_of_rows)
  local out = {}
  for _, pair in ipairs(pairs_of_rows) do
    out[#out + 1] = { startLine = pair[1], endLine = pair[2], kind = pair[3] }
  end
  return out
end

return M
