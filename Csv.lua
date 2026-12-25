-- Csv.lua
-- Minimal CSV reader for the scan report, tolerant of files re-saved by Numbers or Excel
-- (no Lightroom imports).

local M = {}

-- Returns an array of rows, each an array of strings.
function M.parse(text)
  text = text:gsub('^\239\187\191', ''):gsub('\r\n', '\n'):gsub('\r', '\n')
  local rows, row, field, quoted = {}, {}, {}, false
  local i, n = 1, #text
  local function endField() row[#row + 1] = table.concat(field); field = {} end
  local function endRow()
    endField()
    if #row > 1 or row[1] ~= '' then rows[#rows + 1] = row end
    row = {}
  end
  while i <= n do
    local c = text:sub(i, i)
    if quoted then
      if c ~= '"' then field[#field + 1] = c
      elseif text:sub(i + 1, i + 1) == '"' then field[#field + 1] = '"'; i = i + 1
      else quoted = false end
    elseif c == '"' then quoted = true
    elseif c == ',' then endField()
    elseif c == '\n' then endRow()
    else field[#field + 1] = c end
    i = i + 1
  end
  if #field > 0 or #row > 0 then endRow() end
  return rows
end

-- Rows as tables keyed by the header names.
function M.records(text)
  local rows = M.parse(text)
  local header, out = rows[1] or {}, {}
  for i = 2, #rows do
    local record = {}
    for c, name in ipairs(header) do record[name] = rows[i][c] or '' end
    out[#out + 1] = record
  end
  return out
end

return M
