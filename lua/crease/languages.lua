-- What the plugin knows about each language, by filetype. The one place
-- to add a language or change what it is told about one.
local M = {}

--- Blocks delimited by keywords, as sets of words: `open` and `close` count
--- toward a range's balance the way brackets do, and a line starting with
--- one of `lead` closes the region above it the way a `}` line does (`end`,
--- `fi`; `else` and `elseif` close a branch and open the next).
---@class crease.Keywords
---@field open table<string, true>
---@field close table<string, true>
---@field lead table<string, true>

---@class crease.Language
---@field keywords? crease.Keywords

local function set(words)
  local out = {}
  for _, w in ipairs(words) do
    out[w] = true
  end
  return out
end

---@type table<string, crease.Language>
local languages = {
  lua = {
    keywords = {
      open = set({ "function", "then", "do", "repeat", "else" }),
      close = set({ "end", "until" }),
      lead = set({ "end", "until", "else", "elseif" }),
    },
  },
  sh = {
    keywords = {
      open = set({ "then", "do", "case", "else", "elif" }),
      close = set({ "fi", "done", "esac" }),
      lead = set({ "fi", "done", "esac", "else", "elif" }),
    },
  },
}
languages.bash, languages.zsh = languages.sh, languages.sh

--- The filetype's keyword blocks, if its blocks are delimited by keywords.
---@param filetype? string
---@return crease.Keywords?
function M.keywords(filetype)
  local language = filetype and languages[filetype]
  return language and language.keywords or nil
end

return M
