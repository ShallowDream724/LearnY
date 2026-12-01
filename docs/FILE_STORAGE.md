# File Storage

LearnY stores downloaded learning assets below the user's application documents
directory:

```text
LearnY Files/
  <readable course name> [<encoded course id>]/
    <readable file name>.<extension>
```

Course directories keep their encoded course identifiers. The cache registry
tracks each asset's local path. Files use the original name with filesystem-safe
characters. An occupied name adds a number, such as `Lecture 9 (2).pdf`.
Downloads can transfer concurrently. Publication allocates names in sequence
so same-title downloads keep distinct files.

## Compatibility

`FileStorageWorkspaceService.prepare()` migrates the former `learnx_files` and
`learny_files` roots into `LearnY Files`. It also normalizes registered filenames
with the former asset ID suffix and rewrites the associated course-file and
cached-asset records after the destination exists.

Migration copies files referenced from older readable-name directories and keeps
those source files. Course-id legacy directories are merged into their
identified course directory. Colliding files keep separate names.

## Course File Updates

The time shown in the course list is Learn's `uploadTime`. A successful download
records the source timestamp for its local copy. The list shows “待更新” and a
refresh button when the regular sync reports a later timestamp. The reader
shows “网络学堂上的文件有更新” and an “更新” button above the preview. Older
downloads receive a one-time baseline from their file modification time when
available. Opening a list or reader uses the synced metadata and local record.

Either update button starts the same download. After payload validation, file
sizes distinguish different-length files; SHA-256 compares equal-length files
in streams. Identical content keeps the current file, records the newer source
time and shows “新旧文件完全相同。” Different content publishes the replacement,
retains the previous file as `Lecture 9.legacy.pdf` and shows the update result.
Repeated replacements choose an unused legacy name. A failed update leaves the
previous copy and version record available for retry.

## Download Publication

Downloads are written to a unique staging file beside the final destination.
The payload is checked for HTTP status, empty content, and session-expiry HTML
before publication. A validated staging file is published with a same-directory
rename. The cache and course-file records are committed together. If publication
or persistence fails, the previous copy can be restored from the retained file.

Failed or rejected downloads remove their staging file. An existing valid
download and its persisted cache record remain usable; Dio's default
`deleteOnError` behavior may already remove a staging file after transport
failure, and cleanup is therefore idempotent.

Download progress exposes only a previously published local path, never the
future destination. Inline readers are mounted only after `downloaded`, after
validation, publication and cache persistence; transfer progress reaching 100%
alone is insufficient. During a replacement download the reader is unmounted,
so completion opens the new file even when its path is unchanged. This applies
to PDF, ZIP, images and text through the common file detail screen.

Preview preparation awaits text/ZIP work inside its error boundary so asynchronous
read/parse failures return the normal preview fallback.

Downloads and inline HTML images share structural session-page detection with
the API client. Learn's HTTP 200 expiry pages and HTTP 401/403 can trigger one
recovery; ordinary HTML, redirects mentioned in course prose, and transport
failures cannot trigger credential submission. Even an HTML attachment is
rejected if it is an actual login page. CSRF is attached only to the exact Learn
HTTPS host and recomputed for each attempt after recovery. The inspector decodes
an 8192-byte prefix as UTF-8 so Chinese error markers remain recognizable.
MIME is not treated as proof of file format; see the bounded production samples
in [SCHOOL_INTERFACES.md](SCHOOL_INTERFACES.md).

## PDF and ZIP Preview

PDFs use the local `pdfrx` 2.2.24 Flutter viewer with `pdfrx_engine` 0.3.9/PDFium,
after the download has been published. The local engine source captures the
initialized PDF cache in its native reader to compile on Dart 3.13. Reader
controls, page navigation and
text selection live in `PdfPreviewSurface`. This engine version maps every
Windows open failure to `PdfPasswordException`, so that error alone does not
prove encryption; attempting to open an unpublished path was one such failure.
Each viewer limits rendered image caching to 32 MiB and preloads only half a
viewport vertically. This bounds raster caching, not PDFium's total native memory.

