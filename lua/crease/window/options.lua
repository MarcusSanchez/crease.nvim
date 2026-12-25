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
--
-- And what the rest of the plugin asks of a window: whether it folds the
-- plugin's way (M.ours), and whether it draws its closed folds the
-- plugin's way (M.draws).
local M = {}

local config = require("crease.config")
local guard = require("crease.guard")

--- What 'foldexpr' is set to.
M.foldexpr = "v:lua.require'crease'.foldexpr()"

--- What 'foldtext' is set to.
M.foldtext = "v:lua.require'crease'.foldtext()"

--- What each text asked about comes to, read as a call.
local written = {} ---@type table<string, string>

--- Whether an option's text is `call` (one of the two above), as it
--- stands or written another way that Vim takes for the same call: the
--- module's name in brackets, in either quote marks; the line's number
--- said outright (`v:lnum`); blanks inside the brackets. (An option is asked
--- about at every key: what a text comes to is kept.)
---@param text string
---@param call string
---@return boolean
local function same(text, call)
  if text == call then
    return true
  end
  local comes_to = written[text]
  if not comes_to then
    comes_to = text
      :gsub("%(%s+", "(")
      :gsub("%s+%)", ")")
      :gsub("^v:lua%.require%((['\"])crease%1%)%.", "v:lua.require'crease'.")
      :gsub("%(v:lnum%)$", "()")
    written[text] = comes_to
  end
  return comes_to == call
end

--- Fold expressions that are nobody's choice: Vim's default, and the one
--- Neovim's Lua filetype plugin gives every Lua file.
local unchosen = { ["0"] = true, ["v:lua.vim.treesitter.foldexpr()"] = true }

--- Whether the current window shows a file, or what may become one (a new,
--- empty buffer): not help, a terminal, a prompt, a directory listing.
--- (The file the plugin starts in asks the same of a buffer while it
--- waits, with no part loaded: crease, `file`.)
local function file()
  return vim.bo.buftype == "" and vim.fn.isdirectory(vim.api.nvim_buf_get_name(0)) == 0
end

--- Whether a window folds the plugin's way: by an expression, and that
--- expression the plugin's own, written as above or another way that is
--- the same call (the current window, if none is given).
--- This is what the plugin takes over and gives back. A window whose own
--- expression calls the plugin's does not fold the plugin's way in this
--- sense, and its folds are the plugin's to work out all the same, its
--- fold keys acting by region: see `folds` of crease.ranges.expr.
---@param win? integer
---@return boolean
local function ours(win)
  local wo = vim.wo[win or 0]
  return wo.foldmethod == "expr" and same(wo.foldexpr, M.foldexpr)
end

--- Whether a window draws its closed folds the plugin's way: its
--- 'foldtext' is the plugin's, written as above or another way that is
--- the same call (the current window, if none is given).
--- Only there is the caret at work, and are flash's labels drawn.
---@param win? integer
---@return boolean
local function draws(win)
  return same(vim.wo[win or 0].foldtext, M.foldtext)
end

M.ours, M.draws = ours, draws

--- The buffers the plugin has made a window fold its way for, and those
--- it has given its fold line for. The values go where the buffer goes,
--- with no word to anybody: Vim keeps a window's values for every buffer
--- it has shown and puts them back, hands a buffer's last ones to a
--- window that shows it for the first time, and copies them to a window
--- split from one. So a window that folds the plugin's way for such a
--- buffer does so by the plugin's doing, wherever its values came from:
--- that is what a later setup() with a switch off, or a mark that keeps a
--- window out, gives back. What somebody set by hand for a buffer the
--- plugin never took is not among them.
local taken, drawn = {}, {} ---@type table<integer, true>, table<integer, true>

--- Whether the buffer in the current window is in `record`; with `now`,
--- it is from here on (until it is wiped out: its values may be kept for
--- a window that does not show it).
---@param record table<integer, true>
---@param now? boolean
local function recorded(record, now)
  local buf = vim.api.nvim_get_current_buf()
  record[buf] = record[buf] or now or nil
  return record[buf] == true
end

--- The windows that have been given back, each for the buffers it was
--- given back for: its folds, and its fold line. What such a window has
--- from then on is its user's, set by hand, until the plugin takes the
--- window again.
local back = { folds = {}, line = {} } ---@type table<string, table<integer, table<integer, true>>>

--- Whether the current window has been given back (`what`: "folds" or
--- "line") for the buffer it shows; with `now` given, that it has or has
--- not from here on.
---@param what "folds"|"line"
---@param now? boolean
local function returned(what, now)
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local wins = back[what]
  if now ~= nil then
    wins[win] = wins[win] or {}
    wins[win][buf] = now or nil
  end
  return wins[win] ~= nil and wins[win][buf] == true
end

--- The buffers each window has been seen with: a file's folds are opened
--- once, when a window first shows it, and after that its fold level is
--- its user's (`zM` stays `zM` when the file is read again).
local seen = {} ---@type table<integer, table<integer, true>>

