-- Folds that read like the code they hide: a closed fold is drawn as a
-- line of code, the folds are the language server's, a caret walks the
-- fold line, a search opens the folds over its matches and closes them
-- again, and what is closed is closed again the next time. It starts by
-- itself, the first time it has something to do: a file about to be
-- read, or text come into a new buffer (M.wait, which the plugin's
-- script calls). Its options are those of a global variable, or
-- setup()'s. What users may call is listed in the help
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
-- there: the plugin says so, once, and nothing is set up.
if vim.fn.has("nvim-0.11") == 0 then
  local said = false
  local function needs()
    if not said then
      said = true
      vim.notify("crease.nvim needs Neovim 0.11 or newer: nothing is set up", vim.log.levels.ERROR)
    end
  end
  M.setup, M.wait = needs, needs
  return M
end

-- No part is asked for as this file is loaded: each is when the plugin
-- starts, and a Neovim in which it has nothing to do yet has loaded this
-- file alone.

--- Whether the plugin has started, and whether it waits to. Whether the
--- options given (setup()'s, or the global variable's) were refused
--- before it had started: nothing starts by itself then. And whether the
--- plugin started by itself with no options given (`by_default`), and was
--- given some after that (`late`): for :checkhealth.
local started, waiting, refused = false, false, false ---@type boolean, boolean, string|false
local by_default, late = false, false

--- Start the plugin, or start it anew: every part set up, with the
--- options as they are (the defaults, where none were given).
---@param reading? integer a buffer that is being read: its window is taken when the buffer is shown
local function start(reading)
  started = true
  if vim.fn.exists("#crease_start") == 1 then
    vim.api.nvim_del_augroup_by_name("crease_start")
  end
  require("crease.window.options").setup(reading)
  require("crease.ranges").setup()
  require("crease.persist").setup()
  require("crease.line").setup()
  require("crease.caret").setup()
  require("crease.search").setup()
  require("crease.keys").setup()
  -- (after the fold line's: a handler of the signs' leans on the fold line's running first)
  require("crease.signs").setup()
  require("crease.integrations.flash").setup()
end

--- Whether a buffer is a file, or what may become one (a new buffer): not
--- help, a terminal, a prompt, a directory listing.
---@param buf integer
local function file(buf)
  return vim.bo[buf].buftype == "" and vim.fn.isdirectory(vim.api.nvim_buf_get_name(buf)) == 0
end

--- Whether a window shows a file, or a new buffer with text in it.
local function work()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if file(buf) then
      local first = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
      if vim.api.nvim_buf_get_name(buf) ~= "" or first ~= "" or vim.api.nvim_buf_line_count(buf) > 1 then
        return true
      end
    end
  end
  return false
end

--- Options were refused before the plugin had started: it does not start
--- by itself with others in their place, and the error is kept for
--- :checkhealth.
---@param err string
local function refuse(err)
  refused, waiting = err, false
  if vim.fn.exists("#crease_start") == 1 then
    vim.api.nvim_del_augroup_by_name("crease_start")
  end
end

--- Whether the global variable's function is being called (a setup()
--- called inside it does not ask for the variable again).
local asking = false

--- The options a global variable holds (`vim.g.crease`: a table of them,
--- or a Lua function that gives one), taken where setup() gave none: as
--- the plugin starts by itself, and (`anew`) where a setup() given no
--- option leaves them to the variable. What is refused of them is raised
--- with the variable's name in it.
---@param anew? boolean
---@return boolean? taken
local function from_variable(anew)
  local config = require("crease.config")
  local given = vim.g.crease
  if given == nil or asking or (config.configured and not anew) then
    return
  end
  if type(given) == "function" then
    asking = true
    local gave, got = pcall(given)
    asking = false
    if not gave then
      error("crease: `vim.g.crease` raised an error: " .. tostring(got), 0)
    end
    given = got
  end
  if type(given) ~= "table" then
    local what = "crease: `vim.g.crease` is to be a table of options, or a function that gives one, not a %s"
    error(what:format(type(given)), 0)
  end
  local ok, err = pcall(config.set, given, "vim.g.crease")
  if not ok then
    error((tostring(err):gsub("^crease: `", "crease: `vim.g.crease.", 1)), 0)
  end
  return true
end

