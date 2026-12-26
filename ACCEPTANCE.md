# Local acceptance record

Verified on 2026-12-10. Repository: `<project-root>`. Branch: `main`. The original acceptance run took place before publication to GitHub.

## Automated verification

`swift test -Xswiftc -warnings-as-errors`: **83 tests, 0 failures, 0 skipped**, with no compiler warnings.

| Suite | Tests | Evidence |
| --- | ---: | --- |
| AudioIntegrationTests | 6 | Real generated 24-bit FLAC with embedded PNG; AVAudioFile decoding and AVAudioPlayer playback/seek/timer; ALAC detection; exact AAC/FLAC slices with artwork, title, artist, album, year and genre; recursive scan identity; concurrent worker pool and persistent one-download cache |
| FLACMetadataTests | 10 | STREAMINFO bit fields; UTF-8 comments; front-cover selection; file/data parity; all truncation boundaries; 512 deterministic malformed inputs; invalid lengths and signatures |
| LyricsTests | 7 | Multi-timestamps, enhanced word marks, fractional times, offset, chronological order, duplicate stability and active-line binary search |
| MatchingTests | 10 | Traditional/Simplified, G.E.M. alias, brackets/version suffixes, wrong-artist rejection, fuzzy title, substring artists, filename fallbacks and lossless preference |
| PlaybackTests | 13 | Sequential/shuffle/repeat, shuffle history, append/play-next/remove/reorder, duplicate IDs, empty queues, clear, seek clamping and engine state |
| PublicServiceTests | 7 | Isolated URLProtocol responses for strict AI request/merge/error behavior, iTunes region fallback and conservative metadata, LRCLIB exact/search/duration/cache handling |
| StorageAndCommandTests | 13 | Atomic versioned JSON, corrupt/unknown schema preservation, safe Unicode filenames, argument-vector safety, cancellation, sidecar precedence and actual binary discovery |
| TracklistTests | 17 | Chapters, multi-part sources, timestamp forms/ranges, numbered text, year/era/theme inference, deterministic/AI merge, public URL validation and source confirmation rules |

Automated acquisition tests substitute the public transport with a temporary executable serving synthetic audio. The actual worker pool, shared cache, progress pipes, ffmpeg encoding, destination naming and atomic move all execute. Real public media audio was not downloaded during acceptance.

## Build and local tools

`bash scripts/build_app.sh` builds a release app with warnings treated as errors, generates the waveform `.icns`, writes the required music-category Info.plist and signs the bundle.

- App: `<project-root>/dist/SwiftTune.app`
- Bundle identifier: `com.personal.swifttune`
- Minimum macOS: 14.0; local build architecture: arm64
- Signature authority: `Apple Development`
- Verification: `codesign --verify --deep --strict --verbose=2 dist/SwiftTune.app`
- Detected yt-dlp: `/opt/homebrew/bin/yt-dlp`, version `2026.12.06`
- Detected ffmpeg: `/opt/homebrew/bin/ffmpeg`, version `9.1`

## Native UI verification

The signed application was launched with `SWIFTTUNE_DATA_DIR` pointing at an isolated temporary directory. Only synthetic FLAC/ALAC/MP3 files were imported.

- Folder picker and recursive scan populated three songs; ALAC counted as lossless.
- Text workbench parsed four timestamped rows and matched three local songs.
- Playlist generation linked local tracks in order and native FLAC playback started successfully.
- Local LRC appeared, and clicking a lyric moved playback to 0:04.
- Inspector displayed FLAC / 48.0 kHz / 24 bit and editable metadata.
- Library, playback queue, Settings, binary indicators, ⌘F search and ⌘I/⌘L navigation were exercised.
- Valid timestamp edits persisted immediately (start 1, end 2). Invalid input displayed “更正时间”.
- Quit/relaunch restored versioned library, folders, playlist and import history. UI runtime log was empty.
- Plain/borderless controls were checked for padded, rectangular hit areas.

## Public integration checks and boundaries

