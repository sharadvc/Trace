<p align="left">
  <img src="Resources/Trace-Icon.png" alt="Trace macOS app icon" width="96" height="96" />
</p>

# Trace

Native macOS utility for finding downloaded files by where they came from and what happened to them afterward.

macOS already records download URLs, referring pages, quarantine timestamps, and downloading apps on files you save from browsers and other apps. Finder hides most of that data, and Spotlight forgets it once a file gets moved, renamed, or deleted. Trace indexes user-selected folders read-only into a local SQLite FTS5 database and keeps a persistent history of origins, renames, moves, atomic saves, and missing files.

## What it does

- **Extracts native download metadata read-only.** Reads `com.apple.metadata:kMDItemWhereFroms`, `com.apple.quarantine`, `com.apple.metadata:kMDItemDownloadedDate`, `com.apple.metadata:kMDItemFinderComment`, and macOS Finder tags with `XATTR_NOFOLLOW`, plus Spotlight `MDItem` fallback. Keeps direct CDN URLs separate from referring webpage URLs so you can reopen the page you actually downloaded from.
- **Instant search with SQLite FTS5.** Search by domain, full URL, downloading app, filename, extension, file type, Finder tag, Finder comment, status, or date. Supports filter prefixes like `domain:github.com`, `app:"Google Chrome"`, `type:pdf`, `tag:Work`, `date:week`, `after:7d`, `status:missing`, `status:moved`, `status:unknown`, and `status:uncertain`.
- **Tracks renames, moves, and atomic saves.** Uses FSEvents with persistent event IDs, `(volumeUUID, inode)`, APFS `documentIdentifierKey` (for atomic replacements), and unique quarantine event UUIDs. Never merges unrelated files that happen to reuse a filename. If filesystem identity is lost and only a content fingerprint matches a missing file, Trace marks it explicitly as an Uncertain Match for you to confirm or dismiss instead of guessing.
- **Preserves history for missing files and offline volumes.** Deleted files stay searchable with their original source URL so you can reopen the webpage and download them again. Disconnected volumes are tracked separately as Volume Offline and reconcile when remounted.
- **Archive-to-extracted lineage.** When macOS unzips a downloaded archive, extracted files often keep the archive's quarantine event UUID while losing `kMDItemWhereFroms`. Trace links those files back to the source archive honestly without fabricating origin URLs.
- **Command Center and global Quick Search.** Hit `Cmd+Shift+Space` from anywhere for the Spotlight-style Quick Search HUD (no Accessibility permission required). Type `>` inside Quick Search or press `Cmd+Shift+P` to open the Command Center for fuzzy actions, navigation, filters, themes, and local CSV/JSON export.
- **Read-only duplicate finder and local Insights.** Groups present copies that share an identical content fingerprint or direct download URL, with minimum size, origin-only, and folder filters. The Insights view breaks down storage by website, downloading app, monthly cadence, and origin coverage directly from SQLite.
- **Appearance and themes.** Supports System, Light, and Dark appearance alongside six curated accent themes (`macOS System`, `Cobalt`, `Graphite`, `Amber Ink`, `Forest`, `Nordic`), switchable from Settings or Command Center.
- **CLI and deep links.** Includes `trace-cli` (bundled inside `Trace.app/Contents/MacOS/trace-cli`) and registers `trace://inspect?path=...`, `trace://search?q=...`, `trace://insights`, `trace://duplicates`, and `trace://command`.

## Privacy

- 100% local. The SQLite index lives at `~/Library/Application Support/Trace/trace.sqlite`.
- Strictly read-only access to indexed folders via security-scoped bookmarks. Trace never modifies, moves, or deletes your files.
- No accounts, no telemetry, no analytics, no background network requests, no privileged helper tools, and zero third-party packages.
- Folder exclusions, file suffix exclusions, and one-click full index deletion (`VACUUM`) are built into Settings.

## Install

### Download DMG

