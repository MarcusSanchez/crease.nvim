-- :checkhealth crease
--
-- (What is asked of the plugin's other modules is asked for inside the
-- functions below, and not here: the check is to run, and say so, on a
-- Neovim too old to load them.)
local M = {}

local api = vim.api

--- A value as a line of the report shows it.
local function shown(value)
  if type(value) == "function" then
    return "a function"
  end
  return (vim.inspect(value, { newline = " ", indent = "" }):gsub("%s+", " "))
end

--- The options setup() was given that are not as the defaults have them,
--- each by its full name.
---@param out string[]
local function given(opts, defaults, path, out)
  for name, value in pairs(opts) do
    local full, default = path .. tostring(name), type(defaults) == "table" and defaults[name] or nil
    if type(value) == "table" and next(value) ~= nil and not vim.islist(value) then
      given(value, default, full .. ".", out)
    elseif type(value) == "table" and next(value) == nil and type(default) == "table" then
      -- (a table given empty changes nothing of the default's)
    elseif not vim.deep_equal(value, default) then
      out[#out + 1] = ("`%s = %s`"):format(full, shown(value))
    end
  end
  return out
end

--- Where Vim says an option was last set, as a remark for a line of the
--- report: "" where it does not say.
---@param win? integer for a window's own value
local function last_set(option, win)
  local function ask()
    return api.nvim_exec2(("verbose %s %s?"):format(win and "setlocal" or "set", option), { output = true }).output
  end
  local said, out = pcall(function()
    return win and api.nvim_win_call(win, ask) or ask()
  end)
  local from = said and out:match("Last set from ([^\n]*)")
  return from and (" (last set from %s)"):format(vim.trim(from)) or ""
end

--- The window the health check was run from. The report has a window of
--- its own by now: in a tab page of its own, or floating over the one it
--- was asked for in.
---@return integer?
local function whence()
  local win = vim.fn.win_getid(vim.fn.winnr("#"))
  if win == 0 then
    local tab = vim.fn.tabpagenr("#")
    win = tab > 0 and vim.fn.win_getid(vim.fn.tabpagewinnr(tab), tab) or 0
  end
  return win ~= 0 and win ~= api.nvim_get_current_win() and api.nvim_win_is_valid(win) and win or nil
end

--- What the options are, and what gave them: setup(), or the global
--- variable read where setup() was given none.
---@param started boolean whether the plugin has started
local function options(config, started)
  vim.health.start("crease.nvim: the options given")
  if config.from == "vim.g.crease" then
    vim.health.info("The options were read from `vim.g.crease`")
  elseif vim.g.crease ~= nil and config.from and next(config.given) ~= nil then
    vim.health.info("`vim.g.crease` is set too: the options given to setup() hold")
  elseif vim.g.crease ~= nil and started then
    vim.health.warn("`vim.g.crease` was set after the plugin had started: it is not read", {
      "Set it in your init. Or call setup(): given no option, it reads the variable.",
    })
  elseif vim.g.crease ~= nil then
    vim.health.info("`vim.g.crease` is set: it is read as the plugin starts")
  end
  local lines = given(config.given, config.defaults, "", {})
  table.sort(lines)
  if #lines == 0 then
    vim.health.ok("Every option is at its default")
  end
  for _, line in ipairs(lines) do
    vim.health.info(line)
  end
end

--- 'foldopen': what the search's visit and the caret each took out of it,
--- and whether it is in it again.
local function foldopen_option(opts)
  local foldopen = vim.opt.foldopen:get()
  local all = vim.list_contains(foldopen, "all")
  local function remove(item)
    local command = all and "set foldopen-=all" or "set"
    return ("Run `%s foldopen-=%s`"):format(command, item)
  end
  if not opts.search.visit then
    vim.health.info("`search.visit` is off. 'foldopen' controls whether a search opens its destination fold.")
  elseif vim.list_contains(foldopen, "search") or all then
    vim.health.warn(
      ("'foldopen' has `%s` again%s: a search opens the folds it lands in for good"):format(
        all and "all" or "search",
        last_set("foldopen")
      ),
      { remove("search"), "Or disable search visits with `search.visit = false`" }
    )
  else
    vim.health.ok("'foldopen' has no `search`. Unedited folds close when the visit or the highlighting ends.")
  end
  if not opts.caret.enabled then
    vim.health.info("`caret.enabled` is off. 'foldopen' controls horizontal motions.")
  elseif vim.list_contains(foldopen, "hor") or all then
    vim.health.warn(
      ("'foldopen' has `%s` again%s: Vim's own sideways motions (`f`, `t`, `;`) open the fold the caret walks"):format(
        all and "all" or "hor",
        last_set("foldopen")
      ),
      { remove("hor"), "Or disable the caret with `caret.enabled = false`" }
    )
  else
    vim.health.ok("'foldopen' has no `hor`: Vim's sideways motions do not open the fold the caret walks")
  end
end

--- What a session will do to the folds ('sessionoptions').
local function session_options(opts)
  if not vim.o.sessionoptions:find("folds", 1, true) then
    vim.health.ok("'sessionoptions' has no `folds`: a session leaves the folds alone")
  elseif opts.persist.enabled then
    vim.health.ok(
      "'sessionoptions' has `folds`: a session closes folds by their line numbers."
        .. " When one is loaded, those are opened, and the folds kept are closed"
    )
  else
    vim.health.warn(
      "'sessionoptions' has `folds`, and `persist.enabled` is off: a session closes folds by their line numbers,"
        .. " in the folds a file has as it is loaded. Before a language server has answered, or once the file has"
        .. " changed, that can be another fold.",
      { "Take it out: `set sessionoptions-=folds`", "Or let the plugin keep the folds: `persist.enabled = true`" }
    )
  end
end

--- Vim's own cursor while the caret shows: hidden by 'guicursor', which a
--- terminal has to follow. (Nothing is said where the caret is off.)
local function hidden_cursor(opts)
  if not opts.caret.enabled then
    return
  elseif not opts.caret.hide_cursor then
    vim.health.info("`caret.hide_cursor` is off: Vim's cursor shows beside the caret")
  elseif vim.o.guicursor == "" and not require("crease.caret").hidden() then
    vim.health.info("'guicursor' is empty: Vim's cursor is not hidden while the caret shows, and both show")
  elseif vim.env.TERM_PROGRAM == "Apple_Terminal" then
    vim.health.warn(
      "While the caret shows, Vim's cursor is made a thin bar in the fold line's colour, by 'guicursor'."
        .. " Terminal.app does not give its cursor another colour: there the bar shows beside the caret",
      { "`caret.hide_cursor = false` leaves the cursor as it is, beside the caret" }
    )
  else
    vim.health.ok(
      "While the caret shows, Vim's cursor is made a thin bar in the fold line's colour, by 'guicursor'"
        .. (
          vim.env.TMUX and ". Inside tmux that reaches the terminal only if tmux passes it on (|tui-cursor-tmux|)"
          or ""
        )
    )
  end
end

--- Vim's options that the plugin leans on, and what somebody has made of
--- them since.
local function vims(config)
  vim.health.start("crease.nvim: Vim's options")
  local opts = config.options
  if not opts.options.foldexpr then
    vim.health.info("`options.foldexpr` is off: no window is made to fold the plugin's way")
  end
  if not (opts.options.foldtext and opts.line.enabled) then
    vim.health.info(
      ("`%s` is off: closed folds are drawn as Vim draws them"):format(
        opts.line.enabled and "options.foldtext" or "line.enabled"
      )
    )
  end
  foldopen_option(opts)
  session_options(opts)
  hidden_cursor(opts)
end

--- The keys: which of the defaults somebody else holds.
local function keys(config)
  vim.health.start("crease.nvim: keys")
  local mapped = require("crease.keys")
  if not config.options.keys then
    vim.health.ok("No key is mapped (`keys = false`)")
  elseif not vim.iter(mapped.left_alone):any(function(left)
    return not left.plug
  end) then
    if config.options.keys.caret and config.options.caret.enabled then
      vim.health.ok("No key conflicts at setup")
    else
      vim.health.ok("No key conflicts at setup. Caret mappings are disabled.")
    end
  end
  for _, left in ipairs(mapped.left_alone) do
    if left.plug then
      vim.health.info(("`%s` is left alone: %s"):format(left.lhs, left.by))
    elseif left.leader then
      -- (nobody's default, and nothing to put right)
      vim.health.info(
        ("`%s` is left alone: it is %s. To give it to the plugin all the same, name it in `keys` (|crease-keys|)"):format(
          left.lhs,
          left.by
        )
      )
    else
      vim.health.warn(("`%s` is left alone: it is %s"):format(left.lhs, left.by), {
        "To give it to the plugin all the same, name it in `keys` (|crease-keys|).",
      })
    end
  end
end

--- flash: whether its matches on a fold line are the drawn line's.
local function flash()
  vim.health.start("crease.nvim: flash")
  local status = require("crease.integrations.flash").status
  local quiet = {
    off = "switched off (`integrations.flash`)",
    ["the caret is switched off"] = "on its own, since the caret is switched off",
    ["flash is not loaded"] = "not loaded",
  }
  if status == "on" and not require("crease.integrations.flash").stands() then
    vim.health.warn("flash: it was loaded anew since the plugin hooked into it, and has none of the hooks", {
      'They are put back by `require("crease.integrations.flash").setup()`, and by themselves when lazy.nvim'
        .. " says it has loaded something.",
    })
  elseif status == "on" then
    vim.health.ok("flash: matches on a closed fold are the fold line's, labelled there")
  elseif status == nil or quiet[status] then
    vim.health.info("flash: " .. (quiet[status] or "not loaded"))
  elseif status == "flash is not installed" then
    vim.health.warn("flash: `integrations.flash` is on, and flash is not installed", {
      'Install flash.nvim, or leave the option at "auto".',
    })
  else
    vim.health.warn(("flash: not hooked into, since %s; on a closed fold flash is on its own"):format(status), {
      "This version of flash is not one the plugin knows: please report it.",
    })
  end
end

--- How the window folds, and how it stands with the plugin for it, which
--- is returned (`standing` of crease.window.options); and whether it
--- folds by an expression of its own that calls the plugin's.
---@return string standing, boolean asks
local function way_of_folding(win, buf, config)
  local theirs = require("crease.window.options")
  local standing = theirs.standing(win)
  local asks = standing ~= "ours" and require("crease.ranges.expr").folds(win)
  local method = vim.wo[win].foldmethod
  local way = method == "expr" and ("the expression `%s`"):format(vim.wo[win].foldexpr) or ("`%s`"):format(method)
  if standing == "ours" and config.options.options.foldexpr and theirs.marked(win) then
    vim.health.info(
      "It folds the plugin's way still, though it is marked (`w:crease_disable` or `b:crease_disable`):"
        .. " a mark acts when a file is next shown in the window (`:edit`)"
    )
  elseif standing == "ours" then
    vim.health.ok(
      "It folds the plugin's way"
        .. (config.options.options.foldexpr and "" or ": set so by hand, `options.foldexpr` being off")
    )
  elseif standing == "kept out" then
    vim.health.info(
      ("It is kept out by its mark (`w:crease_disable` or `b:crease_disable`), and folds by %s"):format(way)
    )
  elseif standing == "off" then
    vim.health.info(("It folds by %s: `options.foldexpr` is off"):format(way))
  elseif standing == "no file" then
    vim.health.info(
      ("It shows no file (%s): left to fold as it does, by %s"):format(
        vim.bo[buf].buftype ~= "" and ("'buftype' is `%s`"):format(vim.bo[buf].buftype) or "a directory",
        way
      )
    )
  elseif standing == "free" then
    vim.health.warn(
      ("It folds by %s, which is taken for nobody's choice (Vim's default, or what every window was told),"):format(way)
        .. " and has not been taken over: it was set so by hand since, or the window was given its file"
        .. " while autocommands were off",
      { "It is taken over when a file is next shown in it (`:edit`)." }
    )
  elseif asks and standing == "chosen" then
    vim.health.ok(
      ("It folds by %s, which calls the plugin's: its folds are the plugin's to work out,"):format(way)
        .. " as in a window that folds the plugin's way"
    )
  elseif vim.wo[win].diff then
    vim.health.info("It is in diff mode, which folds what did not change: left alone")
  else
    -- (what set it may set it again whenever the file is read: nothing
    -- done to the window takes a modeline's word away)
    local from = last_set(method == "expr" and "foldexpr" or "foldmethod", win)
    vim.health.info(
      ("It folds by %s, which was chosen for this window%s: left alone. "):format(way, from)
        .. (
          from:find("from modeline", 1, true)
            and "The file's modeline asks for it whenever the file is read: the plugin has the window once that is gone from the file"
          or (
            "`:setlocal foldmethod< foldexpr<` and `:edit` give it to the plugin,"
            .. " unless it is set again as the file is read (a filetype plugin does that)"
          )
        )
    )
  end
  if asks and standing ~= "chosen" then
    vim.health.info("That expression calls the plugin's: the window's folds are the plugin's to work out all the same")
  end
  return standing, asks
end

--- Where the folds of a window come from whose folds are the plugin's.
local function folds_from(buf, st, clients, sources)
  local from = require("crease.ranges.expr").source(buf)
  if from == "server" then
    local names = {}
    for _, client in ipairs(clients) do
      if st.answers[client.id] then
        names[#names + 1] = ("`%s`"):format(client.name)
      end
    end
    if #names == 0 or require("crease.ranges.server").alone(buf) then
      -- (a language whose regions fold a file by themselves)
      vim.health.ok(
        ("Its folds are the regions the plugin reads from its syntax tree: %s (%d)"):format(
          #names == 0 and "no language server has given it any"
            or ("the folding ranges of %s are passed over for this language"):format(table.concat(names, ", ")),
          #st.ranges
        )
      )
    else
      vim.health.ok(("Its folds are its language server's (%s): %d"):format(table.concat(names, ", "), #st.ranges))
    end
  elseif from == "treesitter" then
    vim.health.ok("Its folds are treesitter's: no language server has given it any")
  else
    local reason = sources.treesitter and "No parser with a folds query is available." or "`sources.treesitter` is off."
    if from == "indent" then
      vim.health.ok("Its folds are by indentation. " .. reason)
    else
      vim.health.info("It has no folds. " .. reason .. " `sources.indent` is off.")
    end
  end
end

--- The window's language servers: whether any is asked or attached, and
--- of those attached which has no folding ranges to give or has not
--- answered yet.
local function servers(buf, st, clients, config)
  if not config.options.sources.lsp then
    vim.health.info("`sources.lsp` is off: language servers are not asked for folds")
  elseif #clients == 0 then
    vim.health.info("No language server is attached to it")
  end
  for _, client in ipairs(config.options.sources.lsp and clients or {}) do
    if not require("crease.ranges.server").supports(client, buf) then
      vim.health.info(("`%s` is attached, and has no folding ranges to give"):format(client.name))
    elseif not (st and st.answers[client.id]) then
      vim.health.info(("`%s` gives folding ranges, and has not answered yet"):format(client.name))
    end
  end
end

--- Whether there is a treesitter parser for the window's filetype.
local function parser(filetype)
  local lang = filetype ~= "" and vim.treesitter.language.get_lang(filetype) or nil
  local found, added = pcall(vim.treesitter.language.add, lang or "")
  if lang and found and added == true then
    vim.health.ok(("There is a treesitter parser for it (`%s`)"):format(lang))
  elseif filetype ~= "" then
    vim.health.info(
      ("There is no treesitter parser for `%s`%s"):format(
        filetype,
        require("crease.languages").supplement(lang, filetype)
            and ", and nothing is added to a server's folds (|crease-languages|)"
          or ""
      )
    )
  end
end

--- What draws the window's closed folds, and what colours them.
local function closed_folds(win, buf, standing, asks, config)
  local theirs = require("crease.window.options")
  local text = vim.wo[win].foldtext
  if theirs.draws(win) then
    local by = require("crease.line.colours").by(buf)
    vim.health.ok(
      "Its closed folds are drawn as a line of code, "
        .. (
          (by == "treesitter" and "coloured by treesitter")
          or (by ~= "" and ("coloured by Vim's `%s` syntax"):format(by))
          or "in one colour: nothing colours this buffer"
        )
    )
  elseif standing == "ours" and config.options.options.foldtext and config.options.line.enabled then
    vim.health.info(
      ("Its closed folds are drawn by a 'foldtext' of its own, `%s`%s: left alone"):format(
        text,
        last_set("foldtext", win)
      )
    )
  elseif asks and config.options.options.foldtext and config.options.line.enabled then
    vim.health.info(
      ("Its closed folds are drawn by `%s`: the plugin's fold line is given only to a window"):format(text)
        .. " that folds by the plugin's own expression"
    )
  end
end

--- The window the check was run from: whether it folds the plugin's way,
--- where its folds come from, and what draws and colours them closed.
local function window(config)
  vim.health.start("crease.nvim: the window this was run from")
  local win = whence()
  if not win then
    vim.health.info("No window to speak of: run it from the window in question")
    return
  end
  local buf = api.nvim_win_get_buf(win)
  local name, filetype = api.nvim_buf_get_name(buf), vim.bo[buf].filetype
  vim.health.info(
    ("%s, %s"):format(
      name == "" and "A buffer with no name" or ("`%s`"):format(vim.fn.fnamemodify(name, ":~:.")),
      filetype == "" and "of no filetype" or ("filetype `%s`"):format(filetype)
    )
  )
  local standing, asks = way_of_folding(win, buf, config)
  local st = require("crease.ranges.state").states[buf]
  local clients = vim.lsp.get_clients({ bufnr = buf })
  if standing == "ours" or asks then
    folds_from(buf, st, clients, config.options.sources)
  end
  servers(buf, st, clients, config)
  parser(filetype)
  closed_folds(win, buf, standing, asks, config)
end

function M.check()
  vim.health.start("crease.nvim")
  if vim.fn.has("nvim-0.11") == 1 then
    vim.health.ok("Neovim " .. tostring(vim.version()))
  else
    vim.health.error("Neovim 0.11 or newer is required: the plugin does nothing on this one")
    return
  end
  local config = require("crease.config")
  local state, late, refusal = require("crease").state()
  if state == "waiting" then
    vim.health.ok("The plugin has not started yet: it starts when a file is read, or text comes into a new buffer")
    options(config, false)
    return
  elseif state == "refused" then
    vim.health.error("The options given were refused: the plugin has not started", {
      refusal,
      "Call setup() with options it takes. Or put `vim.g.crease` right, and call setup() with none or start Neovim again.",
    })
    return
  elseif not state then
    vim.health.warn(
      "setup() has not been called, and the plugin was kept from starting by itself: nothing folds the plugin's way",
      {
        "`vim.g.loaded_crease` was set before the plugin's script was read, or the script was not read.",
        'Call require("crease").setup(), or leave the variable alone: the plugin then starts when a file is read.',
      }
    )
    return
  end
  if state == "failed" then
    vim.health.warn(
      "The plugin started, and not all of it: its start failed part of the way (the error is below, or was raised where setup() was called)"
    )
  else
    vim.health.ok("The plugin has started")
  end
  if late then
    vim.health.warn("setup() was first called after the plugin had started by itself, with the defaults", {
      "The files open by then were taken up with the defaults: their fold level, their imports closed.",
      "Call setup() from your init. Or set `vim.g.loaded_crease = true` before the plugin is loaded: it then starts where setup() is called.",
    })
  end
  -- the errors kept (crease.guard): what Neovim would have swallowed, or
  -- would say again at every event and every key
  local guard = require("crease.guard")
  if next(guard.errors) == nil then
    vim.health.ok(
      "No errors in the fold expression, the fold line, the folds kept or what the plugin does as you type and move"
    )
  end
  for what, err in pairs(guard.errors) do
    vim.health.error(
      ("%s failed (%d times since Neovim started); the first time:"):format(what, guard.counts[what]),
      vim.split(err, "\n")
    )
  end
  options(config, true)
  vims(config)
  keys(config)
  flash()
  window(config)
end

return M