Live read-only probes returned Bilibili API HTTP 200/code 0, LRCLIB HTTP 200 with search results, and iTunes HTTP 200. The CN store returned no music results for the probe; HK/US returned results, and the implemented fallback is covered by tests. Real yt-dlp successfully resolved public BV metadata and enumerated audio formats.

AI uses an optional user-supplied OpenAI-compatible endpoint and a Keychain key. Its request/response/error handling is tested with synthetic responses; no real credential or paid model request was used. Bilibili public audio search/download remains subject to the source being available without login, VIP or DRM restrictions. This app uses no cookie import or access-control bypass.

The acceptance build was signed locally and was not notarized or distributed. Personal music, app databases, caches, build output and real API credentials are absent from the committed source tree.

## GPT Key UX follow-up

The workbench now opens a **GPT API Key 配置** sheet directly from **配置 GPT Key**. It shares the same Base URL/model/key editor as Settings → AI 解析. Keys are hidden by default with a 28-point eye control. Saving trims the key, writes it to Keychain, enables AI and immediately updates the workbench badge. Clearing it disables AI and restores local parsing.

`swift test`: **93 tests passed, 0 failures, 0 skipped**. The 10 added connection tests cover model-list success without generation, HTTP 401, malformed URLs, empty keys, HTTP 403/404/405 chat fallback, both token parameters, rate limiting, unexpected payloads, cancellation and sanitized diagnostics. The release build and development signature were reverified.

Native UI checks used an isolated app-state directory and a loopback HTTP stub. The sheet opened with keyboard focus in the key field; show/hide, successful draft testing, whitespace-trimmed saving, automatic enablement, the live **GPT 已就绪 · gpt-4o-mini** badge, Settings reuse, red HTTP 401 feedback, and clearing back to **配置 GPT Key** all worked. The synthetic test key was removed afterward. No real key or paid request was used.

## Optional Nutstore sync follow-up

`swift test`: **119 tests passed, 0 failures, 0 skipped**. Added 25 Nutstore tests plus one queue-reference regression. Coverage includes old/partial settings decoding, default/tilde directories, flat and playlist/album layouts, audio plus `.lrc`, symlink and path-boundary loop protection, identical content and equal-size conflicting content, numbered duplicates, preserving existing lyrics, missing/unwritable directories, concurrent writers, copy-link persistence, rescanning both roots and falling back to a synced copy when the original root is unavailable.

The concurrent-writer test exposed an overwrite race in Foundation `moveItem` despite its initial existence check. The completed staging file now uses native `renamex_np(RENAME_EXCL)` for atomic, exclusive publication; sidecars use the same path. This intentional implementation refinement preserves the no-overwrite requirement even when another process creates the destination concurrently. See Apple's [exclusive renaming contract](https://developer.apple.com/documentation/foundation/urlresourcekey/volumesupportsexclusiverenamingkey?language=objc). Unsupported destination filesystems report a clear error instead of using an unsafe fallback.

The signed release was exercised with two synthetic FLAC/LRC pairs, an isolated app-state directory and an empty temporary sync directory already registered as a library root. An old settings JSON without sync fields loaded with sync disabled. Enabling the workbench switch and importing a file copied the audio and lyric in flat layout; repeated manual sync and rescan kept one library entry. A deliberately missing destination produced a non-fatal message while the second track remained in the library. After restoring the directory, the inspector's manual action copied it successfully into an album subfolder. Final rescan retained exactly two tracks; three physical audio copies and three sidecars matched the source bytes, with no staging files left. The real Nutstore music directory and existing API key were not modified by this verification.

`bash scripts/build_app.sh` completed with warnings treated as errors, and the requested Apple Development signature was verified. Source and copy links are persisted atomically in the existing library JSON; bulk scans do not enqueue sync jobs. Automatic and manual copy jobs finish before application termination saves the library.

## Alert dismissal and single-track quality upgrade follow-up

