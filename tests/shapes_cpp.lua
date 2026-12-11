-- Fold shapes in C++, with clangd: namespaces, a class template, a
-- lambda, try and catch, brace initialisers.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup()
vim.lsp.enable("clangd")
lib.suite({ server = "clangd", dir = "cpp", file = "main.cpp", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  -- (the run of `#include` lines is treesitter's to add, and what a fold
  -- line goes on with is asked of the syntax tree: these are the shapes
  -- with clangd and a parser both)
  if not vim.treesitter.language.add("cpp") then
    lib.skip("no treesitter parser for cpp")
  end
  check("folds come from clangd", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  check("the #include run folds on open", s.span(2), "1..3")
  check("include run fold line", s.text(1), "#include ...")
  s.shape("a namespace, with the comment after its brace", 6, "5..43", "namespace tree { ... }  // namespace tree")
  s.shape("a run of doc comments", 7, "7..8", "/// Doc comment one ...")
  s.shape("a section of a class, from its label", 11, "11..31", "public: ...")
  s.shape("and the next, from a member of it", 34, "33..35", "private: ...")
  s.shape("a class, from its own line", 10, "10..36", "class Tree { ... };")
  -- a wrapped method signature: parameters and body fold apart
  vim.cmd("normal! zR")
  s.fold(15)
  check("wrapped parameters fold on their own", s.span(15), "14..17")
  check("parameters fold line", s.text(14), "    void insert( ... ) {")
  s.fold(15)
  s.fold(17)
  check("the body folds from the `) {` line", s.span(17), "17..23")
  check("body fold line", s.text(17), "    ) { ... }")
  check("the parameters stay open above it", vim.fn.foldclosed(14), -1)
  vim.cmd("normal! zR")
  s.fold(19)
  check("an if branch folds to its `} else {`", s.span(19), "18..20")
  s.fold(21)
  check("the else over the folded if: their chain", s.span(18), "18..22")
  check("chain fold line", s.text(18), "        if (left) { ... } else { ... }")
  s.shape("a method", 26, "25..31", "    std::vector<T> sorted() const { ... }")
  s.shape(
    "a lambda that is a call's last argument",
    28,
    "27..29",
    "        std::sort(copy.begin(), copy.end(), [](const T &a, const T &b) { ... });"
  )
  s.shape("a struct", 39, "38..41", "struct Config { ... };")
  s.shape("a vector's initialiser", 49, "48..51", "    std::vector<int> values = { ... };")
  s.shape("a brace initialiser", 53, "52..55", "    tree::Config cfg{ ... };")
  s.shape(
    "a try block folds through the line its catch begins on",
    57,
    "56..58",
    "    try { ... } catch (const std::exception &e) {"
  )
  s.shape("the catch", 59, "58..60", "    } catch (const std::exception &e) { ... }")
  s.shape("a lambda held in a variable", 62, "61..63", "    auto twice = [&](int x) { ... };")
  s.shape("a function, from a line of it that is in nothing smaller", 46, "45..65", "int main() { ... }")
  vim.cmd("normal! zR")

  -- what treesitter adds to the server's own folds: the run of includes
  check(
    "of the fixture's folds, these are treesitter's and not the server's",
    select(2, s.added()),
    { "1..3", "11..31", "33..35" }
  )

  --- A C++ file of the lines beside the fixture, shown, its folds from clangd.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.ranges(30000), name .. ": no folds from clangd")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer main.cpp")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: a linkage block, a nested
  -- namespace, an enum class, a class with a base, an initialiser list
  -- that wraps, an operator, an if with an initialiser, a range for,
  -- try with two catches
  local buf = file("more.cpp", {
    "#include <map>", --                                                       1
    "#include <string>", --                                                    2
    "", --                                                                     3
    'extern "C" {', --                                                         4
    "int legacy(int);", --                                                     5
    "}", --                                                                    6
    "", --                                                                     7
    "namespace outer::inner {", --                                             8
    "", --                                                                     9
    "enum class Mode {", --                                                   10
    "    On,", --                                                             11
    "    Off,", --                                                            12
    "};", --                                                                  13
    "", --                                                                    14
    "template <", --                                                          15
    "    typename K,", --                                                     16
    "    typename V", --                                                      17
    ">", --                                                                   18
    "class Cache : public Base<K> {", --                                      19
    "public:", --                                                             20
    "    Cache(int size, int ttl)", --                                        21
    "        : size_(size),", --                                              22
    "          ttl_(ttl) {", --                                               23
    "        reset();", --                                                    24
    "    }", --                                                               25
    "", --                                                                    26
    "    V &operator[](const K &key) {", --                                   27
    "        return items_[key];", --                                         28
    "    }", --                                                               29
    "", --                                                                    30
    "    bool has(const K &key) const noexcept {", --                         31
    "        if (auto it = items_.find(key); it != items_.end()) {", --       32
    "            return true;", --                                            33
    "        }", --                                                           34
    "        for (const auto &[k, v] : items_) {", --                         35
    "            touch(k);", --                                               36
    "        }", --                                                           37
    "        return false;", --                                               38
    "    }", --                                                               39
    "", --                                                                    40
    "private:", --                                                            41
    "    int size_;", --                                                      42
    "    int ttl_;", --                                                       43
    "    std::map<K, V> items_;", --                                          44
    "};", --                                                                  45
    "", --                                                                    46
    "}  // namespace outer::inner", --                                        47
    "", --                                                                    48
    "int run() {", --                                                         49
    "    try {", --                                                           50
    "        step();", --                                                     51
    "    } catch (const std::runtime_error &e) {", --                         52
    "        return 1;", --                                                   53
    "    } catch (...) {", --                                                 54
    "        return 2;", --                                                   55
    "    }", --                                                               56
    "    auto add = [](int a, int b) {", --                                   57
    "        return a + b;", --                                               58
    "    };", --                                                              59
    "    return add(1, 2);", --                                               60
    "}", --                                                                   61
  })
  check("a run of includes is folded as the file opens", s.span(1) .. " " .. s.text(1), "1..2 #include ...")
  s.shape("a linkage block", 5, "4..6", 'extern "C" { ... }')
  s.shape(
    "a nested namespace, from a line of it that is in nothing smaller",
    9,
    "8..47",
    "namespace outer::inner { ... }  // namespace outer::inner"
  )
  s.shape("an enum class", 11, "10..13", "enum class Mode { ... };")
  s.shape("a section of it, from its label", 20, "20..39", "public: ...")
  s.shape("a class with a base, from its own line", 19, "19..45", "class Cache : public Base<K> { ... };")
  s.shape("a constructor's body after an initialiser list that wraps", 24, "23..25", "          ttl_(ttl) { ... }")
  s.shape("an operator", 28, "27..29", "    V &operator[](const K &key) { ... }")
  s.shape(
    "a method, from a line of it that is in nothing smaller",
    38,
    "31..39",
    "    bool has(const K &key) const noexcept { ... }"
  )
  s.shape(
    "an if with an initialiser",
    33,
    "32..34",
    "        if (auto it = items_.find(key); it != items_.end()) { ... }"
  )
  s.shape("a range for with a structured binding", 36, "35..37", "        for (const auto &[k, v] : items_) { ... }")
  vim.cmd("normal! zR")
  s.fold(51)
  s.fold(53)
  check(
    "try, then a catch: the two are one fold, and the last catch is left open",
    s.span(51) .. " " .. s.text(50),
    "50..54     try { ... } catch (const std::runtime_error &e) { ... } catch (...) {"
  )
  s.fold(55)
  check(
    "and the last catch after them: the whole of try and both catches",
    s.span(51) .. " " .. s.text(50),
    "50..56     try { ... } catch (const std::runtime_error &e) { ... } catch (...) { ... }"
  )
  s.shape("a lambda", 58, "57..59", "    auto add = [](int a, int b) { ... };")
  s.shape("a function, from its last statement", 60, "49..61", "int run() { ... }")
  local unclosed, unsound, count = s.sweep()
  check("every fold of the file closes on its own lines and reads as what is in the buffer", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "more.cpp")

  -- a body that begins on the line its wrapped parameters end on, behind a
  -- call that closes there too (a shape of libc++'s locale.cpp)
  buf = file("wrapped.cpp", {
    "int make_mode(int);", --                    1
    "int convert(int from,", --                  2
    "            int mode = make_mode(0)) {", -- 3
    "  return from + mode;", --                  4
    "}", --                                      5
  })
  s.shape(
    "a body that begins behind a call on the line its parameters end on",
    4,
    "3..5",
    "            int mode = make_mode(0)) { ... }"
  )
  done(buf, "wrapped.cpp")

  -- clangd and no parser for C++, as on a Neovim with nothing added but
  -- the server
  vim.treesitter.language.register("crease_test_none", "cpp")
  buf = file("bare.cpp", {
    "#include <vector>", --            1
    "#include <string>", --            2
    "", --                             3
    "struct Tree {", --                4
    "    void insert(", --             5
    "        int value,", --           6
    "        bool left", --            7
    "    ) {", --                      8
    "        if (left) {", --          9
    "            front(value);", --   10
    "        } else {", --            11
    "            back(value);", --    12
    "        }", --                   13
    "    }", --                       14
    "};", --                          15
  })
  check("without a parser: treesitter colours nothing, clangd folds, and the includes are no fold", {
    vim.treesitter.highlighter.active[buf] ~= nil,
    ranges.has(buf),
    vim.fn.foldlevel(1),
  }, { false, true, 0 })
  s.shape("without a parser: the parameters", 6, "5..8", "    void insert( ... ) {")
  s.shape("without a parser: one branch", 10, "9..11", "        if (left) { ... } else {")
  vim.cmd("normal! zR")
  s.fold(10)
  s.fold(12)
  check(
    "without a parser: the whole chain",
    s.span(10) .. " " .. s.text(9),
    "9..13         if (left) { ... } else { ... }"
  )
  vim.cmd("normal! zR")
  s.fold(6)
  s.fold(14) -- (the body's last line: in it and in nothing smaller)
  check("without a parser: the whole method", s.span(6) .. " " .. s.text(5), "5..14     void insert( ... ) { ... }")
  s.shape("without a parser: the struct", 4, "4..15", "struct Tree { ... };")
  vim.treesitter.language.register("cpp", "cpp")
  done(buf, "bare.cpp")

  -- a real file: the standard library's vector, where the compiler here
  -- looks for it (libc++'s, or libstdc++'s). A conditional inside its
  -- class is one the parser may pair with an `#endif` far below the
  -- class. Every fold there is closes on exactly its lines, and its fold
  -- line stands for what is in the buffer
  local function header()
    for _, compiler in ipairs({ "clang++", "c++", "g++" }) do
      if vim.fn.executable(compiler) == 1 then
        local said = vim.system({ compiler, "-x", "c++", "-E", "-v", "-" }, { stdin = "", text = true }):wait(20000)
        local dirs = (said.stderr or ""):match("#include <%.%.%.> search starts here:\n(.-)End of search list") or ""
        for dir in dirs:gmatch("[^\n]+") do
          for _, name in ipairs({ "__vector/vector.h", "bits/stl_vector.h" }) do
            local path = vim.trim(dir) .. "/" .. name
            if vim.fn.filereadable(path) == 1 then
              return path
            end
          end
        end
      end
    end
  end
  local source = header()
  if not source then
    t.skip("no standard library header found through a compiler")
    return
  end
  buf = file("real.cpp", vim.fn.readfile(source))
  local count
  unclosed, unsound, count = s.sweep()
  check("a real file: every fold closes on its own lines and reads as what is in the buffer", {
    count > 100,
    unclosed,
    unsound,
    vim.tbl_keys(require("crease.guard").errors),
  }, { true, {}, {}, {} })
  done(buf, "real.cpp")
end)
