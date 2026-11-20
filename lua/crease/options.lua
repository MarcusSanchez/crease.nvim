-- The Vim options the plugin takes over when it is set up, each behind a
-- switch in the `options` table (|crease-options|).
local M = {}

local config = require("crease.config")

--- What 'foldexpr' is set to.
M.foldexpr = "v:lua.require'crease'.foldexpr()"

--- Set the options the configuration asks for.
---
--- The fold options are local to a window, and every window holds two
--- values of each: the one in force, and the one that a buffer opened in it
--- later, or a window split from it, starts with. There is no value above
--- the windows. So this goes through all of them: the second value is set
--- in each, and the first one where the window was following it. A window
--- set apart (diff mode, a modeline, someone's `:setlocal`) keeps folding
--- its own way.
function M.apply()
  local want = config.options.options
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    vim.api.nvim_win_call(win, function()
      if want.foldexpr then
        local follows = vim.wo.foldmethod == vim.go.foldmethod and vim.wo.foldexpr == vim.go.foldexpr
        vim.go.foldmethod, vim.go.foldexpr = "expr", M.foldexpr
        if follows then
          vim.wo[0][0].foldmethod, vim.wo[0][0].foldexpr = "expr", M.foldexpr
        end
      end
      -- Vim's own default closes every fold of a file as it opens. Any
      -- other value is someone's choice.
      if want.foldlevel and vim.go.foldlevel == 0 then
        local follows = vim.wo.foldlevel == 0
        vim.go.foldlevel = 99
        if follows then
          vim.wo[0][0].foldlevel = 99
        end
      end
    end)
  end
end

return M
