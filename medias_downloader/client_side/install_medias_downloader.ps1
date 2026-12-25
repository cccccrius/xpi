#Requires -Version 5.1
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$HostName     = "fr.local.medias_downloader"
$ExtensionId  = "medias_downloader-v2@crius.local"
$InstallDir   = Join-Path $env:LOCALAPPDATA "medias_downloader_host"
$LibDir       = Join-Path $InstallDir "lib"
$HostExePath  = Join-Path $InstallDir "medias_downloader_host.exe"
$ManifestPath = Join-Path $InstallDir "$HostName.json"
$RegPath      = "HKCU:\Software\Mozilla\NativeMessagingHosts\$HostName"

$Headers = @{ "User-Agent" = "medias-downloader-installer/1.0" }

Write-Host "=== Installation de Medias Downloader (Client Windows) ===" -ForegroundColor Cyan
Write-Host "Dossier cible : $InstallDir`n"

New-Item -ItemType Directory -Force -Path $InstallDir, $LibDir | Out-Null

function Get-GitHubAssetUrl {
    param(
        [string]$ApiUrl,
        [string]$Pattern
    )
    $release = Invoke-RestMethod -Uri $ApiUrl -Headers $Headers
    $asset = $release.assets | Where-Object { $_.name -like $Pattern } | Select-Object -First 1
    if (-not $asset) {
        throw "Impossible de trouver un asset correspondant a '$Pattern' sur $ApiUrl"
    }
    return @{
        Url  = $asset.browser_download_url
        Name = $asset.name
    }
}

# ---------------------------------------------------------------------------
# [1/5] Compilation de l'hote natif Windows (.exe autonome via .NET Framework)
# ---------------------------------------------------------------------------
Write-Host "[1/5] Generation de medias_downloader_host.exe..." -ForegroundColor Yellow

