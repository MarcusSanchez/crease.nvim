-- Entry points Neovim calls and does not listen to. An error raised inside
-- a fold expression or a fold text is swallowed: no message, nothing in
-- v:errmsg, the folds are just gone. So those run through here: the first
-- error of each is kept, said once, and shown by :checkhealth. What the
-- plugin has Neovim call at an event, a moment later or as a buffer changes
-- runs through here too (M.wrap): an error in an autocommand Neovim does
-- say, and says again every time. What a key runs goes through here as
-- well (M.key), and the key then fails as a key of Vim's fails (M.fail);
-- what a function of the user's own, or of another plugin's, raises in it
-- is theirs (M.theirs).
--
-- And an error of Vim's own, said to the user as Vim says it (M.say).
local M = {}

---@type table<string, string> what failed -> the first error, with its traceback
M.errors = {}

---@type table<string, integer> what failed -> how many times
M.counts = {}

--- An error as text with where it was raised. Anything can be raised, not
--- only a string: an object that has a word for itself says it.
local function describe(err)
  local text = err
  if type(err) ~= "string" then
    local meta = getmetatable(err)
    text = (meta and meta.__tostring) and tostring(err) or vim.inspect(err, { newline = " ", indent = "" })
  end
  return debug.traceback(text, 2)
end

--- What marks an error as somebody else's (M.theirs).
local theirs = {}

--- What is made of an error raised under each name: where it was raised
--- for the first, nothing more for the rest. (One function a name, made
--- once: the guard is called at every key.)
local handlers = {} ---@type table<string, fun(err: any): any>

local function handler(what)
  local made = handlers[what]
  if not made then
    -- (where it was raised is worked out for the first failure only: a
    -- fold expression that fails does so on every line, at every rebuild)
    made = function(err)
      if getmetatable(err) == theirs then
        return err
      end
      return M.errors[what] == nil and describe(err) or true
    end
    handlers[what] = made
  end
  return made
end

--- Call `fn` with the arguments given. If it raises, remember the error
--- under `what` (the first time) and say so (once). An error that is
--- somebody else's (M.theirs) is none of that: it is raised again, as it
--- was.
---@param what string the entry point, as a reader would name it
---@param fn function
---@return boolean ok, any result what `fn` returned, if it did not raise
function M.try(what, fn, ...)
  local ok, result = xpcall(fn, handler(what), ...)
  if ok then
    return true, result
  elseif getmetatable(result) == theirs then
    error(result[1], 0)
  end
  M.counts[what] = (M.counts[what] or 0) + 1
  if not M.errors[what] then
    M.errors[what] = result
    local first = result:match("^[^\n]*")
    vim.schedule(function()
      vim.notify(("crease: %s failed, and will not say so again: %s"):format(what, first), vim.log.levels.ERROR)
    end)
  end
  return false
end

--- The same, returning what `fn` returns, or `fallback` if it raises.
---@param what string
---@param fallback any
---@param fn function
function M.call(what, fallback, fn, ...)
  local ok, result = M.try(what, fn, ...)
  if ok then
    return result
  end
  return fallback
end

--- `fn` as Neovim is to call it at an event: through `M.try` under
--- `what`. What `fn` returns is handed back, since Neovim acts on it (an
--- autocommand that returns true is deleted, a buffer's listener let
--- go); nothing is, where it raised.
---@param what string
---@param fn function
---@return function
function M.wrap(what, fn)
  return function(...)
    local ok, result = M.try(what, fn, ...)
    if ok then
      return result
    end
  end
end

--- What a function that is somebody else's raised, marked as theirs.
local function marked(raised)
  return getmetatable(raised) == theirs and raised or setmetatable({ raised }, theirs)
end

--- What such a function came to: what it returned, or what it raised,
--- raised on.
local function handed(ok, ...)
  if not ok then
    error((...), 0)
  end
  return ...
end

--- A function that is somebody else's (a motion's `run`, the user's own;
--- a function of another plugin's that the plugin calls in its place),
--- as it is to be called inside what runs under the guard: what it
--- returns is handed back; what it raises is theirs, and no failure of
--- the plugin's. It goes out marked, and `M.try` raises it again, as it
--- was, to whoever called the plugin. (A mark does not outlive a call
--- of the API's, nvim_buf_call and its like, which makes a string of
--- what is raised across it: the error is carried over such a call.)
---@param fn function
---@return function
function M.theirs(fn)
  return function(...)
    return handed(xpcall(fn, marked, ...))
  end
end

--- What Vim does when a key cannot be carried out: nothing is said, and
--- what was typed ahead is dropped (a macro that goes on until `l` fails
--- at a line's end stops there, and so does a `:normal`). A key run for
--- the user is run by an Ex command, which keeps its failing to itself:
--- so a key no command answers to is handed to Vim next, and fails there
--- as any key does. (CTRL-_ is no command in Normal mode. In another
--- mode it would be text: after the one command of Insert mode's CTRL-O
--- nothing is handed on.)
function M.fail()
  if vim.api.nvim_get_mode().mode == "n" then
    vim.api.nvim_feedkeys("\31", "ni", false)
  end
end

--- What a key runs: `fn` through `M.try` under `what`; and where it
--- raised, the key fails as a key of Vim's fails (M.fail), this time and
--- every time, so that a macro stops at it.
---@param what string
---@param fn function
function M.key(what, fn, ...)
  if not M.try(what, fn, ...) then
    M.fail()
  end
end

--- An error said as Vim says its own: an error message, which stops what
--- was typed ahead, a macro with it (vim.notify may have been given to
--- something that does not). Of an error Vim raised for a key that was
--- run for the user, what Vim worded is said, and nothing of what led to
--- it. (Raised again from a mapping, it would come with a traceback.)
---@param err any
function M.say(err)
  vim.api.nvim_echo({ { (tostring(err):gsub("^.-Vim%(normal%):", "")) } }, true, { err = true })
end

return M
