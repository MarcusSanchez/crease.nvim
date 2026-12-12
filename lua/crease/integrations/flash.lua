-- Flash on a closed fold. The caret (crease.caret) has the fold
-- line stand in for the fold; here flash's matches on one are the drawn
-- line's too: a match in the hidden text is no match, one on a drawn
-- character is labelled on the fold line where that character is, and a
-- jump to it puts the caret there with the fold still closed. (Flash by
-- itself labels one match per fold at its first column and opens the
-- whole fold on the jump.) Covers `s` and the f/F/t/T/;/, motions flash
-- owns, and any other mode on flash's default matcher.
--
-- (Flash's own modules are asked for inside the functions that use
-- them, and not here: flash may not be installed, and it is loaded by
-- whoever loads it.)
local M = {}
local api = vim.api

local caret = require("crease.caret")
local config = require("crease.config")
local guard = require("crease.guard")
local line = require("crease.line")

---@class crease.flash.Drawn a closed fold as flash sees it
---@field start integer
---@field stop integer
---@field cells crease.line.Cell[]

--- The closed fold at a buffer line of the window, as drawn; nil when the
--- line is visible.
---@return crease.flash.Drawn?
local function fold_at(win, buf, lnum)
  local start, stop
  api.nvim_win_call(win, function()
    start = vim.fn.foldclosed(lnum)
    stop = vim.fn.foldclosedend(lnum)
  end)
  if start == -1 then
    return
  end
  return { start = start, stop = stop, cells = line.cells(line.build(buf, start, stop)) }
end

--- The cell standing for buffer position (lnum, col), if one is drawn.
---@param cells crease.line.Cell[]
---@return integer?
local function cell_for(cells, lnum, col)
  for i, c in ipairs(cells) do
    if c.lnum == lnum and c.col == col then
      return i
    end
  end
end

