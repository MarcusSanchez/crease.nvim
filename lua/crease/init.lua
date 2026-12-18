-- Folds that read like the code they hide: a closed fold is drawn as a
-- line of code, the folds are the language server's, a caret walks the
-- fold line, a search opens the folds over its matches and closes them
-- again, and what is closed is closed again the next time. Nothing happens
-- until setup() is called. What users may call is listed in the help
-- (|crease-functions|); every other function is the plugin's own.
--
-- How the source is put together. Each part is one thing, a file or a
-- directory, and every file opens on what it holds. A part asks (by
-- `require`) only for parts that stand before it in this list:
--
--   config/         the options, their defaults and their checking
--   guard.lua       errors Neovim would swallow, or say at every event or key,
--                   kept and said once; an error of Vim's own said as
--                   Vim says it, a key failed as Vim fails one
--   languages/      what is known of each language
--   window/         a window as Vim has it: its folds read, closed and
--                   opened by their lines, and the options taken over
--   ranges/         a buffer's folds: its servers asked, what its syntax
--                   tree adds, the answers normalised, the fold
--                   expression, the rebuild
--   fold/           a fold made of a region, and which of two neighbours
--                   has the line they share; the fold commands; what is
--                   put right after a fold command of Vim's own
--   line/           the fold line: built, coloured, drawn
--   signs.lua       the sign of a diagnostic that a closed fold hides
--   persist/        what is closed, kept in a file and closed again
--   caret/          the caret on a fold line
--   reader.lua      the keys as Vim reads them: a fold command, or a
--                   search of the word under the cursor, told to
--                   whoever asked; and the window a key that jumps
--                   by a search was read in
--   search/         a search's visit, and its matches unfolded
--   keys.lua        the keys mapped
--   integrations/   flash.nvim on a closed fold
--   health.lua      :checkhealth crease
--
-- One part asks for a later one: `ranges/` for `fold/`. crease.ranges
-- hands out functions of `fold/` (the fold commands among them: the help
-- has them there) and sets up what is put right after a fold command of
-- Vim's own; and a rebuild has folds made (crease.ranges.rebuild: the
-- imports, closed as a file opens, and what was closed in a file read
-- again).
--
-- The way of a fold: a server's answer (crease.ranges.server) is
-- normalised (crease.ranges.normalise) and kept for its buffer
-- (crease.ranges.state), with the fold levels worked out from it. The
-- fold expression (crease.ranges.expr) gives Vim those levels, or
-- treesitter's, or those of the indentation. A rebuild
-- (crease.ranges.rebuild) has the buffer's windows work their folds out
-- again, what was closed kept closed (crease.ranges.windows; and
-- crease.window.folds, across a rebuild that brings a buffer folds by
-- region where it had none). Where a window draws the plugin's way, Vim
-- asks for the fold line of each closed fold it draws (crease.line).
--
-- What a part needs of one it does not ask for comes through a hook: a
-- field declared empty, called by the one part and set by the other.
-- These hooks are in crease.window.folds and crease.line; each says there
-- who sets it and who calls it. And the reader of keys tells whoever
-- asked to be told (`tell` of crease.reader).
--
-- A rebuild is told of by three events (User autocommands, with the
-- buffer in `data.buf`; they are the plugin's own). Where a rebuild
-- brings a buffer the folds of its server, or of its language's own
-- regions, and it had none of them (a file opened or read again, a
-- server come back): CreaseRebuilding before what is closed is read,
-- and CreaseRebuilt once it is closed again. After every rebuild:
-- CreaseFolded. They are heard in `signs.lua`, `persist/`, `caret/` and
-- `search/`.
--
-- Whether a window is the plugin's is three questions, each a function:
-- whether it folds by the plugin's expression (`ours` of
-- crease.window.options: such a window is taken over, and given back);
-- whether its folds are the plugin's to work out again (`folds` of
-- crease.ranges.expr: that, or an expression of its own that has asked
-- the plugin's; there the fold keys act by region); and whether it
-- draws its closed folds the plugin's way (`draws` of
-- crease.window.options: only there is the caret at work).
--
-- Words the source uses. A range is a server's folding range, or one
-- read from the syntax tree, as the normaliser leaves it: rows `s` to
-- `e`, counted from 0 as Neovim's API counts them. A fold is what
-- Vim holds in a window: lines `start` to `stop`, counted from 1. (The
-- help, and the source in many places, call a range a region.)
-- Neighbours that share a line, an if and its else, are a chain, and
-- each of them a branch; the owners say which of two has the shared
-- line; a run of branches closed as one fold is a joined range. What a
-- fold command of Vim's own leaves closed of a range whose first line a
-- neighbour has is a leftover. A closer is what ends a fold on its last
-- line: a bracket, a closing word, a tag and their like. A fold line is
-- read as cells, one for each character; the caret's home is the place
-- a fold command goes back to; a visit is the folds a search has open
-- while the cursor is in them.
--
-- Vim reaches some functions by a string (an option's `v:lua`, the `lua`
-- of a mapping, of keys fed or of a command): a search for who calls one
-- is to look inside quotes too. The suites are in tests/; `make test`
-- runs the runner's own test, and then those that need nothing but
-- Neovim. A suite named `probe_` for a language holds its server to the
-- answers the other suites lean on; one named `shapes_`, which lines its
-- folds take and what they read as closed.
local M = {}

-- An older Neovim lacks what the plugin stands on. None of it is loaded
-- there: setup() says so, and nothing is set up.
if vim.fn.has("nvim-0.11") == 0 then
  function M.setup()
    vim.notify("crease.nvim needs Neovim 0.11 or newer: nothing is set up", vim.log.levels.ERROR)
  end
  return M
end

local caret = require("crease.caret")
local config = require("crease.config")
local flash = require("crease.integrations.flash")
local guard = require("crease.guard")
local keys = require("crease.keys")
local line = require("crease.line")
local options = require("crease.window.options")
local persist = require("crease.persist")
local ranges = require("crease.ranges")
local search = require("crease.search")
local signs = require("crease.signs")

--- Configure the plugin and switch it on. Every option is optional; see
--- |crease-options|.
---@param opts? table
function M.setup(opts)
  config.set(opts)
  options.setup()
  ranges.setup()
  persist.setup()
  line.setup()
  caret.setup()
  search.setup()
  keys.setup()
  -- (after line.setup(): a handler of the signs' leans on the fold line's running first)
  signs.setup()
  flash.setup()
end

--- What 'foldexpr' calls: the fold level of line `lnum` (v:lnum if not
--- given) of the current buffer.
---@param lnum? integer
---@return string
function M.foldexpr(lnum)
  return ranges.foldexpr(lnum)
end

--- What 'foldtext' calls: the fold line of the closed fold being drawn
--- (v:foldstart to v:foldend), as chunks of text and highlight group. An
--- error in here would be swallowed by Neovim like one in the fold
--- expression: it is kept for :checkhealth, said once, and the fold is
--- drawn as Vim would draw it.
---@return string[][]|string
function M.foldtext()
  local ok, drawn = guard.try("the fold line", line.text)
  if ok then
    return drawn
  end
  return vim.fn.foldtext()
end

return M
