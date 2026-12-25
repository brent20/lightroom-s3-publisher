-- Match.lua
-- Decides which catalog photo each bucket object corresponds to (no Lightroom imports).

local M = {}

local function leaf(key) return key:match('([^/]*)$') end
local function base(name) return (name:gsub('%.[^%.]*$', ''):lower()) end

function M.isPhoto(key)
  if key:match('^thumbs/') or key:match('/thumbs/') then return false end
  local ext = (key:match('%.(%w+)$') or ''):lower()
  return ext == 'jpg' or ext == 'jpeg' or ext == 'png' or ext == 'tif' or ext == 'tiff'
end

-- Flickr photo ID from "<id>_<secret>_o.ext" or "<title>_<id>_o.ext".
function M.flickrId(key)
  local name = leaf(key)
  local id, secret = name:match('(%d+)_(%x+)_o%.%w+$')
  if id and #secret == 10 and #id >= 8 then return id end
  return name:match('(%d+)_o%.%w+$')
end

local function ratio(w, h)
  if not (w and h) or w == 0 or h == 0 then return nil end
  return math.max(w, h) / math.min(w, h)
end

-- False only when both sides have a value and the values disagree.
local function compatible(info, photo)
  if info.time and photo.time and info.time ~= photo.time then return false end
  if info.model and photo.model and info.model:lower() ~= photo.model:lower() then return false end
  local a, b = ratio(info.width, info.height), ratio(photo.width, photo.height)
  if a and b and math.abs(a - b) / b > 0.01 then return false end
  return true
end

-- photos: array of { name, time, model, width, height, flickrId }
function M.index(photos)
  local index = { flickr = {}, name = {}, time = {} }
  local function add(map, k, v)
    if not k then return end
    map[k] = map[k] or {}
    table.insert(map[k], v)
  end
  for _, p in ipairs(photos) do
    add(index.flickr, p.flickrId, p)
    add(index.name, p.name and base(p.name), p)
    add(index.time, p.time, p)
  end
  return index
end

-- Returns status ('confident' | 'review' | 'unmatched'), method, candidates.
-- info is the object's Exif.parse result (may be empty).
function M.match(index, key, info)
  local id = M.flickrId(key)
  local found = id and index.flickr[id]
  if found then
    return #found == 1 and 'confident' or 'review', 'flickr-id', found
  end

  local function filter(list)
    local out = {}
    for _, p in ipairs(list or {}) do
      if compatible(info, p) then out[#out + 1] = p end
    end
    return out
  end

  found = filter(index.name[base(leaf(key))])
  if #found > 0 then
    -- A file name alone repeats too easily; require the capture time to back it up.
    local sure = #found == 1 and info.time and found[1].time == info.time
    return sure and 'confident' or 'review', 'file-name', found
  end

  found = filter(info.time and index.time[info.time])
  if #found > 0 then
    return #found == 1 and 'confident' or 'review', 'capture-time', found
  end

  return 'unmatched', '', {}
end

-- A photo claimed by two objects can't be linked automatically.
function M.demoteShared(results)
  local claims = {}
  for _, r in ipairs(results) do
    if r.status == 'confident' then
      local p = r.candidates[1]
      claims[p] = (claims[p] or 0) + 1
    end
  end
  for _, r in ipairs(results) do
    if r.status == 'confident' and claims[r.candidates[1]] > 1 then r.status = 'review' end
  end
end

return M
