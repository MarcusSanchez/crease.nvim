-- The keys. Vim's own fold keys are given to the commands that choose a
-- region (`za`, `zc`, `zA`, `zC`), and the keys that move and change on a
-- line are given to the caret where the cursor is on a closed fold.
-- Everything is in Normal mode, and every key can be given another, or
-- none, from the `keys` table of the options. Each fold command is also a
-- mapping by a name of its own (`<Plug>(crease-toggle)`), for a key made
-- by hand: its default key gives way to such a key.
local M = {}

local caret = require("crease.caret")
local config = require("crease.config")
local guard = require("crease.guard")
local ranges = require("crease.ranges")

--- What setup() mapped, by the key as Neovim names it: to take back at
--- the next setup(), if it is the plugin's still.
local mapped = {} ---@type table<string, string>

--- The default keys that were left alone, and why (`by`): a mapping of
--- somebody's holds the key, or it is the leader (`leader`); or (`plug`,
--- which is no conflict) the user has mapped it, or another key, to a fold
--- command's own name. (`by` is what holds the key; but for a default that
--- gave way to another key it is a sentence of its own.)
---@type { lhs: string, by: string, leader: true?, plug: true? }[]
M.left_alone = {}

local commands = {
  toggle = "open the closed fold here, or close the region",
  close = "close the region here, or the one around the closed fold",
  toggle_all = "open every level of the closed fold here, or close every region",
  close_all = "close every region around the line",
}
local edits = { x = true, X = true }
--- `r` and `v` are Vim's own keys wherever the cursor's line is not in a
--- closed fold: what Vim reads after an `r` (a character by its number, a
--- digraph, a language mapping) and a count before a `v` are Vim's to
--- read.
local own_off_a_fold = {
  r = "<Cmd>lua require('crease.caret').edit('r')<CR>",
  v = "<Cmd>lua require('crease.caret').visual()<CR>",
}

--- What a key of the caret's comes to where it is pressed: the key
--- itself, Vim's own, off a fold line or where the caret has no part;
--- else the caret's call. (Asked through the guard: where the asking
--- fails, the key is Vim's own.)
local function own_or(key, call)
  return vim.fn.foldclosed(".") == -1 and key or call
end

local function plain_or(key, call)
  return caret.plain() and key or call
end

--- A key by the name Neovim gives it, however it was written.
local function name(lhs)
  return vim.fn.keytrans(vim.api.nvim_replace_termcodes(lhs, true, true, true))
end

--- The fold command a key is mapped to, with the count typed.
---@param command "toggle"|"close"|"toggle_all"|"close_all"
function M.fold(command)
  ranges[command](vim.v.count1)
end

--- The mappings every window has in Normal mode, by name.
local function held()
  local all = {}
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    all[name(m.lhs)] = m
  end
  return all
end

--- What the name of every fold command's mapping begins with.
local by_name = "<Plug>(crease-"

--- The mapping a fold command is known by, for a key made by hand:
--- `<Plug>(crease-toggle)`, `<Plug>(crease-close-all)`.
---@param command string
local function plug(command)
  return by_name .. (command:gsub("_", "-")) .. ")"
end

--- What a fold command's mapping runs.
---@param command string
local function runs(command)
  return ("<Cmd>lua require('crease.keys').fold(%q)<CR>"):format(command)
end

--- Whether the user has a key of their own for a fold command: a mapping
--- every buffer has that runs the command's name. (One buffer's own
--- mapping is not asked: the default would be gone from every other.)
---@param now table<string, table> the mappings every buffer has, by key
---@param command string
local function theirs(now, command)
  for _, m in pairs(now) do
    if (m.rhs or ""):find(plug(command), 1, true) then
      return true
    end
  end
  return false
end

--- What a mapping is, for a reader: its description, else what it runs.
local function what(m)
  return (m.desc and m.desc ~= "" and m.desc) or (m.rhs and m.rhs ~= "" and m.rhs) or "a function"
end

--- What an earlier setup() mapped is taken back, unless somebody has
--- mapped the key anew since; and what it left alone is forgotten.
local function take_back()
  local now = held()
  for lhs, desc in pairs(mapped) do
    if now[lhs] and now[lhs].desc == desc then
      vim.keymap.del("n", lhs)
    end
  end
  mapped, M.left_alone = {}, {}
end