`swift test -Xswiftc -warnings-as-errors`: **149 tests passed, 0 failures, 0 skipped** (30 new tests: 2 presentation/keyboard tests, 20 quality/service/state tests and 8 real audio integration tests). Coverage includes all three search variants, custom keywords, seen/skipped URL exclusion, flat search entries resolved to real titles/UP names/formats, duration/quality ranking, source-quality provenance, bounded process timeouts, local/public preview preparation and retry, isolated A/B position/state, stable playlist/session/selection/queue references, same-extension atomic swaps, different-extension/conflicting names, standard/legacy/symlink-side LRC, Trash failure rollback, cache cleanup, cover/tag preservation, post-upgrade Nutstore sync, self-sync skipping and non-fatal sync failures.

The only notice alert now uses modern SwiftUI presentation and an explicit `notice = nil` cancel action. New playlists use a separate sheet with Return submission and Escape cancellation. The Space monitor is scoped to the actual main window and excludes text editing, modal windows, attached sheets and sheet windows. Playback errors use the published event stream so repeating the same failed play still presents a dismissible notice. No legacy `.alert(item:)` remains.

`QualityUpgradeService` searches up to eight public Bilibili candidates, inspecting metadata with at most three concurrent bounded processes. Downloads and ffprobe checks are scoped to the audition workflow; ordinary library scans retain the native metadata path. `AuditionPlayer` has its own AVAudioPlayer engine and no media-command registration; the main engine pauses and suppresses autoplay while auditioning. Replacement remuxes AAC where possible or uses FLAC/ALAC containers, preserves editorial metadata/artwork and the track UUID, and retains lossy-source provenance when a container conversion is necessary. It never treats a video's “Hi-Res” title as verified fidelity.

Validated audio stages beside the original. Native exclusive renaming protects other versions; same-path replacement uses an atomic swap. Old bytes go to macOS Trash under their original basename. Trash failure restores the old audio, and unexpected rollback failures retain a recovery path instead of deleting original bytes. Lyrics remain in place or copy beside a disambiguated new name. Successful replacements reload current queue audio at its prior position and optionally sync to Nutstore; sync errors do not invalidate the completed replacement.

The signed release was exercised with an isolated state directory, a 16-second synthetic MP3/FLAC pair, local LRC and an empty temporary Nutstore root:

- The installed legacy alert's stuck state was reproduced. In the new build, clicking **好** and pressing **Escape** dismissed notices; repeating the same failed playback produced another dismissible notice.
- Playlist creation accepted spaces and Return; Escape cancelled the form. Global Space resumed main playback after sheets closed.
- Both the library context menu and inspector opened the 680×560 quality sheet. Opening it during playback paused the main decoder at its current position.
- Public metadata search displayed eight real video titles, UP names, audio codecs/bitrates and significant duration deltas. Skipping a row marked it **已跳过**; the next batch changed the query to **Hi-Res 纯享**. Bilibili also returned intermittent HTTP 412; the sheet displayed actionable Chinese feedback and remained dismissible. No real public music audio was downloaded for acceptance.
- Local comparison probed FLAC / 48 kHz / 24 bit, played through the isolated engine, sought on its timeline and switched A/B at the same time position.
- Confirmed MP3 → FLAC replacement preserved the exact UUID and playlist link, retained `.lrc`, placed the synthetic MP3 in actual macOS Trash, and copied matching audio/lyrics into the temporary Nutstore directory. Preview files were removed on close.
- Quit/relaunch retained the upgraded track. Native FLAC playback worked; rescanning both music and Nutstore roots kept exactly one library entry and the same ID. No personal audio, real Nutstore directory or API key was modified.

`bash scripts/build_app.sh` passed with zero compiler warnings/errors and the requested `Apple Development` signature. Bundle: `<project-root>/dist/SwiftTune.app`. Build output and verification fixtures remain outside committed source; no push or distribution was performed.

## Multi-source audio search follow-up

