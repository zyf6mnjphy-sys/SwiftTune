# SwiftTune

**Windows 10/11 x64** · [下载 Windows 版](https://github.com/zyf6mnjphy-sys/SwiftTune/releases?q=windows-) · [构建记录](https://github.com/zyf6mnjphy-sys/SwiftTune/actions/workflows/windows-release.yml)

解压 SwiftTune-windows-x64.zip 后双击 Install.cmd，安装到当前用户。需要 .NET Framework 4.8。主窗口或托盘面板按 Ctrl+Shift+U 手动检查更新。运行中每日匿名检查，确认后核对 GitHub 资产大小与 SHA-256，退出、安装并重启。请先保存工作并等待任务结束。安装包未做 Authenticode 签名。

**SwiftTune · macOS**　[下载 Apple Silicon 版](https://github.com/zyf6mnjphy-sys/SwiftTune/releases/latest) · [检查更新与发布说明](MacUpdates.md) · [自动构建](https://github.com/zyf6mnjphy-sys/SwiftTune/actions/workflows/mac-release.yml)

## Windows 10 / 11 x64

在仓库根目录用 PowerShell 编译和安装。需要 .NET Framework 4.8、Windows 媒体组件和可用的音频输出设备。Windows N 版本可能需要先启用媒体功能包。

```powershell
# 可选，安装切片和公开视频导入工具。仅本地播放无需这一步。
& .\windows\tools.ps1
& .\windows\build.ps1 -Test
& .\windows\install.ps1 -Launch
```

- 从开始菜单打开 SwiftTune。添加文件夹、拖放音频或添加单曲，原文件留在原处。双击播放，右键管理队列、歌单和同步。空格播放或暂停，Ctrl+方向键切歌，Ctrl+F 搜索，Ctrl+L 切换同名 LRC 歌词，双击歌词跳转。支持顺序、列表循环、单曲循环和随机播放。播放格式及标签读取取决于系统解码器和文件属性处理程序。
- **托盘播放器**。悬停预览曲目、播放进度、队列长度和音量。点击展开，可切歌、暂停、快进或后退 10 秒、切换播放模式、调节应用音量或直接选择队列歌曲。空曲库会显示导入入口。无参数运行、传入 `--panel` 或点击 ToolHub 中的工具名称打开面板。开始菜单、`--show` 或 ToolHub 右侧箭头打开完整窗口。
- **Ctrl+I 打开歌单工作台**。可粘贴编号列表或 `00:00 歌手 - 歌名` 时间轴，或输入 BV 号 / B 站视频链接读取公开简介及分 P 信息。检查时间、匹配本地歌曲、手动关联文件，或选择切分补齐。只处理有开始时间的空缺行，最后一首结束时间可留空。文本时间轴需要选择本地音频，视频来源需确认后才下载。仅处理有权使用的公开内容。输出为音乐目录下的 `SwiftTune\歌单名\*.m4a`，重名自动编号。
- **曲库设置**可管理扫描目录和本地坚果云目录。移除扫描目录后已收录歌曲和原文件保留。可手动复制选中歌曲，或自动复制单独添加及工作台新导入的音乐和同名 LRC。整目录扫描不会触发自动复制。已有相同内容会复用，不同内容按序编号，已有歌词保留。云端上传由本机同步客户端负责。
- 主窗口左栏可新建歌单、切换曲库和播放队列。底部播放栏支持拖动进度和音量、静音与切换歌词。歌单工作台左侧支持填入示例，右侧可编辑匹配结果、指定本地文件和生成歌单。
- 点击关闭会留在托盘。ToolHub 和命令行支持 `--show`、`--tray`、`--playpause`、`--next`、`--quit`。退出后在系统设置中卸载或运行 `windows\uninstall.ps1`，曲库、设置、可选工具和歌曲会保留。

Windows 版使用 WinForms、系统 MediaPlayer 和独立的 `%LOCALAPPDATA%\SwiftTune\library.json`。扫描添加新文件，保留断开设备上的曲目引用。与下方 macOS 版相比，尚无 GPT 解析、在线歌词与封面补全、多源音质搜索、A/B 替换和短链解析。匹配采用规范化歌名及歌手，元数据缺失时按文件名解析。

`tools.ps1` 从发行页获取 [FFmpeg Essentials](https://github.com/GyanD/codexffmpeg/releases) 和 [yt-dlp](https://github.com/yt-dlp/yt-dlp/releases)，与脚本内固定的 winget 清单 SHA256 比对后放到 `%LOCALAPPDATA%\SwiftTune\Tools`。程序优先使用此目录，之后查找 PATH。脚本不改变系统 PATH，也不会替换不同版本的现有二进制。可选工具受各自许可证约束，未包含在仓库中。

`-Test` 使用临时目录和合成静音 WAV 验证实际解码播放、曲库、时间轴与分 P、歌词、同步冲突及窗体。存在应用专用工具时也会检查 yt-dlp 版本，用 FFmpeg 切片为 AAC 并实际解码。不访问网络媒体或个人曲库。

## macOS

A native macOS 14+ personal music player and Bilibili compilation workbench. SwiftUI, AppKit, AVFoundation, MediaPlayer, Foundation, Security and native Darwin file operations; no package dependencies.

## Run and build

```sh
brew install yt-dlp ffmpeg
swift test
bash scripts/build_app.sh
open dist/SwiftTune.app
```

The build script treats compiler warnings as errors, generates a native waveform icon and `.icns`, assembles `dist/SwiftTune.app`, and verifies its signature. The signer uses the certificate fingerprint in `MAC_TOOLS_SIGN_IDENTITY` or the ToolHub preference `SigningIdentitySHA1`. Without a pin, it looks for the installed app’s signing identity or a single usable Apple development or distribution identity. A failed signing check stops the build. Keep the private key in Keychain. This local build is not notarized.

## Use

1. Add music folders with **⌘O** or Settings. Scans recurse through FLAC, M4A, MP3, WAV, ALAC, AAC and AIFF files. Existing audio files are indexed in place. The optional Nutstore shortcut is offered only when that folder exists and the library is empty.
2. Open **B 站歌单解析** with **⌘I**. Paste a BV identifier, Bilibili URL, b23.tv link, or choose plain text. Numbered lists, chapters, multi-part videos, timestamp ranges and description tracklists work without an API key. Supplementary comments can be pasted before analysis.
3. Review and edit titles, artists and timestamps. Matching handles Chinese script variants, version annotations and artist aliases; equivalent lossless copies rank first. Drag a local file onto any import row to associate it.
4. Choose **切分并补齐缺失**. Timestamped rows reuse one cached public source download. Untimed songs require an explicitly previewed and confirmed Bilibili source through the row's search button. No silent whole-compilation download is assigned to an untimed song.
5. **生成歌单并播放** links available local songs in the extracted order. Finished downloads are read back through the metadata reader and linked automatically. Failed rows can be retried from the workbench; cancel all active work from the task queue.
6. Double-click library songs to play. Right-click for play-next, enqueue, playlist membership, lyrics/artwork enrichment and Finder actions. Queue rows can be moved, removed or cleared in the inspector.

Space toggles playback outside text editing; **⌘← / ⌘→** change tracks; **⌘L** toggles lyrics; **⌘F** focuses library search. Lyrics prefer sidecars, then embedded text, then app cache. LRCLIB/iTunes requests are on demand. Exporting lyrics writes a sidecar only when requested. Metadata edits stay in the library database; original file tags are preserved.

For GPT, click **配置 GPT Key** in the workbench input card, or open Settings → **AI 解析**. Both use the same editor for Base URL, model and a hidden API Key with a show/hide button. **保存并启用** / **保存密钥** trims the key, saves it to Keychain and automatically enables AI. **测试连接** tests the draft without saving it: it first requests the [model list](https://developers.openai.com/api/reference/resources/models/methods/list), then uses a one-token chat probe only when needed by a proxy or a restricted key. Clearing the saved key returns to local parsing. Connection errors never display the key or raw server diagnostics.

Optional **坚果云自动同步** is off by default. Configure it in Settings → **曲库与存储**, or toggle **自动同步到坚果云** in the workbench before adding music. An empty target detects `~/Nutstore Files/音乐`; the workbench offers a folder picker if the default does not exist. Choose a local directory managed by the Nutstore client, which performs the actual cloud upload.

New downloads/slices, workbench attachments, audio-file imports/drops and newly added playlist members can copy automatically. Bulk folder scans never trigger copying existing music. The library header's `+` imports individual files; library and playlist views also accept audio-file drops. Right-click a song or use its inspector for **同步到坚果云** even when automatic sync is disabled.

Copies use flat `歌手-歌名.ext` names by default; **按歌单分目录存放** uses the playlist name or album. Same-name identical content is skipped, different content receives `(2)`, `(3)`, etc., and existing `.lrc` files are preserved. Audio and sidecar copies publish from hidden staging files through macOS exclusive atomic renaming, including protection against concurrent writers. Known copies are saved as optional links on the original library track, so rescanning the sync root keeps one entry and retains playlist/queue references. A missing original can fall back to a known copy on rescan. Sync runs in a serial background worker; errors leave the added song and original file intact and appear as non-fatal messages. Older settings and library JSON remain readable.

For a single song, right-click **查找更高品质版本…**, or use its inspector button. YouTube, Internet Archive Audio/Live Music (FLAC/WAV), SoundCloud and optional Bilibili searches run concurrently with independent 15-second deadlines. Source chips filter results. A blocked source only adds a quiet status pill; for example, Bilibili HTTP 412 does not discard YouTube matches. Queries start with the clean artist/title and rotate through official audio, FLAC, live and 纯享 variants. After filtering unrelated results, **音质优先** lists lossless sources first, then lossy sources by descending audio bitrate. Sample rate breaks equal bitrate ties. Unknown quality remains visible below the known options. **匹配度优先** prioritizes artist/title relevance and duration instead. The same ordering applies across batches as platform estimates arrive and preview measurements replace them. Switching order keeps the current selection and never downloads or replaces a track. Duration differences over 30 seconds are flagged.

After search, SwiftTune requests missing audio metadata for visible YouTube, SoundCloud and Bilibili results in the background. Up to three metadata-only yt-dlp requests run concurrently using the same format selector as the preview. The list stays interactive. Rates marked **约** come from the platform or an audio-only size estimate. **重试探测** retries a failed lookup. **实测** is reserved for the file checked during preview. Closing the sheet cancels outstanding requests.

Paste any public HTTP/HTTPS audio or video URL, or a BV identifier, into the same field to inspect that exact source. Media-file links are checked with HEAD and downloaded through URLSession in their original container; supported public video/music pages use yt-dlp. Archive metadata exposes publicly downloadable FLAC/WAV files, excludes private/restricted items and known lossy derivatives, and lets a pasted album link list its lossless files. **导入本地文件对比…** also accepts files from mounted NAS volumes. No browser cookie import, login, DRM bypass or VIP access is used.

The A/B player pauses and suppresses main playback, keeps the listening position when switching, and has its own timeline. Actual probed quality produces a clear **升级（无损）**, **品质提升**, **同级 / 不同版本**, or **码率较低（仅换版本）** verdict. Bitrates across codecs are compared conservatively; a video claiming “Hi-Res” is not evidence of a lossless source, and similar-tier AAC/Opus can be useful alternate versions of a high-bitrate MP3.

**确认替换** preserves the song ID, playlist/queue links, tags, artwork and sidecar lyrics. AAC, MP3 and Opus retain their compressed audio packets; the single-track upgrade ignores a FLAC output preference for lossy candidates. FLAC output is used for actual lossless codecs. Ogg Opus keeps its original stream and cover comment. Where AVAudioPlayer cannot open Ogg Opus directly, Core Audio creates a disposable PCM playback cache; audition may similarly use a temporary ALAC cache while all quality labels describe the original source. These caches never become replacement library files. Old audio goes to macOS Trash; an unavailable Trash rolls the transaction back. Other existing files receive no overwrite. Optional Nutstore sync runs after replacement; sync failures do not undo an upgrade. Closing the sheet cancels work and removes owned previews, and quitting cleans current native playback caches.

## Architecture

| Layer | Responsibility |
| --- | --- |
| `SwiftTuneCore` models and `JSONStore` | Versioned Codable documents, atomic writes, folder bookmarks, playlists and import history |
| `LibraryScanner` / `AudioMetadataReader` | Recursive multi-root scan, unchanged-file reuse, AVFoundation metadata and native FLAC metadata/artwork parsing |
| `FLACMetadataParser` | Bounded STREAMINFO, VORBIS_COMMENT and PICTURE parsing, byte-wise safe reads; no per-file external process |
| `TrackMatcher` / `TracklistParser` | ICU Traditional–Simplified normalization, aliases, fuzzy scoring, deterministic timeline parsing and context inference |
| `BilibiliService` / `AITracklistClient` | Public web API and yt-dlp metadata fallback; optional OpenAI-compatible strict JSON extraction; deterministic timestamps retained |
| `AudioAcquisition` / `DownloadManager` | Shared source cache, 1–3 workers, live progress, direct argument-vector processes, cancellation and atomic completed-file placement |
| `NutstoreSyncService` / background sync worker | Optional local folder copying, byte comparison, conflict numbering, sidecar preservation, exclusive atomic publication and persistent copy links |
| `LyricsService` / `MetadataEnricher` | Sidecar/embedded/cached LRC, LRCLIB matching, conservative iTunes metadata and 600-pixel artwork matching; CN first, HK/US fallback |
| `PlaybackQueue` / `AudioPlayerEngine` | Testable queue and modes; native AVAudioPlayer decoding, 10 Hz timing, seek/rate/volume, Now Playing and media commands |
| `PublicAudioSearch` / `ArchiveAudioSearch` / `QualityUpgradeService` | Independent source deadlines and statuses, URL/Archive parsing, relevance filtering, lossless/quality comparison, source-preserving previews |
| `QualityReplacement` / `AuditionPlayer` / `NativeAudioPreparation` | Isolated A/B, native Opus decode cache, packet-preserving replacement, exclusive atomic publication/swap, Trash rollback and stable identity |
| `SwiftTune` | NavigationSplitView, import workbench, library/category/playlist views, inspector, floating transport and Settings |

Default app data: `~/Library/Application Support/SwiftTune/` with `library.json`, `folders.json`, `playlists.json`, `imports.json`, `settings.json`, and `Artwork/`, `Lyrics/`, `SessionCache/`. Every JSON document has `schemaVersion: 1`. Unreadable/unsupported documents are reported and preserved. AI keys are stored only in macOS Keychain, outside these documents.

Default output: `~/Music/SwiftTune/<safe playlist>/<index> <artist> - <title>.m4a`. FLAC output is optional; transcoding a lossy public source into FLAC does not recover missing audio information. Output staging stays in the destination folder so the final move is atomic. Existing names receive unique suffixes instead of overwriting audio.

`SWIFTTUNE_DATA_DIR` redirects app state for isolated verification. Tests use temporary synthetic audio and metadata; personal music and credentials are never fixtures. No real API key is required by the test suite.

## Verification

The XCTest suite covers synthetic and malformed FLAC blocks; real generated FLAC decoding/playback; real AAC/FLAC slices with cover art and metadata; ALAC recognition; recursive scans and stable identity; chapters/pages/text and year inference; matching; LRC; queue/shuffle/repeat/seek; filename safety; atomic schema handling; process cancellation; and actual Homebrew binary discovery.

```sh
swift test -Xswiftc -warnings-as-errors
codesign --verify --deep --strict --verbose=2 dist/SwiftTune.app
```

Tests expect `yt-dlp` and `ffmpeg` in `/opt/homebrew/bin` on the acceptance Mac. They generate 2-second sine waves in temporary directories and remove them afterward. No internet request or copyrighted media download is part of automated tests. The runtime public services can rate-limit or remove videos; the workbench retains editable results and exposes failures. Optional AI requests require a user-provided endpoint and key. A local signature is for acceptance on this Mac, not public Gatekeeper distribution.

Integration contracts: [yt-dlp](https://github.com/yt-dlp/yt-dlp), [FFmpeg](https://ffmpeg.org/ffmpeg.html), [Internet Archive metadata API](https://archive.org/developers/md-read.html), [FLAC specification](https://xiph.org/flac/format.html), [LRCLIB](https://lrclib.net/docs), [iTunes Search API](https://performance-partners.apple.com/search-api), [OpenAI-compatible chat completion schema](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create).
