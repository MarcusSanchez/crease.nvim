-- What is built in of each language, by filetype: the keywords that
-- delimit its blocks, what is a comment and what a string in it, and a
-- fold line of its own where it has one.
local M = {}

local config = require("crease.config")

--- Blocks delimited by keywords, as sets of words: `open` and `close` count
--- toward a range's balance the way brackets do, and a line starting with
--- one of `lead` closes the region above it the way a `}` line does (`end`,
--- `fi`; `else` and `elseif` close a branch and open the next). A line
--- starting with one of `head` is the rest of a statement whose head
--- wrapped before it (`if`, the condition, `then`).
---@class crease.Keywords
---@field open table<string, true>
---@field close table<string, true>
---@field lead table<string, true>
---@field head table<string, true>

--- What is no code on a line of a language: a comment, from one of the
--- `comment` leaders through the line's end, and a string, between two of
--- one of the `strings` quote marks on one line. A `#` begins a comment
--- only at the start of a line or after a blank (a shell's `$#` does not).
---@class crease.Syntax
---@field comment string[]
---@field strings string[]
---@field quote table<string, true> the quote marks, as a set
---@field raw table<string, true> the quote marks between which a backslash escapes nothing
---@field long true? the language has Lua's long brackets: a string stands between them, and a comment may open them and close them lines below
---@field marks string a pattern for the first character of anything a comment or a string begins with

---@class crease.Language
---@field keywords? crease.Keywords
---@field syntax? crease.Syntax
---@field line? fun(f: crease.line.Fold, highlighted: function): crease.line.Chunk[]? a fold line of its own for some folds: see `line` of crease.languages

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
      head = set({ "then", "do" }),
    },
  },
  sh = {
    keywords = {
      open = set({ "then", "do", "case", "else", "elif" }),
      close = set({ "fi", "done", "esac" }),
      lead = set({ "fi", "done", "esac", "else", "elif" }),
      head = set({ "then", "do" }),
    },
  },
}
languages.bash, languages.zsh = languages.sh, languages.sh

--- A language's comments and strings, of its comment leaders and its quote
--- marks. (`more`: whatever else the language has of these, or a syntax
--- to take that from.)
---@return crease.Syntax
local function syntax(comment, strings, more)
  local s = { comment = comment, strings = strings, quote = set(strings) }
  s.raw, s.long = more and more.raw or { ["`"] = true }, more and more.long or nil
  -- (a quote mark that is no string's may still be a character's; and
  -- long brackets may hold a string)
  local first, class = { ["'"] = true, ["["] = s.long }, {}
  for _, mark in ipairs(strings) do
    first[mark] = true
  end
  for _, leader in ipairs(comment) do
    first[leader:sub(1, 1)] = true
  end
  for mark in pairs(first) do
    class[#class + 1] = (mark:match("%w") and "" or "%") .. mark
  end
  table.sort(class)
  s.marks = "[" .. table.concat(class) .. "]"
  return s
end

-- Where nothing is said of a language: comments and strings as C has
-- them, and Go, Rust, Zig and their like (a `'` there is a character's
-- quote, or a lifetime's, and no string's).
local c_like = syntax({ "//" }, { '"', "`" })
languages.lua.syntax = syntax({ "--" }, { '"', "'" }, { long = true })
languages.sh.syntax = syntax({ "#" }, { '"', "'" }, { raw = { ["'"] = true, ["`"] = true } })
local hash = { syntax = syntax({ "#" }, { '"', "'" }) }
languages.python, languages.yaml, languages.toml = hash, hash, hash
languages.nix = { syntax = syntax({ "#" }, { '"' }) }
-- (prose: no comments, and no strings but a span of code)
languages.markdown = { syntax = syntax({}, { "`" }) }
local script = { syntax = syntax({ "//" }, { '"', "'", "`" }) }
languages.javascript, languages.javascriptreact = script, script
languages.typescript, languages.typescriptreact = script, script

-- Go's error check, folded, reads as the one-liner it is:
-- `if err != nil { return err }`, the `{ return err }` dim as one piece.
-- (`line.go_error_check` switches it off: the check then reads as any
-- block, `if err != nil { ... }`.)
languages.go = {
  line = function(f, highlighted)
    if not config.options.line.go_error_check or f.last ~= f.first + 2 then
      return
    end
    local brace = f.head:find("{%s*$")
    local ret = f.line(f.first + 1):match("^%s*(return%s+.-)%s*$")
    if not (brace and ret and ret:find("%f[%w]err%f[%W]") and f.foot:match("^%s*}%s*$")) then
      return
    end
    vim.list_extend(f.chunks, (highlighted(f.buf, f.first, f.head:sub(1, brace - 1))))
    f.chunks[#f.chunks + 1] = { "{ " .. ret .. " }", "CreaseEllipsis" }
    return f.chunks
  end,
}

M.languages, M.set, M.syntax, M.c_like = languages, set, syntax, c_like

return M
