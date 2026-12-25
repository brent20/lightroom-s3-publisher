-- ImportUnmatched.lua
-- Library > Plug-in Extras > Import unmatched. Downloads the "unmatched" rows of a scan
-- report, adds them to the catalog and marks them as published. Changes nothing in the bucket.

local LrApplication = import 'LrApplication'
local LrDate = import 'LrDate'
local LrDialogs = import 'LrDialogs'
local LrFileUtils = import 'LrFileUtils'
local LrFunctionContext = import 'LrFunctionContext'
local LrPathUtils = import 'LrPathUtils'
local LrProgressScope = import 'LrProgressScope'

local S3Upload = require 'S3Upload'
local Publishing = require 'Publishing'
local Csv = require 'Csv'

local COLLECTION = 'Imported from bucket'
local TEST_SIZE = 5

local function choose(options)
  local chosen = LrDialogs.runOpenPanel(options)
  return chosen and chosen[1]
end

local function importUnmatched(context)
  local catalog = LrApplication.activeCatalog()
  local service = catalog:getPublishServices(_PLUGIN.id)[1]
  if not service then
    LrDialogs.message('No S3 publish service found', 'Set up the publish service first.', 'info')
    return
  end

  local report = choose {
    title = 'Choose a bucket scan report',
    canChooseFiles = true, canChooseDirectories = false, allowsMultipleSelection = false,
    allowedFileTypes = { 'csv' },
    initialDirectory = LrPathUtils.getStandardFilePath('desktop'),
  }
  if not report then return end

  local usedKeys, _, published = Publishing.state(service)
  if not published then
    LrDialogs.message('No publish folder found', 'The publish service needs a folder named "' .. Publishing.TARGET .. '".', 'info')
    return
  end

  local keys, seen = {}, {}
  for _, row in ipairs(Csv.records(LrFileUtils.readFile(report))) do
    local key = row['bucket key']
    if row.status == 'unmatched' and key and key ~= '' and not usedKeys[key] and not seen[key] then
      seen[key] = true
      keys[#keys + 1] = key
    end
  end
  if #keys == 0 then
    LrDialogs.message('Nothing to import', 'No unmatched, unlinked files in that report.', 'info')
    return
  end

  local folder = choose {
    title = 'Choose a folder to download into (it stays the home of these photos)',
    canChooseFiles = false, canChooseDirectories = true, canCreateDirectories = true,
    allowsMultipleSelection = false,
    initialDirectory = LrPathUtils.getStandardFilePath('pictures'),
  }
  if not folder then return end

  local answer = LrDialogs.confirm(
    string.format('Import %d photos?', #keys),
    'They are downloaded to ' .. folder .. ', added to the catalog and marked as published. '
      .. 'Nothing in the bucket changes. Back up your catalog first.',
    'Import all', 'Cancel', 'Test with ' .. TEST_SIZE)
  if answer == 'cancel' then return end
  if answer == 'other' then
    while #keys > TEST_SIZE do table.remove(keys) end
  end

  local settings = Publishing.settings(service)
  local progress = LrProgressScope { title = 'Importing from bucket', functionContext = context }
  progress:setCancelable(true)

  local files, failed, claimed = {}, {}, {}
  local private = 0
  for i, key in ipairs(keys) do
    if progress:isCanceled() then break end
    progress:setPortionComplete(i - 1, #keys)
    progress:setCaption(string.format('Downloading %d of %d', i, #keys))
    local path = LrPathUtils.child(folder, LrPathUtils.leafName(key))
    if claimed[path:lower()] then
      failed[#failed + 1] = key .. ': same file name as ' .. claimed[path:lower()]
    else
      claimed[path:lower()] = key
      local ok, message = true, nil
      -- A file left by an earlier run is reused.
      if not LrFileUtils.exists(path) then ok, message = S3Upload.download(settings, key, path) end
      if ok and Publishing.fileIsPrivate(LrFileUtils.readFile(path)) then
        LrFileUtils.delete(path)
        private = private + 1
        failed[#failed + 1] = key .. ': left out, private share keyword'
      elseif ok then
        files[#files + 1] = { key = key, path = path }
      else
        failed[#failed + 1] = key .. ': ' .. tostring(message)
      end
    end
  end

  if #files > 0 then
    progress:setCaption('Adding to the catalog')
    -- Separate writes: new collections and photos aren't usable until their block ends.
    local collection
    catalog:withWriteAccessDo('Create import collection', function()
      collection = catalog:createCollection(COLLECTION, nil, true)
    end, { timeout = 30 })
    catalog:withWriteAccessDo('Import bucket photos', function()
      for _, file in ipairs(files) do
        file.photo = catalog:findPhotoByPath(file.path) or catalog:addPhoto(file.path)
      end
    end, { timeout = 30 })
    catalog:withWriteAccessDo('Collect imported photos', function()
      local photos = {}
      for _, file in ipairs(files) do photos[#photos + 1] = file.photo end
      collection:addPhotos(photos)
    end, { timeout = 30 })
    Publishing.markPublished(catalog, published, settings, files)
  end
  progress:done()

  local message = string.format('Imported: %d\nPrivate, left out: %d\nFailed: %d',
    #files, private, #failed - private)
  if #failed > 0 then
    local log = LrPathUtils.child(LrPathUtils.getStandardFilePath('desktop'),
      'import-failed-' .. LrDate.timeToUserFormat(LrDate.currentTime(), '%Y%m%d-%H%M%S') .. '.txt')
    local fh = io.open(log, 'w')
    if fh then
      fh:write(table.concat(failed, '\n') .. '\n')
      fh:close()
      message = message .. '\n\nReasons are listed in ' .. LrPathUtils.leafName(log) .. ' on your Desktop.'
    end
  end
  LrDialogs.message('Import finished', message, 'info')
end

LrFunctionContext.postAsyncTaskWithContext('S3ImportUnmatched', function(context)
  LrDialogs.attachErrorDialogToFunctionContext(context)
  importUnmatched(context)
end)
