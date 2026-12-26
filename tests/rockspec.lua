-- The rockspec, which luarocks installs the plugin by, held to the source:
-- it is named for what it says it is, it says where the source is, it
-- copies everything of the source that Neovim reads at runtime, and its
-- build is a plain one (the reason is in the file). luarocks itself is
-- not run here: that it installs what this file says is seen by hand,
-- before a release.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local check = t.check
  local root = vim.env.CREASE_ROOT

  local found = vim.fn.glob(root .. "/*.rockspec", false, true)
  local names = {}
  for _, file in ipairs(found) do
    names[#names + 1] = vim.fn.fnamemodify(file, ":t")
  end
  check("there is one, for the source as it stands", names, { "crease.nvim-scm-1.rockspec" })
  -- (what it says is read as luarocks reads it: the file run, its globals taken)
  local spec = {}
  local read = found[1] and loadfile(found[1], "t", spec)
  check("and it is read with no error", read ~= nil and pcall(read), true)
  check(
    "it is named for the package and the version it gives",
    (spec.package or "") .. "-" .. (spec.version or ""),
    "crease.nvim-scm-1"
  )
  local fields = vim.tbl_keys(spec)
  table.sort(fields)
  check("it says these things and no other, in the format that needs no list of modules", {
    fields,
    spec.rockspec_format,
  }, { { "build", "dependencies", "description", "package", "rockspec_format", "source", "version" }, "3.0" })
  check(
    "the source is the repository, fetched by git",
    spec.source,
    { url = "git+https://github.com/MarcusSanchez/crease.nvim" }
  )

  -- what Neovim reads at runtime (:help 'runtimepath'), directories and
  -- the files among them, but lua/, which luarocks installs as modules
  local runtime = "after autoload colors compiler doc filetype.lua ftdetect ftplugin indent keymap lang lsp menu.vim"
    .. " pack parser plugin queries query rplugin spell syntax tutor"
  local there = {}
  for name in runtime:gmatch("%S+") do
    if vim.uv.fs_stat(root .. "/" .. name) then
      there[#there + 1] = name
    end
  end
  check("the modules are under lua/, where luarocks finds them by itself", vim.fn.isdirectory(root .. "/lua/crease"), 1)
  -- (the whole of the build: a list of modules, another kind of build or
  -- anything built for one system would be here)
  check(
    "its build is a plain one, and copies all of the source that Neovim reads at runtime",
    spec.build,
    { type = "builtin", copy_directories = there }
  )
  check("it asks for Lua and nothing else", spec.dependencies, { "lua >= 5.1" })

  local licence = vim.fn.readfile(root .. "/LICENSE", "", 1)[1] or ""
  check("it names the licence the source has", { (spec.description or {}).license, licence }, { "MIT", "MIT License" })
end)
