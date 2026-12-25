# Medias Downloader — Client-Side Installer & Native Host

Companion native messaging host, dependencies, and setup scripts for the **Medias Downloader** Firefox extension (`medias_downloader-v2@crius.local`).

- **GitHub directory**: https://github.com/cccccrius/xpi/tree/main/medias_downloader/client_side
- **Author**: Crius (`Designed by Crius - coded by Gemini`)
- **License**: GNU General Public License v3.0 or later (`GPL-3.0-or-later`)

---

## Overview

The Firefox extension handles the UI, active-tab URL detection, format selection, and progress display, while delegating stream inspection and downloads to a local **Native Messaging Host** (`fr.local.medias_downloader`) over `stdio`.

To avoid HTTP 403 errors and YouTube restrictions, the client setup installs:
- **yt-dlp** (media extraction and merging)
- **FFmpeg / FFprobe** (muxing, audio extraction to Opus, metadata embedding)
- **Deno** (JavaScript runtime / EJS support for YouTube)

Downloaded files are saved directly to the user's standard **Downloads** folder (`xdg-user-dir DOWNLOAD` on Linux, `UserProfile\Downloads` on Windows).

---

## Linux Installation (Silent / Non-Interactive)

- **Script**: https://github.com/cccccrius/xpi/blob/main/medias_downloader/client_side/install_medias_downloader.sh

### Commands
```bash
curl -fsSL "https://raw.githubusercontent.com/cccccrius/xpi/main/medias_downloader/client_side/install_medias_downloader.sh" -o install_medias_downloader.sh
chmod +x install_medias_downloader.sh
./install_medias_downloader.sh
```

### What it does
- Verifies `python3`, `curl`, `unzip`, and `tar` (installs missing ones via `apt-get` if available).
- Deploys the standalone Python native host to `~/.local/share/medias_downloader_host/medias_downloader_host`.
- Downloads **Deno**, **FFmpeg / FFprobe** (`BtbN/FFmpeg-Builds`), and **yt-dlp** into `~/.local/share/medias_downloader_host/lib/`.
- Writes `fr.local.medias_downloader.json` for classic Firefox (`~/.mozilla/native-messaging-hosts/`) and Firefox Snap (`~/snap/firefox/common/.mozilla/native-messaging-hosts/` when present).

### Verification
```bash
ls -la ~/.local/share/medias_downloader_host/lib
grep -rn "medias_downloader-v2@crius.local" ~/.mozilla/native-messaging-hosts ~/snap/firefox/common/.mozilla/native-messaging-hosts 2>/dev/null
```

---

## Windows Installation (PowerShell)

- **Script**: https://github.com/cccccrius/xpi/blob/main/medias_downloader/client_side/install_medias_downloader.ps1

### Commands
```powershell
Invoke-WebRequest -Uri "https://raw.githubusercontent.com/cccccrius/xpi/main/medias_downloader/client_side/install_medias_downloader.ps1" -OutFile install_medias_downloader.ps1
Set-ExecutionPolicy -Scope Process Bypass
.\install_medias_downloader.ps1
```

### What it does
- Compiles `medias_downloader_host.exe` into `%LOCALAPPDATA%\medias_downloader_host\`.
- Downloads **Deno** (`deno.exe`), **FFmpeg / FFprobe** (`ffmpeg.exe`, `ffprobe.exe`), and **yt-dlp** (`yt-dlp.exe`) into `%LOCALAPPDATA%\medias_downloader_host\lib\`.
- Writes `fr.local.medias_downloader.json` with `allowed_extensions: ["medias_downloader-v2@crius.local"]`.
- Registers the host in `HKCU:\Software\Mozilla\NativeMessagingHosts\fr.local.medias_downloader` (no administrator rights required).

### Verification
```powershell
Get-ChildItem "$env:LOCALAPPDATA\medias_downloader_host\lib"
Get-Content "$env:LOCALAPPDATA\medias_downloader_host\fr.local.medias_downloader.json"
Get-ItemProperty "HKCU:\Software\Mozilla\NativeMessagingHosts\fr.local.medias_downloader"
```

---

## Firefox Extension Setup

1. Install the signed `.xpi` package in Firefox (from AMO or via `about:addons` -> *Install Add-on From File...*).
2. Open the extension popup: it detects the active tab URL, checks local tools, and lets you select AV1 + Opus video or Opus audio.

---

## Troubleshooting

- **Native host disconnected**: Confirm `fr.local.medias_downloader.json` exists and `allowed_extensions` contains `medias_downloader-v2@crius.local`.
- **Snap Firefox cannot find the host**: Re-run `install_medias_downloader.sh` after launching Firefox Snap at least once so `~/snap/firefox/common/.mozilla` exists.
- **YouTube 403 / signature errors**: Ensure `deno` (Linux) or `deno.exe` (Windows) is present in `lib/` and update `yt-dlp` if needed.