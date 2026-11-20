-- The Vim options the plugin takes over when it is set up, each behind a
-- switch in the `options` table (|crease-options|).
--
-- The fold options are local to a window, and every window holds two
-- values of each: the one in force, and the one a buffer opened in it later
-- starts with. There is no value above the windows. Vim also remembers,
-- for every buffer a window has shown, the values that window had for it,
-- and puts them back when the buffer is shown there again. So no setting
-- made once reaches every window that matters, and one made widely
-- reaches windows it should not: a file that asks for marker folds would
-- open with them all open.
--
-- The plugin therefore sets nothing in advance. It takes a window over
-- when a file is shown in it, if the window folds a way nobody chose.
local M = {}

local config = require("crease.config")

--- What 'foldexpr' is set to.
M.foldexpr = "v:lua.require'crease'.foldexpr()"

--- Fold expressions that are nobody's choice: Vim's default, and the one
--- Neovim's Lua filetype plugin gives every Lua file.
local unchosen = { ["0"] = true, ["v:lua.vim.treesitter.foldexpr()"] = true }

--- Make the current window fold the plugin's way, with its folds open,
--- unless
---  - it shows something that is not a file (help, a terminal, a prompt);
---  - it already does: its fold level may be someone's `zM` by now;
---  - it folds a way somebody chose for it: a method other than Vim's
---    manual default (diff mode, a modeline's markers), or an expression of
---    its own (a `:setlocal`, a filetype plugin asked to fold).
--- A way that is merely what the window starts every buffer with is not a
--- choice made for this one, and gives way.
---
--- With `again`, only a window that folds by an expression already is
--- looked at: one the plugin had, whose expression a filetype plugin has
--- just replaced.
---@param again? boolean
local function take(again)
  local want = config.options.options
  local method, expr = vim.wo.foldmethod, vim.wo.foldexpr
  if not want.foldexpr or vim.bo.buftype ~= "" or (method == "expr" and expr == M.foldexpr) then
    return
  elseif again and method ~= "expr" then
    return
  end
  local free = method == "manual" or (method == "expr" and unchosen[expr])
  local follows = method == vim.go.foldmethod and (method ~= "expr" or expr == vim.go.foldexpr)
  if not (free or follows) then
    return
  end
  vim.wo[0][0].foldmethod, vim.wo[0][0].foldexpr = "expr", M.foldexpr
  -- Vim's default closes every fold of a file as it opens; any other
  -- value is someone's choice
  if want.foldlevel and vim.wo.foldlevel == 0 then
    vim.wo[0][0].foldlevel = 99
  end
end

--- Take over the windows showing the buffer, or every window (see `take`).
---@param buf? integer
---@param again? boolean
function M.claim(buf, again)
  for _, win in ipairs(buf and vim.fn.win_findbuf(buf) or vim.api.nvim_list_wins()) do
    vim.api.nvim_win_call(win, function()
      take(again)
    end)
  end
end

--- Take the windows there are, and each one a file is shown in from now
--- on: when a buffer enters a window (by then its modeline has been read,
--- and Vim has put back what the window had for the buffer before, if
--- anything), and when a session has been loaded (which sets what it
--- saved). A filetype set on a buffer that is already shown brings no such
--- moment, and its filetype plugin may have replaced the expression: that
--- is put right too.
function M.setup()
  local group = vim.api.nvim_create_augroup("crease_options", { clear = true })
  if not config.options.options.foldexpr then
    return
  end
  -- The windows there are. While Neovim is starting, a window may already
  -- stand for a file it has yet to read, modeline and all: that waits.
  if vim.v.vim_did_enter == 1 then
    M.claim()
  else
    vim.api.nvim_create_autocmd("VimEnter", {
      group = group,
      once = true,
      callback = function()
        M.claim()
      end,
    })
  end
  vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType" }, {
    group = group,
    callback = function(ev)
      M.claim(ev.buf, ev.event == "FileType")
    end,
  })
  vim.api.nvim_create_autocmd("SessionLoadPost", {
    group = group,
    callback = function()
      M.claim()
    end,
  })
end

return M
