-- The fold expression: a line's fold level from the ranges kept for the
-- buffer (a server's answer, or the regions that fold its language by
-- themselves), else from treesitter's fold queries where there is a
-- parser, from indentation where there is neither.
local M = {}

local api = vim.api
local config = require("crease.config")
local guard = require("crease.guard")
local options = require("crease.window.options")
local state = require("crease.ranges.state")
local states, relevel = state.states, state.relevel

local function indent_level(lnum)
  if vim.fn.getline(lnum):match("^%s*$") then
    return "-1"
  end
  return tostring(math.floor(vim.fn.indent(lnum) / vim.fn.shiftwidth()))
end

--- Whether treesitter can fold each buffer asked about so far: a parser
--- for its filetype, and a folds query for that parser. The fold expression
--- asks once per line, so the answer is kept until the filetype changes.
local treesitter = {} ---@type table<integer, boolean>

local function treesitter_folds(buf)
  local known = treesitter[buf]
  if known == nil then
    local filetype = vim.bo[buf].filetype
    local lang = filetype ~= "" and vim.treesitter.language.get_lang(filetype) or nil
    known = lang ~= nil and vim.treesitter.language.add(lang) == true and vim.treesitter.query.get(lang, "folds") ~= nil
    treesitter[buf] = known
  end
  return known
end

--- Where a buffer's folds come from: the ranges kept for it ("server": a
--- server's answer, or the regions that fold its language by themselves),
--- else treesitter's fold query, else indentation, as far as the
--- `sources` option allows.
---@return "server"|"treesitter"|"indent"|"none"
local function source(buf)
  local st = states[buf]
  if st and st.levels then
    return "server"
  end
  local sources = config.options.sources
  if sources.treesitter and treesitter_folds(buf) then
    return "treesitter"
  end
  return sources.indent and "indent" or "none"
end

local function level(lnum)
  local buf = api.nvim_get_current_buf()
  local from = source(buf)
  if from == "server" then
    local st = states[buf]
    if st.moved then
      relevel(st) -- lines came or went since the levels were worked out
    end
    local l = st.levels[lnum - 1]
    return l and ((l[2] or "") .. l[1]) or "0"
  elseif from == "treesitter" then
    return vim.treesitter.foldexpr(lnum)
  end
  return from == "indent" and indent_level(lnum) or "0"
end

--- The windows the expression has been asked for, each with the buffer
--- it was last asked for there, and the window's 'foldexpr' when it first
--- asked for that buffer. Vim asks it with the window current, so a
--- window whose own expression calls the plugin's is told from one that
--- folds another way altogether; and Vim keeps a window's way of folding
--- for every buffer it shows, so a window that asks for one buffer may
--- fold the next its own way, with no word of the change. (Forgotten for
--- a window when it is told to fold another way, and when it closes. An
--- expression set with no word of it, as the plugin sets one when it
--- gives a window back, is told by the one kept here: where it does not
--- ask, by `folds`; where it asks too, at the file's first line, which
--- is where Vim begins when it works out every fold anew.)
local asked = {} ---@type table<integer, { [1]: integer, [2]: string }>

--- 'foldexpr': server levels, else treesitter's, else indentation, as far
--- as the `sources` option allows. An error in here would be swallowed by
--- Neovim and leave a file without folds and without a word: it is kept
--- for :checkhealth, said once, and the line gets level 0.
function M.foldexpr(lnum)
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local note = asked[win]
  if not (note and note[1] == buf) or ((lnum or vim.v.lnum) == 1 and note[2] ~= vim.wo.foldexpr) then
    asked[win] = { buf, vim.wo.foldexpr }
  end
  return guard.call("the fold expression", "0", level, lnum or vim.v.lnum)
end

--- Whether a window's folds are the plugin's to have worked out again:
--- it folds the plugin's way (`ours` of crease.window.options), or by an
--- expression of its own that has asked the plugin's for the buffer the
--- window shows. There the fold keys act by region.
---@param win integer
function M.folds(win)
  if vim.wo[win].foldmethod ~= "expr" then
    return false
  elseif options.ours(win) then
    return true
  end
  local note = asked[win]
  if not (note and note[1] == api.nvim_win_get_buf(win)) then
    return false
  elseif note[2] ~= vim.wo[win].foldexpr then
    -- (another expression by now: if it asks, it is noted anew)
    asked[win] = nil
    return false
  end
  return true
end

--- (forgotten for a buffer when its filetype is set: asked again then)
M.treesitter = treesitter

M.source, M.asked = source, asked

return M
