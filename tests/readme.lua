-- The README held to the code: the defaults it prints, the examples it
-- gives, the keys and the help tags it names.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local check = t.check
  local root = vim.env.CREASE_ROOT
  local lines = vim.fn.readfile(root .. "/README.md")
  local text = table.concat(lines, "\n")
  local config = require("crease.config")
  local crease = require("crease")

  local beyond = {}
  for number, line in ipairs(lines) do
    if line:find("[\128-\255]") then
      beyond[#beyond + 1] = number
    end
  end
  check("it holds nothing a keyboard does not type", beyond, {})

  --- The fenced blocks of one language: each with its code and the last
  --- line of text before it that is not blank.
  local function blocks(language)
    local out, block, said = {}, nil, ""
    for _, line in ipairs(lines) do
      if block then
        if line == "```" then
          block.code = table.concat(block, "\n")
          out[#out + 1], block = block, nil
        else
          block[#block + 1] = line
        end
      elseif line == "```" .. language then
        block = { after = said }
      elseif line ~= "" then
        said = line
      end
    end
    return out
  end
  local lua = blocks("lua")

  -- the defaults, as it prints them: the call of setup() under the words
  -- "The defaults:", its table taken in place of being acted on
  local shown
  for _, block in ipairs(lua) do
    if block.after:find("The defaults:", 1, true) then
      shown = block.code
    end
  end
  assert(shown, "the README prints no table of defaults")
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

  -- every example is what it says: a call that runs, or a plugin
  -- manager's entry (a table by itself, or several) whose options for
  -- this plugin setup() takes
  -- (Neovim's own plugin manager is not let near the network: what it is
  -- asked to add is taken down, and counted as an entry)
  local failed, entries = {}, 0
  local pack = vim.pack
  vim.pack = {
    add = function(specs)
      for _, spec in ipairs(specs) do
        local src = type(spec) == "table" and spec.src or spec
        if type(src) == "string" and src:find("crease.nvim", 1, true) then
          entries = entries + 1
        end
      end
    end,
  }
  for index, block in ipairs(lua) do
    local example = loadstring(block.code)
    local listed = loadstring("return { " .. block.code .. " }")
    if example then
      local ok, err = pcall(example)
      if not ok then
        failed[#failed + 1] = ("example %d: %s"):format(index, tostring(err))
      end
    elseif listed then
      for _, entry in ipairs(listed()) do
        if type(entry[1]) ~= "string" then
          failed[#failed + 1] = ("example %d: an entry that names no plugin"):format(index)
        elseif entry[1]:find("crease.nvim", 1, true) then
          entries = entries + 1
          local ok, err = pcall(crease.setup, entry.opts)
          if not ok then
            failed[#failed + 1] = ("example %d: %s"):format(index, tostring(err))
          end
        end
      end
    else
      failed[#failed + 1] = ("example %d is no Lua"):format(index)
    end
  end
  vim.pack = pack
  vim.b.crease_disable, vim.w.crease_disable = nil, nil
  for index, block in ipairs(blocks("vim")) do
    local ok, err = pcall(vim.cmd, block.code)
    if not ok then
      failed[#failed + 1] = ("the Vim script example %d: %s"):format(index, tostring(err))
    end
  end
  check("every example it gives runs as it stands, the two plugin managers' entries among them", {
    #lua > 4,
    entries,
    failed,
  }, { true, 2, {} })
  crease.setup()

  -- the keys of its section on use: each a default key or a search's,
  -- and every default key among them
  local use = text:match("\n## Usage\n(.-)\n## ")
  local keys = { n = "search", N = "search", ["*"] = "search", ["#"] = "search", ["/"] = "search", ["?"] = "search" }
  for key in pairs(config.defaults.keys.caret) do
    keys[key] = "default"
  end
  for _, command in ipairs({ "toggle", "close", "toggle_all", "close_all" }) do
    keys[config.defaults.keys[command]] = "default"
  end
  local unknown, named = {}, {}
  for line in use:gmatch("[^\n]+") do
    if line:find("^%- `") then
      -- (the keys a line begins with, up to its first word)
      for key in (line:match("^%- ([`%S ]-`) %l") or line):gmatch("`([^`]+)`") do
        named[key] = true
        if not keys[key] then
          unknown[#unknown + 1] = key
        end
      end
    elseif line:find("^  `") then
      for key in (line:match("^  ([`%S ]-`) %l") or line):gmatch("`([^`]+)`") do
        named[key] = true
        if not keys[key] then
          unknown[#unknown + 1] = key
        end
      end
    end
  end
  local unnamed = {}
  for key, kind in pairs(keys) do
    if kind == "default" and not named[key] then
      unnamed[#unnamed + 1] = key
    end
  end
  table.sort(unknown)
  table.sort(unnamed)
  check("the keys it lists are the default keys and a search's, and every default key is listed", {
    unknown,
    unnamed,
  }, { {}, {} })

  -- the help it points to is there
  local help = table.concat(vim.fn.readfile(root .. "/doc/crease.txt"), "\n")
  local missing = {}
  for tag in text:gmatch(":help ([%w%-_.()]+)") do
    if not help:find("*" .. tag .. "*", 1, true) then
      missing[#missing + 1] = tag
    end
  end
  check(
    "every help tag it names is in the help file",
    { text:find(":help crease", 1, true) ~= nil, missing },
    { true, {} }
  )

  -- what it says of other people's work
  check("it says how bug reports and changes are taken", {
    text:find("welcome as issues", 1, true) ~= nil,
    text:find("Pull requests are not", 1, true) ~= nil,
  }, { true, true })

  -- the fold commands' mappings by a name of their own: those the README gives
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
