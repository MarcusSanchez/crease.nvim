-- The flash integration's wiring, on a stand-in for flash: how the plugin
-- finds flash, what it puts into flash's options and hooks, what it does
-- where flash is not there or is not as the hooks need it, and that
-- switched off every hook is flash's own again. (Flash itself is another
-- suite's.)
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.run(function(t)
  local check = t.check
  local crease = require("crease")
  local F = require("crease.integrations.flash")
  local line = require("crease.line")
  local warned = {}
  local notify = vim.notify
  vim.notify = function(message)
    warned[#warned + 1] = message
  end

  -- no flash anywhere
  crease.setup()
  local absent = { F.status, line.labels == nil }
  crease.setup({ integrations = { flash = true } })
  absent[#absent + 1] = F.status
  vim.cmd("silent checkhealth crease")
  -- (a later Neovim writes the report after the command has returned)
  vim.wait(2000, function()
    return vim.api.nvim_buf_line_count(0) > 1
  end, 5)
  local advice = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  vim.cmd("bwipeout!")
  check("the health check says flash is not installed, and not that its version is unknown", {
    advice:find("flash: `integrations.flash` is on, and flash is not installed", 1, true) ~= nil,
    advice:find("is not one the plugin knows", 1, true) ~= nil,
  }, { true, false })
  crease.setup({ integrations = { flash = false } })
  absent[#absent + 1] = F.status
  check("with no flash: auto waits and says so, on says it is not installed, off is off", { absent, warned }, {
    { "flash is not loaded", true, "flash is not installed", "off" },
    { "crease: `integrations.flash` is on, and flash is not installed" },
  })

  -- a stand-in for flash: the modules the hooks stand on, each saying
  -- what was asked of it
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. "/lua/flash/search", "p")
  local function module(name, body)
    vim.fn.writefile(vim.split(body, "\n"), ("%s/lua/flash/%s.lua"):format(dir, name))
  end
  module("init", "return {}")
  module(
    "config",
    [[
    local M = {}
    -- (as flash: its setup() keeps what get() makes of the options it is given)
    function M.setup(opts)
      M.kept = nil
      M.kept = M.get(opts)
    end
    function M.get(opts)
      local defaults = { label = { format = function(o) return { { o.match.label, o.hl_group } } end } }
      return vim.tbl_deep_extend("force", defaults, M.kept or {}, opts or {})
    end
    return M]]
  )
  module(
    "highlight",
    [[
    local M = { said = {} }
    function M.update() M.said[#M.said + 1] = "update" end
    function M.clear() M.said[#M.said + 1] = "clear" end
    return M]]
  )
  module("jump", "local M = { jumped = 0 }\nreturn M") -- (no `_jump` yet)
  module(
    "search",
    [[
    -- (as flash's: a search of a window, asked for the matches of a
    -- stretch, and for the next one from a match)
    local M = {}
    M.__index = M
    function M.new(win, state)
      return setmetatable({ win = win, state = state }, M)
    end
    function M:get()
      return vim.deepcopy(self.state.found)
    end
    function M:find(opts)
      local found = self.state.found
      for i, m in ipairs(found) do
        if opts.match and m.pos[1] == opts.match.pos[1] and m.pos[2] == opts.match.pos[2] then
          return vim.deepcopy(found[i % #found + 1])
        end
      end
      return vim.deepcopy(found[1])
    end
    return M]]
  )
  module(
    "search/matcher",
    [[
    local M = { made = 0 }
    function M.from(fn)
      M.made = M.made + 1
      return function(win, state)
        return { get = function(_, opts) return fn(win, state, opts) end }
      end
    end
    function M.defaults(opts)
      return vim.tbl_extend("force", { count = 1 }, opts or {})
    end
    return M]]
  )
  module(
    "labeler",
    [[
    local M = {}
    function M.new(state)
      return { labeler = function()
        -- as flash: one label a closed fold, by the first match in it;
        -- and the matches are the state's, whatever it is handed
        return function()
          local folds, n = {}, 0
          for _, m in ipairs(state.results) do
            if not (m.fold and folds[m.fold]) then
              n = n + 1
              m.label = ("abcdef"):sub(n, n)
              folds[m.fold or 0] = m.fold ~= nil
            end
          end
        end
      end }
    end
    return M]]
  )
  vim.opt.runtimepath:prepend(dir)
  local Config, Highlight, Jump = require("flash.config"), require("flash.highlight"), require("flash.jump")
  local theirs = { get = Config.get, update = Highlight.update, clear = Highlight.clear }
  require("flash")

  -- flash is there, and not as the hooks need it: nothing is touched
  crease.setup()
  check("a flash whose jump has moved: said, and no hook is put in", {
    F.status,
    Config.get == theirs.get,
    Highlight.update == theirs.update,
    line.labels == nil,
  }, { "`flash.jump` has no `_jump`", true, true, true })
  vim.cmd("silent checkhealth crease")
  -- (a later Neovim writes the report after the command has returned)
  vim.wait(2000, function()
    return vim.api.nvim_buf_line_count(0) > 1
  end, 5)
  local health = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  vim.cmd("bwipeout!")
  check(
    "the health check says so",
    health:find("flash: not hooked into, since `flash.jump` has no `_jump`", 1, true) ~= nil,
    true
  )
  Jump._jump = function()
    Jump.jumped = Jump.jumped + 1
  end

  -- loaded late, by a plugin manager that says so
  package.loaded["flash"] = nil
  crease.setup()
  local waiting = F.status
  require("flash")
  vim.api.nvim_exec_autocmds("User", { pattern = "LazyLoad", data = "flash.nvim" })
  check("flash loaded after setup(): found when the plugin manager says something was loaded", {
    waiting,
    F.status,
    line.labels == F.labels,
  }, { "flash is not loaded", "on", true })

  -- flash's options: the matcher, the labeler and the label's format,
  -- wherever nobody gave one
  local own = function() end
  local opts, given = Config.get({}), Config.get({ matcher = own, labeler = own })
  check("flash's options get the matcher and the labeler, unless one was given", {
    opts.matcher == F.matcher,
    opts.labeler == F.labeler,
    given.matcher == own,
    given.labeler == own,
  }, { true, true, true, true })
  check("a label's text is none for a match on a drawn character, and flash's own for another", {
    opts.label.format({ match = { label = "a", cell = 3 }, hl_group = "L" }),
    opts.label.format({ match = { label = "a" }, hl_group = "L" }),
  }, { {}, { { "a", "L" } } })

  -- a closed fold: its first line is drawn, its second hidden
  vim.o.shiftwidth = 4
  vim.fn.writefile({ "in top", "    alpha in", "    hidden in", "end" }, "wired.txt")
  vim.cmd("edit wired.txt")
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  vim.cmd("normal! zR")
  vim.cmd("2foldclose")
  local function match(lnum, col)
    return { win = win, pos = { lnum, col }, end_pos = { lnum, col + 1 }, fold = lnum > 1 and 2 or nil }
  end
  local state = {
    found = { match(1, 0), match(2, 10), match(3, 11) },
    opts = {
      highlight = { groups = { label = "FlashLabel", current = "FlashCurrent" } },
      label = { after = true, before = false },
      jump = { pos = "start" },
    },
  }
  local matches = F.matcher(win, state)
  local seen = {}
  for _, m in ipairs(matches) do
    seen[#seen + 1] = ("%d:%d%s"):format(m.pos[1], m.pos[2], m.cell and " cell " .. m.cell or "")
  end
  check("the matcher: an open line's match, the fold line's with its cell, none of the hidden text", seen, {
    "1:0",
    "2:10 cell 11",
  })
  -- (two matches on one fold line: flash would label the first only)
  local two = { matches[2], vim.deepcopy(matches[2]) }
  two[2].pos, two[2].cell = { 2, 4 }, 5
  state.results = two
  F.labeler(two, state)
  check("the labeler: every match on a drawn character has a label of its own", { two[1].label, two[2].label }, {
    "a",
    "b",
  })
  -- flash is handed its own search for the plugin's matcher, and its own
  -- wrapper for anybody else's: asked for the next match, the plugin's
  -- passes by the one in hidden text
  local Matcher = require("flash.search.matcher")
  local made = Matcher.made
  local next_one = Matcher.from(F.matcher)(win, state):find({ match = matches[2] })
  local theirs_still = Matcher.from(own)
  check("the plugin's matcher is flash's search with the folds seen: the next match passes hidden text by", {
    next_one and next_one.pos,
    Matcher.made - made,
    type(theirs_still),
  }, { { 1, 0 }, 1, "function" })
  state.results = { matches[1], matches[2] }
  matches[1].label, matches[2].label = "x", "y"
  Highlight.update(state)
  local drawn = vim.deepcopy(line.labels(win, buf, 2))
  Highlight.clear(0)
  check("flash draws: the label is on the fold line after its match; flash clears: it is gone", {
    drawn,
    line.labels(win, buf, 2) == nil,
    Highlight.said,
  }, { { [13] = { "y", "FlashLabel" } }, true, { "update", "clear" } })
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  Jump._jump(matches[2], state, {})
  local caret = require("crease.caret").state(win)
  local onto = { vim.api.nvim_win_get_cursor(win), caret and caret.cell, vim.fn.foldclosed(2), Jump.jumped }
  Jump._jump(match(3, 11), state, {})
  Jump._jump(matches[1], state, {})
  check("a jump to a drawn character: the caret there, the fold closed; any other jump is flash's own", {
    onto,
    Jump.jumped,
  }, { { { 2, 10 }, 11, 2, 0 }, 2 })

  -- switched off: every hook is flash's own again
  crease.setup({ integrations = { flash = false } })
  Highlight.update(state)
  local off = Config.get({})
  Jump._jump(matches[2], state, {})
  check("switched off: flash's options, its labels and its jump are its own", {
    F.status,
    off.matcher == nil,
    off.labeler == nil,
    line.labels == nil,
    Jump.jumped,
  }, { "off", true, true, true, 3 })
  crease.setup()
  check("and on again, with the hooks that are there", { F.status, Config.get({}).matcher == F.matcher }, {
    "on",
    true,
  })
  -- flash's own setup(), run while the hooks are in: what flash keeps of
  -- its options is its own, so that switched off nothing of the plugin's
  -- is left in them
  Config.setup({})
  local kept = Config.get({})
  crease.setup({ integrations = { flash = false } })
  local after = Config.get({})
  check("flash set up while the integration is on, then the integration off: flash's options are its own", {
    kept.matcher == F.matcher,
    after.matcher == nil,
    after.labeler == nil,
    after.label.format({ match = { label = "a", cell = 3 }, hl_group = "L" }),
  }, { true, true, true, { { "a", "L" } } })
  -- flash loaded anew (a plugin manager's reload of it): its modules are
  -- other tables, and the hooks are in the ones that are gone
  crease.setup()
  local before_it = { F.status, Config.get({}).matcher == F.matcher }
  for name in pairs(package.loaded) do
    if name == "flash" or name:find("^flash%.") then
      package.loaded[name] = nil
    end
  end
  require("flash")
  -- (the stand-in's jump is given it by the suite, as above)
  local jump_anew = require("flash.jump")
  jump_anew.jumped = 0
  jump_anew._jump = function()
    jump_anew.jumped = jump_anew.jumped + 1
  end
  local anew = require("flash.config").get({}).matcher == F.matcher
  vim.cmd("silent checkhealth crease")
  -- (a later Neovim writes the report after the command has returned)
  vim.wait(2000, function()
    return vim.api.nvim_buf_line_count(0) > 1
  end, 5)
  local told = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  vim.cmd("silent bwipeout!")
  vim.api.nvim_exec_autocmds("User", { pattern = "LazyLoad", data = "flash.nvim" })
  check("flash loaded anew: the hooks are gone with its old modules, the health check says so, not that all is well", {
    before_it,
    anew,
    told:find("flash: it was loaded anew", 1, true) ~= nil,
    told:find("flash: matches on a closed fold are the fold line's", 1, true) ~= nil,
  }, { { "on", true }, false, true, false })
  check("and they are put into the new ones when the plugin manager says something was loaded", {
    F.status,
    require("flash.config").get({}).matcher == F.matcher,
    F.stands(),
  }, { "on", true, true })
  -- (and once more: the word is listened for as long as the integration
  -- is wanted)
  for name in pairs(package.loaded) do
    if name == "flash" or name:find("^flash%.") then
      package.loaded[name] = nil
    end
  end
  require("flash")
  require("flash.jump")._jump = function() end
  local gone_again = F.stands()
  vim.api.nvim_exec_autocmds("User", { pattern = "LazyLoad", data = "flash.nvim" })
  check("loaded anew a second time, they are put back a second time", { gone_again, F.stands() }, { false, true })
  -- somebody else's wrap of the same function is not a flash loaded anew:
  -- the hooks stand, and are not put in a second time
  local jump_now = require("flash.jump")
  local inner, config_get = jump_now._jump, require("flash.config").get
  jump_now._jump = function(...)
    return inner(...)
  end
  vim.api.nvim_exec_autocmds("User", { pattern = "LazyLoad", data = "another.nvim" })
  check("the same function wrapped by somebody else since: the hooks stand, and none is put in again", {
    F.stands(),
    require("flash.config").get == config_get,
  }, { true, true })
  crease.setup()
  vim.notify = notify
  vim.cmd("enew!")
end)
