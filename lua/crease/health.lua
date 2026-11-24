-- :checkhealth crease
local M = {}

function M.check()
  vim.health.start("crease.nvim")
  if vim.fn.has("nvim-0.11") == 1 then
    vim.health.ok("Neovim " .. tostring(vim.version()))
  else
    vim.health.error("Neovim 0.11 or newer is required")
  end
  if require("crease.config").configured then
    vim.health.ok("setup() has been called")
  else
    vim.health.warn("setup() has not been called: nothing folds the plugin's way", {
      'Call require("crease").setup() from your configuration.',
    })
  end
  -- what a session will do to the folds
  if not vim.o.sessionoptions:find("folds", 1, true) then
    vim.health.ok("'sessionoptions' has no `folds`: a session leaves the folds alone")
  elseif require("crease.config").options.persist.enabled then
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
  -- the keys: which of the defaults somebody else holds
  local keys = require("crease.keys")
  if not require("crease.config").options.keys then
    vim.health.ok("No key is mapped (`keys = false`)")
  elseif #keys.left == 0 then
    local options = require("crease.config").options
    if options.keys.caret and options.caret.enabled then
      vim.health.ok("Every default key is the plugin's")
    else
      vim.health.ok("The default fold keys are the plugin's; the caret's keys are not mapped")
    end
  end
  for _, left in ipairs(keys.left) do
    vim.health.warn(("`%s` is left alone: it is %s"):format(left.lhs, left.by), {
      "To give it to the plugin all the same, name it in `keys` (|crease-keys|).",
    })
  end
  -- flash: whether its matches on a fold line are the drawn line's
  local flash = require("crease.integrations.flash").status
  local quiet = {
    off = "switched off (`integrations.flash`)",
    ["the caret is switched off"] = "on its own, since the caret is switched off",
    ["flash is not loaded"] = "not loaded",
  }
  if flash == "on" then
    vim.health.ok("flash: matches on a closed fold are the fold line's, labelled there")
  elseif flash == nil or quiet[flash] then
    vim.health.info("flash: " .. (quiet[flash] or "not loaded"))
  elseif flash == "flash is not installed" then
    vim.health.warn("flash: `integrations.flash` is on, and flash is not installed", {
      'Install flash.nvim, or leave the option at "auto".',
    })
  else
    vim.health.warn(("flash: not hooked into, since %s; on a closed fold flash is on its own"):format(flash), {
      "This version of flash is not one the plugin knows: please report it.",
    })
  end
  -- what Neovim would have swallowed
  local guard = require("crease.guard")
  local errors = guard.errors
  if next(errors) == nil then
    vim.health.ok("No errors in the fold expression, the fold line or the folds kept")
  end
  for what, err in pairs(errors) do
    vim.health.error(
      ("%s failed (%d times since Neovim started); the first time:"):format(what, guard.counts[what]),
      vim.split(err, "\n")
    )
  end
end

return M
