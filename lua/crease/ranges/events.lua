-- What is done as a language server comes to a buffer, is told of a
-- change, or leaves; as a buffer comes to be in a language whose own
-- regions fold it; and as a buffer whose first folds came before any
-- window showed it is shown.
local M = {}

local api = vim.api
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local listening = require("crease.ranges.listen")
local rebuild = require("crease.ranges.rebuild")
local regions = require("crease.ranges.regions")
local server = require("crease.ranges.server")
local state = require("crease.ranges.state")
local states, kept, alone = state.states, listening.kept, regions.alone
local gone, text_of, update = rebuild.gone, rebuild.text_of, rebuild.update
local autofolded, autofold = rebuild.autofolded, rebuild.autofold
local apply, ask, supports = server.apply, server.ask, server.supports

--- A server that folds has the buffer: keep its ranges for it from here
--- on, and ask for them.
local function attach(buf, client)
  if not supports(client, buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  kept(buf)
  ask(buf, client)
end

--- The buffers that are being read and that no window has shown yet.
--- (Noted as a file begins to be read, and forgotten as its buffer is
--- unloaded, by what crease.ranges registers.)
local loading = {} ---@type table<integer, true?>

--- A buffer in a language whose regions fold a file by themselves, read
--- from its syntax tree: they fold it from here on, a server or none.
--- And a buffer that is in such a language no more, with no server to
--- fold it, has Neovim's own folds back.
local function grown(buf)
  if not api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  local st = states[buf]
  if alone(buf) then
    st = kept(buf)
    if not st.tree then
      -- (a file's regions are read as its filetype is set, which is
      -- before a window has shown it: what a first answer brings about,
      -- kept folds closed again and imports closed, waits for that)
      st.tree, st.unshown = true, loading[buf]
      apply(buf, st)
    end
  elseif st and st.tree then
    st.tree = nil
    if next(st.answers) == nil then
      states[buf] = nil
      update(buf)
    else
      -- (a server has answered for it, and was passed over until now:
      -- what it said folds the buffer from here on)
      apply(buf, st)
    end
  end
end

--- Set up late, with servers already there: no LspAttach is coming for
--- the buffers they have. (Where nobody has loaded Neovim's module for
--- language servers there is no server, and the module is not loaded for
--- the asking. Loaded, it is known to Lua by its name, or is a field of
--- `vim` already. Both are asked: asked for by its name alone it is no
--- field yet, and somebody may empty the name with servers still there.)
local function attach_those_there()
  for _, client in ipairs((package.loaded["vim.lsp"] or rawget(vim, "lsp")) and vim.lsp.get_clients() or {}) do
    for buf in pairs(client.attached_buffers) do
      local st = states[buf]
      if api.nvim_buf_is_loaded(buf) and not (st and st.answers[client.id]) then
        attach(buf, client)
      end
    end
  end
end

--- A change of text has been told to a server: ask it for the folds of
--- the text as it is now.
local function told(ev)
  local m = ev.data.method
  if m ~= "textDocument/didChange" and m ~= "textDocument/didOpen" then
    return
  end
  local client = vim.lsp.get_client_by_id(ev.data.client_id)
  if not client then
    return
  end
  -- (the buffer is the document the server was told of. The event's own
  -- buffer is the current one on Neovim 0.11, whichever buffer changed:
  -- a file changed while another is current would keep its old folds.
  -- Where the event's buffer need not be that document, it is looked for
  -- among the client's buffers and not by its name: a buffer with no
  -- name cannot be found by one, and has the same address to a server as
  -- every other such buffer. Of several with one address, the one told
  -- of is at the version the notification names.)
  local document = ev.data.params and ev.data.params.textDocument
  local uri = document and document.uri
  local bufs = { ev.buf }
  if uri and (vim.fn.has("nvim-0.12") == 0 or vim.uri_from_bufnr(ev.buf) ~= uri) then
    local same = {}
    for buf in pairs(client.attached_buffers or {}) do
      if api.nvim_buf_is_valid(buf) and vim.uri_from_bufnr(buf) == uri then
        same[#same + 1] = buf
      end
    end
    bufs = vim.tbl_filter(function(buf)
      return #same == 1 or vim.lsp.util.buf_versions[buf] == document.version
    end, same)
    bufs = #bufs > 0 and bufs or same
  end
  for _, buf in ipairs(bufs) do
    if states[buf] and supports(client, buf) then
      ask(buf, client)
    end
  end
end

--- A server has left the buffer: without its folds from here on, and
--- without any if it was the last that folded it.
local function left(ev)
  local st, leaving = states[ev.buf], vim.lsp.get_client_by_id(ev.data.client_id)
  if not st or (leaving and not supports(leaving, ev.buf)) then
    return -- no server folds here, or none of them this server's
  end
  st.answers[ev.data.client_id] = nil
  for _, c in ipairs(vim.lsp.get_clients({ bufnr = ev.buf })) do
    if c.id ~= ev.data.client_id and supports(c, ev.buf) then
      -- another server still folds the buffer: its ranges alone, now
      vim.schedule(guard.wrap("the folds of the servers that remain, after one has gone", function()
        if states[ev.buf] == st and api.nvim_buf_is_loaded(ev.buf) then
          apply(ev.buf, st)
        end
      end))
      return
    end
  end
  if st.tree then
    -- (its own regions fold it still: they alone, now)
    vim.schedule(guard.wrap("a file's own regions alone, after its server has gone", function()
      if states[ev.buf] == st and api.nvim_buf_is_loaded(ev.buf) then
        apply(ev.buf, st)
      end
    end))
    return
  end
  if api.nvim_buf_is_loaded(ev.buf) then
    gone[ev.buf] = { text = text_of(ev.buf), closed = folds.snapshot(ev.buf) }
  end
  states[ev.buf] = nil -- back to treesitter's folds
  vim.schedule(guard.wrap("Neovim's own folds back, after the last server has gone", function()
    if api.nvim_buf_is_valid(ev.buf) then
      update(ev.buf)
    end
  end))
end

--- A buffer whose first answer came while no window showed it is shown:
--- its imports are closed now.
local function shown(ev)
  loading[ev.buf] = nil
  local st = states[ev.buf]
  if st and (st.unshown or not autofolded[ev.buf]) then
    vim.schedule(guard.wrap("a buffer's first folds, a moment after it is shown", function()
      if not api.nvim_buf_is_valid(ev.buf) then
        return
      elseif states[ev.buf] == st and st.unshown then
        -- (regions read from a syntax tree before any window showed the
        -- buffer the plugin's way: this is their first rebuild, with
        -- what goes with one: kept folds closed, imports closed)
        st.unshown = nil
        update(ev.buf, st)
      else
        autofold(ev.buf)
      end
    end))
  end
end

M.attach, M.attach_those_there, M.grown = attach, attach_those_there, grown
M.told, M.left, M.shown, M.loading = told, left, shown, loading

return M
