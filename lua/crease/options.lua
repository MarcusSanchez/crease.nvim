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
-- when a file is shown in it, if the window folds a way nobody chose, and
-- opens that file's folds once.
local M = {}

local config = require("crease.config")

--- What 'foldexpr' is set to.
M.foldexpr = "v:lua.require'crease'.foldexpr()"

--- Fold expressions that are nobody's choice: Vim's default, and the one
--- Neovim's Lua filetype plugin gives every Lua file.
local unchosen = { ["0"] = true, ["v:lua.vim.treesitter.foldexpr()"] = true }

--- Whether the current window shows a file, or what may become one (a new,
--- empty buffer): not help, a terminal, a prompt, a directory listing.
local function file()
  return vim.bo.buftype == "" and vim.fn.isdirectory(vim.api.nvim_buf_get_name(0)) == 0
end

local function ours()
  return vim.wo.foldmethod == "expr" and vim.wo.foldexpr == M.foldexpr
end

--- Make the current window fold the plugin's way, unless
---  - it shows something that is not a file;
---  - it folds a way somebody chose for it: a method other than Vim's
---    manual default (diff mode, a modeline's markers), or an expression of
---    its own (a `:setlocal`, a filetype plugin asked to fold).
--- A way that is merely what the window starts every buffer with is not a
--- choice made for this one, and gives way.
---@return boolean whether it folds the plugin's way now
local function take()
  if not config.options.options.foldexpr or not file() then
    return false
  elseif ours() then
    return true
  end
  local method, expr = vim.wo.foldmethod, vim.wo.foldexpr
  local free = method == "manual" or (method == "expr" and unchosen[expr])
  local follows = method == vim.go.foldmethod and (method ~= "expr" or expr == vim.go.foldexpr)
  if not (free or follows) then
    return false
  end
  vim.wo[0][0].foldmethod, vim.wo[0][0].foldexpr = "expr", M.foldexpr
  return true
end

--- The buffers each window has been seen with: a file's folds are opened
--- once, when a window first shows it, and after that its fold level is
--- its user's (`zM` stays `zM` when the file is read again).
local seen = {} ---@type table<integer, table<integer, true>>

--- Open the folds of the file the current window has just been given.
--- Vim's default closes every fold of a file as it opens; any other level
--- is someone's choice, and so is 'foldlevelstart', which is how Vim is
--- told what a file's folds start as.
---@param anew? boolean as if the window had not shown the buffer before
local function open(anew)
  if not config.options.options.foldlevel then
    return
  end
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  seen[win] = seen[win] or {}
  local first = anew or not seen[win][buf]
  seen[win][buf] = true
  if first and vim.o.foldlevelstart < 0 and vim.wo.foldlevel == 0 then
    vim.wo[0][0].foldlevel = 99
  end
end

--- Take over the windows showing the buffer, or every window (see `take`).
--- `how`: "shown" when a file has entered the window, and its folds are to
--- start open; "anew" when the fold level has been set from outside since
--- (a session loaded); nothing where only the way of folding is in
--- question (a filetype set: the file is the one the window had).
---@param buf? integer
---@param how? "shown"|"anew"
function M.claim(buf, how)
  for _, win in ipairs(buf and vim.fn.win_findbuf(buf) or vim.api.nvim_list_wins()) do
    vim.api.nvim_win_call(win, function()
      if take() and how then
        open(how == "anew")
      end
    end)
  end
end

--- Give back the windows showing a buffer that turned out to be no file (a
--- terminal, a buffer made into a scratch buffer after it was shown): each
--- folds again the way it starts every buffer.
---@param buf integer
local function release(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    vim.api.nvim_win_call(win, function()
      if ours() and not file() then
        vim.cmd("noautocmd setlocal foldmethod< foldexpr< foldlevel<")
      end
    end)
  end
end

--- Take the windows there are, and each one a file is shown in from now
--- on: when a buffer enters a window (by then its modeline has been read,
--- and Vim has put back what the window had for the buffer before, if
--- anything), and when a session has been loaded (which sets what it
--- saved). A filetype set on a buffer that is already shown brings no such
--- moment, and its filetype plugin may have replaced the expression, or
--- taken back a way of folding of its own: that is put right too.
function M.setup()
  local group = vim.api.nvim_create_augroup("crease_options", { clear = true })
  if not config.options.options.foldexpr then
    return
  end
  -- The windows there are. While Neovim is starting, a window may already
  -- stand for a file it has yet to read, modeline and all: that waits.
  if vim.v.vim_did_enter == 1 then
    M.claim(nil, "shown")
  else
    vim.api.nvim_create_autocmd("VimEnter", {
      group = group,
      once = true,
      callback = function()
        M.claim(nil, "shown")
      end,
    })
  end
  vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType" }, {
    group = group,
    callback = function(ev)
      M.claim(ev.buf, ev.event == "BufWinEnter" and "shown" or nil)
    end,
  })
  vim.api.nvim_create_autocmd("SessionLoadPost", {
    group = group,
    callback = function()
      M.claim(nil, "anew")
    end,
  })
  -- what is no file is found out late: a terminal is one only after it
  -- has entered its window, a scratch buffer when its maker says so
  vim.api.nvim_create_autocmd("TermOpen", {
    group = group,
    callback = function(ev)
      release(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = "buftype",
    callback = function(ev)
      release(ev.buf ~= 0 and ev.buf or vim.api.nvim_get_current_buf())
    end,
  })
  -- diff mode switched off puts back the options from before it, which
  -- may be from before the plugin
  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = "diff",
    callback = function()
      if not vim.v.option_new or vim.v.option_new == 0 or vim.v.option_new == "0" then
        vim.schedule(function()
          M.claim(nil, "shown")
        end)
      end
    end,
  })
  -- (a buffer deleted and opened again is a file opened again)
  vim.api.nvim_create_autocmd({ "WinClosed", "BufDelete", "BufWipeout" }, {
    group = group,
    callback = function(ev)
      if ev.event == "WinClosed" then
        seen[tonumber(ev.match)] = nil
      else
        for _, buffers in pairs(seen) do
          buffers[ev.buf] = nil
        end
      end
    end,
  })
end

return M
