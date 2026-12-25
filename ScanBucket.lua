-- ScanBucket.lua
-- Library > Plug-in Extras > Scan bucket. Read-only: lists the bucket, matches objects to
-- catalog photos and writes a CSV report to the Desktop. Changes nothing in either place.

local LrApplication = import 'LrApplication'
local LrDate = import 'LrDate'
local LrDialogs = import 'LrDialogs'
local LrFunctionContext = import 'LrFunctionContext'
local LrPathUtils = import 'LrPathUtils'
local LrProgressScope = import 'LrProgressScope'
local LrShell = import 'LrShell'

local S3Upload = require 'S3Upload'
local Exif = require 'Exif'
local Match = require 'Match'

local HEAD_BYTES = 256 * 1024

-- Calls fn(publishedPhoto) for every photo in a publish service or collection set.
local function eachPublished(node, fn)
  for _, collection in ipairs(node:getChildCollections()) do
    for _, published in ipairs(collection:getPublishedPhotos()) do fn(published) end
  end
  for _, set in ipairs(node:getChildCollectionSets()) do eachPublished(set, fn) end
end

-- photo.localIdentifier -> Flickr photo ID, from any Flickr publish service.
local function flickrIds(catalog)
  local ids, count = {}, 0
  for _, service in ipairs(catalog:getPublishServices()) do
    if service:getPluginId():lower():find('flickr', 1, true) then
      eachPublished(service, function(published)
        local id = tostring(published:getRemoteId() or ''):match('^%d+$')
          or tostring(published:getRemoteUrl() or ''):match('/photos/[^/]+/(%d+)')
        local photo = published:getPhoto()
        if id and photo and not ids[photo.localIdentifier] then
          ids[photo.localIdentifier] = id
          count = count + 1
        end
      end)
    end
  end
  return ids, count
end

local function catalogPhotos(catalog, ids)
  local all = catalog:getAllPhotos()
  local raw = catalog:batchGetRawMetadata(all,
    { 'dateTimeOriginalISO8601', 'dateTimeOriginal', 'croppedDimensions', 'isVirtualCopy', 'path' })
  local formatted = catalog:batchGetFormattedMetadata(all, { 'fileName', 'cameraModel' })
  local photos = {}
  for _, photo in ipairs(all) do
    local r, f = raw[photo] or {}, formatted[photo] or {}
    local time = Exif.stamp(r.dateTimeOriginalISO8601)
    if not time and r.dateTimeOriginal then
      time = LrDate.timeToUserFormat(r.dateTimeOriginal, '%Y%m%d%H%M%S')
    end
    local size = r.croppedDimensions or {}
    photos[#photos + 1] = {
      name = f.fileName,
      model = f.cameraModel ~= '' and f.cameraModel or nil,
      time = time,
      width = size.width,
      height = size.height,
      flickrId = ids[photo.localIdentifier],
      path = r.path,
      virtual = r.isVirtualCopy,
    }
  end
  return photos
end

local function csv(value)
  return '"' .. tostring(value or ''):gsub('"', '""') .. '"'
end

local function scan(context)
  local catalog = LrApplication.activeCatalog()
  local services = catalog:getPublishServices(_PLUGIN.id)
  if #services == 0 then
    LrDialogs.message('No S3 publish service found', 'Set up the publish service first.', 'info')
    return
  end
  if #services > 1 then
    local answer = LrDialogs.confirm('Scan which bucket?',
      'This version scans the first publish service: ' .. services[1]:getName(), 'Scan it', 'Cancel')
    if answer ~= 'ok' then return end
  end

  local saved = services[1]:getPublishSettings()
  local settings = saved['< contents >'] or saved

  local progress = LrProgressScope { title = 'Scanning bucket', functionContext = context }
  progress:setCancelable(true)

  local keys, message = S3Upload.list(settings, S3Upload.normalizePrefix(settings.keyPrefix))
  if not keys then
    LrDialogs.message('Could not list the bucket', tostring(message), 'critical')
    return
  end

  local linked = {}
  eachPublished(services[1], function(published)
    local id = published:getRemoteId()
    if id then linked[id] = true end
  end)

  local ids, idCount = flickrIds(catalog)
  local index = Match.index(catalogPhotos(catalog, ids))

  local todo = {}
  local alreadyLinked = 0
  for _, key in ipairs(keys) do
    if linked[key] then
      alreadyLinked = alreadyLinked + 1
    elseif Match.isPhoto(key) then
      todo[#todo + 1] = key
    end
  end

  local results, dated, unreadable = {}, 0, 0
  for i, key in ipairs(todo) do
    if progress:isCanceled() then return end
    progress:setPortionComplete(i - 1, #todo)
    progress:setCaption(string.format('%d of %d', i, #todo))
    local head = S3Upload.getHead(settings, key, HEAD_BYTES)
    local info = head and Exif.parse(head) or {}
    if not head then unreadable = unreadable + 1 end
    if info.time then dated = dated + 1 end
    local status, method, candidates = Match.match(index, key, info)
    results[#results + 1] = { key = key, info = info, status = status, method = method,
                              candidates = candidates }
  end
  Match.demoteShared(results)

  local totals = { confident = 0, review = 0, unmatched = 0 }
  local lines = { 'status,matched by,bucket key,file capture time,file camera,file size,catalog photos' }
  for _, r in ipairs(results) do
    totals[r.status] = totals[r.status] + 1
    local paths = {}
    for _, p in ipairs(r.candidates) do
      paths[#paths + 1] = tostring(p.path) .. (p.virtual and ' (virtual copy)' or '')
    end
    local size = r.info.width and (r.info.width .. 'x' .. r.info.height) or ''
    lines[#lines + 1] = table.concat({ csv(r.status), csv(r.method), csv(r.key), csv(r.info.time),
      csv(r.info.model), csv(size), csv(table.concat(paths, '; ')) }, ',')
  end

  local path = LrPathUtils.child(LrPathUtils.getStandardFilePath('desktop'),
    'bucket-scan-' .. LrDate.timeToUserFormat(LrDate.currentTime(), '%Y%m%d-%H%M%S') .. '.csv')
  local fh = io.open(path, 'w')
  if not fh then
    LrDialogs.message('Could not write the report', path, 'critical')
    return
  end
  fh:write(table.concat(lines, '\n') .. '\n')
  fh:close()
  progress:done()

  LrDialogs.message('Scan complete (nothing was changed)', string.format(
    'Already linked: %d\nConfident: %d\nNeeds review: %d\nUnmatched: %d\n\n'
      .. 'Files with a capture time: %d of %d (%d unreadable)\nFlickr IDs found in catalog: %d',
    alreadyLinked, totals.confident, totals.review, totals.unmatched, dated, #todo, unreadable, idCount))
  LrShell.revealInShell(path)
end

LrFunctionContext.postAsyncTaskWithContext('S3ScanBucket', function(context)
  LrDialogs.attachErrorDialogToFunctionContext(context)
  scan(context)
end)
