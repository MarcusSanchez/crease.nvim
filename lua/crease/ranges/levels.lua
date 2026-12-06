-- A buffer's ranges as the folds Vim can hold: a line two neighbours
-- share given to one of them, no more folds one in another than Vim
-- holds, and the levels the fold expression returns. (What a range is:
-- crease.Range, in crease.ranges.normalise.) And a range's rows as a
-- key, and the order of ranges (M.key, M.by_start).
local M = {}

--- A range's rows as one word, for a table of ranges by their rows:
--- "s:e".
---@param s integer
---@param e integer
---@return string
function M.key(s, e)
  return s .. ":" .. e
end

--- The order of ranges by their first row, and of those that begin on
--- one row the wider first: a range before those inside it.
---@param a crease.Range
---@param b crease.Range
---@return boolean
function M.by_start(a, b)
  if a.s ~= b.s then
    return a.s < b.s
  end
  return a.e > b.e
end

--- The ranges as folds Vim can hold: every shared row goes to the range
--- the owners table names (the one ending there unless told otherwise),
--- and the other one gives up that row. Where `dealt` is given it is
--- filled, for each range that is a fold, with its rows as one.
---@param ranges crease.Range[]
---@param owners table<integer, "start"|"end">
---@param dealt? table<crease.Range, { s: integer, e: integer }>
---@return crease.Range[]
function M.resolve(ranges, owners, dealt)
  local ends, starts = {}, {}
  for _, r in ipairs(ranges) do
    ends[r.e] = true
    starts[r.s] = true
  end
  local out, seen = {}, {}
  for _, r in ipairs(ranges) do
    local s, e = r.s, r.e
    if starts[e] and owners[e] == "start" then
      e = e - 1 -- the range starting on our last row owns it
    end
    if ends[s] and owners[s] ~= "start" then
      s = s + 1 -- the range ending on our first row owns it
    end
    local key = M.key(s, e)
    if e > s and not seen[key] then
      seen[key] = true
      out[#out + 1] = { s = s, e = e, kind = r.kind }
    end
    if dealt and e > s then
      dealt[r] = { s = s, e = e }
    end
  end
  return out
end

--- Vim holds twenty levels of folds. Given more, it makes of every line
--- that lies deeper a fold of its own beside the others, and closes what
--- nobody asked for. A range inside twenty others is therefore no fold:
--- the twentieth holds what lies inside it.
---@param ranges crease.Range[]
---@param most? integer
---@return crease.Range[]
function M.shallow(ranges, most)
  most = most or 20
  local order = vim.list_slice(ranges)
  table.sort(order, M.by_start)
  local holding, deep = {}, {} ---@type integer[], table<crease.Range, true>
  for _, r in ipairs(order) do
    local around = 0
    for index = #holding, 1, -1 do
      if holding[index] < r.s then
        table.remove(holding, index) -- ended above this one
      elseif holding[index] >= r.e then
        around = around + 1
      end
    end
    deep[r] = around >= most or nil
    holding[#holding + 1] = r.e
  end
  if next(deep) == nil then
    return ranges
  end
  return vim.tbl_filter(function(r)
    return not deep[r]
  end, ranges)
end

--- Fold levels per row, in 'foldexpr' terms: the level, ">" where a fold
--- starts, and "<" where one ends and Vim couldn't tell otherwise. Vim ends
--- an unmarked fold when the level drops, but a "<" line ends every deeper
--- fold still open there too, pulling it onto that line. So a fold's end
--- is marked when the next row is as deep or deeper (the parameters end,
--- the body and its first statement start) or is itself marked, and
--- otherwise left to the drop, since a "<" can only name one level and
--- would drag an unmarked outer fold along.
---@param ranges crease.Range[] resolved: no two share a row
function M.levels(ranges)
  local levels, ending, last = {}, {}, 0
  for _, r in ipairs(ranges) do
    for row = r.s, r.e do
      local l = levels[row] or { 0 }
      l[1] = l[1] + 1
      levels[row] = l
    end
    ending[r.e] = (ending[r.e] or 0) + 1
    last = math.max(last, r.e)
  end
  local next_marked = false
  for row = last, 0, -1 do
    local marked = false
    if ending[row] then
      -- a row ending several folds (`}` closing an else and its if/else
      -- chain) is marked at the shallowest of them: a "<" ends every
      -- deeper fold on the row too, and the row's level is that one's
      local level = levels[row][1] - ending[row] + 1
      local next_row = levels[row + 1]
      marked = next_marked or (next_row ~= nil and next_row[1] >= level)
      if marked then
        levels[row][1] = level
        levels[row][2] = "<"
      end
    end
    next_marked = marked
  end
  for _, r in ipairs(ranges) do
    levels[r.s][2] = ">"
  end
  return levels
end

return M
