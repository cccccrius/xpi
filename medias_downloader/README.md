# Medias Downloader

Firefox WebExtension (Manifest V2) with a local **Native Messaging Host** (`fr.local.medias_downloader`) to download videos (AV1 + Opus) and audio (Opus) from YouTube, Dailymotion, Vimeo, and other sites supported by **yt-dlp** and **FFmpeg**.

* **Extension ID**: `medias_downloader-v2@crius.local`
* **Author**: Crius (`Designed by Crius - coded by Gemini`)
* **License**: GNU General Public License v3.0 or later (`GPL-3.0-or-later`)
* **Client-side repository**: https://github.com/cccccrius/xpi/tree/main/medias_downloader/client_side

---

## Architecture

The project is split into three parts:

1. **Firefox Extension (`extension/` / `medias_downloader.xpi`)**
   * Auditable, unminified plain-text files (`manifest.json`, `popup.html`, `popup.css`, `popup.js`) and PNG icons.
   * Detects the active tab URL, lists available formats (prioritizing AV1 + Opus when available), displays progress and logs, and communicates with the host via `browser.runtime.connectNative`.
2. **Native Messaging Host (`fr.local.medias_downloader`)**
   * **Linux**: Standalone Python 3 host (or Qt6 C++ host built by `build-v4.sh`), registered in `~/.mozilla/native-messaging-hosts/` and Snap Firefox's directory when present.
   * **Windows**: .NET Framework console host (`medias_downloader_host.exe`) compiled by the PowerShell installer, registered under `HKCU:\Software\Mozilla\NativeMessagingHosts\fr.local.medias_downloader`.
3. **Bundled / Managed Tools (`lib/`)**
   * **yt-dlp**: Stream extraction and merging.
   * **FFmpeg / FFprobe**: Muxing (`.mkv`), audio extraction (`.opus`), and metadata embedding.
   * **Deno**: JavaScript runtime (EJS) required to bypass YouTube restrictions and avoid HTTP `403` errors.

Downloaded media files are saved directly to the user's standard **Downloads** folder (`xdg-user-dir DOWNLOAD` on Linux, `UserProfile\Downloads` on Windows).

---

## Quick Start for End Users

### 1. Install the Client-Side Host & Tools (No Admin Rights Required)

* **Linux (silent / non-interactive)**
  ```bash
  curl -fsSL "https://raw.githubusercontent.com/cccccrius/xpi/main/medias_downloader/client_side/install_medias_downloader.sh" -o install_medias_downloader.sh
  chmod +x install_medias_downloader.sh
  ./install_medias_downloader.sh
  ```
  Installs into `~/.local/share/medias_downloader_host/`.

* **Windows (PowerShell)**
  ```powershell
  Invoke-WebRequest -Uri "https://raw.githubusercontent.com/cccccrius/xpi/main/medias_downloader/client_side/install_medias_downloader.ps1" -OutFile install_medias_downloader.ps1
  Set-ExecutionPolicy -Scope Process Bypass
  .\install_medias_downloader.ps1
  ```
  Installs into `%LOCALAPPDATA%\medias_downloader_host\`.

### 2. Install the Firefox Extension

* Install the signed `.xpi` from AMO, or via `about:addons` -> **Install Add-on From File...**.
* Open the popup: it verifies local binaries (`ffmpeg`, `yt-dlp`, `deno`), loads the active tab URL, and lets you run **Check URL** before downloading.

---

## Building from Source (Linux / Debian-Ubuntu-Kubuntu)

Use `build-v4.sh` to generate:
* `extension/` (sources + `LICENSE` copied from `/usr/share/common-licenses/GPL-3`)
* `medias_downloader.xpi` (packaged archive ready for AMO submission)
* `medias_downloader_host` (Qt6 C++ native host)
* `medias_downloader_installer` (standalone Qt6 GUI installer)

```bash
chmod +x build-v4.sh
./build-v4.sh
```

Verification:
```bash
unzip -p medias_downloader.xpi manifest.json | grep -E '"id"|"license"|"strict_min_version"'
```

---

## AMO Submission Notes

* **Data collection**: Declares `data_collection_permissions.required: ["none"]` with `strict_min_version: "140.0"` (`gecko`) and `"142.0"` (`gecko_android`).
* **Obfuscation / bundling**: None. All extension scripts are readable plain text with no remote code execution.
* **Licensing**: Select **GNU General Public License v3.0 only** (matching `GPL-3.0-or-later` and the included `LICENSE` file).

---

## Troubleshooting

* **Native host disconnected**: Verify `fr.local.medias_downloader.json` exists and `allowed_extensions` contains `medias_downloader-v2@crius.local`.
* **HTTP 403 on YouTube**: Ensure `deno` / `deno.exe` is present in `lib/` and refresh `yt-dlp` via the popup button or installer script.
* **Firefox Snap**: Re-run `install_medias_downloader.sh` after launching Snap Firefox once so `~/snap/firefox/common/.mozilla` exists.
