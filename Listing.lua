-- Listing.lua
-- ListObjectsV2 query building and response parsing (no Lightroom imports).

local M = {}

local function encode(s)
  return (s:gsub('[^%w%-%._~]', function(c) return string.format('%%%02X', string.byte(c)) end))
end

-- Parameters are emitted in alphabetical order, as request signing expects.
function M.query(prefix, token)
  local parts = {}
  if token then parts[#parts + 1] = 'continuation-token=' .. encode(token) end
  parts[#parts + 1] = 'list-type=2'
  if prefix and prefix ~= '' then parts[#parts + 1] = 'prefix=' .. encode(prefix) end
  return table.concat(parts, '&')
end

local ENTITIES = { amp = '&', lt = '<', gt = '>', quot = '"', apos = "'" }

local function unescape(s)
  return (s:gsub('&(#?%w+);', function(e)
    local n = e:match('^#(%d+)$')
    if n and tonumber(n) < 256 then return string.char(tonumber(n)) end
    return ENTITIES[e]
  end))
end

-- Appends the keys in xml to `keys`. Returns the continuation token, or nil on the last page.
function M.parse(xml, keys)
  for key in xml:gmatch('<Key>(.-)</Key>') do keys[#keys + 1] = unescape(key) end
  if not xml:find('<IsTruncated>true</IsTruncated>', 1, true) then return nil end
  local token = xml:match('<NextContinuationToken>(.-)</NextContinuationToken>')
  return token and unescape(token)
end

return M