Grab `Trace-1.0.0.dmg` from the [GitHub Releases](https://github.com/sharadvc/Trace/releases) page, open it, and drag `Trace.app` into `Applications`.

Because the release bundle is ad-hoc signed rather than Apple Developer notarized, macOS Gatekeeper may ask you to allow it on first launch: right-click `Trace.app` in Applications and choose Open, or run:

```bash
xattr -dr com.apple.quarantine /Applications/Trace.app
```

### Build from source

Requires macOS 14.0+ and Swift 6 (Xcode Command Line Tools are sufficient; full Xcode.app is not required).

```bash
git clone https://github.com/sharadvc/Trace.git
cd Trace

# Run all 15 test and benchmark suites
swift run -c release TraceTestRunner

# Build Trace.app + trace-cli, sign, and install into /Applications/Trace.app
./Scripts/build_app.sh --install

# Optionally build a drag-to-Applications DMG
./Scripts/create_dmg.sh 1.0.0
```

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `Cmd+Shift+Space` | Toggle global Quick Search HUD (type `>` for Command Center) |
| `Cmd+Shift+P` | Open Command Center |
| `Cmd+K` / `Cmd+F` | Focus search field |
| `Up` / `Down` | Move selection |
| `Space` / `Cmd+Y` | Quick Look selected file |
| `Return` / `Cmd+Return` | Open file (or Reveal in Finder from Quick Search) |
| `Cmd+R` | Reveal in Finder (supports multi-select) |
| `Cmd+Shift+C` | Copy source URL(s) |
| `Cmd+Shift+O` | Reopen original webpage |
| `Cmd+Shift+A` | Select all visible items |
| `Option+Cmd+I` | Toggle Origin Inspector |
| `Cmd+1` to `Cmd+6` | Switch Library views |
| `Cmd+Shift+N` | Add folder to index |
| `Cmd+Shift+R` | Re-scan all indexed folders |

## CLI usage

You can run `trace-cli` directly from the app bundle or symlink it onto your `PATH`:

```bash
ln -sf /Applications/Trace.app/Contents/MacOS/trace-cli /usr/local/bin/trace-cli

trace-cli stats
trace-cli inspect ~/Downloads/report.pdf
trace-cli search "domain:github.com type:dmg" --limit 20
trace-cli search "status:missing" --json
trace-cli open ~/Downloads/report.pdf
```

## Measured performance

Benchmarked with `swift run -c release TraceTestRunner` on Apple M1 (8 cores, 8 GB RAM, macOS 26.5.2, Swift 6.3.3) against 1,000 real files on disk carrying binary plist `kMDItemWhereFroms` and `com.apple.quarantine` extended attributes:

- Cold full index (1,000 files): `0.685 s` (`1,459 files/sec`)
- Warm no-change reconciliation (1,000 files): `0.466 s` (`0` SQLite writes)
- SQLite FTS5 search latency (20 mixed queries): `p50 = 1.28 ms`, `p95 = 6.14 ms`, `max = 6.36 ms`
- SQLite database size (1,000 files + FTS5 + history): `3.2 MB`
- Core indexing memory delta: `+8.0 MB` RSS (`24.7 MB` to `32.7 MB`)
- Idle `/Applications/Trace.app` CPU usage: `0.0%`

## Project layout

- `Sources/TraceCore`: Swift 6 core library (metadata extraction, quarantine/URL parsers, SQLite WAL + FTS5 storage, FSEvents monitor, reconciliation engine, CSV/JSON exporter).
- `Sources/TraceApp`: Native SwiftUI + AppKit app (main window, Quick Search HUD, Command Center, Quick Look controller, Carbon global hotkey, thumbnail cache, Insights, Themes, Settings).
- `Sources/TraceCLI`: Command-line interface sharing `TraceCore`.
- `Tests/TraceTestRunner`: Standalone 15-suite test and benchmark runner.
- `Scripts`: Programmatic `AppIcon.icns` renderer (`generate_icon.swift`), app bundler (`build_app.sh`), and DMG packager (`create_dmg.sh`).

## License

MIT