--- The fold level each buffer was last left with, in a window that
--- folded the plugin's way. Vim hands a buffer's values to the window
--- that comes to show it next: a fold level of 0 that the buffer was left
--- with is its user's there too (a `zM`), and no file just opened.
local left = {} ---@type table<integer, integer>

--- The cursor is leaving the current window, or the buffer in it: its
--- fold level is the one the buffer was last left with.
local function leaving()
  if ours() then
    left[vim.api.nvim_get_current_buf()] = vim.wo.foldlevel
  end
end

--- Whether a fold level of 0 is the buffer's own, for a window that has
--- come to show it: another window has it so now, folding the plugin's
--- way; or none shows it so, and it was last left so.
local function shut(win, buf)
  local shown = false
  for _, other in ipairs(vim.fn.win_findbuf(buf)) do
    if other ~= win and ours(other) then
      if vim.wo[other].foldlevel == 0 then
        return true
      end
      shown = true
    end
  end
  return not shown and left[buf] == 0
end

--- Whether the current window, or the buffer in it, is marked to be kept
--- out: `w:crease_disable` or `b:crease_disable`, true or a number that
--- is not 0.
local function kept_out()
  local function marked(value)
    return value == true or (type(value) == "number" and value ~= 0)
  end
  return marked(vim.w.crease_disable) or marked(vim.b.crease_disable)
end

--- Give the current window back, if the plugin took it and it folds the
--- plugin's way still: it folds again the way it starts every buffer.
--- Once: set to the plugin's way by hand after that, it stays so.
local function give_back()
  if recorded(taken) and ours() and not returned("folds") then
    vim.cmd("noautocmd setlocal foldmethod< foldexpr< foldlevel<")
    -- (taken again, its folds start open again)
    local shown = seen[vim.api.nvim_get_current_win()]
    if shown then
      shown[vim.api.nvim_get_current_buf()] = nil
    end
    left[vim.api.nvim_get_current_buf()] = nil
  end
  returned("folds", true)
end

--- Whether the current window folds a way nobody chose for it: Vim's
--- manual default or an expression that is nobody's, or the way the window
--- starts every buffer with.
local function free()
  local method, expr = vim.wo.foldmethod, vim.wo.foldexpr
  local nobodys = method == "manual" or (method == "expr" and unchosen[expr])
  local follows = method == vim.go.foldmethod and (method ~= "expr" or expr == vim.go.foldexpr)
  return nobodys or follows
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
  if not config.options.options.foldexpr or kept_out() then
    give_back()
    return false
  elseif not file() then
    return false
  elseif ours() then
    -- (the plugin's still, by what the window had for a buffer before:
    -- its doing as much as if it had been set now)
    recorded(taken, true)
    returned("folds", false)
    return true
  end
  if not free() then
    return false
  end
  vim.wo[0][0].foldmethod, vim.wo[0][0].foldexpr = "expr", M.foldexpr
  recorded(taken, true)
  returned("folds", false)
  return true
end

--- Whether a window, or the buffer in it, is marked to be kept out. A
--- mark acts when a file is next shown in the window: until then a window
--- the plugin has is the plugin's still.
---@param win integer
function M.marked(win)
  return vim.api.nvim_win_call(win, kept_out)
end