--- Start the plugin by itself: at an event (`ev`), or at none. The event
--- is told to the handlers the parts make for it as they are set up, each
--- group of them once. A handler made inside an event's handler is not
--- run for that event: the file whose reading starts the plugin would not
--- be known for a file that is being read (crease.ranges).
---@param ev? { event: string, buf: integer }
local function begin(ev)
  local ok, err = pcall(from_variable)
  if not ok then
    -- (said once, as an error of the plugin's own in an event would be)
    refuse(err)
    vim.schedule(function()
      vim.notify(err, vim.log.levels.ERROR)
    end)
    return
  end
  by_default = not require("crease.config").configured
  local had = {} ---@type table<integer, true> the event's handlers there are before the start
  for _, made in ipairs(ev and vim.api.nvim_get_autocmds({ event = ev.event }) or {}) do
    had[made.id or 0] = true
  end
  local read = ev and (ev.event == "BufReadPre" or ev.event == "BufNewFile" or ev.event == "StdinReadPre")
  start(read and ev.buf or nil)
  if not ev then
    return
  end
  local told = {} ---@type table<string, true>
  for _, made in ipairs(vim.api.nvim_get_autocmds({ event = ev.event })) do
    local group = made.group_name
    if made.id and not had[made.id] and group and not told[group] then
      told[group] = true
      vim.api.nvim_exec_autocmds(ev.event, { group = group, buffer = ev.buf, modeline = false })
    end
  end
end

--- Wait for the first moment the plugin has something to do, and start
--- it then: a file about to be read, or text come into a new buffer; or a
--- file come into a window with neither (read by a command of somebody's
--- own, or with autocommands off, and the next buffer shown tells).
--- A file shown already is such a moment too, where this is called late:
--- at the end of startup (a plugin manager that loads the plugin at an
--- event of the file's own, which has gone by), or, where Neovim has
--- started, a moment from now: a setup() that follows at once is first.
--- An error in the start is kept for :checkhealth and said once
--- (crease.guard).
function M.wait()
  if started or waiting or refused then
    return
  end
  waiting = true
  local function by_itself(ev)
    require("crease.guard").try("the plugin's start", begin, ev)
  end
  local function shown()
    if waiting and not started and work() then
      by_itself()
    end
  end
  local group = vim.api.nvim_create_augroup("crease_start", { clear = true })
  vim.api.nvim_create_autocmd({ "BufReadPre", "BufNewFile", "StdinReadPre", "InsertEnter", "TextChanged" }, {
    group = group,
    callback = function(ev)
      if file(ev.buf) then
        by_itself(ev)
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWinEnter", { group = group, callback = shown })
  if vim.v.vim_did_enter == 1 then
    vim.schedule(shown)
  else
    vim.api.nvim_create_autocmd("VimEnter", { group = group, once = true, callback = shown })
  end
end

--- Whether the plugin has started ("started"), waits to ("waiting"), or
--- does neither: its options refused ("refused"), or nothing called
--- (nil). And whether its first options came after it had started by
--- itself, and the error of options that were refused. For :checkhealth.
---@return "started"|"waiting"|"refused"|nil state, boolean late, string? refusal
function M.state()
  return started and "started" or waiting and "waiting" or refused and "refused" or nil, late, refused or nil
end

--- Set the options. Every one is optional; see |crease-options|. (Where
--- this is never called, or is given none, the options are those of
--- `vim.g.crease`, if that is set.)
--- The plugin starts by itself (M.wait): while Neovim is starting the options
--- are kept for that; where the plugin has started, or Neovim has, it is
--- set up with them at once. Options that are refused change nothing, and
--- where the plugin has not started it does not start by itself with
--- others in their place.
---@param opts? table
function M.setup(opts)
  -- (given no option, it leaves the options to the global variable, where
  -- that is set)
  local none = opts == nil or (type(opts) == "table" and next(opts) == nil)
  local ok, err = pcall(function()
    if not (none and from_variable(true)) then
      require("crease.config").set(opts)
    end
  end)
  if not ok then
    if not started then
      refuse(err)
    end
    error(err, 0)
  end
  refused = false
  late = late or by_default
  if started or vim.v.vim_did_enter == 1 then
    start()
  else
    M.wait()
  end
end

--- The parts the two functions below ask for, once they have: Vim calls
--- them for every line and every closed fold it draws.
local ranges, guard, line ---@type table?, table?, table?

--- What 'foldexpr' calls: the fold level of line `lnum` (v:lnum if not
--- given) of the current buffer.
---@param lnum? integer
---@return string
function M.foldexpr(lnum)
  ranges = ranges or require("crease.ranges")
  return ranges.foldexpr(lnum)
end

--- What 'foldtext' calls: the fold line of the closed fold being drawn
--- (v:foldstart to v:foldend), as chunks of text and highlight group. An
--- error in here would be swallowed by Neovim like one in the fold
--- expression: it is kept for :checkhealth, said once, and the fold is
--- drawn as Vim would draw it.
---@return string[][]|string
function M.foldtext()
  guard, line = guard or require("crease.guard"), line or require("crease.line")
  local ok, drawn = guard.try("the fold line", line.text)
  if ok then
    return drawn
  end
  return vim.fn.foldtext()
end

return M
