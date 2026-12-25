-- Publishing.lua
-- Shared by the Link and Import commands: what the publish service already tracks, and
-- recording photos as published without uploading them.

local S3Upload = require 'S3Upload'

local M = {}

-- The public gallery folder. Link and Import only ever add to this one.
M.TARGET = 'Published'
-- Photos with a keyword starting like this belong to private shares and are left out.
local PRIVATE = 'share:'

function M.isPrivate(photo)
  for _, keyword in ipairs(photo:getRawMetadata('keywords') or {}) do
    if keyword:getName():lower():sub(1, #PRIVATE) == PRIVATE then return true end
  end
  return false
end

-- True if the file's embedded XMP or IPTC keywords include a private one.
function M.fileIsPrivate(data)
  data = data:lower()
  return data:find('>' .. PRIVATE, 1, true) ~= nil
    or data:find('\28\2\25..' .. PRIVATE) ~= nil
end

function M.settings(service)
  local saved = service:getPublishSettings()
  return saved['< contents >'] or saved
end

-- usedKeys[key], usedPhotos[localIdentifier] = key, and the TARGET folder (or nil).
function M.state(service)
  local usedKeys, usedPhotos = {}, {}
  local collection = nil
  local function visit(node)
    for _, c in ipairs(node:getChildCollections()) do
      local published = c:getPublishedPhotos()
      for _, p in ipairs(published) do
        local id = p:getRemoteId()
        if id then usedKeys[id] = true end
        usedPhotos[p:getPhoto().localIdentifier] = id or '(not yet published)'
      end
      if c:getName() == M.TARGET then collection = c end
    end
    for _, set in ipairs(node:getChildCollectionSets()) do visit(set) end
  end
  visit(service)
  return usedKeys, usedPhotos, collection
end

-- items: array of { photo, key }. Call from a task, outside any write-access block.
function M.markPublished(catalog, collection, settings, items)
  local added = {}
  catalog:withWriteAccessDo('Link bucket photos', function()
    for _, item in ipairs(items) do
      collection:addPhotoByRemoteId(item.photo, item.key,
        S3Upload.publicUrl(settings, item.key) or '', true)
      added[item.key] = true
    end
  end, { timeout = 30 })
  -- Separate write: clears any "modified, re-publish" flag set by the step above.
  catalog:withWriteAccessDo('Mark linked photos up to date', function()
    for _, published in ipairs(collection:getPublishedPhotos()) do
      if added[published:getRemoteId()] then published:setEditedFlag(false) end
    end
  end, { timeout = 30 })
end

return M
