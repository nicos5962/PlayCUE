# PlayCUE

Makes cue sheets win over the embedded tags of the files they reference.

When a cue sheet references a file, Lyrion hides the file (content type `cur`) but keeps it
linked to the album, artists, genres and year read from the file's own tags. When those tags
differ from the cue sheet (e.g. `Oxygene` in the FLAC, `Oxygène` in the cue), Lyrion shows an
empty album and possibly ghost artists or genres.

It also makes an external `.cue` win over a cue sheet embedded in a FLAC (`CUESHEET` tag or
metadata block). When both exist, Lyrion builds the tracks from the embedded sheet and the
external sheet's album stays empty. PlayCUE hides the embedded sheet from Lyrion whenever a
`.cue` in the same folder has a `FILE` line naming the FLAC; FLACs with only an embedded sheet
are unchanged.

After every scan, PlayCUE unlinks the hidden files from album, artists, genres and year, then
removes the rows nothing visible points to anymore. Audio files are never touched.

- `Importer.pm`: post-scan importer for scans run by `scanner.pl` (weight 80, before the
  full-text search index at 90). Registering a plugin importer also makes Lyrion run every
  full/partial rescan through `scanner.pl`.
- `Plugin.pm`: `onFinished` hook for in-process scans (single album/track rescans).
- `EmbeddedCue.pm`: wraps `Slim::Formats::FLAC::getTag` / `_getStandardTag` (scanner and server).
- `Cleanup.pm`: the SQL; also deletes any album left with no track at all. Idempotent; logs a summary under the `plugin.playcue` category.

Depends on Lyrion's internal schema (tested on 9.1.1); check after major upgrades.

## Version

1.2.0

## Changelog

### 1.2.0
- First public release: icon added.

### 1.1
- Embedded cue sheets in FLACs lose to an external `.cue` that references the file.
