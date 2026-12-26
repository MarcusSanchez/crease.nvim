-- The fold commands by names of their own (`<Plug>` mappings), for a key
-- mapped by hand: there once the plugin has started, with no key mapped
-- too; and a command's default key gives way to a key mapped to its name.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local check = t.check
  local crease = require("crease")
  local keys = require("crease.keys")

  --- The mappings by a name of the plugin's, each with what it runs.
  local function named()
    local found = {}
    for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
      if m.lhs:find("^<Plug>%(crease%-") then
        found[#found + 1] = m.lhs .. " " .. m.rhs
      end
    end
    table.sort(found)
    return found
  end
  --- The plugin's own keys among the four of the fold commands.
  local function own()
    local found = {}
    for _, lhs in ipairs({ "za", "zc", "zA", "zC" }) do
      found[#found + 1] = (vim.fn.maparg(lhs, "n", false, true).desc or ""):find("^crease: ") and lhs or nil
    end
    return found
  end
  --- The default keys left alone for a key of the user's own, as the health check is given them.
  local function left()
    local found = {}
    for _, l in ipairs(keys.left_alone) do
      found[#found + 1] = l.plug and (l.lhs .. ": " .. l.by) or nil
    end
    table.sort(found)
    return found
  end
  --- What :checkhealth says. (By the library's own way of running it: a
  --- later Neovim says a word of its own once the checks are done.)
  local function report()
    lib.health()
    local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    vim.cmd("silent bwipeout!")
    return text
  end
  local four = {
    "<Plug>(crease-close) <Cmd>lua require('crease.keys').fold(\"close\")<CR>",
    "<Plug>(crease-close-all) <Cmd>lua require('crease.keys').fold(\"close_all\")<CR>",
    "<Plug>(crease-toggle) <Cmd>lua require('crease.keys').fold(\"toggle\")<CR>",
    "<Plug>(crease-toggle-all) <Cmd>lua require('crease.keys').fold(\"toggle_all\")<CR>",
  }

  check("before the plugin has started there is no such mapping", named(), {})
  crease.setup({ keys = false })
  check("each fold command is a mapping by a name of its own, with no key mapped too", { named(), own() }, { four, {} })
  crease.setup()
  check(
    "the default keys are mapped beside them, and none is left alone",
    { named(), own(), left(), #keys.left_alone },
    { four, { "za", "zc", "zA", "zC" }, {}, 0 }
  )

  -- a key mapped by hand to a command's name: the command's default key
  -- gives way to it
  vim.keymap.set("n", ",d", "<Plug>(crease-toggle)")
  crease.setup()
  check("a default key gives way to a key mapped by hand to its command's name, and the other three are mapped", {
    own(),
    left(),
    vim.fn.maparg("za", "n"),
  }, { { "zc", "zA", "zC" }, { "za: a key of your own is mapped to <Plug>(crease-toggle)" }, "" })
  local said = report()
  check("the health check says so, and as no conflict", {
    said:find("`za` is left alone: a key of your own is mapped to <Plug>(crease-toggle)", 1, true) ~= nil,
    said:find("WARNING `za`", 1, true) ~= nil,
  }, { true, false })
  vim.cmd("enew!")
  vim.o.shiftwidth = 4
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "top", "    a", "    b", "end" })
  vim.wo[0][0].foldmethod = "indent"
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  local open = vim.fn.foldclosed(2)
  vim.cmd("normal ,d")
  local closed = vim.fn.foldclosed(2)
  -- (the count typed before the key reaches the command)
  local fold, counted = keys.fold, nil
  keys.fold = function(command)
    counted = { command, vim.v.count1 }
  end
  vim.cmd("normal 3,d")
  keys.fold = fold
  check("the key mapped by hand runs the command, with the count typed", {
    open,
    closed ~= -1,
    counted,
  }, { -1, true, { "toggle", 3 } })
  vim.cmd("bwipeout!")
  crease.setup({ keys = { toggle = "za" } })
  check("a key named in `keys` is mapped all the same", { own(), left() }, { { "za", "zc", "zA", "zC" }, {} })
  vim.keymap.del("n", ",d")
  crease.setup()
  check("with the key of one's own gone, the default is back", { own(), left() }, { { "za", "zc", "zA", "zC" }, {} })

  -- what does not make a default give way
  vim.keymap.set("n", ",d", "<Plug>(crease-toggle)", { buffer = true })
  vim.keymap.set("x", ",x", "<Plug>(crease-close)")
  crease.setup()
  check("a key mapped for one buffer, or in another mode, leaves the defaults", { own(), left() }, {
    { "za", "zc", "zA", "zC" },
    {},
  })
  vim.keymap.del("n", ",d", { buffer = true })
  vim.keymap.del("x", ",x")
  vim.keymap.set("n", ",d", "<Plug>(crease-toggle)")
  check("a key mapped once the plugin has started leaves the default beside it", own(), { "za", "zc", "zA", "zC" })
  vim.keymap.del("n", ",d")

  -- a default key the user gave another of the commands by its name
  vim.keymap.set("n", "za", "<Plug>(crease-close)")
  crease.setup()
  said = report()
  check("a default key given to another command by its name is the user's, and no conflict", {
    own(),
    left(),
    said:find("WARNING `za`", 1, true) ~= nil,
    said:find("No key conflicts", 1, true) ~= nil,
  }, {
    { "zA", "zC" },
    { "za: your own key for <Plug>(crease-close)", "zc: a key of your own is mapped to <Plug>(crease-close)" },
    false,
    true,
  })
  vim.keymap.del("n", "za")
  crease.setup()
end)