--- How a window stands with the plugin, for the health check: "ours"
--- (it folds the plugin's way); else "kept out" (by a mark), "off"
--- (`options.foldexpr` is), "no file", "free" (it folds a way nobody
--- chose, and would be taken) or "chosen".
---@param win integer
---@return "ours"|"kept out"|"off"|"no file"|"free"|"chosen"
function M.standing(win)
  return vim.api.nvim_win_call(win, function()
    if ours() then
      return "ours"
    elseif kept_out() then
      return "kept out"
    elseif not config.options.options.foldexpr then
      return "off"
    elseif not file() then
      return "no file"
    end
    return free() and "free" or "chosen"
  end)
end

--- The fold line goes with the folds. Have the current window draw its
--- closed folds the plugin's way if it folds the plugin's way, unless it
--- draws them a way of its own (a 'foldtext' that is neither Vim's default
--- nor what the window starts every buffer with). A window that has the
--- plugin's fold line and folds another way by now gives it back: diff
--- mode folds what did not change, which is no block of code.
local function draw()
  local text = vim.wo.foldtext
  if not (config.options.options.foldtext and config.options.line.enabled) then
    -- switched off: the fold line the plugin gave is given back, once
    if recorded(drawn) and same(text, M.foldtext) and not returned("line") then
      vim.cmd("noautocmd setlocal foldtext<")
    end
    returned("line", true)
  elseif ours() then
    if text == "foldtext()" or text == vim.go.foldtext then
      vim.wo[0][0].foldtext = M.foldtext
    end
    if draws() then
      recorded(drawn, true)
      returned("line", false)
    end
  elseif same(text, M.foldtext) then
    vim.cmd("noautocmd setlocal foldtext<")
  end
end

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
  local first = anew or not (seen[win][buf] or shut(win, buf))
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
local function claim(buf, how)
  for _, win in ipairs(buf and vim.fn.win_findbuf(buf) or vim.api.nvim_list_wins()) do
    vim.api.nvim_win_call(win, function()
      local taken = take()
      draw()
      if taken and how then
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
      draw()
    end)
  end
end

--- 'diff' was set. Diff mode switched off puts back the options from
--- before it, which may be from before the plugin: every window is
--- taken again, a moment later. Switched on, it folds its own way, and
--- the fold line is Vim's again (`draw` gives it back).
local function diff_set()
  if not vim.v.option_new or vim.v.option_new == 0 or vim.v.option_new == "0" then
    vim.schedule(guard.wrap("the windows taken again after diff mode", function()
      claim(nil, "shown")
    end))
  else
    draw()
  end
end

--- A window has closed: what is kept of it here is forgotten. Or a
--- buffer is deleted or wiped out: no window has been seen with it, and
--- the fold level it was left with is forgotten (a buffer deleted and
--- opened again is a file opened again); wiped out, it is no more of
--- the buffers taken or drawn for, nor of those a window was given back
--- for.
local function forget(ev)
  local win = tonumber(ev.match)
  if ev.event == "WinClosed" then
    seen[win], back.folds[win], back.line[win] = nil, nil, nil
    return
  end
  for _, buffers in pairs(seen) do
    buffers[ev.buf] = nil
  end
  left[ev.buf] = nil
  if ev.event == "BufWipeout" then
    taken[ev.buf], drawn[ev.buf] = nil, nil
    for _, wins in pairs(back) do
      for _, buffers in pairs(wins) do
        buffers[ev.buf] = nil
      end
    end
  end
end

--- Take the windows there are, and each one a file is shown in from now
--- on: when a buffer enters a window (by then its modeline has been read,
--- and Vim has put back what the window had for the buffer before, if
--- anything), and when a session has been loaded (which sets what it
--- saved). A filetype set on a buffer that is already shown brings no such
--- moment, and its filetype plugin may have replaced the expression, or
--- taken back a way of folding of its own: that is put right too.
---@param reading? integer a buffer that is being read as the plugin starts: its window waits for the buffer to be shown
function M.setup(reading)
  local group = vim.api.nvim_create_augroup("crease_options", { clear = true })
  local switches = config.options.options
  if not (switches.foldexpr or (switches.foldtext and config.options.line.enabled)) then
    -- all switched off: what an earlier setup() took is given back, and a
    -- buffer that is out of sight now when it is shown again (Vim puts
    -- back what its window had for it)
    claim()
    if next(taken) or next(drawn) then
      vim.api.nvim_create_autocmd("BufWinEnter", {
        group = group,
        callback = guard.wrap("a window given back as its buffer is shown", function(ev)
          claim(ev.buf)
        end),
      })
    end
    return
  end
  -- The windows there are. While Neovim is starting, a window may already
  -- stand for a file it has yet to read, modeline and all: that waits. So
  -- does the window of a buffer that is being read as the plugin starts
  -- (`reading`): it is taken when the buffer is shown, its modeline read.
  if vim.v.vim_did_enter == 1 then
    local there = {} ---@type table<integer, true>
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      there[vim.api.nvim_win_get_buf(win)] = true
    end
    for buf in pairs(there) do
      if buf ~= reading then
        claim(buf, "shown")
      end
    end
  else
    vim.api.nvim_create_autocmd("VimEnter", {
      group = group,
      once = true,
      callback = guard.wrap("the windows taken once Neovim has started", function()
        claim(nil, "shown")
      end),
    })
  end
  vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType" }, {
    group = group,
    callback = guard.wrap("a window taken as its buffer is shown or its filetype set", function(ev)
      claim(ev.buf, ev.event == "BufWinEnter" and "shown" or nil)
    end),
  })
  vim.api.nvim_create_autocmd("SessionLoadPost", {
    group = group,
    callback = guard.wrap("the windows taken anew after a session", function()
      claim(nil, "anew")
    end),
  })
  vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, {
    group = group,
    callback = guard.wrap("a buffer's fold level noted as it is left", leaving),
  })
  -- what is no file is found out late: a terminal is one only after it
  -- has entered its window, a scratch buffer when its maker says so
  vim.api.nvim_create_autocmd("TermOpen", {
    group = group,
    callback = guard.wrap("a terminal's window given back", function(ev)
      release(ev.buf)
    end),
  })
  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = "buftype",
    callback = guard.wrap("a window given back as its buffer is made no file", function(ev)
      release(ev.buf ~= 0 and ev.buf or vim.api.nvim_get_current_buf())
    end),
  })
  -- (diff mode switched on or off)
  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = "diff",
    callback = guard.wrap("the fold line and the windows as diff mode is set", diff_set),
  })
  -- a window told by hand to fold another way, or the plugin's way again:
  -- the fold line goes and comes with the folds
  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = { "foldmethod", "foldexpr" },
    callback = guard.wrap("the fold line given or taken as the folding is set", draw),
  })
  vim.api.nvim_create_autocmd({ "WinClosed", "BufDelete", "BufWipeout" }, {
    group = group,
    callback = guard.wrap("a window or a buffer gone, forgotten by the options", forget),
  })
end

return M
