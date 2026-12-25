#!/usr/bin/env bash
set -euo pipefail

HOST_NAME="fr.local.medias_downloader"
EXTENSION_ID="medias_downloader-v2@crius.local"
INSTALL_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/medias_downloader_host"
LIB_DIR="$INSTALL_DIR/lib"
HOST_BIN="$INSTALL_DIR/medias_downloader_host"

echo "=== Installation silencieuse de Medias Downloader (Client Linux) ==="
echo "Dossier d'installation : $INSTALL_DIR"

# 1. Vérification minimale des utilitaires d'extraction/téléchargement
MISSING_TOOLS=()
for cmd in python3 curl unzip tar; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        MISSING_TOOLS+=("$cmd")
    fi
done

if [ ${#MISSING_TOOLS[@]} -gt 0 ]; then
    echo "[1/5] Installation des utilitaires manquants (${MISSING_TOOLS[*]})..."
    if command -v apt-get >/dev/null 2>&1; then
        sudo DEBIAN_FRONTEND=noninteractive apt-get update -qq
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${MISSING_TOOLS[@]}"
    else
        echo "[ERREUR] Outils manquants : ${MISSING_TOOLS[*]}. Installez-les manuellement." >&2
        exit 1
    fi
else
    echo "[1/5] Prérequis système (python3, curl, unzip, tar) présents."
fi

mkdir -p "$INSTALL_DIR" "$LIB_DIR"

# 2. Génération de l'hôte natif Python autonome (remplace le binaire C++/Qt)
echo "[2/5] Déploiement du service natif ($HOST_BIN)..."
cat << 'EOF' > "$HOST_BIN"
#!/usr/bin/env python3
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

APP_DIR = os.path.dirname(os.path.abspath(__file__))
LIB_DIR = os.path.join(APP_DIR, "lib")
os.environ["PATH"] = LIB_DIR + os.pathsep + os.environ.get("PATH", "")


def get_downloads_dir():
    try:
        out = subprocess.check_output(["xdg-user-dir", "DOWNLOAD"], text=True).strip()
        if out:
            return out
    except Exception:
        pass
    return os.path.join(os.path.expanduser("~"), "Downloads")


MEDIAS_DIR = get_downloads_dir()


def send_json(obj):
    payload = json.dumps(obj, separators=(",", ":")).encode("utf-8")
    sys.stdout.buffer.write(struct.pack("<I", len(payload)))
    sys.stdout.buffer.write(payload)
    sys.stdout.buffer.flush()


def send_log(text):
    send_json({"type": "log", "text": text})


def send_progress(pct, label):
    send_json({"type": "progress", "pct": pct, "label": label})


def send_done():
    send_json({"type": "done"})


def read_message():
    raw_len = sys.stdin.buffer.read(4)
    if not raw_len or len(raw_len) < 4:
        return None
    msg_len = struct.unpack("<I", raw_len)[0]
    if msg_len == 0 or msg_len > 10 * 1024 * 1024:
        return None
    data = sys.stdin.buffer.read(msg_len)
    if not data or len(data) < msg_len:
        return None
    return json.loads(data.decode("utf-8"))


def check_tools():
    os.makedirs(LIB_DIR, exist_ok=True)
    send_log(f"Dossier de téléchargement : {MEDIAS_DIR}")
    send_log("--- Vérification du sous-dossier lib ---")

    tools = [("ffmpeg", "-version", True), ("yt-dlp", "--version", True), ("deno", "--version", False)]
    all_ok = True

    for name, flag, required in tools:
        bin_path = os.path.join(LIB_DIR, name)
        if os.path.isfile(bin_path) and os.access(bin_path, os.X_OK):
            try:
                res = subprocess.run([bin_path, flag], capture_output=True, text=True, timeout=3)
                first_line = (res.stdout.splitlines() or ["OK"])[0].strip()
                send_log(f"[OK] {name} -> {first_line}")
            except Exception:
                send_log(f"[OK] {name} présent")
        else:
            send_log(f"[MANQUANT] {name} introuvable dans {LIB_DIR}")
            if required:
                all_ok = False

    if all_ok:
        send_log("Statut : Prêt pour le téléchargement.")
    else:
        send_log("Statut : Cliquez sur Install FFmpeg / Install yt-dlp.")
    send_done()


def fetch_github_asset(api_url, suffix):
    req = urllib.request.Request(api_url, headers={"User-Agent": "medias-downloader-host/1.0"})
    with urllib.request.urlopen(req, timeout=20) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    for asset in data.get("assets", []):
        name = asset.get("name", "")
        if name.endswith(suffix):
            return asset["browser_download_url"], name
    raise RuntimeError(f"Asset '{suffix}' introuvable sur GitHub.")


def download_file(url, dest_path, label):
    req = urllib.request.Request(url, headers={"User-Agent": "medias-downloader-host/1.0"})
    with urllib.request.urlopen(req, timeout=60) as resp, open(dest_path, "wb") as f:
        total = int(resp.headers.get("Content-Length") or 0)
        received = 0
        while True:
            chunk = resp.read(65536)
            if not chunk:
                break
            f.write(chunk)
            received += len(chunk)
            if total > 0:
                pct = (received * 100.0) / total
                send_progress(pct, f"{label} : {received / 1048576:.1f} / {total / 1048576:.1f} Mo")


def install_ffmpeg():
    os.makedirs(LIB_DIR, exist_ok=True)
    try:
        send_log("Recherche de FFmpeg-Builds sur GitHub...")
        url, name = fetch_github_asset("https://api.github.com/repos/BtbN/FFmpeg-Builds/releases/latest", "-linux64-gpl.tar.xz")
        send_log(f"Archive : {name}")
        with tempfile.TemporaryDirectory(prefix="ffmpeg_dl_") as tmp_dir:
            archive_path = os.path.join(tmp_dir, name)
            download_file(url, archive_path, "Téléchargement FFmpeg")
            send_log(f"Extraction dans {LIB_DIR}...")
            send_progress(100, "Extraction tar.xz...")
            with tarfile.open(archive_path, "r:xz") as tf:
                for member in tf.getmembers():
                    base = os.path.basename(member.name)
                    if member.isfile() and base in ("ffmpeg", "ffprobe"):
                        dest = os.path.join(LIB_DIR, base)
                        with tf.extractfile(member) as src, open(dest, "wb") as dst:
                            shutil.copyfileobj(src, dst)
                        os.chmod(dest, 0o755)
        send_log(f"[OK] FFmpeg installé dans {LIB_DIR}")
    except Exception as e:
        send_log(f"[ERREUR FFmpeg] {e}")
    send_done()


def install_ytdlp():
    os.makedirs(LIB_DIR, exist_ok=True)
    try:
        send_log("Recherche de yt-dlp sur GitHub...")
        url, name = fetch_github_asset("https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest", "yt-dlp_linux")
        send_log(f"Binaire : {name}")
        tmp_path = os.path.join(LIB_DIR, "yt-dlp.tmp")
        final_path = os.path.join(LIB_DIR, "yt-dlp")
        download_file(url, tmp_path, "Téléchargement yt-dlp")
        os.replace(tmp_path, final_path)
        os.chmod(final_path, 0o755)
        send_log(f"[OK] yt-dlp installé dans {final_path}")
    except Exception as e:
        send_log(f"[ERREUR yt-dlp] {e}")
    send_done()


def check_url_formats(url):
    ytdlp_bin = os.path.join(LIB_DIR, "yt-dlp")
    if not os.access(ytdlp_bin, os.X_OK):
        send_log("[ATTENTION] yt-dlp manquant dans ./lib.")
        send_done()
        return

    send_log(f"Analyse des flux pour : {url}")
    proc = subprocess.run([ytdlp_bin, "--dump-single-json", "--no-playlist", "--no-warnings", url], capture_output=True, text=True)
    if proc.returncode != 0:
        send_log(f"[ERREUR Check URL] {proc.stderr.strip()}")
        send_done()
        return

    root = json.loads(proc.stdout)
    title = root.get("title", "Média")
    formats = root.get("formats", [])

    vid_opts = []
    seen = set()
    has_av1 = False

    for f in formats:
        fid = f.get("format_id", "")
        vc = f.get("vcodec") or "none"
        ac = f.get("acodec") or "none"
        ext = f.get("ext", "")
        h = int(f.get("height") or 0)
        fps = int(f.get("fps") or 0)

        if vc != "none" and vc.startswith("av01") and "sr" not in fid:
            has_av1 = True

        if vc != "none" and h > 0 and "sr" not in fid:
            sc = vc.split(".")[0]
            muxed = ac != "none"
            key = (h, fps, sc, muxed)
            if key in seen:
                continue
            seen.add(key)

            res = f"{h}p{fps if fps > 30 else ''}"
            if muxed:
                vid_opts.append((h, fps, f"Vidéo {res} ({sc} / {ext})", f"video:{fid}"))
            else:
                vid_opts.append((h, fps, f"Vidéo {res} ({sc} + meilleur audio)", f"video:{fid}+ba[acodec=opus]/{fid}+ba/{fid}"))

    vid_opts.sort(key=lambda x: (x[0], x[1]), reverse=True)

    options = []
    if has_av1:
        options.append({
            "label": "Vidéo (Recommandé : Meilleur AV1 + Opus)",
            "value": "video:bv*[vcodec^=av01][format_id!*=sr]+ba[acodec=opus]/bv*[vcodec^=av01][format_id!*=sr]+ba/bv*+ba/b"
        })
    options.append({"label": "Vidéo (Meilleure qualité disponible)", "value": "video:bv*+ba/b"})
    options.append({"label": "Audio seul (Opus)", "value": "audio:ba[acodec=opus]/ba/b"})
    for _, _, label, val in vid_opts:
        options.append({"label": label, "value": val})

    send_log(f'[OK] "{title}" -> {len(options)} format(s) détecté(s).')
    send_json({"type": "formats", "options": options})


def download_media(url, format_spec, format_label):
    ffmpeg_bin = os.path.join(LIB_DIR, "ffmpeg")
    ytdlp_bin = os.path.join(LIB_DIR, "yt-dlp")
    if not (os.access(ffmpeg_bin, os.X_OK) and os.access(ytdlp_bin, os.X_OK)):
        send_log("[ATTENTION] ffmpeg ou yt-dlp manquant dans ./lib.")
        send_done()
        return

    os.makedirs(MEDIAS_DIR, exist_ok=True)
    output_tpl = os.path.join(MEDIAS_DIR, "%(title)s.%(ext)s")
    kind, _, spec = format_spec.partition(":")

    if kind == "audio":
        send_log(f"Téléchargement AUDIO (Opus) vers {MEDIAS_DIR}...")
        args = [
            ytdlp_bin, "--newline", "--no-playlist", "--ffmpeg-location", LIB_DIR,
            "-f", spec or "ba[acodec=opus]/ba/b",
            "-x", "--audio-format", "opus", "--embed-metadata",
            "-o", output_tpl, url
        ]
    else:
        send_log(f"Téléchargement VIDÉO ({format_label}) vers {MEDIAS_DIR}...")
        args = [
            ytdlp_bin, "--newline", "--no-playlist", "--ffmpeg-location", LIB_DIR,
            "-f", spec or "bv*[vcodec^=av01][format_id!*=sr]+ba[acodec=opus]/bv*[vcodec^=av01][format_id!*=sr]+ba/bv*+ba/b",
            "--merge-output-format", "mkv",
            "-o", output_tpl, url
        ]

    pct_re = re.compile(r"\[download\]\s+(\d+(?:\.\d+)?)%")
    proc = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
    assert proc.stdout is not None
    for raw_line in proc.stdout:
        line = raw_line.strip()
        if not line:
            continue
        send_log(line)
        m = pct_re.search(line)
        if m:
            pct = float(m.group(1))
            send_progress(pct, f"Téléchargement : {pct:.1f}%")

    rc = proc.wait()
    if rc == 0:
        send_log(f"[OK] Média enregistré dans : {MEDIAS_DIR}")
    else:
        send_log(f"[ERREUR] yt-dlp terminé avec le code {rc}.")
    send_done()


def main():
    while True:
        req = read_message()
        if req is None:
            break
        cmd = req.get("cmd", "")
        if cmd == "check_tools":
            check_tools()
        elif cmd == "install_ffmpeg":
            install_ffmpeg()
        elif cmd == "install_ytdlp":
            install_ytdlp()
        elif cmd == "check_url":
            check_url_formats(req.get("url", ""))
        elif cmd == "download":
            download_media(req.get("url", ""), req.get("formatSpec", ""), req.get("formatLabel", ""))
        else:
            send_done()


if __name__ == "__main__":
    main()
EOF
chmod +x "$HOST_BIN"

# 3. Installation silencieuse de Deno, FFmpeg/FFprobe et yt-dlp dans lib/
TMP_WORK="$(mktemp -d)"
trap 'rm -rf "$TMP_WORK"' EXIT

echo "[3/5] Téléchargement de Deno (moteur JS YouTube)..."
curl -fsSL "https://github.com/denoland/deno/releases/latest/download/deno-x86_64-unknown-linux-gnu.zip" -o "$TMP_WORK/deno.zip"
unzip -oq "$TMP_WORK/deno.zip" -d "$LIB_DIR"
chmod +x "$LIB_DIR/deno"

echo "[4/5] Téléchargement de FFmpeg, FFprobe et yt-dlp..."
FFMPEG_URL="$(curl -fsSL -H "User-Agent: medias-downloader-installer/1.0" "https://api.github.com/repos/BtbN/FFmpeg-Builds/releases/latest" \
    | python3 -c 'import sys, json; assets=json.load(sys.stdin)["assets"]; print(next(a["browser_download_url"] for a in assets if a["name"].endswith("-linux64-gpl.tar.xz")))')"
curl -fsSL "$FFMPEG_URL" -o "$TMP_WORK/ffmpeg.tar.xz"
tar -xJf "$TMP_WORK/ffmpeg.tar.xz" --wildcards --strip-components=2 -C "$LIB_DIR" "*/bin/ffmpeg" "*/bin/ffprobe"
chmod +x "$LIB_DIR/ffmpeg" "$LIB_DIR/ffprobe"

curl -fsSL "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_linux" -o "$LIB_DIR/yt-dlp"
chmod +x "$LIB_DIR/yt-dlp"

# 5. Enregistrement des manifestes Native Messaging pour Firefox (classique + Snap)
echo "[5/5] Enregistrement de la configuration Firefox..."
TARGET_DIRS=("$HOME/.mozilla/native-messaging-hosts")
if [ -d "$HOME/snap/firefox/common/.mozilla" ]; then
    TARGET_DIRS+=("$HOME/snap/firefox/common/.mozilla/native-messaging-hosts")
fi

for dir in "${TARGET_DIRS[@]}"; do
    mkdir -p "$dir"
    cat << EOF > "$dir/$HOST_NAME.json"
{
  "name": "$HOST_NAME",
  "description": "Medias Downloader Native Host",
  "path": "$HOST_BIN",
  "type": "stdio",
  "allowed_extensions": [
    "$EXTENSION_ID"
  ]
}
EOF
    echo " -> Manifeste écrit : $dir/$HOST_NAME.json"
done

echo ""
echo "[OK] Installation terminée avec succès !"
echo " - Binaire hôte : $HOST_BIN"
echo " - Outils dans  : $LIB_DIR"
