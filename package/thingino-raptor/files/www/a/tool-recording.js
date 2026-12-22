(function () {
  "use strict";

  if (!document.body || document.body.id !== "page-tool-recording") return;

  const API = "/x/json-recording.cgi";
  const FIELDS = {
    enabled: "bool",
    mode: "value",
    stream: "value",
    audio: "bool",
    segment_minutes: "value",
    storage_path: "value",
    max_storage_mb: "value",
    min_free_mb: "value",
    min_free_pct: "value",
    clip_max_mb: "value",
    prebuffer_sec: "value",
    clip_length_sec: "value",
  };
  const MOTION_FIELDS = ["prebuffer_sec", "clip_length_sec"];

  const el = (id) => document.getElementById(id);
  const form = el("recForm");
  const saveBtn = el("rec-save");
  const capBtn = el("rec-cap-suggest");
  const saveLabel = saveBtn ? saveBtn.innerHTML : "";

  let state = null;
  let capSuggestion = 0;

  let noMotion = false;
  // The fields edited since the last load or save: a refresh leaves them alone.
  const edited = new Set();
  // Only the answer to the newest load or save is applied.
  let generation = 0;
  let saving = false;
  // Refreshes asked for during a save, resolved once one has run after it.
  let waiting = [];

  function toast(type, message) {
    if (typeof window.showAlert === "function") window.showAlert(type, message);
    else console.log("[recording]", type, message);
  }

  function busy(message) {
    if (typeof window.showBusy === "function") window.showBusy(message);
  }

  function idle() {
    if (typeof window.hideBusy === "function") window.hideBusy();
  }

  function humanKib(kib) {
    const k = Number(kib) || 0;
    if (k < 1024) return k + " KB";
    if (k < 1048576) return (k / 1024).toFixed(k < 10240 ? 1 : 0) + " MB";
    return (k / 1048576).toFixed(1) + " GB";
  }

  function humanBytes(bytes) {
    return humanKib(Math.round((Number(bytes) || 0) / 1024));
  }

  async function request(url, options) {
    const response = await fetch(
      url,
      Object.assign({ cache: "no-store" }, options),
    );
    let payload = null;
    try {
      payload = await response.json();
    } catch (e) {
      payload = null;
    }
    if (!response.ok || !payload || payload.error) {
      const message =
        payload && payload.error && payload.error.message
          ? payload.error.message
          : "Request failed with status " + response.status;
      throw new Error(message);
    }
    return payload;
  }

  function post(params, signal) {
    return request(API, {
      signal,
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams(params).toString(),
    });
  }

  function note(variant, text, link) {
    const div = document.createElement("div");
    div.className = "alert alert-" + variant + " py-2 mb-2";
    div.textContent = text;
    if (link) {
      const a = document.createElement("a");
      a.href = link.href;
      a.className = "alert-link ms-1";
      a.textContent = link.text;
      div.appendChild(a);
    }
    el("rec-notes").appendChild(div);
  }

  // Whether rmr keeps space free: in MB, or by the share set, else its default.
  function keepsFree(s) {
    return s.min_free_mb > 0 || (s.min_free_pct ?? s.min_free_pct_default) > 0;
  }

  function renderRecorder(data) {
    const s = data.settings;
    const st = data.storage;
    const rmr = data.rmr || {};
    const status = rmr.status || null;
    let line;
    let detail = "";

    if (!data.built) {
      line = "Not part of this image";
    } else if (!rmr.running) {
      line = s.enabled ? "Not running" : "Off";
      if (s.enabled)
        detail =
          "Recording is enabled but the recorder is not running. Save the settings to start it.";
    } else if (!st.on_media || !st.writable) {
      line = "Standing by for storage";
      detail =
        "It writes nothing until the storage path is on mounted, writable media, and resumes by itself.";
    } else if (st.too_small) {
      line = "Standing by for storage";
      detail =
        "The card's partition is under 512 MB, so the recorder does not use it on its own. Use a larger card, or set the storage path to record to this one.";
    } else if (!status) {
      line = "Running";
    } else if (status.mode === "motion") {
      line = status.recording
        ? "Recording a motion clip"
        : status.enabled
          ? "Waiting for motion"
          : "Idle";
    } else if (status.recording) {
      line =
        "Recording, " +
        (status.mode === "both" ? "continuous and motion clips" : "continuous");
      if (status.clip) line += " (a clip is being written)";
      if (status.file) {
        detail =
          status.file.replace(st.path, "").replace(/^\//, "") +
          ", " +
          humanBytes(status.bytes) +
          " so far";
      }
    } else if (status.enabled) {
      // Under its default share rmr stops only when it has nothing left to
      // free, and what it freed last stays free.
      const byDefault = s.min_free_pct === null && s.min_free_pct_default > 0;
      const full = byDefault
        ? (st.total_kib * s.min_free_pct_default) / 100
        : 1024;
      line =
        st.avail_kib != null && st.avail_kib < full
          ? "Stopped: the storage is full"
          : "Not recording";
      detail = byDefault
        ? "The recorder stops when the storage is full of other files and it has no older recording to delete, and stays stopped, even once space is freed. Free some space and press Rec on the control bar."
        : "The recorder stops when the storage fills and stays stopped, even once space is freed. Free some space and press Rec on the control bar, or set a size cap or free space to keep and save.";
    } else {
      line =
        data.timelapse_enabled && !s.enabled
          ? "Idle (running for the timelapse)"
          : "Idle";
    }
    el("rec-state").textContent = line;
    el("rec-state-detail").textContent = detail;
  }

  function renderStorage(data) {
    const s = data.settings;
    const st = data.storage;
    el("rec-notes").textContent = "";
    capSuggestion = 0;

    if (st.on_media) {
      el("rec-storage").textContent =
        st.total_kib != null
          ? humanKib(st.avail_kib) + " free of " + humanKib(st.total_kib)
          : "Mounted";
      el("rec-storage-detail").textContent =
        st.path +
        (st.mount ? " on " + st.mount : "") +
        (st.device ? " (" + st.device + ")" : "");
      if (st.total_kib != null)
        capSuggestion = Math.floor((st.total_kib / 1024) * 0.9);
    } else {
      el("rec-storage").textContent = "No storage";
      el("rec-storage-detail").textContent = st.path;
    }

    if (!data.built) {
      note(
        "secondary",
        "The recorder (rmr) is not built into this image, so nothing can be recorded here.",
      );
      return;
    }
    if (!st.on_media) {
      note(
        "warning",
        "The storage path is not on mounted media (no card?). The recorder waits and writes nothing; it resumes by itself when the media is mounted.",
        { href: "/tool-sdcard.html", text: "SD card" },
      );
    } else if (!st.writable) {
      note("danger", "The storage is mounted but not writable.");
    }
    const totalMb = st.total_kib != null ? st.total_kib / 1024 : null;
    if (s.enabled && s.max_storage_mb <= 0 && !keepsFree(s)) {
      note(
        "warning",
        "Neither a size cap nor free space to keep is set: recording stops when the storage is full.",
      );
    } else if (totalMb != null && s.max_storage_mb > totalMb) {
      note(
        "warning",
        "The size cap is larger than the storage, so it never takes effect.",
      );
    }

    if (
      s.enabled &&
      s.mode !== "continuous" &&
      !noMotion &&
      data.motion_enabled === false
    ) {
      note(
        "warning",
        "Motion detection is off, so no motion clip will be recorded.",
      );
    }

    if (capBtn) {
      // Not beside the default share: a cap would turn that off.
      const offer =
        capSuggestion > 0 &&
        ((s.max_storage_mb <= 0 && !keepsFree(s)) ||
          s.max_storage_mb > capSuggestion);
      capBtn.hidden = !offer;
      if (offer)
        capBtn.textContent =
          "Use 90% of the storage (" + capSuggestion + " MB)";
    }
  }

  function fillForm(data) {
    const settings = data.settings;
    // A stream the config names that the select does not offer.
    const streamSel = el("rec_stream");
    if (streamSel && !edited.has("stream")) {
      streamSel
        .querySelectorAll("option[data-from-config]")
        .forEach((o) => o.remove());
      const want = String(settings.stream);
      const known = Array.prototype.some.call(
        streamSel.options,
        (o) => o.value === want,
      );
      if (!known) {
        const option = document.createElement("option");
        option.value = want;
        option.dataset.fromConfig = "1";
        option.textContent = "Stream " + want + " (from the config)";
        streamSel.appendChild(option);
      }
    }
    Object.keys(FIELDS).forEach((name) => {
      const input = el("rec_" + name);
      if (!input || edited.has(name)) return;
      if (FIELDS[name] === "bool") input.checked = settings[name] === true;
      else input.value = settings[name] ?? "";
    });
    const path = el("rec_storage_path");
    if (path) path.placeholder = data.storage.path;
    const share = el("rec_min_free_pct");
    if (share) share.placeholder = settings.min_free_pct_default + " (default)";
  }

  function lockForm(data) {
    const all = form ? form.querySelectorAll("input, select, button") : [];
    all.forEach((input) => {
      input.disabled = !data.built;
    });
    if (!data.built) return;
    el("rec-streams-note").hidden = !data.settings.streams;
    if (data.settings.streams) el("rec_stream").disabled = true;
    // segment_seconds, when set, overrides segment_minutes.
    el("rec-segment-note").hidden = !(data.settings.segment_seconds > 0);
    if (data.settings.segment_seconds > 0) {
      el("rec-segment-note").textContent =
        "The config's segment_seconds (" +
        data.settings.segment_seconds +
        " s) sets the segment length, so this one is not used.";
      el("rec_segment_minutes").disabled = true;
    }
    el("rec-motion-locked").hidden = !noMotion;
    Array.prototype.forEach.call(el("rec_mode").options, (option) => {
      option.disabled =
        noMotion &&
        option.value !== "continuous" &&
        option.value !== data.settings.mode;
    });
    if (noMotion) {
      MOTION_FIELDS.forEach((name) => {
        const input = el("rec_" + name);
        if (input) input.disabled = true;
      });
    }
  }

  function formParams() {
    const params = { action: "save" };
    Object.keys(FIELDS).forEach((name) => {
      const input = el("rec_" + name);
      // Only what was edited: an old value of another field, sent along, would
      // undo a Rec or a save made since this page read it.
      if (!input || input.disabled || !edited.has(name)) return;
      params[name] =
        FIELDS[name] === "bool"
          ? input.checked
            ? "true"
            : "false"
          : // Not a number: refused by the save, not taken as an emptied field.
            input.validity && input.validity.badInput
            ? "?"
            : input.value.trim();
    });
    return params;
  }

  async function save(event) {
    event.preventDefault();
    generation++;
    saving = true;
    el("rec-reload").disabled = true;
    saveBtn.disabled = true;
    saveBtn.innerHTML =
      '<span class="spinner-border spinner-border-sm me-2" role="status" aria-hidden="true"></span>Saving...';
    busy("Saving recording settings...");
    // What is typed while the save is out counts as edited again.
    const params = formParams();
    const sent = Array.from(edited);
    edited.clear();
    let failed = false;
    try {
      // A save that never answers must not leave Save and Reload off for good.
      const limit = AbortSignal.timeout && AbortSignal.timeout(90000);
      const payload = await post(params, limit || undefined);
      applyState(payload.data);
      toast("success", payload.message || "Recording settings saved.");
    } catch (err) {
      failed = true;
      sent.forEach((name) => edited.add(name));
      toast("danger", err.message || "Could not save the recording settings.");
    } finally {
      idle();
      saveBtn.innerHTML = saveLabel;
      saveBtn.disabled = !(state && state.built);
      saving = false;
      el("rec-reload").disabled = false;
      // A refused save may have dropped a read in flight: ask again.
      if (failed || waiting.length) {
        const asked = waiting.splice(0);
        reload(true).then(() => asked.forEach((done) => done()));
      }
    }
  }

  function applyState(data) {
    state = data;
    noMotion = data.motion_built === false;
    renderRecorder(data);
    renderStorage(data);
    fillForm(data);
    lockForm(data);
  }

  async function reload(quiet) {
    if (quiet && saving) return new Promise((resolve) => waiting.push(resolve));
    const mine = ++generation;
    // Reload puts the last state back at once: a read that fails must not leave
    // values on screen that a save would not send.
    // With nothing read yet there is nothing to put back: what was typed stays.
    if (!quiet && state) {
      edited.clear();
      fillForm(state);
    }
    if (!quiet) busy("Loading recording state...");
    try {
      const payload = await request(API);
      if (mine !== generation) return;
      applyState(payload.data);
    } catch (err) {
      if (mine !== generation) return;
      el("rec-state").textContent = "Could not read the recorder's state.";
      toast("danger", err.message || "The recording request failed.");
    } finally {
      if (!quiet) idle();
    }
  }

  function markEdited(event) {
    const id = (event.target && event.target.id) || "";
    if (id.indexOf("rec_") === 0) edited.add(id.slice(4));
  }

  if (form) {
    form.addEventListener("submit", save);
    form.addEventListener("input", markEdited);
    form.addEventListener("change", markEdited);
  }
  el("rec-reload").addEventListener("click", () => reload(false));
  if (capBtn)
    capBtn.addEventListener("click", () => {
      el("rec_max_storage_mb").value = capSuggestion;
      edited.add("max_storage_mb");
    });

  // Rec from the control bar, another tab or the API. The first
  // heartbeat reloads too: a Rec between the page's own read and it
  // would otherwise stay off the screen until the next change.
  let lastRec = "";
  function onHeartbeat(event) {
    const hb = (event && event.detail) || {};
    if (hb.rec_ch0 === undefined) return;
    const rec = `${hb.rec_ch0}/${hb.rec_ch1}`;
    const changed = rec !== lastRec;
    lastRec = rec;
    if (changed) reload(true);
  }
  function onLeave() {
    document.removeEventListener("thingino:heartbeat", onHeartbeat);
    document.removeEventListener("thingino:page-leave", onLeave);
  }
  document.addEventListener("thingino:heartbeat", onHeartbeat);
  document.addEventListener("thingino:page-leave", onLeave);

  reload(false);
})();