--- The caret's keys, each once, by the name Neovim gives it, however it
--- was written: the defaults, and over them what was asked for (a key
--- given `false` among them: nothing is mapped for it).
---@param given table what setup() was given of keys
local function caret_keys(given)
  local wanted = {} ---@type table<string, { lhs: string, to: crease.CaretKey, asked: boolean }>
  for lhs, to in pairs(config.defaults.keys.caret) do
    wanted[name(lhs)] = { lhs = lhs, to = to, asked = false }
  end
  for lhs, to in pairs(type(given.caret) == "table" and given.caret or {}) do
    wanted[name(lhs)] = { lhs = lhs, to = to, asked = true }
  end
  return wanted
end

--- Map one of the caret's keys: to the edit it makes on a fold line; for
--- `r` and `v`, to a key that is Vim's own off a fold; or to its motion.
---@param map function setup()'s own, which maps a key unless it is a default and is taken
---@param want { lhs: string, to: crease.CaretKey, asked: boolean }
local function map_caret_key(map, want)
  local lhs, to = want.lhs, want.to
  local key = name(type(to) == "string" and to or (type(to) == "table" and (to[1] or to.key)) or lhs)
  local cross ---@type boolean? said for this key, or left to `caret.cross`
  if type(to) == "table" then
    cross = to.cross
  end
  -- (the key's name as text: written as it is, `<Left>` in a mapping
  -- is the key and not its name)
  local named = key:gsub("<", "<lt>")
  if edits[key] then
    map(lhs, ("<Cmd>lua require('crease.caret').edit(%q)<CR>"):format(named), key .. " on a fold line", want.asked)
  elseif own_off_a_fold[key] then
    local call = own_off_a_fold[key]
    map(
      lhs,
      function()
        return guard.call("choosing between Vim's r or v and the caret's", key, own_or, key, call)
      end,
      key == "v" and "select from a fold line" or key .. " on a fold line",
      want.asked,
      {
        expr = true,
        replace_keycodes = true,
      }
    )
  else
    local call = ("<Cmd>lua require('crease.caret').motion(%q%s)<CR>"):format(
      named,
      cross == nil and "" or (", nil, " .. tostring(cross))
    )
    -- (where the caret has no part the key is Vim's own in every
    -- respect: a key run for the user is not the key)
    map(lhs, function()
      return guard.call("choosing between Vim's motion key and the caret's", key, plain_or, key, call)
    end, key .. " along a fold line", want.asked, { expr = true, replace_keycodes = true })
  end
end

function M.setup()
  take_back()
  -- (each fold command by its own name: these hold no key, and are there
  -- with `keys = false` too)
  for command, desc in pairs(commands) do
    vim.keymap.set("n", plug(command), runs(command), { desc = desc })
  end
  local keys = config.options.keys
  if not keys then
    return
  end
  local now = held()
  local given = type(config.given.keys) == "table" and config.given.keys or {}
  local leaders = { name(vim.g.mapleader or "\\"), name(vim.g.maplocalleader or "\\") }

  --- Map a key, unless it is a default and is taken: mapped by somebody
  --- already, or the key mappings of the user's own begin with.
  local function map(lhs, rhs, desc, asked, opts)
    local key = name(lhs)
    if not asked then
      local held = now[key] and what(now[key])
      local by = held or (vim.list_contains(leaders, key) and "the leader key")
      if by then
        -- (a key the user gave one of the fold commands by its name is no conflict)
        local own = now[key] and (now[key].rhs or ""):find(by_name, 1, true) ~= nil
        by = own and ("your own key for " .. now[key].rhs) or by
        M.left_alone[#M.left_alone + 1] = { lhs = key, by = by, leader = not held or nil, plug = own or nil }
        return
      end
    end
    opts = vim.tbl_extend("force", { desc = "crease: " .. desc }, opts or {})
    vim.keymap.set("n", lhs, rhs, opts)
    mapped[key] = opts.desc
  end

  local commanded = {} ---@type table<string, true> the keys the fold commands were given
  for command, desc in pairs(commands) do
    local lhs = keys[command]
    -- (a default gives way to a key the user has mapped to the command's
    -- own name)
    local gives_way = given[command] == nil and theirs(now, command)
    for _, one in ipairs(type(lhs) == "table" and lhs or { lhs or nil }) do
      if gives_way then
        local by = "a key of your own is mapped to " .. plug(command)
        M.left_alone[#M.left_alone + 1] = { lhs = name(one), by = by, plug = true }
      else
        map(one, runs(command), desc, given[command] ~= nil)
        commanded[name(one)] = mapped[name(one)] ~= nil or nil
      end
    end
  end

  if not (keys.caret and config.options.caret.enabled) then
    return
  end
  local wanted = caret_keys(given)
  for key_name, want in pairs(wanted) do
    -- (a key a fold command was given is no default of the caret's)
    if want.to and (want.asked or not commanded[key_name]) then
      map_caret_key(map, want)
    end
  end
end

return M
