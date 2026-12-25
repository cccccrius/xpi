const HOST_NAME = "fr.local.medias_downloader";

const urlInput = document.getElementById("urlInput");
const formatSelect = document.getElementById("formatSelect");
const checkUrlBtn = document.getElementById("checkUrlBtn");
const installFfmpegBtn = document.getElementById("installFfmpegBtn");
const installYtdlpBtn = document.getElementById("installYtdlpBtn");
const checkToolsBtn = document.getElementById("checkToolsBtn");
const downloadBtn = document.getElementById("downloadBtn");
const progressBar = document.getElementById("progressBar");
const progressText = document.getElementById("progressText");
const logOutput = document.getElementById("logOutput");
const aboutBtn = document.getElementById("aboutBtn");
const aboutModal = document.getElementById("aboutModal");
const closeAboutBtn = document.getElementById("closeAboutBtn");

let port = null;
let isBusy = false;

function appendLog(text) {
  logOutput.textContent += text.trim() + "\n";
  logOutput.scrollTop = logOutput.scrollHeight;
}

function setProgress(pct, label) {
  if (pct !== null && pct >= 0) {
    progressBar.style.width = Math.min(100, Math.max(0, pct)) + "%";
  }
  progressText.textContent = label;
}

function setBusy(busy, label = "Prêt") {
  isBusy = busy;
  checkUrlBtn.disabled = busy;
  installFfmpegBtn.disabled = busy;
  installYtdlpBtn.disabled = busy;
  checkToolsBtn.disabled = busy;
  downloadBtn.disabled = busy;
  if (!busy) {
    progressBar.style.width = "0%";
    progressText.textContent = label;
  } else {
    progressText.textContent = label;
  }
}

function resetDefaultFormats() {
  formatSelect.innerHTML = "";
  const opt1 = document.createElement("option");
  opt1.value = "video:bv*[vcodec^=av01][format_id!*=sr]+ba[acodec=opus]/bv*[vcodec^=av01][format_id!*=sr]+ba/bv*+ba/b";
  opt1.textContent = "Vidéo (Auto : AV1 + Opus ou meilleure disponible)";
  const opt2 = document.createElement("option");
  opt2.value = "audio:ba[acodec=opus]/ba/b";
  opt2.textContent = "Audio seul (Opus)";
  formatSelect.appendChild(opt1);
  formatSelect.appendChild(opt2);
}

function connectNativeHost() {
  try {
    port = browser.runtime.connectNative(HOST_NAME);
  } catch (err) {
    appendLog("[ERREUR] Impossible de contacter l'hôte natif : " + err.message);
    return;
  }

  port.onDisconnect.addListener((p) => {
    const errMsg = p.error ? p.error.message : (browser.runtime.lastError ? browser.runtime.lastError.message : "Déconnecté");
    appendLog("[ERREUR Hôte Natif] " + errMsg + "\nLancez d'abord medias_downloader_installer.");
    setBusy(false);
    port = null;
  });

  port.onMessage.addListener((msg) => {
    if (msg.type === "log") {
      appendLog(msg.text);
    } else if (msg.type === "progress") {
      setProgress(msg.pct, msg.label);
    } else if (msg.type === "formats") {
      formatSelect.innerHTML = "";
      msg.options.forEach((opt) => {
        const el = document.createElement("option");
        el.value = opt.value;
        el.textContent = opt.label;
        formatSelect.appendChild(el);
      });
      setBusy(false);
    } else if (msg.type === "done") {
      setBusy(false);
    }
  });
}

function sendCommand(payload, busyLabel) {
  if (isBusy) return;
  if (!port) connectNativeHost();
  if (!port) return;
  setBusy(true, busyLabel);
  port.postMessage(payload);
}

browser.tabs.query({ active: true, currentWindow: true }).then((tabs) => {
  if (tabs && tabs[0] && tabs[0].url && tabs[0].url.startsWith("http")) {
    urlInput.value = tabs[0].url;
  }
});

urlInput.addEventListener("input", () => {
  if (formatSelect.options.length > 2) {
    resetDefaultFormats();
  }
});

checkUrlBtn.addEventListener("click", () => {
  const url = urlInput.value.trim();
  if (!url) {
    appendLog("[ATTENTION] Veuillez saisir une URL valide.");
    return;
  }
  sendCommand({ cmd: "check_url", url }, "Analyse des formats...");
});

installFfmpegBtn.addEventListener("click", () => {
  sendCommand({ cmd: "install_ffmpeg" }, "Installation FFmpeg...");
});

installYtdlpBtn.addEventListener("click", () => {
  sendCommand({ cmd: "install_ytdlp" }, "Installation yt-dlp...");
});

checkToolsBtn.addEventListener("click", () => {
  sendCommand({ cmd: "check_tools" }, "Vérification...");
});

downloadBtn.addEventListener("click", () => {
  const url = urlInput.value.trim();
  if (!url) {
    appendLog("[ATTENTION] Veuillez saisir une URL valide.");
    return;
  }
  sendCommand({
    cmd: "download",
    url,
    formatSpec: formatSelect.value,
    formatLabel: formatSelect.options[formatSelect.selectedIndex].textContent
  }, "Téléchargement en cours...");
});

aboutBtn.addEventListener("click", () => aboutModal.classList.remove("hidden"));
closeAboutBtn.addEventListener("click", () => aboutModal.classList.add("hidden"));

connectNativeHost();
if (port) {
  sendCommand({ cmd: "check_tools" }, "Vérification...");
}