ZIP is an active preview capability: registry → preparation service → archive
inspection → archive browser → selected-entry extraction → shared file preview.
The archive service owns filename decoding, extraction paths and caching; the
browser owns navigation and actions. An isolate opens `InputFileStream`, reads
central-directory metadata and streams selected output through a bounded buffer.
Only metadata and published paths return to the UI isolate. Requests for the same
item share a Future; writes within a container are serialized and cleanup waits
for active writes. Extracted length and CRC are checked in a same-volume temporary
directory before rename publishes the output. Failed work removes temporary data;
empty files and decoded Chinese filenames remain valid entries.

The `.archive` directory under `LearnY Files` remains reserved for extracted
archive previews.

## Saving Images to the Gallery

On mobile, long-press an image and select “保存到相册”. This action is shared by
notification/assignment/feedback HTML, their full-screen image viewer, and file
previews (including extracted archive images). `SaveableImage` owns the menu,
in-flight guard and feedback; `ImageGalleryService` exports through `gal` 2.3.3.
HTML images reuse their loaded bytes, with a temporary file named from the actual
image format; attachments export the published local file. Originals are copied
without re-downloading or recompressing. Temporary export files are removed after
the save operation. Android 9 and earlier request write permission when saving;
modern Android writes through MediaStore. iOS declares photo-library usage keys.

## File List Actions

The home unread summary and expanded unread file page share the required-semester
`FileRepository.watchUnreadFiles(semesterId)` query. The course identity index
can resolve all cached semesters, but must never be used as the list's scope.
Changing semesters drops the previous stream's displayed values while loading.

`FileCard` and the home summary use one `showFileActionMenu` for long-press and
right-click. The menu exposes favorite/read toggles, share and external open;
redownload stays in file details. `FileAssetActions` owns availability and sharing,
including waiting for an active download's validated publication and merging
duplicate preparation/share requests. Sharing or external opening from a list
does not implicitly mark the item read. Download failures never pass a temporary
or a failed replacement path to the system share sheet. Read changes reuse the
list's undo receipt where available; asynchronous feedback uses a captured
`AppToastHost` so removal of the row cannot invalidate its UI context.

`FileTypeIcon` is the common glyph, color and accessibility component;
`FileTypeUtils` supplies the single extension mapping and `FileTypeMark` only
adapts its footprint in denser file rows. Pages do not draw a second paper/letter
symbol. Undownloaded course-file bookmarks are resolved from course metadata and
remain visible in favorites without requiring a cached asset record.

## External Office Viewers

Office files continue to open in the system's chosen application. The shared
download/action chain waits for validated publication, preserves the final
extension and supplies its MIME type. On Android, `open_filex` 4.7.0 uses
`ACTION_VIEW`, a FileProvider content URI and a read-permission grant. The merged
release manifest includes that provider and its app-document paths; Word, Excel
and PowerPoint MIME mappings cover both legacy and OOXML formats.

A 2026-09-12 source/merged-manifest check found no handoff defect explaining a
Huawei viewer staying on its loading screen. Successful intent dispatch only
confirms that Android opened a viewer, not that the viewer parsed the document.
That device-specific symptom remains unconfirmed without viewer logs or a
reproducible file; no speculative permission or MIME changes were made.

## Custom Wallpapers

Device wallpaper files live in application support under `wallpapers/`, outside
`LearnY Files` and account cache cleanup. `CustomWallpaperRepository` keeps one
original copy (`.source`) and one rendered PNG, plus normalized crop coordinates
in versioned app-state metadata. New files are completed before a transaction
publishes metadata, the selected wallpaper and intensity. Only then are old
managed copies removed. Cancelling the editor leaves preferences untouched;
removing a wallpaper never deletes the user's selected source file. Decoding and
output limits are documented in [artwork](../tool/artwork/README.md).