The quality sheet now searches YouTube, Internet Archive Audio/Live Music FLAC/WAV, SoundCloud and toggleable Bilibili concurrently. Every source has its own 15-second deadline and quiet result/warning status. The clean first query is artist + title; further rounds use official audio, FLAC, live and 纯享. Meaningful normalized title/artist overlap filters unrelated results before lossless availability, relevance, duration and rate ranking. A mismatch is flagged beyond 30 seconds. Typed per-source result records retain provider identity through optimized builds.

The search field also accepts public HTTP/HTTPS media/page URLs and BV identifiers. Direct media URLs are checked with HEAD and downloaded with URLSession, preserving the native file; supported public pages use yt-dlp. Archive searches include audio and etree projects, request indexed FLAC/WAVE availability, reject private/restricted files and known compressed-source derivatives, and expand a pasted project URL into its public lossless files. Source badges and full rectangular source-chip hit targets are present. No login, browser cookies, paid API key or access-control bypass is involved.

`QualityComparison` distinguishes **升级（无损）**, **品质提升**, **同级 / 不同版本** and **码率较低（仅换版本）** from probed source metadata. This round supersedes the previous single-track workflow's lossy-to-lossless-container option: AAC, MP3 and Opus audio packets are preserved even when the general acquisition preference is FLAC. Ogg cover art is written as a Vorbis picture comment. Opus audition can use a temporary ALAC cache, and main playback uses a temporary native Core Audio PCM cache when AVAudioPlayer cannot open Ogg directly. Neither cache becomes the library replacement; the original `.opus` remains the stored track. Playback caches are cleared when switching tracks or quitting.

Automated verification: **179 tests passed, 0 failures, 0 skipped** (30 additional tests: 26 multi-source/parser/relevance/comparison cases and 4 real Opus integration cases). Debug and optimized release suites pass with compiler warnings treated as errors. Tests cover independent aggregation/deadlines/cancellation, Bilibili 412 alongside successful YouTube/Archive, all-provider failure statuses, complete service transport with mocked yt-dlp and URLProtocol, clean queries, URL/BV detection and deduplication, Archive files/encoding/privacy (including project identifiers ending in `.flac`), relevance/noise filtering, ranking and quality verdicts, preventing fake FLAC replacement, real Opus packet hashes, cover/tags/lyrics, native playback and stale preparation cancellation.

Live read-only verification of **陈一发儿 阿婆说** returned seven relevant YouTube matches, including 246- and 247-second versions for the synthetic 246-second reference. The same request retained those results while Bilibili returned HTTP 412; unrelated SoundCloud results were removed. A public Archive project metadata response exposed ten public original FLAC files. Private originals encountered in other projects were correctly excluded. No real public music audio was downloaded for acceptance.

The signed app was tested with isolated state, synthetic 12-second MP3/AAC/FLAC/Opus files, local LRC, a loopback HTTP fixture server and an empty temporary Nutstore root. Four source chips and clean default keywords rendered correctly; a live UI search displayed YouTube and available Bilibili results. Disabling Bilibili hid its rows. Direct HTTP HEAD/download worked for all three synthetic candidates: AAC 127k versus MP3 324k showed the amber downgrade/version warning, real FLAC showed the green lossless verdict, and Opus 184k showed the indigo equivalent-version verdict. A/B switching retained the listening position.

Confirming the Opus candidate kept `.opus` despite the FLAC acquisition preference. The replacement and source had identical compressed-audio packet hashes. The original synthetic MP3 went to actual macOS Trash; UUID, playlist membership, tags and `.lrc` remained intact. Nutstore audio bytes matched the new file and its lyric was copied. Native Opus playback and synced lyrics worked; scanning both roots kept exactly one entry. Closing/quit removed all owned audition files. The loopback fixture server was stopped afterward. Personal music, real Nutstore files and the existing API key were not changed.

The release build completes with zero compiler warnings/errors and the requested Apple Development signature; `codesign --verify --deep --strict` and Info.plist validation pass. The app permits explicitly supplied HTTP media URLs through its transport configuration while HTTPS retains normal certificate validation. Final bundle: `<project-root>/dist/SwiftTune.app`. This remains a local acceptance build with no push or installation over `/Applications`.
