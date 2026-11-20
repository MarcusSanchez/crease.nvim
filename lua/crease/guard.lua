-- Entry points Neovim calls and does not listen to. An error raised inside
-- a fold expression or a fold text is swallowed: no message, nothing in
-- v:errmsg, the folds are just gone. So those run through here: the first
-- error of each is kept, said once, and shown by :checkhealth.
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

--- Call `fn` with the arguments given. If it raises, remember the error
--- under `what` (the first time), say so (once), and return `fallback`.
---@param what string the entry point, as a reader would name it
---@param fallback any
---@param fn function
function M.call(what, fallback, fn, ...)
  -- (where it was raised is worked out for the first failure only: a fold
  -- expression that fails does so on every line, at every rebuild)
  local ok, result = xpcall(fn, function(err)
    return M.errors[what] == nil and describe(err) or true
  end, ...)
  if ok then
    return result
  end
  M.counts[what] = (M.counts[what] or 0) + 1
  if not M.errors[what] then
    M.errors[what] = result
    local first = result:match("^[^\n]*")
    vim.schedule(function()
      vim.notify(("crease: %s failed, and will not say so again: %s"):format(what, first), vim.log.levels.ERROR)
    end)
  end
  return fallback
end

return M
