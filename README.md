# Easy Video Downloader

Easy Video Downloader is a simple app for [yt-dlp](https://github.com/yt-dlp/yt-dlp) and [FFmpeg](https://ffmpeg.org/), with a native SwiftUI app for macOS and a PowerShell app for Windows. It downloads online videos without any commands to learn or type.

Paste a video link, pick a quality, and select **Download**. The app installs the tools it needs, keeps them up to date, and uses FFmpeg to combine separate video and audio when necessary. Windows includes both a window and a terminal version; macOS has a native window app.

> Only download media that you have permission to save. You are responsible for following the website's terms and applicable law.

## Features

> Feature scope: the list below describes the Windows app (window features are noted in the sections below; the terminal version is a subset). The macOS SwiftUI app currently focuses on single-video downloads, quality presets, exact formats and three proxy modes — see [macOS native app](#macos-native-app).

- A normal window: paste a link, see the video, choose a quality, download
- Simple choices such as **1080p MP4** and **Audio only (MP3)**, with exact formats for those who want them
- Playlists, channels and several links at once, in a download queue
- Subtitles, inside the video or as a separate file
- Title, artist and cover picture added to the file
- Only a part of a video, if that is all you need
- MP3, M4A, Opus, FLAC and WAV audio
- Optional sign-in for videos that need your account, such as membership videos: directly for Bilibili, or through Firefox or a cookies file for YouTube and other sites
- Bilibili danmaku (scrolling comments), saved so that video players can show them
- Progress, speed and time left, with Cancel and Retry for each download
- Keeps yt-dlp, Deno and FFmpeg up to date automatically
- Available in English, Simplified Chinese, Spanish, Russian and French
- Works with HTTP and SOCKS5 proxies

- Guided first-run setup
- Uses an existing yt-dlp and FFmpeg installation, or installs both automatically
- Installs Deno, the JavaScript runtime yt-dlp needs to read YouTube fully
- Downloads the latest stable Windows releases during automatic setup
- Checks downloaded tools against their published SHA-256 checksums to catch incomplete or corrupted downloads
- Detects the formats available for each video
- Shows format ID, resolution, frame rate, container, video codec, audio codec, and estimated size
- Includes **Best video + best audio** and **Best single file** choices
- Automatically adds the best audio when a video-only format is selected
- Uses FFmpeg to merge separate streams
- Remembers tool locations and the preferred download folder
- Updates yt-dlp from inside the app with a single key
- Requires no Python or Node.js installation and does not modify the Windows `PATH`

## Requirements (Windows)

For macOS requirements and setup, see [macOS native app](#macos-native-app).

- Windows 10 or Windows 11, 64-bit
- Windows PowerShell 5.1 or newer
- An internet connection
- Permission to download the selected media

If you use automatic setup, keep at least 700 MB of disk space free during installation. The exact download and installed sizes vary between releases.

## Installation

The app is portable: there is no traditional Windows installer and no system-wide configuration is required.

### Option 1: Download the project as a ZIP

1. Open the [project repository](https://github.com/chester713/easy-video-downloader-windows).
2. Select **Code**, then **Download ZIP**.
3. Extract the ZIP to a permanent folder, such as `C:\Tools\EasyVideoDownloader`.
4. Open the extracted folder.
5. Double-click **Start Easy Video Downloader.cmd**.

Do not run the launcher from inside the ZIP preview. Extract all files first so the launcher can find `EasyVideoDownloader.ps1` beside it.

### Option 2: Clone with Git

```powershell
git clone https://github.com/chester713/easy-video-downloader-windows.git
cd easy-video-downloader-windows
```

Note: the repository URL above is the current upstream address. If the maintainer renames the GitHub repository to `easy-video-downloader`, GitHub redirects the old URL automatically.

Then double-click **Start Easy Video Downloader.cmd**, or start the terminal version from PowerShell:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\EasyVideoDownloader.ps1
```

## Using the app

1. Double-click **Start Easy Video Downloader.cmd**. A console window may flash briefly.
2. The first time, select **Install automatically**, or **I already have them...** to choose the folder that contains your own copies of yt-dlp, FFmpeg and Deno.
3. Copy a video link and select **Paste**, or type the link and select **Find video**.
4. Choose a quality. MP4 plays almost anywhere. **Best quality** can be sharper, but may produce an MKV or WebM file.
5. Select **Download**. The video moves to the **Downloads** list, and you can look up the next one right away. When it finishes, **Show in folder** opens the file's location.

Downloads run one after another. A cancelled download leaves a `.part` file; select **Retry** to continue it. The list is not kept when you close the app.

Where a video comes in several sizes, the file name includes the size, so two qualities of the same video do not overwrite each other.

### Playlists and several links

- **A playlist or channel link** lists its videos, up to 500 (for a channel, up to 500 in total). Clear the ones you do not want, then select **Download selected**.
- **A video opened from a playlist** shows only that video. Select **Show the whole playlist** to list the rest.
- **Several links** can be pasted together, separated by spaces or on separate lines. If one of them is a playlist, only its first video is downloaded.

### More options

- **Subtitles** lists the languages a video offers. Those marked *automatic* are created by the site and can contain mistakes. For playlists, choose a language; videos without it are saved without subtitles.
- **Save subtitles** puts them inside the video, where the player can turn them on, or in a separate `.srt` file.
- **Add title, artist and cover picture** is on by default. With **Best quality**, this and subtitles inside the video produce an MKV file, because WebM cannot hold them. WAV files cannot hold a cover, and exact formats get only the title and artist.
- **Save danmaku** appears for Bilibili videos. The scrolling comments are saved next to the video in a `.danmaku.ass` file. Many players, such as VLC, mpv and PotPlayer, can load it as a subtitle. Very crowded moments leave some comments out, and special animated comments are not included.
- **Only download a part** takes times such as `1:30` and `1:02:03`. Leave one empty for the beginning or the end. The part may start a few seconds early.

### Account sign-in

Some videos need an account: age-restricted, members-only or private ones you have access to. Bilibili also offers its higher qualities only to signed-in users, and some only to paying members.

**Bilibili:** open **Account sign-in** and select **Sign in**. A Microsoft Edge (or Google Chrome) window opens with Bilibili's own sign-in page. Sign in there as usual, or scan the QR code with the Bilibili app; the window closes by itself when you are done. You need to do this once, even if you are already signed in to Bilibili in your usual browser, because browsers do not share their sign-ins with other programs.

- The app never sees your password. It keeps only the cookies of that site, encrypted by Windows for your user account, in `%LOCALAPPDATA%\EasyVideoDownloader`.
- The window uses a temporary profile. It looks plain, without your bookmarks and saved logins, and your normal browser is not affected.
- **Sign out** deletes the saved cookies from this computer. To end the session on the site as well, use the site's own list of signed-in devices.
- Your account must have access to the video. Signing in does not unlock memberships you do not have.

**YouTube and other sites:** Google does not allow signing in through a window that an app opens, so choose one of these under **Use my account from**:

- **Firefox:** sign in to the site in Firefox first. Firefox does not have to be your default browser.
- **Cookies file:** a `cookies.txt` file in Netscape format, exported from your browser. The app works with a temporary copy, which it deletes afterwards. Treat this file like a password, because anyone who has it can use your account.

Your everyday Chrome and Edge protect their cookies on Windows, so the app cannot reuse them. Sign-in is off by default. It gives yt-dlp access to your signed-in sessions, and sites may restrict accounts that download a lot, so turn it on only when you need it. DRM-protected video, such as Netflix, does not work even with an account.

### Languages

The window starts in your Windows language if it is available, and in English otherwise. Use the list at the top right to change it; the app remembers your choice.

Error messages that come from yt-dlp or a website stay in English. The terminal version is in English only.

All translations are in `EasyVideoDownloader.Languages.json`. To correct one, edit the text on the right of the colon and keep placeholders such as `{0}`. To add a language, copy a whole language block, change its code and name, translate its texts, and add the code to the list in `Invoke-LanguageSelfTest`. The [developer check](#developer-check) reports missing texts.

### Network settings and proxies

Most people can leave this alone. A VPN or a proxy set in Windows normally works without changes. Open **Network settings** at the bottom of the window if you need something else:

| Connection | What it does |
| --- | --- |
| Use Windows settings | Follows the proxy set in Windows, if there is one |
| Use this proxy | Connects to your own proxy app at the type, address and port you enter, for example HTTP, `127.0.0.1`, `7890` |
| No proxy | Connects directly, even if Windows has a proxy |

The proxy app must already be running; this app only connects to it. **Test connection** checks the address and port, and whether YouTube can be reached. The settings affect only this app.

With SOCKS5, Windows cannot fetch everything through the proxy: installing tools and updating Deno and FFmpeg follow the Windows settings instead, preview pictures are not shown, and streams that FFmpeg has to fetch itself may fail. Choose HTTP if your proxy app offers it. Proxies that need a user name and password are not supported, and yt-dlp does not read automatic proxy scripts (PAC). The terminal version follows the Windows settings.

### Automatic updates

Once a day, when it starts, the app checks for new versions of its tools and installs them in the background. Clear **Update tools automatically** to turn this off, or select **Check now** at any time.

| Tool | How it is updated |
| --- | --- |
| yt-dlp | yt-dlp's own updater |
| Deno | The official Deno release, checked against its published checksum |
| FFmpeg | The same Gyan essentials build that automatic setup installs, checked against its published checksum |

If a new version of Deno or FFmpeg does not start, the old one is put back. Updates also apply to your own copies of yt-dlp and Deno if the app uses them. A different FFmpeg build, such as a full or nightly one, is left unchanged, and so are tools installed with Scoop, WinGet or Chocolatey.

The app itself is not updated automatically; see [Update this project](#update-this-project).

## macOS native app

The macOS version is a native SwiftUI app written in Swift. It calls `yt-dlp`, `FFmpeg` and `Deno` directly and does not require PowerShell, Python or Node.js. Its interface is currently in Simplified Chinese.

### Requirements (macOS)

- macOS 13 (Ventura) or newer, on either Apple Silicon or Intel Macs (the script produces a universal `x86_64 + arm64` binary by default)
- **Full Xcode** (free from the App Store) to build from source. Xcode Command Line Tools **alone is not enough**: CLT does not ship the SwiftUI macro plugins (`SwiftUIMacros`) needed by `@State`. `build-app.sh` checks this before building and stops with instructions if a macro plugin is missing.
- A **paid Apple Developer account is NOT required**: local builds are ad-hoc signed and run on the Mac that built them. An internet connection is needed on first run so the app can fetch any missing tools.

Before building, make sure the toolchain points to full Xcode (adjust the path if Xcode is installed under another name, e.g. `/Volumes/.../Xcode.app` or `Xcode-27.app`):

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -license accept
```

If you do not want to change the system-wide `xcode-select`, prefix build commands with `DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer`.

### Build and open on macOS

```bash
cd macos
./scripts/build-app.sh release
open "build/Easy Video Downloader.app"
```

By default the script builds a universal binary with both `arm64` and `x86_64` slices and verifies both with `lipo`. Set `EVD_ARCHES=native` to build only for the current Mac's architecture. Set `EVD_APP_OUTPUT_PATH=/path/to/App.app` to write the bundle somewhere other than `macos/build/`.

To install it into Applications so it appears in Launchpad (quit the app first if it is already running):

```bash
rm -rf "/Applications/Easy Video Downloader.app"
ditto "build/Easy Video Downloader.app" "/Applications/Easy Video Downloader.app"
open "/Applications/Easy Video Downloader.app"
```

### Gatekeeper, signing, and moving a build to another Mac

There is no Developer ID signature or Apple notarization on builds made without a paid developer account:

- **Recommended — build on each Mac that will run it.** A locally built `.app` has no `com.apple.quarantine` attribute and opens directly from `/Applications` and Launchpad. Each Mac needs full Xcode, but no paid developer account and no Gatekeeper workaround.
- **Copying a prebuilt `.app` to another Mac (AirDrop, download, USB drive).** Files transferred from another Mac or the internet carry quarantine, and Gatekeeper rejects ad-hoc signed apps (`spctl` reports `rejected`; macOS may report the app is damaged or cannot be opened). For a copy you built yourself or otherwise trust, remove quarantine after placing it in `/Applications`:

  ```bash
  xattr -dr com.apple.quarantine "/Applications/Easy Video Downloader.app"
  open "/Applications/Easy Video Downloader.app"
  ```

  Alternatively, on macOS 15 or newer try **System Settings → Privacy & Security → Open Anyway** after the first blocked launch. Only bypass Gatekeeper for builds whose source you trust. Prebuilt ad-hoc archives are not published by this repository; building from source is the supported distribution path.

### How macOS tool setup and updates work

On launch the app looks for `yt-dlp`, `ffmpeg`/`ffprobe` and `deno` in its own tools folder and in standard locations such as `/opt/homebrew/bin`, `/usr/local/bin` and `PATH`. Saved paths are checked on startup.

Tools installed by the app live in `~/Library/Application Support/EasyVideoDownloader/tools`:

- `yt-dlp_macos` (universal `x86_64` + `arm64`) from the official `yt-dlp` release, checked against `SHA2-256SUMS`.
- Deno for the Mac's CPU architecture (`aarch64-apple-darwin` or `x86_64-apple-darwin`), checked against its published `.sha256sum`.
- Only if no usable FFmpeg pair is found: low-dependency static `ffmpeg` and `ffprobe` (`.gz` archives) from [`eugeneware/ffmpeg-static`](https://github.com/eugeneware/ffmpeg-static/releases), checked against the SHA-256 digests published by GitHub Releases (with pinned, verified hashes as a fallback if the GitHub API is rate-limited). These builds require only macOS 12.0 on Apple Silicon and 10.13 on Intel, and are verified to include the `libmp3lame` MP3 encoder before installation.

FFmpeg is treated as a pair with `ffprobe`: an existing installation counts as ready only when `ffmpeg` runs with `libmp3lame` **and** a working `ffprobe` sits in the same folder (the folder passed to `yt-dlp --ffmpeg-location`). If an external FFmpeg is incomplete, lacks `libmp3lame`, or its `ffprobe` lives elsewhere, the app falls back to its own pair in `tools/` and leaves external files untouched.

Every downloaded binary passes its SHA-256 check and smoke tests before replacing anything. Replacements are copied and verified under a temporary staging name **inside the destination folder**, then moved into place with an atomic `rename`, with a temporary `.old` copy of the previous file. Each `.old` backup itself is first written to a hidden `.old.tmp-<UUID>` sibling file and **atomically `rename`d into `.old`**, so a crash mid-backup can never leave a partial `.old` that recovery would restore over an intact target; leftover `.old.tmp-*` files older than 10 minutes are cleaned at startup. A failed verification leaves the old binary untouched. FFmpeg and `ffprobe` swaps are guarded by a `.ffmpeg-pair-transaction` marker written before `.old` backups and removed **before** backup cleanup on commit: if a crash/power loss happens mid-swap, startup recovery sees the marker and restores both complete `.old` backups (or leaves intact original targets when their `.old` was never completed, or removes partial targets from a fresh install), so `ffmpeg` and `ffprobe` never end up at mixed versions. For single tools, startup recovery restores `.old` when the target is missing and removes stale `.old` backups. Updates never overwrite user-managed installations:

- Only tools inside the app's own `tools` folder are auto-updated. Homebrew, MacPorts and manually installed tools are reused and skipped by updates.
- Symlinks pointing outside the app tools folder are treated as external tools.
- Updates run only when no download, metadata lookup or setup task is active. Check **自动更新工具** to control the daily check, or select **检查更新** at any time.

### Using and configuring the macOS app

1. Paste an `http://` or `https://` link and select **获取视频** (or press `⌘R`), or select **粘贴** to paste and look up in one step.
2. Pick a quality preset or expand **选择精确格式（高级）** to choose an exact stream. A selected exact format overrides the dropdown; select **改用上方清晰度** to switch back.
3. Choose the save folder (defaults to `~/Downloads`) and select **下载**.
4. During a download, **取消** (or `⌘.`) stops the child-process tree and leaves `.part` files so downloading the same video again can continue where it stopped.
5. When a download finishes, select **在 Finder 中显示** to reveal the file.

**网络设置** (Network settings) offers three proxy modes:

- **跟随系统代理（推荐）** (follow system proxy — default on new installs): resolves the macOS system proxy settings **for the target URL**, honoring fixed HTTP/HTTPS/SOCKS proxies, the system bypass/exceptions list, and PAC auto-configuration scripts. PAC scripts are fetched with an 8-second timeout and cached for 5 minutes (`file://` scripts read directly). PAC evaluation uses macOS CFNetwork with a **real 5-second caller timeout**: callers return at ~5s even if a PAC script loops (unlike task groups that wait for child tasks), and the blocking native `CFNetworkCopyProxiesForAutoConfigurationScript` call runs on **GCD worker threads (`DispatchQueue.global`) via `withCheckedContinuation`, never blocking Swift cooperative thread pool threads**, so cooperative-pool starvation cannot delay the timeout timer either. Identical in-flight evaluations are coalesced, native evaluations are bounded per script (each distinct PAC script has its own semaphore allowing 1 running native evaluation at a time, with a 0.5s grace for concurrent same-script lookups before falling back), so a permanently non-terminating PAC script occupies at most 1 GCD thread and never starves or blocks evaluation of other scripts (subsequent same-script lookups fall back while it is stuck, and cached fallbacks are kept for 30s); resolved routes are cached per URL for 60s and timeout/failure results for 30s, and unreachable/slow PAC falls back to fixed system proxies if any. Each lookup produces **one unified route per target URL**: when an HTTP(S) proxy is selected, `yt-dlp` receives `--proxy <url>` and subprocess env sets `http_proxy`/`https_proxy` (and `HTTP_PROXY`/`HTTPS_PROXY`) to that **same URL**, so yt-dlp's external FFmpeg downloader overwriting `http_proxy` with `--proxy` cannot make FFmpeg diverge. When the route for a URL is direct, `yt-dlp` gets `--proxy ""` and proxy env vars are cleared; when only SOCKS is resolved, `yt-dlp` uses `--proxy socks5://...` and `ALL_PROXY` without setting mismatched `http_proxy`. `URLSession` calls (tool downloads, update checks, thumbnails) use macOS system proxying directly (including PAC).
- **手动指定代理** (manual proxy): uses the URL you enter (for example `http://127.0.0.1:8080` or `socks5://127.0.0.1:1080`; supports `http`, `https`, `socks5`, `socks5h`, `socks4`) for tool downloads, updates, thumbnails, and `yt-dlp` (`--proxy`), plus HTTP proxy environment variables for `FFmpeg` when an HTTP(S) proxy URL is given. Port must be `1–65535`; omitted port defaults to `8080` for HTTP(S) and `1080` for SOCKS schemes. If an invalid manual URL is present in `settings.json` (for example hand-edited or left from an older build), operations fail closed with an explicit proxy-configuration error (and low-level helpers point to unreachable `127.0.0.1:9`) instead of silently falling back to system proxy or direct. Use this when a proxy app listens on a local port without enabling the macOS system proxy. With a SOCKS-only proxy, `yt-dlp` uses SOCKS (`--proxy` and `ALL_PROXY`); FFmpeg itself does not support SOCKS proxies for direct stream pulls (such as some HLS streams), so prefer the proxy app's HTTP/mixed port if you need those.
- **不使用代理（直连）** (direct connection): bypasses both macOS system proxies and shell proxy environment variables (`--proxy ""`, `connectionProxyDictionary = [:]` and `NO_PROXY=*`).

Settings are stored in `~/Library/Application Support/EasyVideoDownloader/settings.json` and `gui-settings.json`. Set `EASY_VIDEO_DOWNLOADER_HOME` to override the storage folder (useful for isolated testing).

macOS limitations:

- Browser-cookie/account sign-in workflows (such as the Windows app's Bilibili sign-in or Firefox/cookies-file sign-in) and DRM-protected media are not supported on macOS.
- Live streams that are still running are declined with a notice. Playlist links show a notice and use only the first video.
- Lookup, download and setup tasks share one activity slot at a time.

### Developer checks on macOS

```bash
cd macos
swift test
```

Offline `swift test` also runs the external-tool update-protection check against fake external binaries in a temp folder (no Homebrew or network needed). Opt-in integration tests provision their own tools in per-test isolated temporary folders (never read or modify your real `~/Library/Application Support/EasyVideoDownloader` settings or tools), and `testSystemProxyPropagatesToFFmpegPull` only skips when macOS system proxying is off on the host. In that test a clean-environment no-proxy FFmpeg pull is run as a logged negative control: on networks where direct internet is blocked it fails/times out while the `.system` proxy pull succeeds, while on open networks it may also exit 0.

```bash
# EVD_TEST_PROXY is optional; pass it on networks where GitHub release downloads need a proxy
EVD_RUN_INTEGRATION=1 EVD_TEST_PROXY=http://127.0.0.1:7897 swift test --filter IntegrationTests

# Offscreen SwiftUI rendering + ViewModel end-to-end check (writes PNGs into EVD_UI_SNAPSHOT_DIR)
EVD_UI_SNAPSHOT_DIR=/tmp/evd-ui-snapshots EVD_TEST_PROXY=http://127.0.0.1:7897 swift test --filter UISnapshotTests
```

## Terminal version: first-run setup

The rest of this guide covers **Start Easy Video Downloader (Terminal).cmd**, which offers the same downloads through a text menu. Both versions share the same tools and download folder.

The terminal app offers two setup methods the first time it starts.

### Use tools that are already installed

Choose option `1`, then paste the directory containing `yt-dlp.exe` and `ffmpeg.exe`. The app checks the selected directory and its subdirectories, including common `bin` folders.

If the two programs are stored in different locations, the app asks for the missing program separately. Both executables are tested before their locations are saved.

The app also looks for `deno.exe` (version 2.3.0 or newer) in the same folder, beside `yt-dlp.exe`, in neighbouring folders whose name starts with `deno` (such as `C:\Tools\deno` next to `C:\Tools\yt-dlp`), and on the Windows `PATH`. If none is found, it offers to download Deno into `%LOCALAPPDATA%\EasyVideoDownloader\tools`. See [JavaScript runtime](#javascript-runtime) below.

### Install the tools automatically

Choose option `2`, then press Enter to accept the suggested installation directory or paste another directory.

The app downloads:

- the latest stable `yt-dlp.exe` from the official yt-dlp GitHub release;
- the latest stable FFmpeg essentials build for Windows from Gyan's builds, which are linked from the FFmpeg website;
- the latest stable `deno.exe` from the official Deno GitHub release.

Each download is checked against its published SHA-256 checksum before anything is installed. This catches incomplete or corrupted downloads. The FFmpeg checksum is published on the same site as the archive, so it confirms the file arrived intact rather than proving who built it. `yt-dlp.exe`, `ffmpeg.exe`, `ffprobe.exe`, and `deno.exe` are placed together in the selected directory. Temporary installation files are removed afterward.

Finally, select where completed videos should be saved. Press Enter to use your Windows `Downloads` folder, including when it has been moved to another drive. The app remembers this folder and does not ask again; enter `F` at the video URL prompt to change it.

### JavaScript runtime

YouTube now requires yt-dlp to run some JavaScript before it can list every format. yt-dlp does this with an external JavaScript runtime, and the one it recommends is [Deno](https://deno.com/). Without it, yt-dlp shows this warning and some formats may be missing or fail to download:

```text
WARNING: No supported JavaScript runtime could be found. YouTube extraction without a JS runtime has been deprecated, and some formats may be missing.
```

Automatic setup installs Deno for you. If you use existing tools, or set the app up with an older version, the app offers to install Deno when it starts. You can decline and continue, and you will be asked again on the next start.

## How to use the terminal version

1. Start **Start Easy Video Downloader (Terminal).cmd**.
2. Paste the complete `http://` or `https://` address of a video.
3. Wait while yt-dlp reads the video information and available formats.
4. Review the displayed format table.
5. Enter the number of the desired format.
6. Wait for the download and any required FFmpeg merge to finish.
7. Choose whether to download another video.

The downloaded filename follows this pattern:

```text
Video title [video-id].extension
```

The title is shortened when necessary to remain safe for Windows filenames.

### Format choices

The first two choices are always convenience options:

| Choice | Behaviour |
| --- | --- |
| Best video + best audio | Downloads the best video-only and audio-only streams and merges them. If separate streams are unavailable, it falls back to the best combined format. |
| Best single file | Downloads the best source that already contains both video and audio. This can be more convenient but may offer a lower maximum resolution. |

The remaining rows represent formats reported by the website:

- **Video+Audio** downloads that exact combined format.
- **Video only** downloads the selected video format, adds the best available audio, and merges them.
- **Audio only** downloads that exact audio format.
- **Unknown** means the website did not say which codecs the format uses. It is downloaded exactly as offered and may or may not include audio.

A `?` in a codec column means the website did not report that codec.

A `?` in the Size column means that the website did not provide a reliable size in advance. The actual download can therefore be larger or smaller.

### Controls

| Input | Location | Action |
| --- | --- | --- |
| `F` | Video URL prompt | Change the download folder |
| `U` | Video URL prompt | Update yt-dlp |
| `S` | Video URL prompt | Run setup again to change or refresh the tool installation and download folder |
| `Q` | Video URL prompt | Close the app |
| `C` | Format selection prompt | Cancel the current video and return to the URL prompt |

## Saved settings

The selected paths are stored in:

```text
%LOCALAPPDATA%\EasyVideoDownloader\settings.json
```

The file contains only local program and download-directory paths. It does not contain passwords, browser cookies, or website credentials. If you use a cookies file, the window remembers where it is, not what is in it.

If a saved executable is moved or removed, the app detects the problem and starts setup again.

The window keeps its language, its network, sign-in and download options, its automatic-update choice and the time of the last check in `gui-settings.json` in the same folder.

## Updating

The window updates its tools by itself. These steps are for the terminal version.

### Update yt-dlp

Websites change often, so yt-dlp needs regular updates. Enter `U` at the video URL prompt to update it with yt-dlp's built-in updater. If yt-dlp was installed with a package manager, update it there instead.

### Update all tools

To refresh FFmpeg and Deno as well, enter `S` at the video URL prompt, choose automatic setup, and select the existing tools directory. The downloaded files are checked against their published checksums before replacing the older copies.

### Update this project

If the project was cloned with Git, run:

```powershell
git pull
```

If it was downloaded as a ZIP, download and extract the newest ZIP from GitHub. Keep the existing `%LOCALAPPDATA%\EasyVideoDownloader\settings.json` file if you want the app to continue using the saved paths.

## Troubleshooting

### The window closes immediately

Start the app from PowerShell so the full error remains visible:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\EasyVideoDownloader.ps1
```

### A URL cannot be read

- Confirm that the complete URL opens in a normal browser.
- Confirm that the computer is connected to the internet.
- Enter `U` to update yt-dlp.
- Login-only, paid or age-restricted videos need [Account sign-in](#account-sign-in), which only the window has.
- Website changes can temporarily break yt-dlp support until yt-dlp is updated.

### "No supported JavaScript runtime could be found"

Deno is missing or could not be started. Close and reopen the app and accept the offer to install Deno, or enter `S` and choose automatic setup. See [JavaScript runtime](#javascript-runtime).

### A selected format has no sound

Rows marked **Video only** are automatically paired with the best audio stream. If merging fails, confirm that FFmpeg still exists at the saved location, then enter `S` to repair or refresh the installation.

### Antivirus or Windows blocks a downloaded tool

Automatic setup retrieves the executables over HTTPS from the sources listed above and checks them against their published SHA-256 checksums. Do not bypass a security warning you do not understand. Review the source URLs and scan the files according to your organisation's security policy.

## Current limitations

- Videos are downloaded one after another, not at the same time. The terminal version has no queue; for a playlist or channel link, it offers only the first video.
- Live streams can be downloaded only after they have ended.
- When the app has its own Deno, personal yt-dlp configuration files are ignored, so options set there, such as a proxy or cookies, do not apply. Without Deno they are still read, because they may set another JavaScript runtime.
- The app is not a signed program, so Windows may ask for confirmation the first time you open a downloaded copy.
- The terminal version has no account sign-in, subtitles or other extra options.
- Available formats, codecs, and estimated sizes depend entirely on information supplied by the source website.
- DRM-protected media is not supported.

## Project files

| File | Purpose |
| --- | --- |
| `Start Easy Video Downloader.cmd` | Opens the app window |
| `Start Easy Video Downloader (Terminal).cmd` | Opens the terminal version |
| `EasyVideoDownloader.Gui.ps1` | The window |
| `EasyVideoDownloader.Engine.ps1` | Quality choices, downloads and tool updates used by the window |
| `EasyVideoDownloader.Languages.json` | Translations used by the window |
| `EasyVideoDownloader.ps1` | Terminal version, and the setup and yt-dlp functions both versions share |
| `macos/` | Native SwiftUI macOS app (Swift Package), build scripts, icon and tests |
| `README.md` | Installation and usage documentation |

## Developer check

Run the built-in tests without opening the interactive workflow:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\EasyVideoDownloader.ps1 -SelfTest
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\EasyVideoDownloader.Gui.ps1 -SelfTest
```

Set the environment variable `EASY_VIDEO_DOWNLOADER_HOME` to a folder to test with separate settings and tools.

The checks cover URL validation, format conversion, video-only audio pairing, formats with unreported codecs, missing format lists, size formatting, filtering of unsupported storyboard entries, trailing-backslash handling for folder paths, Deno version detection and argument passing, playlist handling, download arguments, and the setup menu, Deno offer and download-folder prompts (using scripted answers).

## License

This project is available under the [MIT License](LICENSE).

## Third-party software

This project is a wrapper around independently maintained software:

- [yt-dlp](https://github.com/yt-dlp/yt-dlp)
- [FFmpeg](https://ffmpeg.org/)
- [Gyan FFmpeg builds for Windows](https://www.gyan.dev/ffmpeg/builds/)
- [eugeneware/ffmpeg-static](https://github.com/eugeneware/ffmpeg-static) (macOS static FFmpeg/ffprobe fallback)
- [Deno](https://github.com/denoland/deno)

Those projects and downloaded binaries are governed by their respective licenses.
