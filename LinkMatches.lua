-- LinkMatches.lua
-- Library > Plug-in Extras > Link matches. Reads a scan report and marks every "confident"
-- row as already published under its existing bucket key. Uploads and deletes nothing.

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

local VIRTUAL = ' (virtual copy)'
local TEST_SIZE = 5

-- The photo a report path refers to, or nil and the reason.
local function findPhoto(catalog, text)
  local virtual = text:sub(-#VIRTUAL) == VIRTUAL
  local path = virtual and text:sub(1, -#VIRTUAL - 1) or text
  local photo = catalog:findPhotoByPath(path)
  if not photo then return nil, 'photo not found in catalog' end
  if virtual then
    local copies = photo:getRawMetadata('virtualCopies') or {}
    if #copies ~= 1 then return nil, 'cannot tell which virtual copy is meant' end
    return copies[1]
  end
  return photo
end

local function link(context)
  local catalog = LrApplication.activeCatalog()
  local service = catalog:getPublishServices(_PLUGIN.id)[1]
  if not service then
    LrDialogs.message('No S3 publish service found', 'Set up the publish service first.', 'info')
    return
  end

  local chosen = LrDialogs.runOpenPanel {
    title = 'Choose a bucket scan report',
    canChooseFiles = true,
    canChooseDirectories = false,
    allowsMultipleSelection = false,
    allowedFileTypes = { 'csv' },
    initialDirectory = LrPathUtils.getStandardFilePath('desktop'),
  }
  if not chosen then return end

  local usedKeys, usedPhotos, collection = Publishing.state(service)
  if not collection then
    LrDialogs.message('No publish folder found', 'The publish service needs a folder named "' .. Publishing.TARGET .. '".', 'info')
    return
  end

  local settings = Publishing.settings(service)
  local rows = Csv.records(LrFileUtils.readFile(chosen[1]))
  local progress = LrProgressScope { title = 'Checking matches', functionContext = context }
  progress:setCancelable(true)

  local todo, skipped, claimed = {}, {}, {}
  local function skip(key, why) skipped[#skipped + 1] = key .. ': ' .. why end

  for i, row in ipairs(rows) do
    if progress:isCanceled() then return end
    progress:setPortionComplete(i - 1, #rows)
    local key, path = row['bucket key'], row['catalog photos']
    if row.status == 'confident' and key and key ~= '' then
      if usedKeys[key] then
        skip(key, 'already linked')
      elseif path == '' or path:find('; ', 1, true) then
        skip(key, 'needs exactly one catalog photo')
      else
        local photo, why = findPhoto(catalog, path)
        if not photo then
          skip(key, why)
        elseif usedPhotos[photo.localIdentifier] then
          skip(key, 'photo is already published as ' .. usedPhotos[photo.localIdentifier])
        elseif claimed[photo.localIdentifier] then
          skip(key, 'same photo as ' .. claimed[photo.localIdentifier])
        elseif Publishing.isPrivate(photo) then
          skip(key, 'private share keyword on the catalog photo')
        else
          -- The bucket file can carry a keyword the catalog photo no longer has.
          local head = S3Upload.getHead(settings, key, 256 * 1024)
          if not head then
            skip(key, 'could not read the bucket file to check for share keywords')
          elseif Publishing.fileIsPrivate(head) then
            skip(key, 'private share keyword in the bucket file')
          else
            claimed[photo.localIdentifier] = key
            todo[#todo + 1] = { key = key, photo = photo }
          end
        end
      end
    end
  end

  progress:done()

  if #todo > 0 then
    local answer = LrDialogs.confirm(
      string.format('Link %d photos into "%s"?', #todo, collection:getName()),
      string.format('%d confident rows will be skipped. Nothing is uploaded or deleted. '
        .. 'Back up your catalog first.', #skipped),
      'Link all', 'Cancel', 'Test with ' .. TEST_SIZE)
    if answer == 'cancel' then return end
    if answer == 'other' then
      while #todo > TEST_SIZE do table.remove(todo) end
    end

    Publishing.markPublished(catalog, collection, settings, todo)
  end

  local message = string.format('Linked: %d\nSkipped: %d', #todo, #skipped)
  if #skipped > 0 then
    local log = LrPathUtils.child(LrPathUtils.getStandardFilePath('desktop'),
      'link-skipped-' .. LrDate.timeToUserFormat(LrDate.currentTime(), '%Y%m%d-%H%M%S') .. '.txt')
    local fh = io.open(log, 'w')
    if fh then
      fh:write(table.concat(skipped, '\n') .. '\n')
      fh:close()
      message = message .. '\n\nReasons are listed in ' .. LrPathUtils.leafName(log) .. ' on your Desktop.'
    end
  end
  LrDialogs.message('Linking finished', message, 'info')
end

LrFunctionContext.postAsyncTaskWithContext('S3LinkMatches', function(context)
  LrDialogs.attachErrorDialogToFunctionContext(context)
  link(context)
end)
