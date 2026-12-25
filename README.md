# Lightroom S3 / R2 Upload & Publish

A Lightroom Classic plugin that uploads photos to **Amazon S3**, **Cloudflare R2**, or any other S3-compatible storage. It works two ways:

- **Export service** - right-click photos, choose Export, and pick the S3 preset. One-shot upload.
- **Publish service** - a live folder in the Library pane. Drag photos in, click **Publish**, and later edits are detected so you can re-publish them. Photos you remove are deleted from the bucket.

The publish service means your bucket can act as a living photo repository, much like the Flickr or Immich publish services.


![S3 Publisher in Lightroom Library View](https://i.imgur.com/6Z2K4ag.png)

## Features

- Export and Publish Service from the same plugin
- Re-publish detection: edited photos show under *Modified Photos to Re-Publish*
- Removing a photo from a published folder deletes it from the bucket
- Optional thumbnails in a `thumbs/` sub-folder
- Optional `meta.json` (title, client, year) next to the photos
- Optional per-collection sub-folders in the bucket
- Optional public base URL so Lightroom can link to the published photo
- Credentials are passed to curl through a short-lived config file, not on the command line
- Retries on transient network errors, with a log file for troubleshooting
- Optional: [connect to a bucket that already has photos](#connecting-to-a-bucket-that-already-has-photos-optional) by scanning, linking and importing them

## Requirements

- Lightroom Classic (SDK 5.0 or newer)
- `curl` 7.75 or newer (for `--aws-sigv4`). Current macOS and Windows 10/11 include it.
- Thumbnails: macOS uses the built-in `sips`. Windows needs [ImageMagick](https://imagemagick.org) on the PATH. Without it, uploads still work and thumbnails are skipped.

## Installation

1. Download or clone this repository into a folder named `S3Upload.lrplugin`.
2. In Lightroom Classic, open **File > Plug-in Manager**, click **Add**, and select the `S3Upload.lrplugin` folder.

## Configuration

The same settings are used by both the Export dialog and the Publish Service dialog.

### Amazon S3

| Field | Value |
| --- | --- |
| Access key ID / Secret access key | An IAM user's keys |
| Bucket | Your bucket name |
| Region | For example `us-east-1` |
| Custom endpoint | Leave empty |

The IAM user needs `s3:PutObject` on the bucket, and `s3:DeleteObject` if you want the publish service to remove photos. To scan or import an existing bucket, it also needs `s3:ListBucket` and `s3:GetObject`.

### Cloudflare R2

| Field | Value |
| --- | --- |
| Access key ID / Secret access key | An R2 API token (read and write) |
| Bucket | Your bucket name |
| Region | `auto` |
| Custom endpoint | `https://<ACCOUNT_ID>.r2.cloudflarestorage.com` |

### Other settings

| Field | What it does |
| --- | --- |
| Skip TLS certificate verification | Workaround for the macOS curl/LibreSSL problem with R2. On by default on macOS. Untick it if your curl connects to R2 without it. |
| Key prefix | Folder inside the bucket, for example `portfolio/2026/` |
| Put each collection in its own sub-folder | Publish only. Uses the collection name as a sub-folder under the prefix. |
| Keep the existing file name when re-publishing | Publish only. On by default. A re-publish overwrites the same object, even if the file name, prefix or folder has changed. |
| Public base URL | Optional, for example `https://img.example.com`. Lets Lightroom link to the published photo. |
| Upload a thumbnail | Also uploads a resized JPEG to `thumbs/` |
| Title / Client / Year | If a title is set, a `meta.json` file is uploaded alongside the photos |

## Usage

### Export (one-shot)

1. Right-click one or more photos and choose **Export**.
2. Choose the **Amazon S3** preset (or create one in the Export dialog).
3. Click Export.

### Publish Service (live repository)

1. In the Library pane, click **+** next to **Publish Services** and choose **Amazon S3**.
2. Enter your storage settings and save. A default folder named *Published* is created.
3. Drag photos into the folder and click **Publish**.
4. Edit a published photo later. It moves to **Modified Photos to Re-Publish**. Click **Publish** to overwrite the object in the bucket.
5. Remove a photo from the folder and publish to delete it from the bucket (its thumbnail is removed too).

You can create more folders to publish to different prefixes or sub-folders.

## Connecting to a bucket that already has photos (optional)

**Skip this section if you are starting with an empty bucket, or everything in it was published by this plugin.** Nothing here runs unless you choose it from the menu.

A new publish service knows nothing about photos that are already in the bucket, for example ones moved over from Flickr or uploaded by hand. These commands connect them to your catalog.

### Why it helps

- Editing a linked photo and publishing overwrites the existing object, so its URL stays the same and no duplicate appears.
- Lightroom shows which of your photos are already online.
- Files that exist only in the bucket can be brought into the catalog and edited.

### Before you start

- Back up your catalog.
- Set up the publish service, with a folder named **Published**. Link and Import add only to that folder.
- Check the publish service's **Metadata** settings. Re-publishing replaces the whole file, so keywords or location data that your website reads must be included.

### 1. Scan

Choose **Library > Plug-in Extras > Scan bucket (report only)**. It changes nothing and writes a CSV report to your Desktop. Each file is matched to catalog photos by, in order:

1. Flickr photo ID in the file name, if your catalog still has the Flickr publish service
2. File name
3. EXIF capture time, camera and aspect ratio

Only the first 256 KB of each file is downloaded.

| Status | Meaning |
| --- | --- |
| `confident` | One clear match |
| `review` | More than one possible match, or a file name match that the capture time can't confirm |
| `unmatched` | No matching photo in the catalog |

### 2. Link

Choose **Link matches from scan report** and pick the CSV. Each `confident` row is marked as published. Nothing is uploaded or deleted. Try **Test with 5** first.

To link a `review` row, leave one path in its *catalog photos* column and change its status to `confident`.

Linking assumes the file in the bucket matches the photo as it is now. Edits made since the original upload are not detected.

### 3. Import

Choose **Import unmatched from scan report**, pick the CSV, then pick a permanent folder. Each file is downloaded there, added to the catalog and to a collection called *Imported from bucket*, and marked as published. It is safe to run again after a cancel or a failed download.

You are editing the copy from the bucket, so a resized JPEG gives you less room than an original, and re-publishing compresses it again.

### Private photos

Link and Import leave out any photo with a keyword starting `share:`, whether the keyword is on the catalog photo or embedded in the file. Use this for photos that belong to private collections rather than your public gallery. Scan still lists them.

> **Important:** a linked or imported photo behaves like any other published photo. Removing it from the publish folder and publishing **deletes the file from the bucket**. If a link is wrong, use **Edit > Undo** straight away or restore your catalog backup.

## How objects are named

Each photo is stored as `<key prefix>[<collection>/]<file name>`, where the file name comes from Lightroom's **File Naming** settings. Thumbnails go to `<dir>/thumbs/<name>.jpg`. Lightroom stores the object key as the published photo ID, and by default a re-publish overwrites that same key. If you untick *keep the existing file name*, a changed key (renamed file, new prefix) uploads a new object and deletes the old one.

Two photos with the same file name in the same folder overwrite each other. Use a File Naming template (custom text, sequence number, or original file name plus a suffix) to keep names unique.

## Troubleshooting

- A log is written to `~/Documents/LrClassicLogs/S3Upload.log`. It never contains your secret key.
- **HTTP 403 / SignatureDoesNotMatch**: check the keys, bucket, region (`auto` for R2) and endpoint.
- **TLS errors on macOS with R2**: tick *Skip TLS certificate verification*.
- **Thumbnails missing on Windows**: install ImageMagick and make sure `magick` is on the PATH.
- **curl: option --aws-sigv4 is unknown**: your curl is older than 7.75. Update your OS or install a newer curl.

## Security notes

- Lightroom stores export and publish settings, including the secret key, in its own preset/catalog data in plain text. Use a bucket-scoped key with the minimum permissions.
- Skipping TLS verification is a convenience workaround. Turn it off if you can.

## Known limitations

- Deleting a published folder in Lightroom does not delete its files from the bucket.
- Video export is not supported.
- Scan, Link and Import use the first S3 publish service and the key prefix set on it.
- Capture time and camera are read from JPEGs only. Other formats can match only by Flickr ID or file name.
- The bucket commands have been used on macOS; they are untested on Windows.

## Changelog

### 1.5.0

- New, optional: **Scan bucket**, **Link matches** and **Import unmatched** commands for buckets that already hold photos.
- New setting, **on by default**: re-publishing keeps the existing file name. Previously a renamed file or new prefix moved the object and deleted the old one. Untick it to get the old behaviour.

## Credits

- **Original plugin**: [westruplabs/lightroom-s3-upload](https://github.com/westruplabs/lightroom-s3-upload). This project is a fork of it and builds on its S3 and R2 upload work. Thank you to its author for the foundation.
- **Inspiration**: [bmachek/lrc-immich-plugin](https://github.com/bmachek/lrc-immich-plugin) by Bernhard Machek. Its Immich publish service showed how a storage backend can act as a live Library-pane repository with re-publish detection, which motivated the publish service here. No code was copied from it.

## License

MIT License — free to use, modify, and distribute. Attribution appreciated but not required.

---

Developed by [Brent Saltzman](https://brentsaltzman.com/bringing-cloudflare-r2-publishing-to-lightroom-classic/)