$CSharpSource = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace MediasDownloaderHost
{
    class Program
    {
        static string AppDir;
        static string LibDir;
        static string DownloadsDir;
        static readonly object StdoutLock = new object();
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 50 * 1024 * 1024 };

        static void Main(string[] args)
        {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
            AppDir = AppDomain.CurrentDomain.BaseDirectory;
            LibDir = Path.Combine(AppDir, "lib");
            DownloadsDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");

            string currentPath = Environment.GetEnvironmentVariable("PATH") ?? "";
            Environment.SetEnvironmentVariable("PATH", LibDir + ";" + currentPath);

            using (Stream stdin = Console.OpenStandardInput())
            {
                byte[] lenBuf = new byte[4];
                while (ReadExact(stdin, lenBuf, 4))
                {
                    int len = BitConverter.ToInt32(lenBuf, 0);
                    if (len <= 0 || len > 10 * 1024 * 1024) break;

                    byte[] msgBuf = new byte[len];
                    if (!ReadExact(stdin, msgBuf, len)) break;

                    string rawJson = Encoding.UTF8.GetString(msgBuf);
                    var req = Json.Deserialize<Dictionary<string, object>>(rawJson);
                    string cmd = req.ContainsKey("cmd") ? Convert.ToString(req["cmd"]) : "";

                    if (cmd == "check_tools") CheckTools();
                    else if (cmd == "install_ffmpeg") InstallFfmpeg();
                    else if (cmd == "install_ytdlp") InstallYtdlp();
                    else if (cmd == "check_url") CheckUrlFormats(Convert.ToString(req["url"]));
                    else if (cmd == "download") DownloadMedia(
                        Convert.ToString(req["url"]),
                        Convert.ToString(req["formatSpec"]),
                        Convert.ToString(req["formatLabel"])
                    );
                    else SendDone();
                }
            }
        }

        static bool ReadExact(Stream s, byte[] buf, int count)
        {
            int offset = 0;
            while (offset < count)
            {
                int read = s.Read(buf, offset, count - offset);
                if (read <= 0) return false;
                offset += read;
            }
            return true;
        }

        static void SendJson(object obj)
        {
            string payload = Json.Serialize(obj);
            byte[] bytes = Encoding.UTF8.GetBytes(payload);
            byte[] lenBytes = BitConverter.GetBytes(bytes.Length);

            lock (StdoutLock)
            {
                Stream stdout = Console.OpenStandardOutput();
                stdout.Write(lenBytes, 0, 4);
                stdout.Write(bytes, 0, bytes.Length);
                stdout.Flush();
            }
        }

        static void SendLog(string text) { SendJson(new { type = "log", text = text }); }
        static void SendProgress(double pct, string label) { SendJson(new { type = "progress", pct = pct, label = label }); }
        static void SendDone() { SendJson(new { type = "done" }); }

        static void CheckTools()
        {
            Directory.CreateDirectory(LibDir);
            SendLog("Dossier de telechargement : " + DownloadsDir);
            SendLog("--- Verification du sous-dossier lib ---");

            var tools = new[] {
                new { Name = "ffmpeg.exe", Flag = "-version", Required = true },
                new { Name = "yt-dlp.exe", Flag = "--version", Required = true },
                new { Name = "deno.exe", Flag = "--version", Required = false }
            };

            bool allOk = true;
            foreach (var t in tools)
            {
                string bin = Path.Combine(LibDir, t.Name);
                if (File.Exists(bin))
                {
                    try
                    {
                        var psi = new ProcessStartInfo(bin, t.Flag)
                        {
                            RedirectStandardOutput = true,
                            UseShellExecute = false,
                            CreateNoWindow = true
                        };
                        using (var p = Process.Start(psi))
                        {
                            string line = (p.StandardOutput.ReadLine() ?? "OK").Trim();
                            p.WaitForExit(3000);
                            SendLog("[OK] " + t.Name + " -> " + line);
                        }
                    }
                    catch
                    {
                        SendLog("[OK] " + t.Name + " present");
                    }
                }
                else
                {
                    SendLog("[MANQUANT] " + t.Name + " introuvable dans " + LibDir);
                    if (t.Required) allOk = false;
                }
            }

            SendLog(allOk ? "Statut : Pret pour le telechargement." : "Statut : Cliquez sur Install FFmpeg / Install yt-dlp.");
            SendDone();
        }

        static void InstallFfmpeg()
        {
            SendLog("Utilisez le script PowerShell install_medias_downloader.ps1 pour mettre a jour FFmpeg sous Windows.");
            SendDone();
        }

        static void InstallYtdlp()
        {
            try
            {
                Directory.CreateDirectory(LibDir);
                SendLog("Telechargement de yt-dlp.exe depuis GitHub...");
                string dest = Path.Combine(LibDir, "yt-dlp.exe");
                using (var wc = new WebClient())
                {
                    wc.Headers.Add("User-Agent", "medias-downloader-host/1.0");
                    wc.DownloadFile("https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe", dest);
                }
                SendLog("[OK] yt-dlp.exe mis a jour dans " + dest);
            }
            catch (Exception ex)
            {
                SendLog("[ERREUR] " + ex.Message);
            }
            SendDone();
        }

        static void CheckUrlFormats(string url)
        {
            string ytdlp = Path.Combine(LibDir, "yt-dlp.exe");
            if (!File.Exists(ytdlp))
            {
                SendLog("[ATTENTION] yt-dlp.exe manquant dans lib.");
                SendDone();
                return;
            }

            SendLog("Analyse des flux pour : " + url);
            var psi = new ProcessStartInfo(ytdlp, "--dump-single-json --no-playlist --no-warnings \"" + url + "\"")
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                UseShellExecute = false,
                CreateNoWindow = true
            };

            using (var p = Process.Start(psi))
            {
                string stdout = p.StandardOutput.ReadToEnd();
                string stderr = p.StandardError.ReadToEnd();
                p.WaitForExit();

                if (p.ExitCode != 0)
                {
                    SendLog("[ERREUR Check URL] " + stderr.Trim());
                    SendDone();
                    return;
                }

                var root = Json.Deserialize<Dictionary<string, object>>(stdout);
                string title = root.ContainsKey("title") ? Convert.ToString(root["title"]) : "Media";
                var formats = root["formats"] as System.Collections.ArrayList;

                var vidOpts = new List<Tuple<int, int, string, string>>();
                var seen = new HashSet<string>();
                bool hasAv1 = false;

                if (formats != null)
                {
                    foreach (Dictionary<string, object> f in formats)
                    {
                        string id = f.ContainsKey("format_id") ? Convert.ToString(f["format_id"]) : "";
                        string vc = f.ContainsKey("vcodec") ? Convert.ToString(f["vcodec"]) : "none";
                        string ac = f.ContainsKey("acodec") ? Convert.ToString(f["acodec"]) : "none";
                        string ext = f.ContainsKey("ext") ? Convert.ToString(f["ext"]) : "";
                        int h = f.ContainsKey("height") && f["height"] != null ? Convert.ToInt32(f["height"]) : 0;
                        int fps = f.ContainsKey("fps") && f["fps"] != null ? Convert.ToInt32(Convert.ToDouble(f["fps"])) : 0;

                        if (vc != "none" && vc.StartsWith("av01") && !id.Contains("sr")) hasAv1 = true;

                        if (vc != "none" && h > 0 && !id.Contains("sr"))
                        {
                            string sc = vc.Split('.')[0];
                            bool muxed = (ac != "none");
                            string key = h + "_" + fps + "_" + sc + "_" + muxed;
                            if (seen.Contains(key)) continue;
                            seen.Add(key);

                            string res = h + "p" + (fps > 30 ? fps.ToString() : "");
                            if (muxed)
                                vidOpts.Add(Tuple.Create(h, fps, "Video " + res + " (" + sc + " / " + ext + ")", "video:" + id));
                            else
                                vidOpts.Add(Tuple.Create(h, fps, "Video " + res + " (" + sc + " + meilleur audio)", "video:" + id + "+ba[acodec=opus]/" + id + "+ba/" + id));
                        }
                    }
                }

                vidOpts.Sort((a, b) => a.Item1 != b.Item1 ? b.Item1.CompareTo(a.Item1) : b.Item2.CompareTo(a.Item2));

                var options = new List<object>();
                if (hasAv1)
                {
                    options.Add(new {
                        label = "Video (Recommande : Meilleur AV1 + Opus)",
                        value = "video:bv*[vcodec^=av01][format_id!*=sr]+ba[acodec=opus]/bv*[vcodec^=av01][format_id!*=sr]+ba/bv*+ba/b"
                    });
                }
                options.Add(new { label = "Video (Meilleure qualite disponible)", value = "video:bv*+ba/b" });
                options.Add(new { label = "Audio seul (Opus)", value = "audio:ba[acodec=opus]/ba/b" });
                foreach (var o in vidOpts)
                    options.Add(new { label = o.Item3, value = o.Item4 });

                SendLog("[OK] \"" + title + "\" -> " + options.Count + " format(s) detecte(s).");
                SendJson(new { type = "formats", options = options });
            }
        }

        static void DownloadMedia(string url, string formatSpec, string formatLabel)
        {
            string ffmpeg = Path.Combine(LibDir, "ffmpeg.exe");
            string ytdlp = Path.Combine(LibDir, "yt-dlp.exe");
            if (!File.Exists(ffmpeg) || !File.Exists(ytdlp))
            {
                SendLog("[ATTENTION] ffmpeg.exe ou yt-dlp.exe manquant dans lib.");
                SendDone();
                return;
            }

            Directory.CreateDirectory(DownloadsDir);
            string outTpl = Path.Combine(DownloadsDir, "%(title)s.%(ext)s");
            int idx = formatSpec.IndexOf(':');
            string kind = idx >= 0 ? formatSpec.Substring(0, idx) : "video";
            string spec = idx >= 0 ? formatSpec.Substring(idx + 1) : "";

            string args;
            if (kind == "audio")
            {
                SendLog("Telechargement AUDIO (Opus) vers " + DownloadsDir + "...");
                string f = string.IsNullOrEmpty(spec) ? "ba[acodec=opus]/ba/b" : spec;
                args = "--newline --no-playlist --ffmpeg-location \"" + LibDir + "\" -f \"" + f + "\" -x --audio-format opus --embed-metadata -o \"" + outTpl + "\" \"" + url + "\"";
            }
            else
            {
                SendLog("Telechargement VIDEO (" + formatLabel + ") vers " + DownloadsDir + "...");
                string f = string.IsNullOrEmpty(spec) ? "bv*[vcodec^=av01][format_id!*=sr]+ba[acodec=opus]/bv*[vcodec^=av01][format_id!*=sr]+ba/bv*+ba/b" : spec;
                args = "--newline --no-playlist --ffmpeg-location \"" + LibDir + "\" -f \"" + f + "\" --merge-output-format mkv -o \"" + outTpl + "\" \"" + url + "\"";
            }

            var psi = new ProcessStartInfo(ytdlp, args)
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                UseShellExecute = false,
                CreateNoWindow = true
            };

            var pctRegex = new Regex(@"\[download\]\s+(\d+(?:\.\d+)?)%");
            using (var p = Process.Start(psi))
            {
                string line;
                while ((line = p.StandardOutput.ReadLine()) != null)
                {
                    line = line.Trim();
                    if (string.IsNullOrEmpty(line)) continue;
                    SendLog(line);
                    var m = pctRegex.Match(line);
                    if (m.Success)
                    {
                        double pct = double.Parse(m.Groups[1].Value, System.Globalization.CultureInfo.InvariantCulture);
                        SendProgress(pct, "Telechargement : " + pct.ToString("0.0") + "%");
                    }
                }
                string err = p.StandardError.ReadToEnd();
                if (!string.IsNullOrWhiteSpace(err)) SendLog(err.Trim());
                p.WaitForExit();

                if (p.ExitCode == 0)
                    SendLog("[OK] Media enregistre dans : " + DownloadsDir);
                else
                    SendLog("[ERREUR] yt-dlp termine avec le code " + p.ExitCode);
            }
            SendDone();
        }
    }
}
'@

