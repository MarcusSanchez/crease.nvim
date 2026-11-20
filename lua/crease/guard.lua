-- Entry points Neovim calls and does not listen to. An error raised inside
-- a fold expression or a fold text is swallowed: no message, nothing in
-- v:errmsg, the folds are just gone. So those run through here: the first
-- error of each is kept, said once, and shown by :checkhealth.
local M = {}

---@type table<string, string> what failed -> the first error, with its traceback
M.errors = {}

--- Call `fn` with the arguments given. If it raises, remember the error
--- under `what` (the first time), say so (once), and return `fallback`.
---@param what string the entry point, as a reader would name it
---@param fallback any
---@param fn function
function M.call(what, fallback, fn, ...)
  local ok, result = xpcall(fn, debug.traceback, ...)
  if ok then
    return result
  end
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
