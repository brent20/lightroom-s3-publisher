-- Exif.lua
-- Reads capture time, camera model and pixel size from the first bytes of a JPEG
-- (no Lightroom imports).

local M = {}

-- Big- or little-endian unsigned integer at 1-based position p; nil if out of range.
local function uint(s, p, n, little)
  if p < 1 or p + n - 1 > #s then return nil end
  local v = 0
  for i = 0, n - 1 do
    v = v * 256 + s:byte(little and (p + n - 1 - i) or (p + i))
  end
  return v
end

local function readIfd(tiff, offset, little, wanted, out)
  local count = uint(tiff, offset + 1, 2, little)
  if not count then return end
  for i = 0, count - 1 do
    local e = offset + 3 + i * 12
    local tag, kind = uint(tiff, e, 2, little), uint(tiff, e + 2, 2, little)
    local len = uint(tiff, e + 4, 4, little)
    local name = tag and wanted[tag]
    if name and len then
      if kind == 2 then -- ASCII, stored inline when it fits in 4 bytes
        local at = len <= 4 and e + 8 or (uint(tiff, e + 8, 4, little) or -1) + 1
        if at > 0 then
          local text = tiff:sub(at, at + len - 1):gsub('%z.*', ''):gsub('%s+$', '')
          out[name] = text
        end
      else
        out[name] = uint(tiff, e + 8, 4, little)
      end
    end
  end
end

local function parseTiff(tiff, out)
  local order = tiff:sub(1, 2)
  if order ~= 'II' and order ~= 'MM' then return end
  local little = order == 'II'
  local ifd0 = uint(tiff, 5, 4, little)
  if not ifd0 then return end
  readIfd(tiff, ifd0, little, { [0x0110] = 'model', [0x8769] = 'exifIfd' }, out)
  if out.exifIfd then
    readIfd(tiff, out.exifIfd, little, { [0x9003] = 'date' }, out)
  end
end

-- "2015:02:01 13:45:02" or "2015-02-01T13:45:02" -> "20150201134502"
function M.stamp(text)
  if not text then return nil end
  local y, mo, d, h, mi, s = text:match('^(%d%d%d%d)[:%-](%d%d)[:%-](%d%d)[ T](%d%d):(%d%d):(%d%d)')
  if not y or y == '0000' then return nil end
  return y .. mo .. d .. h .. mi .. s
end

-- Returns { time = stamp, model = string, width = n, height = n }; fields may be nil.
function M.parse(data)
  local out = {}
  if data:sub(1, 2) ~= '\255\216' then return out end
  local p = 3
  while p + 3 <= #data and data:byte(p) == 255 do
    local marker = data:byte(p + 1)
    if marker == 0xDA then break end
    local len = uint(data, p + 2, 2)
    local body = data:sub(p + 4, p + 1 + len)
    if marker == 0xE1 and body:sub(1, 6) == 'Exif\0\0' then
      parseTiff(body:sub(7), out)
    elseif marker == 0xE1 and not out.xmpDate then -- XMP fallback
      out.xmpDate = body:match('DateTimeOriginal="([^"]+)"')
        or body:match('DateTimeOriginal>([^<]+)<')
        or body:match('photoshop:DateCreated="([^"]+)"')
        or body:match('photoshop:DateCreated>([^<]+)<')
    elseif marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
      out.height, out.width = uint(data, p + 5, 2), uint(data, p + 7, 2)
    end
    p = p + 2 + len
  end
  return { time = M.stamp(out.date) or M.stamp(out.xmpDate), model = out.model,
           width = out.width, height = out.height }
end

return M
