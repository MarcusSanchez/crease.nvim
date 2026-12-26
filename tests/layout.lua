-- The source held to what the top of lua/crease/init.lua says of it: the
-- parts in its list, each asking only for what the list has before it
-- (but the one it says), the modules, the functions and the events it
-- names, and who hears those. And the README, which sends a reader of
-- the source there.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local check = t.check
  local root = vim.env.CREASE_ROOT
  local source = root .. "/lua/crease"

  -- what the file opens on: its comment, as far as its first line of
  -- code (a line that is no comment ends it, a blank one too)
  local first, head = vim.fn.readfile(source .. "/init.lua"), {}
  for _, line in ipairs(first) do
    if line:sub(1, 2) ~= "--" then
      break
    end
    head[#head + 1] = line
  end
  local text = table.concat(head, "\n")
  -- (the comment as one line: what it names may stand on two lines of it)
  local flat = text:gsub("\n%-%-%s*", " ")
  check("the file the plugin starts in opens on one comment, with no byte in it a keyboard does not type", {
    #head > 0,
    first[#head + 1] or "",
    text:find("[\128-\255]") == nil,
  }, { true, "local M = {}", true })

  -- its list -------------------------------------------------------------------------------

  -- the parts, in the order it lists them: a file or a directory named
  -- where a line of the list begins
  local listed, place = {}, {}
  for _, line in ipairs(head) do
    local part = line:match("^%-%-   (%S+)%s")
    if part then
      listed[#listed + 1] = part
      place[part] = #listed
    end
  end
  local there = {}
  for name, kind in vim.fs.dir(source) do
    if name ~= "init.lua" and name:sub(1, 1) ~= "." then
      there[#there + 1] = kind == "directory" and name .. "/" or name
    end
  end
  local sorted = vim.deepcopy(listed)
  table.sort(sorted)
  table.sort(there)
  check("its list is the parts of the source, each of them once", sorted, there)

  -- who asks whom --------------------------------------------------------------------------

  local files = vim.fn.globpath(source, "**/*.lua", false, true)
  --- The part a file or a module is of, by the first name of its path.
  local function part_of(name)
    return vim.fn.isdirectory(source .. "/" .. name) == 1 and name .. "/" or name .. ".lua"
  end
  --- A line's code: a line that is a comment has none, and what follows
  --- a `--` is cut off (but one right after a quote mark).
  local function code(line)
    return line:find("^%s*%-%-") and "" or (line:gsub("([^\"'])%-%-.*$", "%1"))
  end
  -- every module of the plugin's a file names in a `require`, in its code
  -- or in a string a mapping, an option or a command is given, by the
  -- part each is of. (The file the plugin starts in asks for most of
  -- them, and is no part.) What the list lets one part ask of a later one
  -- is counted: the map says that it does.
  local ahead, excused = {}, 0
  for _, file in ipairs(files) do
    local within = file:sub(#source + 2)
    local own = part_of(within:match("^([^/]+)/") or within:gsub("%.lua$", ""))
    if within ~= "init.lua" then
      for _, line in ipairs(vim.fn.readfile(file)) do
        for name in code(line):gmatch("require[%s(,]*[\"']crease%.([%w_]+)") do
          local asked = part_of(name)
          local later = (place[asked] or math.huge) > (place[own] or 0)
          if later and own == "ranges/" and asked == "fold/" then
            excused = excused + 1
          elseif later then
            ahead[#ahead + 1] = within .. " asks for " .. asked
          end
        end
      end
    end
  end
  table.sort(ahead)
  check("a part asks only for parts the list has before it, but ranges/ for fold/, as it does", {
    excused > 0,
    ahead,
  }, { true, {} })
  -- the file the plugin starts in asks for every part, and is asked for by
  -- one alone, which says how the plugin stands: a part that asked for it
  -- as it is loaded would make a circle. (A text given to Vim for an
  -- option names that file too: it is Vim that asks then.)
  local asking = {}
  for _, file in ipairs(files) do
    local within = file:sub(#source + 2)
    if within ~= "init.lua" then
      for _, line in ipairs(vim.fn.readfile(file)) do
        local text = (code(line):gsub("v:lua%.require", ""))
        if text:find("require[%s(,]*[\"']crease[\"']") and not vim.list_contains(asking, within) then
          asking[#asking + 1] = within
        end
      end
    end
  end
  check("no part asks for the file the plugin starts in, but the health check", asking, { "health.lua" })

  -- what it names --------------------------------------------------------------------------

  local nowhere = {}
  for module in flat:gmatch("crease%.[%a_][%w_.]*") do
    module = module:gsub("%.+$", "")
    local path = root .. "/lua/" .. module:gsub("%.", "/")
    if vim.fn.filereadable(path .. ".lua") == 0 and vim.fn.filereadable(path .. "/init.lua") == 0 then
      nowhere[#nowhere + 1] = module
    end
  end
  check("every module it names is a file of the source", nowhere, {})

  local named, missing = 0, {}
  for name, module in flat:gmatch("`([%w_]+)` of (crease[%w_.]*[%w_])") do
    named = named + 1
    local ok, loaded = pcall(require, module)
    if not (ok and type(loaded[name]) == "function") then
      missing[#missing + 1] = module .. "." .. name
    end
  end
  check("what it names as `a function` of a module is a function there", { named > 0, missing }, { true, {} })

  -- the events: fired by a call that names one, on however many lines;
  -- heard wherever one is named in a file's code besides
  local fired, hearing, besides = {}, {}, {}
  for _, file in ipairs(files) do
    local whole = table.concat(vim.fn.readfile(file), "\n")
    for call in whole:gmatch("nvim_exec_autocmds%s*(%b())") do
      local event = call:match('pattern = "(Crease%a+)"')
      if event and not vim.list_contains(fired, event) then
        fired[#fired + 1] = event
      end
    end
    besides[file] = whole:gsub("nvim_exec_autocmds%s*%b()", "")
  end
  for _, file in ipairs(files) do
    local within = file:sub(#source + 2)
    local own = part_of(within:match("^([^/]+)/") or within:gsub("%.lua$", ""))
    for _, line in ipairs(vim.split(besides[file], "\n")) do
      for _, event in ipairs(fired) do
        if code(line):find("[\"']" .. event .. "[\"']") and not vim.list_contains(hearing, own) then
          hearing[#hearing + 1] = own
        end
      end
    end
  end
  local told, heard = {}, {}
  for event in flat:gmatch("Crease%u%a+") do
    if not vim.list_contains(told, event) then
      told[#told + 1] = event
    end
  end
  for part in (flat:match("They are heard in (.-)%. ") or ""):gmatch("`([^`]+)`") do
    heard[#heard + 1] = part
  end
  table.sort(fired)
  table.sort(told)
  table.sort(hearing)
  table.sort(heard)
  check("the events it names are the events the plugin fires, every one", told, fired)
  check("and the parts it says hear them are the parts that do", heard, hearing)

  -- who is sent to it ----------------------------------------------------------------------

  local readme = table.concat(vim.fn.readfile(root .. "/README.md"), "\n")
  local contributing = readme:match("\n## Contributing\n(.-)\n## ") or ""
  check(
    "the README sends a reader of the source to it, where it speaks of contributing",
    contributing:find("lua/crease/init.lua", 1, true) ~= nil,
    true
  )

  -- the suites: a file of one that the runner does not list is never run,
  -- and nothing says so (a name listed with no file is the runner's error)
  local runner = "\n" .. table.concat(vim.fn.readfile(root .. "/tests/run.sh"), "\n")
  local listed, unlisted = {}, {}
  for _, tier in ipairs({ "PLAIN", "BENCH" }) do
    local names = runner:match("\n" .. tier:lower() .. "=%${CREASE_TEST_" .. tier .. '%-"([^"]*)"') or ""
    for name in names:gmatch("%S+") do
      listed[name] = true
    end
  end
  for _, file in ipairs(vim.fn.glob(root .. "/tests/*.lua", false, true)) do
    local name = vim.fn.fnamemodify(file, ":t:r")
    -- (bench.lua is the init of the suites that need servers, and no suite)
    if name ~= "bench" and not listed[name] then
      unlisted[#unlisted + 1] = name
    end
  end
  check("every suite's file is in one of the runner's two lists", { next(listed) ~= nil, unlisted }, { true, {} })
end)
