-- The keys. Vim's own fold keys are given to the commands that choose a
-- region (`za`, `zc`, `zA`, `zC`), and the keys that move and change on a
-- line are given to the caret where the cursor is on a closed fold.
-- Everything is in Normal mode, and every key can be given another, or
-- none, from the `keys` table of setup().
local M = {}

local config = require("crease.config")

--- What setup() mapped, by the key as Neovim names it: to take back at
--- the next setup(), if it is the plugin's still.
local mapped = {} ---@type table<string, string>

--- The default keys that were left alone, with what holds each.
---@type { lhs: string, by: string }[]
M.left = {}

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

--- A key by the name Neovim gives it, however it was written.
local function name(lhs)
  return vim.fn.keytrans(vim.api.nvim_replace_termcodes(lhs, true, true, true))
end

--- The fold command a key is mapped to, with the count typed; a fold that
--- closes around the cursor gets the caret.
---@param command "toggle"|"close"|"toggle_all"|"close_all"
function M.fold(command)
  local caret = require("crease.caret")
  -- (from the place the cursor had when a fold closed around it, as
  -- Vim's own act from the cursor's; and that place is kept again)
  caret.home()
  local c = vim.fn.getcurpos()
  require("crease.ranges")[command](vim.v.count1)
  caret.refresh({ lnum = c[2], col = c[3] - 1, curswant = c[5] - 1 })
end

--- The mappings every window has in Normal mode, by name.
local function held()
  local all = {}
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    all[name(m.lhs)] = m
  end
  return all
end

--- What a mapping is, for a reader: its description, else what it runs.
local function what(m)
  return (m.desc and m.desc ~= "" and m.desc) or (m.rhs and m.rhs ~= "" and m.rhs) or "a function"
end

function M.setup()
  -- what an earlier setup() mapped is taken back, unless somebody has
  -- mapped the key anew since
  local now = held()
  for lhs, desc in pairs(mapped) do
    if now[lhs] and now[lhs].desc == desc then
      vim.keymap.del("n", lhs)
    end
  end
  mapped, M.left = {}, {}
  local keys = config.options.keys
  if not keys then
    return
  end
  now = held()
  local given = type(config.given.keys) == "table" and config.given.keys or {}
  local leaders = { name(vim.g.mapleader or "\\"), name(vim.g.maplocalleader or "\\") }

  --- Map a key, unless it is a default and is taken: mapped by somebody
  --- already, or the key mappings of the user's own begin with.
  local function map(lhs, rhs, desc, asked, opts)
    local key = name(lhs)
    if not asked then
      local by = (now[key] and what(now[key])) or (vim.list_contains(leaders, key) and "the leader key")
      if by then
        M.left[#M.left + 1] = { lhs = key, by = by }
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
    for _, one in ipairs(type(lhs) == "table" and lhs or { lhs or nil }) do
      map(one, ("<Cmd>lua require('crease.keys').fold(%q)<CR>"):format(command), desc, given[command] ~= nil)
      commanded[name(one)] = mapped[name(one)] ~= nil or nil
    end
  end

  if not (keys.caret and config.options.caret.enabled) then
    return
  end
  local caret = require("crease.caret")
  -- each key once, by the name Neovim gives it, however it was written:
  -- the defaults, and over them what was asked for. A key a fold command
  -- was given is no default of the caret's.
  local wanted = {} ---@type table<string, { lhs: string, to: crease.CaretKey, asked: boolean }>
  for lhs, to in pairs(config.defaults.keys.caret) do
    wanted[name(lhs)] = { lhs = lhs, to = to, asked = false }
  end
  for lhs, to in pairs(type(given.caret) == "table" and given.caret or {}) do
    wanted[name(lhs)] = { lhs = lhs, to = to, asked = true }
  end
  for key_name, want in pairs(wanted) do
    local lhs, to = want.lhs, want.to
    if to and (want.asked or not commanded[key_name]) then
      local key = name(type(to) == "string" and to or (type(to) == "table" and to[1]) or lhs)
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
            return vim.fn.foldclosed(".") == -1 and key or call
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
          return caret.plain() and key or call
        end, key .. " along a fold line", want.asked, { expr = true, replace_keycodes = true })
      end
    end
  end
end

return M