--- A match as flash is to see it: one on a drawn character of a closed
--- fold with its cell (`cell`) and the fold it is drawn for (`drawn`);
--- nil for one in the hidden text; any other as it is.
---@param folds table<integer, crease.flash.Drawn|false> the closed folds met so far, by first line
---@param m Flash.Match
---@return Flash.Match?
local function seen(win, buf, folds, m)
  local lnum = m.pos[1]
  local start = api.nvim_win_call(win, function()
    return vim.fn.foldclosed(lnum)
  end)
  -- (a match on no closed fold, or in a window where the caret is not at
  -- work (it is switched off, the window is in diff mode, its fold line is
  -- Vim's own), is flash's, as flash finds it)
  if start == -1 or not caret.active(win) then
    return m
  end
  if folds[start] == nil then
    folds[start] = fold_at(win, buf, lnum) or false
  end
  local f = folds[start]
  local cell = f and cell_for(f.cells, lnum, m.pos[2])
  if cell then
    m.cell, m.drawn = cell, f
    return m
  end
end

--- The matches of a list as flash is to see them (`seen`): those in
--- hidden text left out.
local function all_seen(win, buf, matches)
  local folds, out = {}, {}
  for _, m in ipairs(matches) do
    out[#out + 1] = seen(win, buf, folds, m)
  end
  return out
end

--- Flash's own search of a window, with every closed fold seen as its
--- drawn line. It is flash's search still, so that what flash asks of it
--- beyond the matches on the screen (the next match from here, wherever
--- it is: `;` and `,`, a `t` that is there already) is answered as flash
--- answers it; only a match in hidden text is passed by.
---@param win integer
---@param state Flash.State
---@return Flash.Matcher
local function searcher(win, state)
  local Search = require("flash.search")
  local search = Search.new(win, state)
  local buf = api.nvim_win_get_buf(win)
  -- (what flash's own search raises is flash's, and is raised to it;
  -- what the plugin makes of its matches goes through the guard, and
  -- where that fails the matches are flash's own)
  local find = guard.theirs(Search.find)
  function search:get(opts)
    local theirs = Search.get(self, opts)
    return guard.call("flash's matches seen through the folds", theirs, all_seen, win, buf, theirs)
  end
  local function found(self, opts)
    opts = require("flash.search.matcher").defaults(opts)
    local folds = {}
    if opts.count == 0 then
      local m = find(self, opts)
      return m and seen(win, buf, folds, m)
    end
    -- the count is of matches that are drawn: on from each hidden one
    local left, hidden = opts.count, {}
    while true do
      local m = find(self, vim.tbl_extend("force", opts, { count = 1 }))
      if not m then
        return
      end
      local kept = seen(win, buf, folds, m)
      if kept then
        left, hidden = left - 1, {}
        if left == 0 then
          return kept
        end
      else
        local at = m.pos[1] .. ":" .. m.pos[2]
        if hidden[at] then
          return -- (round the buffer, and every match is in hidden text)
        end
        hidden[at] = true
      end
      opts = vim.tbl_extend("force", opts, { match = m, current = false })
    end
  end
  function search:find(opts)
    local ok, m = guard.try("flash's next match seen through the folds", found, self, opts)
    if ok then
      return m
    end
    return Search.find(self, opts)
  end
  return search
end

--- The matcher put into flash's options, where none was given. As a
--- function it gives the matches of a stretch; flash is handed the search
--- above for it (see `install`).
---@param win integer
---@param state Flash.State
---@param opts? {from?: Pos, to?: Pos}
---@return Flash.Match[]
function M.matcher(win, state, opts)
  return searcher(win, state):get(opts)
end

--- Flash's default labeler, with every match on a drawn character getting
--- a label of its own (flash labels one match per closed fold).
---@param matches Flash.Match[]
---@param state Flash.State
function M.labeler(matches, state)
  for _, m in ipairs(matches) do
    if m.cell then
      m.fold = nil
    end
  end
  if not state._fold_labeler then
    -- (made as flash makes its own: before the state has windows. Made
    -- with them, the labeler looks through every window for the letters
    -- to leave out as it is made, and again when it is asked for labels:
    -- twice the work of a search, in every buffer.)
    local wins = state.wins
    state.wins = {}
    local ok, labeler = pcall(function()
      return require("flash.labeler").new(state):labeler()
    end)
    state.wins = wins
    if not ok then
      error(labeler, 0)
    end
    state._fold_labeler = labeler
  end
  state._fold_labeler(matches, state)
end

--- Flash's label text (`label.format`), for the format flash would have
--- used: none for a match on a drawn character, whose label is drawn into
--- the fold line instead, where an extmark can't put it.
---@param theirs fun(opts: Flash.Format): string[][]
local function formatted(theirs)
  return function(opts)
    if opts.match.cell then
      return {}
    end
    return theirs(opts)
  end
end

-- the labels on fold lines ---------------------------------------------------------

--- window -> fold start -> cell -> { text, highlight }
local labels = {} ---@type table<integer, table<integer, table<integer, string[]>>>
--- the fold lines carrying labels, to redraw when they go
local carrying = {} ---@type { win: integer, start: integer, stop: integer }[]

local function redraw(win, start, stop)
  if api.nvim_win_is_valid(win) then
    pcall(api.nvim__redraw, { win = win, range = { start - 1, stop }, valid = false })
  end
end

--- The labels flash gave the matches on drawn characters, onto their fold
--- lines: where flash puts them, after the match (`label.after`, the
--- cell past its last one) or before it, but in cells.
---@param state Flash.State
function M.publish(state)
  M.unpublish()
  local groups = state.opts.highlight.groups
  local after = state.opts.label.after
  after = after == true and { 0, 1 } or after
  local before = state.opts.label.before
  before = before == true and { 0, -1 } or before
  local target = state.target
  for _, m in ipairs(state.results) do
    if m.cell and m.label and m.label ~= "" then
      local cursor = m.win == state.win and state.opts.jump.pos ~= "range" and api.nvim_win_get_cursor(m.win)
      local function put(cell)
        cell = math.max(1, math.min(cell, #m.drawn.cells + 1))
        local at = m.drawn.cells[cell] -- (the place in the buffer the label stands on, if it stands on one)
        -- as flash: no label where the cursor is; a rainbow's colour;
        -- and the current one's where the label stands on a target of
        -- one character
        if at and cursor and cursor[1] == at.lnum and cursor[2] == at.col then
          return
        end
        local hl = groups.label
        if state.rainbow then
          hl = state.rainbow:get(m)
        elseif
          target
          and at
          and target.pos == target.end_pos
          and target.pos[1] == at.lnum
          and target.pos[2] == at.col
        then
          hl = groups.current
        end
        labels[m.win] = labels[m.win] or {}
        local per = labels[m.win][m.drawn.start] or {}
        labels[m.win][m.drawn.start] = per
        per[cell] = { m.label, hl }
      end
      if after then
        put((cell_for(m.drawn.cells, m.end_pos[1], m.end_pos[2]) or m.cell) + after[2])
      end
      if before then
        put(m.cell + before[2])
      end
      carrying[#carrying + 1] = { win = m.win, start = m.drawn.start, stop = m.drawn.stop }
      redraw(m.win, m.drawn.start, m.drawn.stop)
    end
  end
end

function M.unpublish()
  labels = {}
  for _, c in ipairs(carrying) do
    redraw(c.win, c.start, c.stop)
  end
  carrying = {}
end

--- The labels on a fold line, for crease.line.
---@return table<integer, string[]>?
function M.labels(win, _, start)
  local w = labels[win]
  return w and w[start]
end

-- the jump -----------------------------------------------------------------------

--- Flash's jump, to a match on a drawn character: the caret there, the
--- fold kept closed. Any other jump (into hidden text, in visual or
--- operator-pending mode, with a range or offset) is flash's own.
local function jump(orig, match, state, opts)
  if api.nvim_get_mode().mode ~= "n" or state.opts.jump.pos ~= "start" or state.opts.jump.offset then
    return orig(match, state, opts)
  end
  local f = caret.active(match.win) and fold_at(match.win, api.nvim_win_get_buf(match.win), match.pos[1])
  if not (f and cell_for(f.cells, match.pos[1], match.pos[2])) then
    return orig(match, state, opts)
  end
  caret.jump(match.win, match.pos[1], match.pos[2])
end

-- the wiring ---------------------------------------------------------------------

--- Whether the hooks act: once in flash they stay, and with the
--- integration switched off each is flash's own again.
local on = false

--- The module of flash's that was hooked into, by which the hooks are
--- known to be in the flash that is loaded now: a plugin manager that
--- loads flash anew leaves them in modules that are gone. (By the module
--- and not by the function put into it: somebody else may wrap that.)
local hooked ---@type table?

--- Whether the hooks are in the flash that is loaded.
function M.stands()
  return hooked ~= nil and package.loaded["flash.jump"] == hooked
end

--- What became of the integration, for the health check: nil if it was
--- never looked for, else "on", "off", "the caret is switched off",
--- "flash is not loaded", "flash is not installed", or what of flash is not
--- as the hooks need it.
---@type string?
M.status = nil

--- What the hooks stand on, by module: each a function there.
local needs = {
  ["flash.config"] = { "get", "setup" },
  ["flash.highlight"] = { "update", "clear" },
  ["flash.jump"] = { "_jump" },
  ["flash.search"] = { "new", "get", "find" },
  ["flash.search.matcher"] = { "from", "defaults" },
  ["flash.labeler"] = { "new" },
}

--- What of flash is not as the hooks need it, or nil.
---@return string?
local function unfit()
  for name, fields in pairs(needs) do
    local ok, mod = pcall(require, name)
    if not ok or type(mod) ~= "table" then
      return ("`%s` is not there"):format(name)
    end
    for _, field in ipairs(fields) do
      if type(rawget(mod, field)) ~= "function" then
        return ("`%s` has no `%s`"):format(name, field)
      end
    end
  end
end

--- Hook into flash: its options with the matcher, the labeler and the
--- label's format above wherever nobody gave one (a mode with a matcher
--- of its own keeps it); the labels onto fold lines after it draws, and
--- off when it clears; the jump through the caret.
local function install()
  local Config, Highlight, Jump = require("flash.config"), require("flash.highlight"), require("flash.jump")
  local get, update, clear, _jump = Config.get, Highlight.update, Highlight.clear, Jump._jump
  -- (flash's own setup() keeps what get() makes of the options it was
  -- given: those are flash's, and nothing is put into them)
  local setup, keeping = Config.setup, false
  Config.setup = function(...)
    keeping = true
    local ok, err = pcall(setup, ...)
    keeping = false
    if not ok then
      error(err, 0)
    end
  end
  --- The plugin's matcher, labeler and label format into what flash's
  --- options come to, wherever nobody gave one.
  local function given(opts)
    opts.matcher = opts.matcher or M.matcher
    opts.labeler = opts.labeler or M.labeler
    if opts.label and type(opts.label.format) == "function" then
      opts.label.format = formatted(opts.label.format)
    end
  end
  Config.get = function(...)
    local opts = get(...)
    if on and not keeping then
      guard.try("flash's options given the plugin's matcher and labeler", given, opts)
    end
    return opts
  end
  -- (flash wraps a matcher that is a function in a search of its own
  -- making, which looks no further than the matches it was last given:
  -- for the plugin's it is handed flash's search, with the folds seen)
  local Matcher = require("flash.search.matcher")
  local from = Matcher.from
  Matcher.from = function(fn)
    if fn == M.matcher then
      return searcher
    end
    return from(fn)
  end
  -- (flash notes the closed fold of every match, and draws what is in
  -- one at the fold's first column: a match on a drawn character is
  -- drawn where it is, whoever labelled it)
  local function drawn_where_it_is(state)
    for _, m in ipairs(state.results or {}) do
      if m.cell then
        m.fold = nil
      end
    end
  end
  -- (flash's own drawing and clearing are done whatever becomes of the
  -- plugin's part, which goes through the guard)
  Highlight.update = function(state)
    guard.try("flash's matches on a fold line drawn where they are", drawn_where_it_is, state)
    update(state)
    -- (switched off, no match has a cell: nothing is published)
    guard.try("flash's labels put onto fold lines", M.publish, state)
  end
  Highlight.clear = function(ns)
    clear(ns)
    guard.try("flash's labels taken off fold lines", M.unpublish)
  end
  -- (what flash's own jump raises is flash's, and is raised to it; the
  -- plugin's part of a jump goes through the guard, and where that
  -- fails the jump is flash's own)
  local theirs = guard.theirs(_jump)
  Jump._jump = function(match, state, opts)
    if on then
      local ok, result = guard.try("flash's jump onto a fold line", jump, theirs, match, state, opts)
      if ok then
        return result
      end
    end
    return _jump(match, state, opts)
  end
  hooked = Jump
end

--- Switch the integration as `integrations.flash` says: off; on, with
--- flash loaded for it if need be; or "auto", on once flash is loaded,
--- by whoever loads it. Called by setup(); to be called again after
--- flash was loaded in a way nothing tells of.
function M.setup()
  local want = config.options.integrations.flash
  local group = api.nvim_create_augroup("crease_flash", { clear = true })
  on = false
  line.labels = nil
  M.unpublish()
  if want == false then
    M.status = "off"
    return
  elseif not config.options.caret.enabled then
    -- (a jump has no caret to be put on: flash is on its own)
    M.status = "the caret is switched off"
    return
  end
  local function try()
    if not M.stands() then
      local why = unfit()
      if why then
        M.status = why
        return
      end
      install()
    end
    on = true
    line.labels = M.labels
    M.status = "on"
  end
  -- at the end of startup, and whenever lazy.nvim says it has loaded a
  -- plugin: flash loaded late, or loaded anew
  api.nvim_create_autocmd({ "VimEnter", "User" }, {
    group = group,
    callback = guard.wrap("flash hooked into once it is loaded", function(ev)
      if (ev.event == "VimEnter" or ev.match == "LazyLoad") and package.loaded["flash"] then
        try()
      end
    end),
  })
  if want == true then
    if not pcall(require, "flash") then
      M.status = "flash is not installed"
      vim.notify("crease: `integrations.flash` is on, and flash is not installed", vim.log.levels.WARN)
      return
    end
    return try()
  end
  if package.loaded["flash"] then
    return try()
  end
  M.status = "flash is not loaded" -- (yet)
end

return M
