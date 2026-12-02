(function () {
  "use strict";

  const API_URL = "/x/json-record.cgi";
  const STATUS_URL = "/x/rec-status.cgi";
  const POLL_MS = 5000;

  const statusEl = $("#statusMessage");
  const recordForm = $("#recordForm");
  const recordReload = $("#record-reload");
  const recordSubmit = $("#recordSubmit");

  const recToggle = $("#recToggle");
  const recToggleLabel = $("#recToggleLabel");
  const recState = $("#recState");
  const recFile = $("#recFile");
  const recStats = $("#recStats");
  const recSummary = $("#recSummary");

  const recEnabled = $("#recEnabled");
  const recStoragePath = $("#recStoragePath");
  const recMountList = $("#recMountList");
  const recMode = $("#recMode");
  const recStream = $("#recStream");
  const recAudio = $("#recAudio");
  const recSegmentMinutes = $("#recSegmentMinutes");
  const recPrebuffer = $("#recPrebuffer");
  const recClipLength = $("#recClipLength");
  const recClipMaxMb = $("#recClipMaxMb");
  const recMaxStorageMb = $("#recMaxStorageMb");

  const buttonLabels = new Map();
  if (recordSubmit) buttonLabels.set(recordSubmit, recordSubmit.innerHTML);

  let liveState = null;
  let toggleBusy = false;
  let pollTimer = null;

  function getValue(el) {
    return el && typeof el.value === "string" ? el.value : "";
  }

  function isChecked(el) {
    return !!(el && el.checked);
  }

  function setStatus(message, variant = "info") {
    if (!statusEl) return;
    statusEl.textContent = message;
    statusEl.className = `alert alert-${variant} status-overlay`;
    statusEl.classList.remove("d-none");
  }

  function hideStatus() {
    if (!statusEl) return;
    statusEl.classList.add("d-none");
  }

  function toggleButton(button, loading) {
    if (!button) return;
    if (loading) {
      button.disabled = true;
      button.innerHTML =
        '<span class="spinner-border spinner-border-sm me-2" role="status" aria-hidden="true"></span>Saving...';
    } else {
      button.disabled = false;
      button.innerHTML = buttonLabels.get(button) || "Save changes";
    }
  }

  function boolFromValue(value) {
    return value === true || value === "true" || value === 1 || value === "1";
  }

  function streamName(index) {
    return String(index) === "1" ? "CH1 (substream)" : "CH0 (main)";
  }

  function formatBytes(bytes) {
    const mb = (Number(bytes) || 0) / 1048576;
    if (mb >= 1024) return `${(mb / 1024).toFixed(2)} GB`;
    if (mb >= 1) return `${mb.toFixed(1)} MB`;
    return `${Number(bytes) || 0} B`;
  }

  /* ── live recorder state (rec-status.cgi) ── */

  function applyLiveState(s = {}) {
    liveState = s;
    const running = s.running === true;
    const recording = s.recording === true;
    const stream = s.stream != null ? String(s.stream) : getValue(recStream) || "0";

    if (recState) {
      if (!running) {
        recState.textContent = "recorder not running";
        recState.className = "badge text-bg-secondary";
      } else if (recording) {
        recState.textContent = `recording ${streamName(stream)}`;
        recState.className = "badge text-bg-danger";
      } else {
        recState.textContent = "stopped";
        recState.className = "badge text-bg-secondary";
      }
    }

    if (recFile) {
      recFile.textContent = running && recording && s.file ? s.file : "no active file";
    }

    if (recStats) {
      if (running) {
        const dropped = Number(s.dropped) || 0;
        recStats.textContent =
          `${Number(s.frames) || 0} frames · ${formatBytes(s.bytes)}` +
          (dropped > 0 ? ` · ${dropped} dropped` : "");
      } else {
        recStats.textContent = "";
      }
    }

    if (recToggle) {
      recToggle.disabled = !running || toggleBusy;
      recToggle.classList.toggle("btn-danger", recording);
      recToggle.classList.toggle("btn-success", !recording);
      if (recToggleLabel) {
        recToggleLabel.textContent = recording ? `Stop ${streamName(stream)}` : `REC ${streamName(stream)}`;
      }
    }

    if (recSummary) {
      const mode = s.mode || "unknown mode";
      recSummary.textContent = running
        ? `mode: ${mode} · recording ${streamName(stream)}`
        : "recorder daemon is not running";
    }
  }

  async function refreshStatus() {
    try {
      const response = await fetch(STATUS_URL, {
        headers: { Accept: "application/json" },
      });
      const payload = await response.json();
      const data = (payload && payload.data) || {};
      applyLiveState({ ...(data.status || {}), running: data.running === true });
    } catch (err) {
      applyLiveState({ running: false });
    }
  }

  async function toggleRecording() {
    if (!liveState || toggleBusy) return;
    const action = liveState.recording ? "stop_rec" : "start_rec";
    toggleBusy = true;
    if (recToggle) {
      recToggle.disabled = true;
      if (recToggleLabel)
        recToggleLabel.innerHTML =
          '<span class="spinner-border spinner-border-sm me-1" role="status" aria-hidden="true"></span>Working...';
    }
    try {
      const params = new URLSearchParams();
      params.set("action", action);
      params.set("stream", liveState.stream != null ? String(liveState.stream) : getValue(recStream) || "0");
      const response = await fetch(API_URL, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: params.toString(),
      });
      const payload = await response.json();
      if (!response.ok || (payload && payload.error)) {
        const message =
          payload && payload.error && payload.error.message
            ? payload.error.message
            : `Request failed with status ${response.status}`;
        throw new Error(message);
      }
      setStatus(payload.message || "Recorder state updated.", "success");
      setTimeout(hideStatus, 2000);
    } catch (err) {
      setStatus("Recorder command failed.", "danger");
      showAlert("danger", err.message || "Recorder API request failed.");
    } finally {
      toggleBusy = false;
      refreshStatus();
    }
  }

  /* ── config (json-record.cgi) ── */

  function applyConfigState(data = {}) {
    const rec = data.recording || {};
    if (recEnabled) recEnabled.checked = boolFromValue(rec.enabled);
    if (recMode) recMode.value = rec.mode || "continuous";
    if (recStream) recStream.value = rec.stream != null ? String(rec.stream) : "0";
    if (recAudio) recAudio.checked = rec.audio !== false;
    if (recSegmentMinutes) recSegmentMinutes.value = rec.segment_minutes ?? 5;
    if (recPrebuffer) recPrebuffer.value = rec.prebuffer_sec ?? 5;
    if (recClipLength) recClipLength.value = rec.clip_length_sec ?? 60;
    if (recClipMaxMb) recClipMaxMb.value = rec.clip_max_mb ?? 100;
    if (recMaxStorageMb) recMaxStorageMb.value = rec.max_storage_mb ?? 0;
    if (recStoragePath) recStoragePath.value = data.storage_path || "";
    if (recMountList) {
      recMountList.innerHTML = "";
      (Array.isArray(data.mounts) ? data.mounts : []).forEach((mount) => {
        const option = document.createElement("option");
        option.value = mount;
        recMountList.appendChild(option);
      });
    }
  }

  async function loadState() {
    showBusy("Loading recording settings...");
    try {
      const response = await fetch(API_URL, {
        headers: { Accept: "application/json" },
      });
      const payload = await response.json();
      if (!response.ok || (payload && payload.error)) {
        const message =
          payload && payload.error
            ? payload.error.message
            : `Request failed with status ${response.status}`;
        throw new Error(message || "Unable to load settings");
      }
      applyConfigState(payload.data || {});
      setStatus("Settings loaded.", "success");
      setTimeout(hideStatus, 2000);
    } catch (err) {
      setStatus("Unable to load settings.", "danger");
      showAlert("danger", err.message || "Recording API request failed.");
    } finally {
      hideBusy();
    }
  }

  function buildRecordParams() {
    const params = new URLSearchParams();
    params.set("enabled", isChecked(recEnabled) ? "true" : "false");
    params.set("mode", getValue(recMode) || "continuous");
    params.set("stream", getValue(recStream) || "0");
    params.set("audio", isChecked(recAudio) ? "true" : "false");
    params.set("segment_minutes", getValue(recSegmentMinutes));
    params.set("prebuffer_sec", getValue(recPrebuffer));
    params.set("clip_length_sec", getValue(recClipLength));
    params.set("clip_max_mb", getValue(recClipMaxMb));
    params.set("max_storage_mb", getValue(recMaxStorageMb));
    params.set("storage_path", getValue(recStoragePath).trim());
    return params;
  }

  async function submitForm(event) {
    event.preventDefault();
    toggleButton(recordSubmit, true);
    showBusy("Saving recording settings...");
    try {
      const response = await fetch(API_URL, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: buildRecordParams().toString(),
      });
      const payload = await response.json();
      if (!response.ok || (payload && payload.error)) {
        const message =
          payload && payload.error
            ? payload.error.message
            : `Request failed with status ${response.status}`;
        throw new Error(message || "Unable to save changes");
      }
      applyConfigState(payload.data || {});
      const successMessage = payload.message || "Recording settings updated.";
      setStatus(successMessage, "success");
      showAlert("success", successMessage);
      setTimeout(hideStatus, 2000);
    } catch (err) {
      setStatus("Unable to save changes.", "danger");
      showAlert("danger", err.message || "Unexpected error while saving.");
    } finally {
      hideBusy();
      toggleButton(recordSubmit, false);
    }
  }

  if (recordForm) recordForm.addEventListener("submit", submitForm);
  if (recordReload)
    recordReload.addEventListener("click", (event) => {
      event.preventDefault();
      loadState();
    });
  if (recToggle) recToggle.addEventListener("click", toggleRecording);

  loadState();
  refreshStatus();
  pollTimer = setInterval(refreshStatus, POLL_MS);

  window.addEventListener("beforeunload", () => {
    if (pollTimer) clearInterval(pollTimer);
  });
})();
