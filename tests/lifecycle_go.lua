-- A buffer's life with a real server: gopls and the Go fixture through a
-- file read again, the server stopped and started, and a Neovim in which
-- gopls had the file before the plugin was set up. (What is staged on the
-- stand-in server in tests/lifecycle.lua, as far as a real one can be made
-- to do it on demand.)
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local ranges = require("crease.ranges")
local folds = require("crease.window.folds")

require("crease").setup()
local rebuilt = {}
vim.api.nvim_create_autocmd("User", {
  pattern = "CreaseRebuilt",
  callback = function(ev)
    rebuilt[#rebuilt + 1] = ev.data.buf
  end,
})

lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  local check = t.check
  local buf = vim.api.nvim_get_current_buf()
  local function spans(list)
    local out = {}
    for _, r in ipairs(list or {}) do
      out[#out + 1] = (r[1] or r.start) .. ".." .. (r[2] or r.stop)
    end
    return table.concat(out, " ")
  end
  local function known()
    return ranges.has(0) and spans(ranges.ranges(0)) or "none"
  end
  local function closed()
    return spans(folds.closed(0))
  end
  -- the fixture's folds, as tests/live_go.lua works them out
  local normalised = "3..6 8..9 10..13 15..23 16..22 16..18 18..22 18..20 20..22 25..33 26..29 30..32"
  local function settled()
    vim.wait(30000, function()
      return known() == normalised
    end, 20)
    t.wait(50)
  end
  settled()
  check("gopls folds the file, and its imports close", { known(), closed(), rebuilt }, { normalised, "3..6", { buf } })

  -- a file read again ------------------------------------------------------------------

  check("a function closed by hand", folds.close_exact(10, 13), true)
  rebuilt = {}
  vim.cmd("silent edit!")
  check("a file read again has no server folds for the moment", known(), "none")
  settled()
  check("the server's folds are back, and announced as a rebuild", { known(), rebuilt }, { normalised, { buf } })
  -- (Vim itself forgets which folds were closed when a file is read again
  -- this way, whatever folds them: what was closed is kept as the buffer
  -- is unloaded, and closed again)
  check(
    "the imports close as they did when the file was opened, and what was closed by hand is closed again",
    closed(),
    "3..6 10..13"
  )
  vim.cmd("normal! zR")

  -- the server stopped, and started again --------------------------------------------------

  local client = assert(vim.lsp.get_clients({ bufnr = 0, name = "gopls" })[1])
  local first = client.id
  client:stop()
  vim.wait(10000, function()
    return vim.lsp.get_client_by_id(first) == nil
  end, 20)
  t.wait(50)
  check("with gopls stopped the buffer has no server folds", known(), "none")
  check("and still folds, by the other sources", vim.fn.foldlevel(11) > 0, true)
  rebuilt = {}
  vim.cmd("silent edit")
  settled()
  local second = vim.lsp.get_clients({ bufnr = 0, name = "gopls" })[1]
  check("gopls started again folds it again", {
    second ~= nil and second.id ~= first,
    known(),
    rebuilt,
  }, { true, normalised, { buf } })
  check("the file was read again to start it: its imports close as when it was opened", closed(), "3..6")

  -- gopls there before the plugin ------------------------------------------------------------

  local child = lib.child({
    cwd = t.fixtures .. "/go",
    init = ("dofile(%q)\n"):format(here .. "/bench.lua"),
    args = { "main.go" },
  })
  local attached = child.lua(
    "return vim.wait(30000, function() return #vim.lsp.get_clients({ bufnr = 0, name = 'gopls' }) == 1 end, 50)"
  )
  check("in a Neovim without setup(), gopls has the file and nothing folds by it", {
    attached,
    child.lua("return require('crease.ranges').has(0)"),
  }, { true, false })
  child.lua("require('crease').setup()")
  local late = child.lua([[
    local ranges = require("crease.ranges")
    vim.wait(30000, function()
      return ranges.has(0)
    end, 20)
    local out = {}
    for _, r in ipairs(ranges.ranges(0) or {}) do
      out[#out + 1] = r[1] .. ".." .. r[2]
    end
    local closed = {}
    for _, fold in ipairs(require("crease.window.folds").closed(0)) do
      closed[#closed + 1] = fold.start .. ".." .. fold.stop
    end
    return { table.concat(out, " "), table.concat(closed, " "), vim.wo.foldexpr }
  ]])
  check(
    "a late setup() asks gopls: the same folds, the imports closed, the window folding the plugin's way",
    late,
    { normalised, "3..6", require("crease.window.options").foldexpr }
  )
  child.stop()
end)
