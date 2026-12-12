(function () {
  "use strict";

  if (!document.body || document.body.id !== "page-tool-recording") return;

  const API = "/x/json-recording.cgi";
  const PREFIX = { continuous: "", clips: "clips/", timelapse: "timelapse/" };
  const FIELDS = {
    enabled: "bool",
    mode: "value",
    stream: "value",
    audio: "bool",
    segment_minutes: "value",
    storage_path: "value",
    max_storage_mb: "value",
    min_free_mb: "value",
    clip_max_mb: "value",
    prebuffer_sec: "value",
    clip_length_sec: "value",
  };
  const MOTION_FIELDS = ["prebuffer_sec", "clip_length_sec"];

  const el = (id) => document.getElementById(id);
  const form = el("recForm");
  const saveBtn = el("rec-save");
  const capBtn = el("rec-cap-suggest");
  const kindSel = el("rec-kind");
  const daySel = el("rec-day");
  const listEl = el("rec-list");
  const listInfo = el("rec-list-info");
  const video = el("rec-video");
  const timeline = el("rec-timeline");
  const saveLabel = saveBtn ? saveBtn.innerHTML : "";

  let state = null;
  let usage = null;
  let usageAsked = false;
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

  function fileUrl(rel, download) {
    return API + "?file=" + encodeURIComponent(rel) + (download ? "&dl=1" : "");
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
      line =
        st.avail_kib != null && st.avail_kib < 1024
          ? "Stopped: the storage is full"
          : "Not recording";
      detail =
        "The recorder stops when the storage fills and stays stopped, even once space is freed. Free some space and press Rec on the control bar, or set a size cap or free space to keep and save.";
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
    if (!st.allowed) {
      note(
        "warning",
        "The storage path is not a folder this page can list: the recorder may use it, but this page does not list, play or delete files there.",
      );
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
    if (s.enabled && s.max_storage_mb === 0 && s.min_free_mb === 0) {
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
      const offer =
        capSuggestion > 0 &&
        (s.max_storage_mb === 0 || s.max_storage_mb > capSuggestion);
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
      else input.value = settings[name];
    });
    const path = el("rec_storage_path");
    if (path) path.placeholder = data.storage.path;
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

  function renderUsage() {
    const s = state.settings;
    const cap = s.max_storage_mb;
    el("rec-usage").textContent =
      "segments " +
      humanKib(usage.continuous_kib) +
      (cap > 0 ? " of the " + cap + " MB cap" : ", no cap");
    el("rec-usage-detail").textContent =
      "motion clips " +
      humanKib(usage.clips_kib) +
      (s.clip_max_mb > 0 ? " of " + s.clip_max_mb + " MB" : "") +
      ", timelapse " +
      humanKib(usage.timelapse_kib) +
      (state.timelapse_max_mb > 0
        ? " of " + state.timelapse_max_mb + " MB"
        : "");
  }

  function loadUsage() {
    usageAsked = true;
    usage = null;
    el("rec-usage").textContent = "…";
    el("rec-usage-detail").textContent = "";
    if (!state || !state.storage.on_media || !state.storage.allowed) {
      el("rec-usage").textContent = "-";
      return;
    }
    request(API + "?usage=1")
      .then((payload) => {
        usage = payload.data;
        renderUsage();
      })
      .catch(() => {
        el("rec-usage").textContent = "-";
      });
  }

  const DAY = 86400;
  let files = { continuous: [], clips: [], timelapse: null };
  let segs = [];
  let clips = [];
  let track = [];
  // The day segs, clips and track were listed for, and the newest listing asked.
  let listedDay = null;
  let listing = 0;
  let current = null;
  // The player has the file as it was while the recorder was writing it.
  let partial = false;
  let followedAt = "";
  let pendingSeek = null;
  let farSeek = null;
  let farPlay = false;
  let farTimer = 0;
  let headTime = 0;
  let span = DAY;
  let winFrom = 0;
  let dragging = false;
  let lastDrag = 0;

  const hms = (t) => {
    const s = Math.max(0, Math.floor(t));
    const p = (n) => String(n).padStart(2, "0");
    return (
      p(Math.floor(s / 3600) % 24) +
      ":" +
      p(Math.floor(s / 60) % 60) +
      ":" +
      p(s % 60)
    );
  };

  function lengthText(sec) {
    if (!sec) return "";
    if (sec < 60) return sec + " s";
    return (
      Math.floor(sec / 60) + " min" + (sec % 60 ? " " + (sec % 60) + " s" : "")
    );
  }

  function placeStale(list, seconds) {
    list.forEach((it) => {
      if (it.len <= seconds + 60 || it.size <= 0) return;
      const rates = list
        .filter((o) => o !== it && o.tag === it.tag && !o.open && o.len > 0)
        .map((o) => o.size / o.len)
        .sort((x, y) => x - y);
      if (!rates.length) return;
      const rate = rates[Math.floor(rates.length / 2)];
      const len = Math.max(1, Math.round(it.size / rate));
      if (rate <= 0 || len * 3 > it.len) return;
      if (Math.abs(it.len - len - 3600) < 120) return;
      const end = it.start + it.len;
      it.len = len;
      if (end <= DAY) it.start = Math.max(0, end - len);
    });
  }

  function items(kind, list, fallback) {
    const pre =
      kind === "clips" ? Number(state.settings.prebuffer_sec) || 0 : 0;
    const out = (list || []).map((f) => {
      const base = f.name.split("/").pop();
      const named =
        Number(base.slice(0, 2)) * 3600 +
        Number(base.slice(3, 5)) * 60 +
        Number(base.slice(6, 8));
      const dur = Number(f.dur) || 0;
      return {
        kind: kind,
        name: f.name,
        tag: f.tag || "",
        rel: PREFIX[kind] + daySel.value + "/" + f.name,
        start: Math.max(0, named - pre),
        len: dur > 0 ? dur + Math.min(pre, named) : 0,
        size: Number(f.size) || 0,
        open: !!f.open,
      };
    });
    if (kind === "continuous") placeStale(out, fallback);
    out.sort((a, b) => a.start - b.start || a.tag.localeCompare(b.tag));
    const first = out.filter((it) => !it.tag);
    first.forEach((it, i) => {
      const next = first[i + 1];
      if (it.len <= 0 || it.len > DAY) it.len = fallback;
      if (next && kind === "continuous" && it.start + it.len > next.start)
        it.len = next.start - it.start;
      if (it.start + it.len > DAY) it.len = DAY - it.start;
      if (it.len < 1) it.len = 1;
    });
    out.forEach((it) => {
      if (it.tag && (it.len <= 0 || it.len > DAY)) it.len = fallback;
    });
    return out;
  }

  function setRows(message, className) {
    listEl.textContent = "";
    const tr = document.createElement("tr");
    const td = document.createElement("td");
    td.colSpan = 4;
    td.className = className || "text-secondary";
    td.textContent = message;
    tr.appendChild(td);
    listEl.appendChild(tr);
  }

  function fillDays() {
    const all = {};
    ["continuous", "clips", "timelapse"].forEach((kind) => {
      ((state && state.days && state.days[kind]) || []).forEach((d) => {
        all[d] = true;
      });
    });
    const days = Object.keys(all).sort().reverse();
    const keep = daySel.value;
    daySel.textContent = "";
    days.forEach((d) => {
      const option = document.createElement("option");
      option.value = d;
      option.textContent = d;
      daySel.appendChild(option);
    });
    if (days.indexOf(keep) >= 0) daySel.value = keep;
    daySel.disabled = days.length === 0;
    return days.length;
  }

  function place(node, from, len) {
    node.style.left = ((from - winFrom) / span) * 100 + "%";
    if (len != null)
      node.style.width = Math.max((len / span) * 100, 0.15) + "%";
  }

  function drawTimeline() {
    timeline.textContent = "";
    const step =
      span > 21600 ? 3600 : span > 3600 ? 1800 : span > 600 ? 300 : 60;
    const labelEvery = span > 21600 ? 3 : 1;
    for (
      let t = Math.ceil(winFrom / step) * step;
      t < winFrom + span;
      t += step
    ) {
      const line = document.createElement("div");
      line.className = "rec-hour";
      place(line, t);
      if ((t / step) % labelEvery === 0) {
        const label = document.createElement("span");
        label.textContent = hms(t).slice(0, 5);
        line.appendChild(label);
      }
      timeline.appendChild(line);
    }
    const visible = (it) =>
      it.start < winFrom + span && it.start + it.len > winFrom;
    segs.filter(visible).forEach((it) => {
      const block = document.createElement("div");
      block.className = "rec-seg" + (it.open ? " rec-open" : "");
      place(block, it.start, it.len);
      timeline.appendChild(block);
    });
    clips.filter(visible).forEach((it) => {
      const tick = document.createElement("div");
      tick.className = "rec-tick";
      tick.title = "Motion " + hms(it.start);
      place(tick, it.start, it.len);
      timeline.appendChild(tick);
    });
    const head = document.createElement("div");
    head.className = "rec-head";
    head.id = "rec-head";
    timeline.appendChild(head);
    moveHead();
    el("rec-timeline-info").textContent =
      hms(winFrom).slice(0, 5) +
      " to " +
      hms(Math.min(winFrom + span, DAY - 1)).slice(0, 5) +
      " · " +
      segs.length +
      " segment" +
      (segs.length === 1 ? "" : "s") +
      " · " +
      clips.length +
      " motion event" +
      (clips.length === 1 ? "" : "s");
  }

  function moveHead() {
    const head = el("rec-head");
    if (!head) return;
    const inside = headTime >= winFrom && headTime <= winFrom + span;
    head.hidden = !inside;
    if (inside) place(head, headTime);
    el("rec-now").textContent = current
      ? daySel.value +
        " " +
        hms(headTime) +
        (current.tag ? " (" + current.tag + ")" : "")
      : "";
  }

  function follow() {
    if (span >= DAY) return false;
    if (headTime >= winFrom && headTime < winFrom + span) return false;
    winFrom = Math.max(
      0,
      Math.min(DAY - span, Math.floor(headTime / span) * span),
    );
    return true;
  }

  function setSpan(seconds) {
    span = seconds;
    winFrom =
      span >= DAY ? 0 : Math.max(0, Math.min(DAY - span, headTime - span / 2));
    document.querySelectorAll("[data-rec-span]").forEach((b) => {
      b.classList.toggle("active", Number(b.dataset.recSpan) === span);
    });
    drawTimeline();
  }

  function markEvent() {
    document.querySelectorAll("#rec-events .rec-event").forEach((card) => {
      const start = Number(card.dataset.start);
      const len = Number(card.dataset.len);
      card.classList.toggle(
        "active",
        headTime >= start && headTime < start + len,
      );
    });
  }

  let reopenedFor = null;

  function start() {
    const started = video.play();
    if (started && typeof started.catch === "function") started.catch(() => {});
  }

  function seekTo(t) {
    farSeek = null;
    clearTimeout(farTimer);
    const known = video.duration;
    if (!isFinite(known) || t <= known - 0.5) {
      video.currentTime = t;
      return;
    }
    if (current && current.open && reopenedFor !== t) {
      const playing = !video.paused;
      reopenedFor = t;
      pendingSeek = t;
      video.src = fileUrl(current.rel, false) + "&at=" + Date.now();
      video.load(); // pauses
      if (playing) start();
      return;
    }
    if (
      current &&
      t < current.len &&
      current.len - known > 3 &&
      video.networkState === video.NETWORK_LOADING
    ) {
      farSeek = t;
      farPlay = farPlay || !video.paused;
      video.pause();
      video.preload = "auto";
      farTimer = setTimeout(() => farDone(true), 30000);
      return;
    }
    video.currentTime = Math.max(0, known - 0.5);
  }

  function farDone(anyway) {
    if (farSeek == null) return;
    if (!anyway && !(video.duration >= farSeek + 0.5)) return;
    const t = Math.min(farSeek, Math.max(0, video.duration - 0.5));
    farSeek = null;
    clearTimeout(farTimer);
    video.preload = "metadata";
    video.currentTime = t;
    if (farPlay) start();
    farPlay = false;
  }

  function clearPlayer() {
    farSeek = null;
    clearTimeout(farTimer);
    video.pause();
    video.removeAttribute("src");
    video.load();
    current = null;
    partial = false;
  }

  function load(item, offset, autoplay) {
    el("rec-video-note").hidden = true;
    const grown =
      (item.open || partial) &&
      video.readyState >= 1 &&
      offset > video.duration - 1;
    farSeek = null;
    farPlay = false;
    clearTimeout(farTimer);
    if (current === null || current.rel !== item.rel || grown) {
      pendingSeek = offset || 0;
      reopenedFor = pendingSeek; // opened just now: no second time for it
      partial = item.open;
      video.src = fileUrl(item.rel, false) + (grown ? "&at=" + Date.now() : "");
      video.load();
    } else if (video.readyState >= 1) {
      current = item;
      seekTo(offset || 0);
    } else {
      pendingSeek = offset || 0;
    }
    current = item;
    headTime = item.start + (offset || 0);
    if (follow()) drawTimeline();
    else moveHead();
    markEvent();
    if (autoplay && farSeek != null) farPlay = true;
    else if (autoplay) start();
  }

  function itemAt(t) {
    let next = null;
    for (let i = 0; i < track.length; i++) {
      const it = track[i];
      if (t >= it.start && t < it.start + it.len)
        return { item: it, offset: t - it.start };
      if (!next && it.start > t) next = it;
    }
    return next ? { item: next, offset: 0 } : null;
  }

  function seekDay(t, autoplay) {
    const hit = itemAt(Math.max(0, Math.min(DAY - 1, t)));
    if (hit) load(hit.item, hit.offset, autoplay);
  }

  function timeAt(event) {
    const box = timeline.getBoundingClientRect();
    const x = Math.max(0, Math.min(box.width, event.clientX - box.left));
    return winFrom + (x / (box.width || 1)) * span;
  }

  function playEvent(clip) {
    const hit = segs.length ? itemAt(clip.start) : null;
    if (hit && hit.item.start <= clip.start) seekDay(clip.start, true);
    else load(clip, 0, true);
  }

  function stepEvent(direction) {
    const target =
      direction > 0
        ? clips.find((c) => c.start > headTime + 1)
        : clips
            .slice()
            .reverse()
            .find((c) => c.start < headTime - 3);
    if (target) playEvent(target);
  }

  function drawEvents() {
    const strip = el("rec-events");
    strip.textContent = "";
    clips.forEach((clip) => {
      const card = document.createElement("button");
      card.type = "button";
      card.className = "rec-event btn btn-sm btn-outline-warning";
      card.dataset.start = clip.start;
      card.dataset.len = clip.len;
      card.title = "Motion at " + hms(clip.start);
      card.textContent =
        hms(clip.start) +
        (clip.open ? " · recording" : " · " + lengthText(clip.len));
      card.addEventListener("click", () => playEvent(clip));
      strip.appendChild(card);
    });
    markEvent();
  }

  async function remove(item, row) {
    const ask =
      window.thinginoConfirm ||
      ((message) => Promise.resolve(window.confirm(message)));
    if (!(await ask("Delete this recording?\n" + item.rel))) return;
    try {
      await post({ action: "delete", file: item.rel });
      if (current && current.rel === item.rel) clearPlayer();
      row.remove();
      if (usage) {
        const key = item.kind + "_kib";
        usage[key] = Math.max(0, usage[key] - Math.round(item.size / 1024));
      }
      toast("success", "Recording deleted.");
      await reload(true);
    } catch (err) {
      toast("danger", err.message || "Could not delete the recording.");
    }
  }

  function button(className, icon, title) {
    const b = document.createElement("button");
    b.type = "button";
    b.className = className;
    b.title = title;
    b.setAttribute("aria-label", title);
    const i = document.createElement("i");
    i.className = icon;
    b.appendChild(i);
    return b;
  }

  function drawFiles() {
    const kind = kindSel.value;
    const list = files[kind];
    listEl.textContent = "";
    listInfo.textContent = "";
    if (!list || !list.length) {
      setRows(
        list === null ? "Loading…" : "No recordings of this kind on this day.",
      );
      return;
    }
    let total = 0;
    list
      .slice()
      .reverse()
      .forEach((item) => {
        total += item.size;
        const tr = document.createElement("tr");
        const when = document.createElement("td");
        when.textContent = daySel.value + " " + hms(item.start);
        if (item.tag) {
          const badge = document.createElement("span");
          badge.className = "badge text-bg-secondary ms-2";
          badge.textContent = item.tag;
          badge.title = "A stream of [recording] streams";
          when.appendChild(badge);
        }
        if (item.open) {
          const badge = document.createElement("span");
          badge.className = "badge text-bg-danger ms-2";
          badge.textContent = "recording";
          when.appendChild(badge);
        }
        const len = document.createElement("td");
        len.className = "text-end";
        len.textContent = kind === "timelapse" ? "" : lengthText(item.len);
        const size = document.createElement("td");
        size.className = "text-end";
        size.textContent = humanBytes(item.size);
        const actions = document.createElement("td");
        actions.className = "text-end text-nowrap";

        const playBtn = button(
          "btn btn-sm btn-primary me-1",
          "bi bi-play-fill",
          "Play",
        );
        playBtn.addEventListener("click", () => {
          load(item, 0, true);
          video.scrollIntoView({ block: "nearest" });
        });
        const dl = document.createElement("a");
        dl.className = "btn btn-sm btn-outline-secondary me-1";
        dl.href = fileUrl(item.rel, true);
        dl.setAttribute("download", item.rel.replace(/\//g, "_"));
        dl.title = "Download";
        dl.setAttribute("aria-label", "Download");
        const dlIcon = document.createElement("i");
        dlIcon.className = "bi bi-download";
        dl.appendChild(dlIcon);
        const delBtn = button(
          "btn btn-sm btn-outline-danger",
          "bi bi-trash",
          "Delete",
        );
        delBtn.disabled = item.open;
        if (item.open) delBtn.title = "The recorder is writing this file";
        delBtn.addEventListener("click", () => remove(item, tr));

        actions.appendChild(playBtn);
        actions.appendChild(dl);
        actions.appendChild(delBtn);
        tr.appendChild(when);
        tr.appendChild(len);
        tr.appendChild(size);
        tr.appendChild(actions);
        listEl.appendChild(tr);
      });
    listInfo.textContent =
      list.length +
      " file" +
      (list.length === 1 ? "" : "s") +
      ", " +
      humanBytes(total);
  }

  function listOf(kind) {
    return request(
      API + "?list=" + kind + "&day=" + encodeURIComponent(daySel.value),
    ).then((payload) => payload.data.files || []);
  }

  function loadKind() {
    drawFiles();
    if (kindSel.value !== "timelapse" || files.timelapse !== null) return;
    const day = daySel.value;
    listOf("timelapse")
      .then((list) => {
        if (daySel.value !== day) return;
        files.timelapse = items("timelapse", list, 1);
        drawFiles();
      })
      .catch((err) =>
        setRows(
          "Could not list the recordings: " + (err.message || err),
          "text-danger",
        ),
      );
  }

  function forgetDay() {
    segs = [];
    clips = [];
    track = [];
    listedDay = null;
  }

  async function loadDay() {
    const mine = ++listing;
    const playing = current;
    files = { continuous: [], clips: [], timelapse: null };
    if (!state || !state.storage.allowed) {
      forgetDay();
      setRows("This page does not list files under this storage path.");
      drawTimeline();
      drawEvents();
      return;
    }
    if (!fillDays()) {
      forgetDay();
      setRows(state.storage.on_media ? "No recordings yet." : "No storage.");
      drawTimeline();
      drawEvents();
      return;
    }
    const day = daySel.value;
    // A refresh of the same day keeps its track until the new lists are in.
    if (day !== listedDay) forgetDay();
    if (playing && playing.rel.indexOf(PREFIX[playing.kind] + day + "/") !== 0)
      clearPlayer();
    setRows("Loading…");
    try {
      const both = await Promise.all([listOf("continuous"), listOf("clips")]);
      if (mine !== listing) return;
      const seconds =
        state.settings.segment_seconds > 0
          ? state.settings.segment_seconds
          : (state.settings.segment_minutes || 5) * 60;
      files.continuous = items("continuous", both[0], seconds);
      files.clips = items(
        "clips",
        both[1],
        state.settings.clip_length_sec || 60,
      );
    } catch (err) {
      if (mine !== listing) return;
      forgetDay();
      setRows(
        "Could not list the recordings: " + (err.message || err),
        "text-danger",
      );
      drawTimeline();
      drawEvents();
      return;
    }
    listedDay = day;
    segs = files.continuous.filter((it) => !it.tag);
    clips = files.clips.filter((it) => !it.tag);
    track = segs.length ? segs : clips;
    if (current) {
      const same = files.continuous
        .concat(files.clips)
        .find((it) => it.rel === current.rel);
      if (same) current = same;
    } else if (track.length) {
      headTime = track[track.length - 1].start;
    }
    if (span < DAY)
      winFrom = Math.max(
        0,
        Math.min(DAY - span, Math.floor(headTime / span) * span),
      );
    drawTimeline();
    drawEvents();
    loadKind();
  }

  // What the lists depend on, beside the files themselves.
  function listKey(data) {
    const rmr = data.rmr || {};
    return JSON.stringify([
      data.settings,
      data.storage.path,
      data.days,
      rmr.running,
      (rmr.status || {}).recording,
    ]);
  }

  function applyState(data, quiet, first) {
    // The first heartbeat found what the page's own read did: its lists stand.
    const same = first && state && listKey(state) === listKey(data);
    state = data;
    noMotion = data.motion_built === false;
    renderRecorder(data);
    renderStorage(data);
    fillForm(data);
    lockForm(data);
    const day = same ? null : loadDay();
    // Not asked yet: a heartbeat came before the page's own read was answered.
    if (!quiet || !usageAsked) loadUsage();
    else if (usage) renderUsage();
    return day;
  }

  async function reload(quiet, first) {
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
      await applyState(payload.data, quiet, first);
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

  kindSel.addEventListener("change", loadKind);
  daySel.addEventListener("change", () => {
    clearPlayer();
    loadDay();
  });
  document.querySelectorAll("[data-rec-span]").forEach((b) => {
    b.addEventListener("click", () => setSpan(Number(b.dataset.recSpan)));
  });
  el("rec-prev-event").addEventListener("click", () => stepEvent(-1));
  el("rec-next-event").addEventListener("click", () => stepEvent(1));
  el("rec-speed").addEventListener("change", () => {
    const rate = Number(el("rec-speed").value) || 1;
    video.defaultPlaybackRate = rate;
    video.playbackRate = rate;
  });

  timeline.addEventListener("pointerdown", (event) => {
    dragging = true;
    try {
      timeline.setPointerCapture(event.pointerId);
    } catch (e) {}
    seekDay(timeAt(event), false);
  });
  timeline.addEventListener("pointermove", (event) => {
    if (!dragging) return;
    const now = Date.now();
    if (now - lastDrag < 120) return;
    lastDrag = now;
    seekDay(timeAt(event), false);
  });
  timeline.addEventListener("pointerup", (event) => {
    if (!dragging) return;
    dragging = false;
    seekDay(timeAt(event), true);
  });
  timeline.addEventListener("pointercancel", () => {
    dragging = false;
  });

  video.addEventListener("loadedmetadata", () => {
    video.playbackRate = Number(el("rec-speed").value) || 1;
    if (pendingSeek != null) {
      const t = pendingSeek;
      pendingSeek = null;
      if (t > 0 && isFinite(video.duration)) seekTo(t);
    }
  });
  video.addEventListener("durationchange", () => farDone(false));
  video.addEventListener("timeupdate", () => {
    if (!current || dragging || video.seeking || farSeek != null) return;
    headTime = current.start + video.currentTime;
    if (follow()) drawTimeline();
    else moveHead();
    markEvent();
  });
  function playNext() {
    const i = track.findIndex((it) => it.rel === current.rel);
    if (i >= 0 && i + 1 < track.length) load(track[i + 1], 0, true);
  }

  // At the end of a file that was being written when the player opened it:
  // what was written since comes first, closed by now or not, once for each
  // place it ended at (a length can be a second too long).
  async function followOn(rel, at) {
    await reload(true);
    if (!current || current.rel !== rel) return;
    const place = rel + "@" + at;
    if (current.len > at + 1 && followedAt !== place) {
      followedAt = place;
      load(current, at, true);
    } else playNext();
  }

  video.addEventListener("ended", () => {
    if (!current) return;
    if (partial) followOn(current.rel, video.currentTime);
    else playNext();
  });
  video.addEventListener("error", () => {
    const src = video.getAttribute("src");
    if (!src) return;
    fetch(src, { method: "HEAD", cache: "no-store" })
      .then((response) => {
        if (response.status === 404) {
          toast("warning", "That recording is no longer on the storage.");
          clearPlayer();
          reload(true);
        } else {
          el("rec-video-note").hidden = false;
        }
      })
      .catch(() => {
        el("rec-video-note").hidden = false;
      });
  });

  // Rec from the control bar, another tab or the API. The first
  // heartbeat reloads too: a Rec between the page's own read and it
  // would otherwise stay off the screen until the next change.
  let lastRec = "";
  function onHeartbeat(event) {
    const hb = (event && event.detail) || {};
    if (hb.rec_ch0 === undefined) return;
    const rec = `${hb.rec_ch0}/${hb.rec_ch1}`;
    const first = lastRec === "";
    const changed = rec !== lastRec;
    lastRec = rec;
    if (changed) reload(true, first);
  }
  function onLeave() {
    document.removeEventListener("thingino:heartbeat", onHeartbeat);
    document.removeEventListener("thingino:page-leave", onLeave);
  }
  document.addEventListener("thingino:heartbeat", onHeartbeat);
  document.addEventListener("thingino:page-leave", onLeave);

  reload(false);
})();
