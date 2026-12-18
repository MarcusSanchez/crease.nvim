-- A stand-in language server for the suites. It lives inside Neovim, says
-- it folds, answers `textDocument/foldingRange` with what the suite gave
-- it, and can hold its answers until the suite lets them go. With a real
-- server, which answer arrives before which edit is decided by timing; here
-- the suite decides.
--
-- Where it could not be like a real server, it says so:
--  - Nothing it answers arrives inside the call that asked, `initialize`
--    included (but `shutdown`: on the way out there is no later): a real
--    server is another process. So a buffer's LspAttach
--    comes after the code that started the server has returned.
--  - A held answer is for the request as it stood when it arrived. If the
--    request has been cancelled since, the answer is the error a server
--    gives for that; if the server has gone, there is no answer.
--  - It has no document of its own: what it answers is what the suite set,
--    whatever the buffer holds.
local M = {}

---@class tests.Request
---@field id integer
---@field method string
---@field params table
---@field tick integer? the buffer's changedtick when the request was made, for a buffer with a name

---@class tests.Server
---@field name string
---@field capabilities table what `initialize` answers with (a copy: changing it later changes nothing)
---@field ranges lsp.FoldingRange[]|vim.NIL what a folding request is answered with: the value this field had when the request arrived. `vim.NIL` is the server answering null.
---@field error table? answer folding requests with this error instead (`{ code = ..., message = ... }`)
---@field held boolean hold every answer until it is released, `initialize`'s too (not `shutdown`'s)
---@field requests tests.Request[] the requests received, oldest first (not `initialize` or `shutdown`)
---@field notifications { method: string, params: table }[] the notifications received, oldest first
---@field waiting integer how many answers are being held
---@field client_id integer? once started

local count = 0

--- A server, not yet started. Attach it to a buffer with `attach()`, or
--- have Neovim start it for a filetype with `enable()`.
---@param name? string every server needs a name of its own: Neovim takes two of one name for one
---@return tests.Server
function M.new(name)
  count = count + 1
  local server = { ---@type tests.Server
    name = name or ("standin" .. count),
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
  local cancelled = {} ---@type table<integer, true> requests the client has taken back
  local next_id, closing, gone, dispatch = 0, false, false, nil

  --- The server is no more: nothing it still held is ever answered.
  local function leave(code, signal)
    if not gone then
      gone, held, server.waiting = true, {}, 0
      dispatch.on_exit(code, signal)
    end
  end

  --- What Neovim calls to start the server: its `cmd`.
  function server.cmd(dispatchers)
    dispatch = dispatchers
    local rpc = {}
    function rpc.request(method, params, callback, notify_reply_callback)
      next_id = next_id + 1
      local id = next_id
      -- the answer is what the server knew when it was asked
      local err, result = nil, nil
      if method == "initialize" then
        result = { capabilities = vim.deepcopy(server.capabilities) }
      elseif method ~= "shutdown" then
        -- (a buffer with no name has no address a server could know it by)
        local uri = params and params.textDocument and params.textDocument.uri
        local buf = uri and uri ~= "file://" and vim.fn.bufnr(vim.uri_to_fname(uri)) or -1
        server.requests[#server.requests + 1] = {
          id = id,
          method = method,
          params = params,
          tick = buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_changedtick(buf) or nil,
        }
        if method == "textDocument/foldingRange" then
          if server.error then
            err = vim.deepcopy(server.error)
          elseif server.ranges ~= vim.NIL then -- null arrives as nil
            result = vim.deepcopy(server.ranges)
          end
        end
      end
      local function answer()
        if gone then
          return
        elseif cancelled[id] then
          err, result = { code = -32800, message = "the request was cancelled" }, nil
        end
        if notify_reply_callback then
          notify_reply_callback(id)
        end
        callback(err, result, id)
      end
      if method == "shutdown" then
        answer() -- on the way out there is no later
      elseif server.held then
        held[#held + 1] = answer
        server.waiting = #held
      else
        vim.schedule(answer) -- never inside the call that asked
      end
      return true, id
    end
    function rpc.notify(method, params)
      if method == "exit" then
        leave(0, 0)
        return true
      elseif method == "$/cancelRequest" then
        cancelled[params.id] = true
      end
      server.notifications[#server.notifications + 1] = { method = method, params = params }
      return true
    end
    function rpc.is_closing()
      return closing
    end
    function rpc.terminate() -- a forced stop: the process is killed
      closing = true
      leave(0, 0)
    end
    return rpc
  end

  --- Let held answers go, oldest first: `count` of them, or all.
  function server.release(count_)
    for _ = 1, count_ or #held do
      local answer = table.remove(held, 1)
      if answer then
        answer()
      end
    end
    server.waiting = #held
  end

  --- Let the newest held answer go, ahead of the ones asked for before it.
  function server.release_newest()
    local answer = table.remove(held)
    if answer then
      answer()
    end
    server.waiting = #held
  end

  --- Drop held answers without sending them: the oldest `count`, or all.
  function server.drop(count_)
    for _ = 1, count_ or #held do
      table.remove(held, 1)
    end
    server.waiting = #held
  end

  --- The server dies: no answers, no goodbye. Neovim reports a status other
  --- than 0 as a warning.
  function server.crash(status)
    leave(status or 1, 0)
  end

  --- Start the server for a buffer (0 for the current one). Unless its
  --- answers are being held, wait until it is attached. Returns the
  --- client's id.
  function server.attach(buf)
    buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
    local id = assert(vim.lsp.start({ name = server.name, cmd = server.cmd }, {
      bufnr = buf,
      reuse_client = function()
        return false
      end,
    }))
    server.client_id = id
    if not server.held then
      vim.wait(2000, function()
        local client = vim.lsp.get_client_by_id(id)
        return client ~= nil and client.initialized == true and vim.lsp.buf_is_attached(buf, id)
      end, 5)
    end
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
