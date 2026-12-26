-- The help file held to the code: the defaults it prints, the examples it
-- gives, the functions, highlight groups and keys it names, and where its
-- links lead.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local check = t.check
  local root = vim.env.CREASE_ROOT
  local lines = vim.fn.readfile(root .. "/doc/crease.txt")
  local text = table.concat(lines, "\n")
  local config = require("crease.config")
  local crease = require("crease")

  -- its form --------------------------------------------------------------------------------

  local wide, beyond = {}, {}
  for number, line in ipairs(lines) do
    if vim.fn.strdisplaywidth(line) > 78 then
      wide[#wide + 1] = number
    end
    if line:find("[\128-\255]") then
      beyond[#beyond + 1] = number
    end
  end
  check("no line is wider than 78 columns, and none holds what a keyboard does not type", { wide, beyond }, { {}, {} })
  check("it ends in its modeline", lines[#lines], " vim:tw=78:ts=8:noet:ft=help:norl:")
  -- (`:help crease` shows what stands under its tag: what the plugin is,
  -- and not a list of sections with that scrolled out of sight above it)
  local opens, contents
  for number, line in ipairs(lines) do
    opens = opens or (line:find("*crease*", 1, true) and number)
    contents = contents or (line:find("^CONTENTS") and number)
  end
  check("its own name leads to its opening words, above the list of sections", {
    opens ~= nil and opens < 5,
    opens ~= nil and contents ~= nil and opens < contents,
    lines[(opens or 0) + 1] ~= nil and lines[(opens or 0) + 1]:find("^%u") ~= nil,
  }, { true, true, true })

  -- its examples ----------------------------------------------------------------------------

  --- The blocks of code of one kind (`>lua`, `>vim`): each as one string,
  --- from the line after its mark to the line that begins with `<`, and
  --- the number of the line its mark is on.
  local function blocks(kind)
    local out, block = {}, nil
    for number, line in ipairs(lines) do
      if block then
        if line:sub(1, 1) == "<" then
          block.code = table.concat(block, "\n")
          out[#out + 1], block = block, nil
        else
          block[#block + 1] = line
        end
      elseif line:find(">" .. kind .. "$") then
        block = { marked = number }
      end
    end
    return out
  end
  local lua = blocks("lua")

  -- the defaults, as the file prints them: the block of Lua marked on the
  -- line that says "The defaults:", a call of setup() whose table is taken
  -- in place of being acted on
  local shown
  for _, block in ipairs(lua) do
    if lines[block.marked]:find("The defaults:", 1, true) then
      shown = block.code
    end
  end
  assert(shown, "the help file prints no table of defaults")
  local printed
  local chunk = assert(loadstring(shown))
  setfenv(
    chunk,
    setmetatable({
      require = function(name)
        return name == "crease"
            and {
              setup = function(opts)
                printed = opts
              end,
            }
          or require(name)
      end,
    }, { __index = _G })
  )
  chunk()
  --- Where two tables differ, by the names that lead there. A function
  --- is like any other function: what one does is asked below.
  local function differ(a, b, path, out)
    out, path = out or {}, path or "all of it"
    if type(a) == "table" and type(b) == "table" then
      local names = {}
      for name in pairs(a) do
        names[name] = true
      end
      for name in pairs(b) do
        names[name] = true
      end
      for name in pairs(names) do
        differ(a[name], b[name], (path == "all of it" and "" or path .. ".") .. tostring(name), out)
      end
    elseif type(a) ~= type(b) or (type(a) ~= "function" and a ~= b) then
      out[#out + 1] = path
    end
    table.sort(out)
    return out
  end
  check("the defaults it prints are the defaults, every one", differ(printed, config.defaults), {})
  local float = vim.api.nvim_open_win(0, false, { relative = "editor", row = 1, col = 1, width = 5, height = 1 })
  check("and the function among them says of a window what the default says", {
    printed.persist.skip_window(0),
    printed.persist.skip_window(float),
  }, { config.defaults.persist.skip_window(0), config.defaults.persist.skip_window(float) })
  vim.api.nvim_win_close(float, true)

  -- every example runs: setup() takes what it is given, a mapping is made
  local failed = {}
  for index, block in ipairs(lua) do
    local example, why = loadstring(block.code)
    local ok, err = pcall(example or error, why)
    if not ok then
      failed[#failed + 1] = ("the Lua example %d: %s"):format(index, tostring(err))
    end
  end
  vim.b.crease_disable, vim.w.crease_disable = nil, nil
  crease.setup()
  for index, block in ipairs(blocks("vim")) do
    local ok, err = pcall(vim.cmd, block.code)
    if not ok then
      failed[#failed + 1] = ("the Vim script example %d: %s"):format(index, tostring(err))
    end
  end
  check("every example it gives runs as it stands", { #lua > 4, failed }, { true, {} })
  crease.setup()

  -- its links -------------------------------------------------------------------------------

  local tags = {}
  for tag in text:gmatch("%*([%w:_%-%.()]+)%*") do
    tags[tag] = true
  end
  local dangling = {}
  for link in text:gmatch("|([%w:_%-%.()']+)|") do
    if not tags[link] and not vim.list_contains(vim.fn.getcompletion(link, "help"), link) then
      dangling[#dangling + 1] = link
    end
  end
  check("every link leads to a tag of its own or of Neovim's", dangling, {})

  -- the options -----------------------------------------------------------------------------

  -- each is spoken of outside the table of defaults, by its full name or
  -- as it is written in a call (`line = { enabled = false }`)
  local beside = text:gsub(vim.pesc(shown), "")
  local unsaid = {}
  for name, value in pairs(config.defaults) do
    if name ~= "keys" then
      local leaves = type(value) == "table" and vim.tbl_keys(value) or {}
      if #leaves == 0 and not beside:find("`" .. name, 1, true) then
        unsaid[#unsaid + 1] = name
      end
      for _, leaf in ipairs(leaves) do
        local full, written = name .. "." .. leaf, name .. " = { " .. leaf .. " = "
        if not (beside:find(full, 1, true) or beside:find(written, 1, true)) then
          unsaid[#unsaid + 1] = full
        end
      end
    end
  end
  table.sort(unsaid)
  check("every option is spoken of by name", unsaid, {})

  -- the functions ---------------------------------------------------------------------------

  local function there(module, name)
    local ok, loaded = pcall(require, module)
    return ok and type(loaded[name]) == "function"
  end
  local missing = {}
  for module, name in text:gmatch('require%("(crease[%w._]*)"%)%.([%w_]+)') do
    if not there(module, name) then
      missing[#missing + 1] = module .. "." .. name
    end
  end
  check("every function it names is a function of that module", missing, {})
  local listed = {}
  for tag in pairs(tags) do
    local module, name = tag:match("^(crease[%w._]*)%.([%w_]+)%(%)$")
    if module then
      listed[#listed + 1] = tag
      if not there(module, name) then
        missing[#missing + 1] = tag
      end
    end
  end
  table.sort(listed)
  check("its list of functions is these, each with a tag, each there", { listed, missing }, {
    {
      "crease.caret.edit()",
      "crease.caret.motion()",
      "crease.caret.offset()",
      "crease.caret.visual()",
      "crease.foldexpr()",
      "crease.foldtext()",
      "crease.integrations.flash.setup()",
      "crease.ranges.close()",
      "crease.ranges.close_all()",
      "crease.ranges.toggle()",
      "crease.ranges.toggle_all()",
      "crease.search.motion()",
      "crease.setup()",
    },
    {},
  })

  -- the highlight groups --------------------------------------------------------------------

  -- every group the code names (a name the code gives an event is none)
  local code = {}
  for _, file in ipairs(vim.fn.globpath(root .. "/lua", "**/*.lua", false, true)) do
    code[#code + 1] = table.concat(vim.fn.readfile(file), "\n")
  end
  code = table.concat(code, "\n")
  local groups, documented = {}, {}
  for name in code:gmatch('"(Crease%u%a+)"') do
    if not code:find('pattern = "' .. name .. '"', 1, true) and not vim.list_contains(groups, name) then
      groups[#groups + 1] = name
    end
  end
  for tag in pairs(tags) do
    documented[#documented + 1] = tag:match("^hl%-(Crease%a+)$")
  end
  table.sort(groups)
  table.sort(documented)
  check("every highlight group of the plugin's has its tag, and every such tag a group", documented, groups)

  -- the keys --------------------------------------------------------------------------------

  local keys = text:match("\nKEYS .-\nKNOWN LIMITS ")
  local spoken = {
    ["<Left>"] = "Left",
    ["<Right>"] = "Right",
    ["<BS>"] = "Backspace",
    ["<Space>"] = "Space",
    ["<Bar>"] = "`|`",
    ["<Home>"] = "Home",
    ["<End>"] = "End",
  }
  local unlisted = {}
  for key in pairs(config.defaults.keys.caret) do
    if not keys:find(spoken[key] or ("`" .. key .. "`"), 1, true) then
      unlisted[#unlisted + 1] = key
    end
  end
  for _, command in ipairs({ "toggle", "close", "toggle_all", "close_all" }) do
    if not keys:find("`" .. config.defaults.keys[command] .. "`", 1, true) then
      unlisted[#unlisted + 1] = command
    end
  end
  check("every default key is in its list of keys", unlisted, {})

  -- the fold commands' mappings by a name of their own: those the help gives
  -- are those there are, all of them (a wrong one does nothing when it
  -- is pressed, and says nothing)
  crease.setup()
  local mapped, written = {}, {}
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    if m.lhs:find("^<Plug>%(crease") then
      mapped[#mapped + 1] = m.lhs
    end
  end
  for name in text:gmatch("<Plug>%(crease[^)]*%)") do
    if not vim.list_contains(written, name) then
      written[#written + 1] = name
    end
  end
  table.sort(mapped)
  table.sort(written)
  check("the names it gives of the fold commands' mappings are those there are, all of them", written, mapped)
end)