Add-Type -TypeDefinition $CSharpSource `
         -ReferencedAssemblies @("System.dll", "System.Core.dll", "System.Web.Extensions.dll") `
         -OutputAssembly $HostExePath `
         -OutputType ConsoleApplication

Write-Host " -> Hote natif compile : $HostExePath" -ForegroundColor Green

# ---------------------------------------------------------------------------
# [2/5] Telechargement de Deno (moteur JS pour YouTube)
# ---------------------------------------------------------------------------
$DenoExe = Join-Path $LibDir "deno.exe"
if (-not (Test-Path $DenoExe)) {
    Write-Host "[2/5] Telechargement de Deno..." -ForegroundColor Yellow
    $TmpZip = Join-Path $env:TEMP "deno_win64.zip"
    Invoke-WebRequest -Uri "https://github.com/denoland/deno/releases/latest/download/deno-x86_64-pc-windows-msvc.zip" -OutFile $TmpZip -Headers $Headers
    Expand-Archive -Path $TmpZip -DestinationPath $LibDir -Force
    Remove-Item $TmpZip -Force
    Write-Host " -> Deno installe : $DenoExe" -ForegroundColor Green
} else {
    Write-Host "[2/5] Deno deja present." -ForegroundColor Green
}

# ---------------------------------------------------------------------------
# [3/5] Telechargement de FFmpeg & FFprobe (BtbN GitHub Releases)
# ---------------------------------------------------------------------------
$FfmpegExe = Join-Path $LibDir "ffmpeg.exe"
if (-not (Test-Path $FfmpegExe)) {
    Write-Host "[3/5] Telechargement de FFmpeg (GitHub BtbN)..." -ForegroundColor Yellow
    $ffAsset = Get-GitHubAssetUrl -ApiUrl "https://api.github.com/repos/BtbN/FFmpeg-Builds/releases/latest" -Pattern "*-win64-gpl.zip"
    $TmpFfZip = Join-Path $env:TEMP $ffAsset.Name
    $TmpFfDir = Join-Path $env:TEMP "ffmpeg_extract_$(Get-Random)"

    Invoke-WebRequest -Uri $ffAsset.Url -OutFile $TmpFfZip -Headers $Headers
    Expand-Archive -Path $TmpFfZip -DestinationPath $TmpFfDir -Force

    Get-ChildItem -Path $TmpFfDir -Recurse -Include "ffmpeg.exe", "ffprobe.exe" | ForEach-Object {
        Copy-Item $_.FullName -Destination (Join-Path $LibDir $_.Name) -Force
    }

    Remove-Item $TmpFfZip, $TmpFfDir -Recurse -Force
    Write-Host " -> FFmpeg et FFprobe installes dans $LibDir" -ForegroundColor Green
} else {
    Write-Host "[3/5] FFmpeg deja present." -ForegroundColor Green
}

# ---------------------------------------------------------------------------
# [4/5] Telechargement de yt-dlp.exe
# ---------------------------------------------------------------------------
$YtdlpExe = Join-Path $LibDir "yt-dlp.exe"
if (-not (Test-Path $YtdlpExe)) {
    Write-Host "[4/5] Telechargement de yt-dlp.exe..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe" -OutFile $YtdlpExe -Headers $Headers
    Write-Host " -> yt-dlp installe : $YtdlpExe" -ForegroundColor Green
} else {
    Write-Host "[4/5] yt-dlp deja present." -ForegroundColor Green
}

# ---------------------------------------------------------------------------
# [5/5] Ecriture du manifeste JSON et inscription dans le registre Firefox
# ---------------------------------------------------------------------------
Write-Host "[5/5] Enregistrement du Native Messaging Host dans le registre Windows..." -ForegroundColor Yellow

$ManifestObj = [ordered]@{
    name               = $HostName
    description        = "Medias Downloader Native Host"
    path               = $HostExePath
    type               = "stdio"
    allowed_extensions = @($ExtensionId)
}
$ManifestJson = $ManifestObj | ConvertTo-Json -Depth 4
[System.IO.File]::WriteAllText($ManifestPath, $ManifestJson, (New-Object System.Text.UTF8Encoding($false)))

New-Item -Path $RegPath -Force | Out-Null
Set-ItemProperty -Path $RegPath -Name "(Default)" -Value $ManifestPath

Write-Host "`n[OK] Installation terminee avec succes !" -ForegroundColor Green
Write-Host " - Manifeste : $ManifestPath"
Write-Host " - Registre  : $RegPath"
Write-Host "Vous pouvez maintenant installer le fichier .xpi signe dans Firefox."
