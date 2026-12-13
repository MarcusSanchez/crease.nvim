-- The reader of every key, as Vim reads it and before it is run. It is
-- mapped to no key: it listens (vim.on_key), while somebody has it listen
-- (M.listen). A fold command of Vim's own read (`z` and the key after
-- it) is told to whoever asked: through two hooks of crease.window.folds
-- (fold_key, fold_read: in Normal mode only, fold_read in the one command
-- of Insert mode's CTRL-O too), and to those who asked here
-- (M.tell: in Visual mode too), who are told of a search made of the word
-- under the cursor as well. And the window a key that jumps by a search
-- was read in is noted, for whoever follows the jump (M.jumped,
-- M.followed, M.idle). A key a script asked for is no command, and is
-- passed over.
local M = {}

local folds = require("crease.window.folds")
local guard = require("crease.guard")

--- The window a key that jumps by a search was just read in (`n`, `*`,
--- `gd` ...: Vim's own, typed or at the end of somebody's mapping), until
--- whoever follows the jump says it is followed (M.followed): the search's
--- visit does, at the cursor's next move. No key is mapped for it.
local pending ---@type integer?

--- The key read before, where it says what the next one is: `g` and `z`
--- begin a command of two keys, and after `f`, `r`, `m`, `q` and their
--- like the next key is no command but what they act on.
local before ---@type string?

--- Whether a key that jumps by a search was read in the window, and its
--- jump is still to be followed.
local function jumped(win)
  return pending == win
end

--- The jump read is followed, or is not to be.
local function followed()
  pending = nil
end

--- Vim waits for a key: no jump is under way, and no key read says what
--- the next one is. (Said by whoever follows the jumps: the search's visit,
--- and so only while that is switched on.)
local function idle()
  pending, before = nil, nil
end

local jumps = { n = true, N = true, ["*"] = true, ["#"] = true }

local after_g = { n = true, N = true, ["*"] = true, ["#"] = true, d = true, D = true }

local takes = { ["<C-W>"] = true } ---@type table<string, true> keys whose next key is theirs
for key in ("fFtTrmq@'`\"[]"):gmatch(".") do
  takes[key] = true
end

--- Whether the key read takes the next one for itself. (`q` does where it
--- begins a recording. The `q` that ends one takes none, and neither does
--- a `q` in a register that is being run, which Vim passes over: the key
--- after it is a command as any.)
local function takes_next(k)
  local none = k == "q" and (vim.fn.reg_recording() ~= "" or vim.fn.reg_executing() ~= "")
  return takes[k] == true and not none
end

--- Who is told of the keys read, in the order they first asked to be
--- (M.tell): of a fold command read in a window (`fold`: the key after
--- `z`), and of a key read in a window that makes a search of the word
--- under the cursor (`search`: `*`, `#`, `gd` and their like).
local told = {} ---@type { who: string, fold: (fun(win: integer, key: string))?, search: (fun(win: integer))? }[]
local askers = {} ---@type table<string, integer> where each asker stands among them, by its name

--- Told by whoever is to hear of the keys read what to tell it of: a
--- fold command read in a window, a search made of the word under the
--- cursor, or both. Whoever asks again under its name is told in place
--- of what it gave before; each is told in the order of its first asking.
---@param who string a name for the asker
---@param of_fold? fun(win: integer, key: string)
---@param of_search? fun(win: integer)
function M.tell(who, of_fold, of_search)
  askers[who] = askers[who] or #told + 1
  told[askers[who]] = { who = who, fold = of_fold, search = of_search }
end

--- A search of the word under the cursor is made in a window: whoever
--- asked to be is told.
local function made(win)
  for _, to in ipairs(told) do
    if to.search then
      guard.try(to.who .. ", told of a search of the word under the cursor", to.search, win)
    end
  end
end

--- The functions a script calls a function of Vim's by.
local calls = { [vim.call] = true, [vim.api.nvim_call_function] = true }

--- Whether the key being read is one a script has asked for (getchar):
--- Vim carries no command out for it. A plugin that shows what may
--- follow a key takes the `z` for itself, asks for the next key and
--- hands both on to Vim: the two come again then, as Vim's. Told by who
--- reads a key that was typed: where a script asks, its call of a
--- function of Vim's is the next thing up from Neovim's own giving out
--- of keys; where Vim reads there is nothing, and where a script runs a
--- command (`:normal`) that command is, with keys nobody typed.
---@param typed string
local function asked_for(typed)
  if not typed or typed == "" then
    return false
  end
  for level = 3, 6 do
    local info = debug.getinfo(level, "f")
    if not info then
      return false
    elseif info.func == vim._on_key then
      -- (but keys a script has Vim carry out at once, taken as typed:
      -- `vim.fn.feedkeys(keys, "xt")`, by the name it is called by)
      local up = debug.getinfo(level + 1, "fn")
      return up ~= nil and calls[up.func] == true and up.name ~= "feedkeys"
    end
  end
  return false
end

--- Every key as it is read, before it is run.
---@param key string the key as it will be carried out
---@param typed string what was typed for it, where a mapping stands between
local function read(key, typed)
  local mode = vim.api.nvim_get_mode().mode
  local visual = mode:find("^[vV\22]") ~= nil
  -- (the one command of Insert mode's CTRL-O is a command of Normal
  -- mode: a fold command there is told to who puts the folds right
  -- after one, and nothing else of its keys is read)
  local one = mode:find("^ni") ~= nil
  if mode ~= "n" and not visual and not one then
    before = nil -- (an operator is pending, or text is being typed: Vim's own)
    return
  end
  local win, k, was = vim.api.nvim_get_current_win(), vim.fn.keytrans(key), before
  before = nil
  if one then
    if asked_for(typed) then
      return
    elseif was == "z" and folds.fold_read then
      guard.try("a fold command of Vim's, read", folds.fold_read, win, k)
    elseif not was and (k == "z" or takes[k]) then
      before = k -- (`z`, or a key whose next key is its own: a register's name)
    end
    return
  end
  if pending and k ~= "z" and was ~= "z" then
    pending = nil -- (the jump was not followed by a move of the cursor: nothing is awaited)
  end
  if asked_for(typed) then
    return -- (it is what a key before it took, or nobody's: it begins no command)
  end
  if was == "g" then
    pending = after_g[k] and win or pending
    if after_g[k] and k ~= "n" and k ~= "N" then
      made(win)
    end
  elseif was == "z" then
    if folds.fold_key and mode == "n" then
      -- (a watcher that raises is taken away by Neovim, for good)
      guard.try("a fold command of Vim's, read", folds.fold_key, win, k)
    end
    if folds.fold_read and mode == "n" then
      guard.try("a fold command of Vim's, read", folds.fold_read, win, k)
    end
    for _, to in ipairs(told) do
      if to.fold then
        guard.try(to.who .. ", told of a fold command read", to.fold, win, k)
      end
    end
  elseif (was == "[" or was == "]") and (k == "s" or k == "S") then
    pending = win -- (to a misspelled word: Vim opens a fold for it as for a search)
  elseif was then
    return -- (what the key before acts on)
  elseif jumps[k] then
    pending = win
    if k ~= "n" and k ~= "N" then
      made(win)
    end
  elseif k == "g" or k == "z" or takes_next(k) or (visual and (k == "i" or k == "a")) then
    before = k
  elseif takes_next(vim.fn.keytrans(typed or "")) then
    -- (the key is somebody's mapping of one that takes the next: what it
    -- reads for itself is its own, as the key's is)
    before = vim.fn.keytrans(typed)
  end
end

local keys = vim.api.nvim_create_namespace("crease_search_keys")

--- Have every key read from here on, or none.
---@param on any
local function listen(on)
  vim.on_key(on and read or nil, keys)
end

M.jumped, M.followed, M.idle, M.listen = jumped, followed, idle, listen

return M
