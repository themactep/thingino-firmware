const ThreadRtsp = 1;
const ThreadVideo = 2;
const ThreadAudio = 4;
const ThreadOSD = 8;

const ImageNoStream = "/a/nostream.svg";

var API_BASE =
  "http://" +
  (window.network_address || location.hostname) +
  ":8080/api/v1/config";

// The API key ("" when none is set), fetched once per page on first use.
function thinginoApiKey() {
  if (!window.__thinginoApiKeyPromise) {
    window.__thinginoApiKeyPromise = fetch("/x/api-key.cgi", {
      cache: "no-store",
    })
      .then(function (r) {
        return r.ok ? r.json() : {};
      })
      .then(function (d) {
        return d && d.exists && d.api_key ? d.api_key : "";
      })
      .catch(function () {
        return "";
      });
  }
  return window.__thinginoApiKeyPromise;
}
window.thinginoApiKey = thinginoApiKey;

async function apiFetch(url, options) {
  var key = await thinginoApiKey();
  options = options || {};
  options.headers = options.headers || {};
  if (key) options.headers["X-API-Key"] = key;
  return fetch(url, options);
}

let max = 0;

if (typeof window !== "undefined") {
  window.network_address =
    window.network_address || window.location.hostname || "";
}

let recordingState = {
  ch0: false,
  ch1: false,
};
const HeartBeatReconnectDelay = 5 * 1000;
const HeartBeatMaxReconnectDelay = 120 * 1000;
const HeartBeatEndpoint = "/x/json-heartbeat.cgi";
const SlowHeartbeatEndpoint = "/x/json-heartbeat-slow.cgi";
let heartbeatSource = null;
let slowHeartbeatInFlight = false;
let currentReconnectDelay = HeartBeatReconnectDelay;
let debugModalCtx = null;

// Password check state - must be initialized before heartbeat can start
let isDefaultPassword = false;
let passwordCheckComplete = false;

function $(n) {
  return document.querySelector(n);
}

function $$(n) {
  return document.querySelectorAll(n);
}

function $n(n) {
  return document.createElement(n);
}

function decodeBase64String(encoded) {
  if (!encoded) return "";
  try {
    const binary = atob(encoded);
    if (window.TextDecoder) {
      const bytes = new Uint8Array(binary.length);
      for (let i = 0; i < binary.length; i += 1) {
        bytes[i] = binary.charCodeAt(i);
      }
      return new TextDecoder("utf-8", { fatal: false }).decode(bytes);
    }
    return binary;
  } catch (err) {
    console.warn("Failed to decode base64 payload", err);
    return "";
  }
}

function agentApiUrl(path) {
  const rawPath = String(path || "");
  const normalized = rawPath.startsWith("/") ? rawPath : `/${rawPath}`;
  const queryIndex = normalized.indexOf("?");
  const agentPath =
    queryIndex >= 0 ? normalized.slice(0, queryIndex) : normalized;
  const query = queryIndex >= 0 ? normalized.slice(queryIndex + 1) : "";
  const params = new URLSearchParams(query);
  params.set("agent_path", agentPath);
  return `/x/agent.cgi?${params.toString()}`;
}

if (typeof window !== "undefined") {
  window.agentApiUrl = agentApiUrl;
}

// The scripts are asked one at a time: six at once can hang a camera with
// 64 MB. One that hangs gives its turn up.
const ScriptTurnMs = 15000;
let scriptTurns = Promise.resolve();

function scriptTurn(task) {
  const result = scriptTurns.then(task);
  const ended = result.catch(() => {});
  scriptTurns = scriptTurns.then(() =>
    Promise.race([ended, sleep(ScriptTurnMs)]),
  );
  return result;
}

// The agent's state file, sent without starting a process. Without it, or
// without an up-to-date answer in it, the callers ask the scripts.
const CameraState = (() => {
  const Url = "/x/state.cgi";
  const MaxAgeSec = 15; // the agent writes it every 10 s at the least
  const ShareMs = 1000; // what a page asks at the same time is one request
  const WaitMs = 3000; // for an answer that is being built again
  const RetryMs = 60000; // after an answer that was no state
  const LoadMs = 5000; // for the file itself
  const WriteMs = 30000; // for the answer to a write
  const HoldMs = 10000; // for the agent to notice a write
  const now = () => performance.now(); // no jumps, as the browser's clock may
  let snapshot = null;
  let snapshotAt = 0;
  let seenStamp = null; // of the last file read
  let lost = 0; // reads in a row without any answer
  let pending = null;
  let offUntil = 0;
  let writing = 0;
  let writingUntil = 0;
  let noWaitUntil = 0; // after a wait for nothing
  // The stamp before this page's last write: a file with it is out of date.
  let heldStamp = null;
  let heldUntil = 0;
  // Kept for the next page: it may open before the write has got anywhere.
  const HeldKey = "thingino-write";
  try {
    const held = JSON.parse(sessionStorage.getItem(HeldKey));
    const left = held ? held.until - Date.now() : 0;
    if (left > 0 && left <= HoldMs) {
      heldStamp = held.stamp;
      heldUntil = now() + left;
    }
  } catch (err) {
    /* none, or no sessionStorage */
  }

  function hold(stamp) {
    heldStamp = stamp;
    heldUntil = now() + HoldMs;
    try {
      if (stamp === null) sessionStorage.removeItem(HeldKey);
      else
        sessionStorage.setItem(
          HeldKey,
          JSON.stringify({ stamp, until: Date.now() + HoldMs }),
        );
    } catch (err) {
      /* no sessionStorage */
    }
  }

  async function load() {
    const response = await fetch(Url, {
      cache: "no-store",
      credentials: "same-origin",
      signal: AbortSignal.timeout?.(LoadMs), // none before Safari 16
    });
    if (response.status === 401) {
      const error = new Error("Not logged in");
      error.status = 401;
      throw error;
    }
    if (!response.ok) throw new Error(`HTTP error ${response.status}`);
    const state = await response.json();
    if (!state || state.version !== 1 || !state.data) {
      throw new Error("Not a state file");
    }
    // Both times are the camera's, so its clock may be wrong.
    const sent = Date.parse(response.headers.get("Date") || "") / 1000;
    if (!(Math.abs(sent - state.time) <= MaxAgeSec)) {
      throw new Error("The state file is old");
    }
    return state;
  }

  // Are the scripts to be asked for now?
  function isOff() {
    return now() < offUntil;
  }

  // The file, read now or within the last second; null without one.
  async function read(shareMs = ShareMs) {
    if (pending) return pending;
    if (snapshot && now() - snapshotAt < shareMs) return snapshot;
    if (isOff()) return null;
    const mine = load()
      .then((state) => {
        if (pending === mine) {
          snapshot = state;
          snapshotAt = now();
          seenStamp = state.stamp;
          lost = 0;
        }
        return state;
      })
      .catch((err) => {
        if (pending === mine) snapshot = null;
        if (err.status === 401) throw err;
        // Nobody there, or no answer in time: once is the Wi-Fi.
        const noAnswer = ["TypeError", "TimeoutError"].includes(err.name);
        if (!noAnswer || ++lost > 1) offUntil = now() + RetryMs;
        return null;
      })
      .finally(() => {
        if (pending === mine) pending = null;
      });
    pending = mine;
    return mine;
  }

  function isCurrent(state, name) {
    if (writing && now() < writingUntil) return false;
    if (heldStamp !== null) {
      if (state.stamp === heldStamp && now() <= heldUntil) return false;
      hold(null);
    }
    return !state.stale.includes(name);
  }

  // A copy of the answer of that name, undefined to have the scripts asked.
  async function get(name, waitMs = WaitMs) {
    const end = now() < noWaitUntil ? 0 : now() + waitMs;
    let pauseMs = 100;
    let shareMs = ShareMs;
    for (;;) {
      let state = null;
      try {
        state = await read(shareMs);
      } catch (err) {
        return undefined;
      }
      if (!state || !(name in state.data)) return undefined;
      if (isCurrent(state, name)) {
        return JSON.parse(JSON.stringify(state.data[name]));
      }
      if (now() >= end) {
        if (end && waitMs) noWaitUntil = now() + HoldMs;
        return undefined;
      }
      await sleep(pauseMs);
      pauseMs = Math.min(pauseMs * 2, 400);
      shareMs = 0;
    }
  }

  // The same, or what ask() has a script answer when its turn comes.
  async function answer(name, ask) {
    const known = await get(name);
    if (known !== undefined) return known;
    return scriptTurn(async () => {
      const built = await get(name, 0);
      return built !== undefined ? built : ask();
    });
  }

  function json(name, url) {
    return answer(name, async () => {
      const response = await fetch(url, {
        cache: "no-store",
        headers: { Accept: "application/json" },
      });
      if (!response.ok) throw new Error(`HTTP error ${response.status}`);
      return response.json();
    });
  }

  // A save through a script that moves the stamp itself.
  async function send(url, options) {
    const stamp = writeStarted();
    let done = true;
    try {
      const response = await fetch(url, options);
      done = response.ok;
      return response;
    } finally {
      writeEnded(stamp, done);
    }
  }

  // Around a write through agentctl, which moves the stamp.
  function writeStarted() {
    writing++;
    writingUntil = now() + WriteMs;
    const stamp = seenStamp !== null ? seenStamp : heldStamp;
    hold(stamp);
    return stamp;
  }
  function writeEnded(stamp, done) {
    writing--;
    // A refused one moved no stamp. One without an answer, as when the page is
    // left, may still move it, and so may another write under way.
    if (done || !writing) hold(done ? stamp : null);
    offUntil = 0; // the write may have been of the password
    noWaitUntil = 0;
    snapshot = null;
    pending = null; // may have been read before the write
  }

  return {
    read,
    answer,
    json,
    send,
    isCurrent,
    isOff,
    writeStarted,
    writeEnded,
  };
})();
window.thinginoState = CameraState;

// The requests for which agentctl moves the stamp the state is built from.
function isAgentWrite(method, path) {
  if (method === "PATCH") return true;
  return (
    method === "POST" &&
    /^\/?api\/v1\/actions\/(record|privacy|daynight|services|streamer)\b/.test(
      path,
    )
  );
}

const AgentConfigCache = {
  pending: null,
  value: null,
  fetchedAt: 0,
};

function invalidateAgentConfigCache() {
  AgentConfigCache.pending = null;
  AgentConfigCache.value = null;
  AgentConfigCache.fetchedAt = 0;
}

async function getAgentConfig(options = {}) {
  const { force = false, maxAgeMs = 3000 } = options;
  const now = Date.now();
  if (
    !force &&
    AgentConfigCache.value &&
    now - AgentConfigCache.fetchedAt <= maxAgeMs
  ) {
    return AgentConfigCache.value;
  }
  if (!force && AgentConfigCache.pending) {
    return AgentConfigCache.pending;
  }

  AgentConfigCache.pending = agentJsonRequest("/api/v1/config", {
    cache: "no-store",
  })
    .then((payload) => {
      AgentConfigCache.value = payload;
      AgentConfigCache.fetchedAt = Date.now();
      return payload;
    })
    .finally(() => {
      AgentConfigCache.pending = null;
    });

  return AgentConfigCache.pending;
}

if (typeof window !== "undefined") {
  window.getThinginoAgentConfig = getAgentConfig;
  window.invalidateThinginoAgentConfig = invalidateAgentConfigCache;
}

function isPreviewBootPending() {
  return (
    typeof document !== "undefined" &&
    document.body &&
    document.body.id === "page-preview" &&
    typeof window !== "undefined" &&
    window.__thinginoPreviewBootPending === true
  );
}

// One agent read at a time. A read that hangs gives its turn up after 15 s.
const AgentQueueSlotMs = 15000;
let agentQueueTail = Promise.resolve();

function agentQueue(task) {
  const result = agentQueueTail.then(task);
  const settled = result.then(
    () => {},
    () => {},
  );
  agentQueueTail = agentQueueTail.then(() =>
    Promise.race([
      settled,
      new Promise((resolve) => setTimeout(resolve, AgentQueueSlotMs)),
    ]),
  );
  return result;
}

async function agentJsonRequest(path, options = {}) {
  const method = (options.method || "GET").toUpperCase();
  if (method === "GET") {
    return CameraState.answer(path, () => agentJsonSend(path, options));
  }
  if (!isAgentWrite(method, path)) return agentJsonSend(path, options);
  const stamp = CameraState.writeStarted();
  let done = true;
  try {
    return await agentJsonSend(path, options);
  } catch (err) {
    done = !err.status;
    throw err;
  } finally {
    CameraState.writeEnded(stamp, done);
  }
}

async function agentJsonSend(path, options) {
  const requestOptions = { ...options };
  const headers = new Headers(requestOptions.headers || {});
  headers.set("Accept", "application/json");

  if (requestOptions.body !== undefined) {
    headers.set("Content-Type", "application/json");
    requestOptions.body = JSON.stringify(requestOptions.body);
  }

  requestOptions.headers = headers;

  const send = async () => {
    const answer = await fetch(agentApiUrl(path), requestOptions);
    return { response: answer, text: await answer.text() };
  };
  // A write is the user's action: it does not wait behind the page's reads.
  const isRead = (requestOptions.method || "GET").toUpperCase() === "GET";
  const { response, text } = await (isRead ? agentQueue(send) : send());
  const trimmedText = text ? text.trim() : "";
  let payload = null;

  if (trimmedText) {
    try {
      payload = JSON.parse(trimmedText);
    } catch (_err) {
      payload = null;
    }
  }

  if (
    response.ok &&
    payload &&
    Array.isArray(payload.restart_required) &&
    payload.restart_required.includes("streaming")
  ) {
    updateStreamerRestartNotice(true, true);
  }

  if (!response.ok) {
    const message =
      (payload && payload.error && payload.error.message) ||
      (payload && payload.message) ||
      (trimmedText && trimmedText.length <= 200 ? trimmedText : null) ||
      `HTTP error ${response.status}`;
    const error = new Error(message);
    error.status = response.status;
    error.body = trimmedText;
    throw error;
  }

  return payload;
}

function clearPendingButton(button) {
  if (button) button.classList.remove("pending");
}

function hideDebugModal(ctx = debugModalCtx) {
  if (!ctx) return;
  if (ctx.modalInstance) {
    ctx.modalInstance.hide();
  } else {
    ctx.modalEl.classList.remove("show");
    ctx.modalEl.style.display = "none";
    ctx.modalEl.setAttribute("aria-hidden", "true");
    ctx.modalEl.removeAttribute("aria-modal");
    if (ctx.buttonRef) ctx.buttonRef.classList.remove("active");
  }
}

function showDebugModal(ctx = debugModalCtx) {
  if (!ctx) return;
  if (ctx.modalInstance) {
    ctx.modalInstance.show();
  } else {
    ctx.modalEl.classList.add("show");
    ctx.modalEl.style.display = "block";
    ctx.modalEl.removeAttribute("aria-hidden");
    ctx.modalEl.setAttribute("aria-modal", "true");
  }
}

function ensureDebugModalStructure() {
  if (debugModalCtx) return debugModalCtx;
  const modalEl = document.createElement("div");
  modalEl.id = "debugInfoModal";
  modalEl.className = "modal fade";
  modalEl.tabIndex = -1;
  modalEl.setAttribute("aria-hidden", "true");
  modalEl.innerHTML = `
	  <div class="modal-dialog modal-lg modal-dialog-scrollable">
	    <div class="modal-content">
	      <div class="modal-header">
	        <h5 class="modal-title">Debug information</h5>
	        <button type="button" class="btn-close" data-bs-dismiss="modal" aria-label="Close"></button>
	      </div>
	      <div class="modal-body">
	        <p class="text-body-secondary mb-0">No debug information available.</p>
	      </div>
	    </div>
	  </div>`;
  document.body.appendChild(modalEl);
  const modalBody = modalEl.querySelector(".modal-body");
  let modalInstance = null;
  if (window.bootstrap && window.bootstrap.Modal) {
    modalInstance = window.bootstrap.Modal.getOrCreateInstance(modalEl);
  }
  const ctx = {
    modalEl,
    modalBody,
    modalInstance,
    buttonRef: null,
  };
  const closeBtn = modalEl.querySelector(".btn-close");
  if (closeBtn && (!window.bootstrap || !window.bootstrap.Modal)) {
    closeBtn.addEventListener("click", (ev) => {
      ev.preventDefault();
      hideDebugModal(ctx);
    });
  }
  modalEl.addEventListener("hidden.bs.modal", () => {
    if (ctx.buttonRef) ctx.buttonRef.classList.remove("active");
  });
  debugModalCtx = ctx;
  return ctx;
}

function populateDebugModalContent() {
  const ctx = ensureDebugModalStructure();
  if (!ctx || !ctx.modalBody) return ctx;
  const fragment = document.createDocumentFragment();
  $$(".ui-debug").forEach((panel) => {
    const clone = panel.cloneNode(true);
    clone.classList.remove("d-none");
    fragment.appendChild(clone);
  });
  ctx.modalBody.innerHTML = "";
  if (!fragment.childNodes.length) {
    const placeholder = document.createElement("p");
    placeholder.className = "text-body-secondary mb-0";
    placeholder.textContent = "No debug information available.";
    ctx.modalBody.appendChild(placeholder);
  } else {
    ctx.modalBody.appendChild(fragment);
  }
  return ctx;
}

const ThemeState = {
  endpoint: "/x/json-config-webui.cgi",
  preferenceKey: "thingino-theme-preference",
  activeKey: "thingino-theme-active",
};

function safeStorageGet(key) {
  try {
    if (!window.localStorage) return null;
    return localStorage.getItem(key);
  } catch (err) {
    return null;
  }
}

function safeStorageSet(key, value) {
  try {
    if (!window.localStorage) return;
    if (value === null || typeof value === "undefined" || value === "") {
      localStorage.removeItem(key);
      return;
    }
    localStorage.setItem(key, value);
  } catch (err) {
    // Best effort cache, ignore failures
  }
}

function applyThemeAttribute(theme) {
  if (!theme) return;
  let resolvedTheme = theme;

  // Resolve 'auto' based on time of day
  if (theme === "auto") {
    const hour = new Date().getHours();
    resolvedTheme = hour >= 8 && hour < 20 ? "light" : "dark";
  }

  document.documentElement.setAttribute("data-bs-theme", resolvedTheme);
  syncThemeToggle();
}

// Keep the footer toggle's aria-pressed in step with the theme in force,
// whoever changed it: a click, the cached theme or the server's answer.
function syncThemeToggle() {
  const themeBtn = $("#theme-toggle");
  if (!themeBtn) return;
  const dark =
    document.documentElement.getAttribute("data-bs-theme") === "dark";
  themeBtn.setAttribute("aria-pressed", dark ? "true" : "false");
}

function rememberThemeState(activeTheme, preferenceTheme) {
  if (activeTheme) {
    safeStorageSet(ThemeState.activeKey, activeTheme);
    applyThemeAttribute(activeTheme);
  }
  if (preferenceTheme) {
    safeStorageSet(ThemeState.preferenceKey, preferenceTheme);
  }
}

async function refreshThemeFromServer() {
  if (typeof fetch !== "function") return;
  try {
    const data = await CameraState.json("webui", ThemeState.endpoint);
    const preference = data && (data.theme || (data.webui && data.webui.theme));
    const active = (data && data.active_theme) || preference;
    rememberThemeState(active, preference);
  } catch (err) {
    if (typeof console !== "undefined" && typeof console.debug === "function") {
      console.debug(
        "Theme refresh skipped",
        err && err.message ? err.message : err,
      );
    }
  }
}

// A browser keeps its own theme until its user changes it. The camera's
// default is asked for once, by a browser that has none stored.
(function initThemeBridge() {
  const cachedTheme = safeStorageGet(ThemeState.activeKey);
  if (cachedTheme) {
    applyThemeAttribute(cachedTheme);
    return;
  }
  refreshThemeFromServer();
})();

window.thinginoTheme = {
  apply: applyThemeAttribute,
  remember: rememberThemeState,
  refresh: refreshThemeFromServer,
  getPreference: () => safeStorageGet(ThemeState.preferenceKey),
  getActive: () => safeStorageGet(ThemeState.activeKey),
};

function ts() {
  return Math.floor(Date.now());
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function hasNavigatorClipboard() {
  return (
    typeof navigator !== "undefined" &&
    !!navigator.clipboard &&
    !!window.isSecureContext
  );
}

function fallbackClipboardCopy(text) {
  return new Promise((resolve, reject) => {
    const textarea = document.createElement("textarea");
    textarea.value = text;
    textarea.style.position = "fixed";
    textarea.style.left = "-9999px";
    textarea.style.top = "-9999px";
    document.body.appendChild(textarea);
    try {
      textarea.focus();
      textarea.select();
      const successful = document.execCommand("copy");
      if (successful) {
        resolve(true);
      } else {
        reject(new Error("clipboard-fallback"));
      }
    } catch (err) {
      reject(err);
    } finally {
      textarea.remove();
    }
  });
}

async function copyTextToClipboard(text) {
  const value =
    typeof text === "string"
      ? text
      : text === null || typeof text === "undefined"
        ? ""
        : String(text);
  if (!value) {
    return Promise.reject(new Error("clipboard-empty"));
  }
  if (hasNavigatorClipboard()) {
    try {
      await navigator.clipboard.writeText(value);
      return true;
    } catch (err) {
      // Fallback below
    }
  }
  return fallbackClipboardCopy(value);
}

const clipboardApi = window.thinginoClipboard || {};
clipboardApi.copy = copyTextToClipboard;
clipboardApi.fallbackCopy = fallbackClipboardCopy;
clipboardApi.canUseNavigator = hasNavigatorClipboard;
window.thinginoClipboard = clipboardApi;

function setProgressBar(id, value, maxvalue, name) {
  const el = $(id);
  const safeMax = Number(maxvalue);
  if (!el || !Number.isFinite(safeMax) || safeMax <= 0) return;
  const safeValue = Math.max(0, Number(value) || 0);
  const valuePercent = Math.min(
    100,
    Math.max(0, Math.round((safeValue / safeMax) * 100)),
  );
  el.setAttribute("aria-valuemin", "0");
  el.setAttribute("aria-valuemax", safeMax);
  el.setAttribute("aria-valuenow", safeValue);
  el.style.width = valuePercent + "%";
  el.title =
    (name || "Usage") + ": " + safeValue + "KiB (" + valuePercent + "%)";
}

function setValue(data, domain, name) {
  const id = `#${domain}_${name}`;
  const el = $(id);
  if (!el) return;
  const value = data[name];
  if (typeof value === "undefined") return;

  el.disabled = false;
  const wrapper = el.closest(
    ".range, .number-range, .number, .select, .boolean, .file",
  );
  if (wrapper) wrapper.classList.remove("disabled");

  if (el.type === "checkbox") {
    el.checked = value;
  } else {
    el.value = value;
    if (el.type === "range") {
      $(`${id}-show`).textContent = value;
    }
    // Also update modal slider for number_range fields
    const slider = $(`${id}-slider`);
    if (slider) {
      slider.value = value;
      slider.disabled = false;
      const sliderValue = $(`${id}-slider-value`);
      if (sliderValue) sliderValue.textContent = value;
    }
  }
}

function setButtonPressed(button, on) {
  if (!button) return;
  const pressed = !!on;
  button.classList.toggle("active", pressed);
  button.setAttribute("aria-pressed", pressed ? "true" : "false");
}

function updateRecordingIcons() {
  $$("#recorder-ch0, #recorder-ch1").forEach((button) => {
    const channel = parseInt(button.dataset.channel);
    const isRecording = recordingState[`ch${channel}`];
    button.classList.remove("pending");
    setButtonPressed(button, isRecording);
    button.classList.toggle("recorder-active", isRecording);
  });
}

function updateRecordingState(state) {
  recordingState.ch0 = state.ch0;
  recordingState.ch1 = state.ch1;
  updateRecordingIcons();
}

function reportRecordingFailure(action, channel) {
  const message = `Failed to ${action} recording on channel ${channel}`;
  if (typeof showAlert === "function") {
    showAlert("danger", message);
  } else {
    alert(message);
  }
}

function toggleRecording(channel) {
  const button = $(`#recorder-ch${channel}`);
  const isRecording = recordingState[`ch${channel}`];
  const action = isRecording ? "stop" : "start";

  console.log(
    `toggleRecording called: channel=${channel}, currentState=${isRecording ? "recording" : "stopped"}, action=${action}`,
  );

  if (button) button.classList.add("pending");

  agentJsonRequest("/api/v1/actions/record", {
    method: "POST",
    body: { action, stream_id: channel },
    cache: "no-store",
  })
    .then((data) => {
      console.log(`Response received:`, data);
      if (data && data.status === "accepted") {
        const newState = action === "start";
        updateRecordingState({
          ch0: channel === 0 ? newState : recordingState.ch0,
          ch1: channel === 1 ? newState : recordingState.ch1,
        });
        return;
      }
      if (button) button.classList.remove("pending");
      reportRecordingFailure(action, channel);
    })
    .catch((err) => {
      console.error("Recording control failed:", err);
      if (button) button.classList.remove("pending");
      reportRecordingFailure(action, channel);
    });
}

function toggleMotion(state) {
  const button = $("#motion");
  if (button) button.classList.add("pending");

  agentJsonRequest("/api/v1/settings/motion/enabled", {
    method: "PATCH",
    body: { enabled: state },
    cache: "no-store",
  })
    .then((data) => {
      console.log(ts(), "<===", JSON.stringify(data));
      if (data && data.resource && data.resource.enabled !== undefined) {
        updateHeartbeatUi({ motion_enabled: data.resource.enabled });
        return;
      }
      if (data && data.enabled !== undefined) {
        updateHeartbeatUi({ motion_enabled: data.enabled });
        return;
      }
      if (data && data.motion && data.motion.enabled !== undefined) {
        updateHeartbeatUi({ motion_enabled: data.motion.enabled });
        return;
      }
      updateHeartbeatUi({ motion_enabled: state });
    })
    .catch((err) => {
      console.error("Motion toggle error", err);
      if (button) button.classList.remove("pending");
    });
}

function togglePrivacy(state) {
  const button = $("#privacy");
  if (button) button.classList.add("pending");

  agentJsonRequest("/api/v1/actions/privacy", {
    method: "POST",
    body: { enabled: state },
    cache: "no-store",
  })
    .then((data) => {
      console.log(ts(), "<===", JSON.stringify(data));
      if (data && data.privacy && data.privacy.enabled !== undefined) {
        updateHeartbeatUi({ privacy_enabled: data.privacy.enabled });
        return;
      }
      if (data && data.enabled !== undefined) {
        updateHeartbeatUi({ privacy_enabled: data.enabled });
        return;
      }
      updateHeartbeatUi({ privacy_enabled: state });
    })
    .catch((err) => {
      console.error("Privacy toggle error", err);
      if (button) button.classList.remove("pending");
    });
}

function toggleWireGuard(state) {
  var uiConfig = window.thinginoUIConfig || {};
  if (!uiConfig.device || !uiConfig.device.wireguard) return;

  const button = $("#wireguard");
  if (button) button.classList.add("pending");

  const targetState = state ? 1 : 0;
  CameraState.send("/x/json-wireguard.cgi?iface=wg0&state=" + targetState)
    .then(async (res) => {
      const text = await res.text();
      const data = text ? JSON.parse(text) : {};
      console.log(ts(), "<===", JSON.stringify(data));

      if (!res.ok || data.error) {
        throw new Error(data?.error?.message || `HTTP error ${res.status}`);
      }

      return data;
    })
    .then((data) => {
      const nextStatus =
        data && data.message && data.message.status !== undefined
          ? data.message.status
          : targetState;
      updateHeartbeatUi({ wg_status: nextStatus });
    })
    .catch((err) => {
      if (typeof window.showOverlayMessage === "function") {
        window.showOverlayMessage(
          err.message || "Failed to toggle WireGuard",
          "danger",
        );
      }
      console.warn("WireGuard toggle error", err);
      if (button) button.classList.remove("pending");
    });
}

function toggleDayNight(mode) {
  const button = $("#daynight");
  if (button) button.classList.add("pending");

  agentJsonRequest("/api/v1/actions/daynight", {
    method: "POST",
    body: { mode },
    cache: "no-store",
  })
    .then((data) => {
      console.log(ts(), "<===", JSON.stringify(data));
      if (mode === "auto") {
        updateHeartbeatUi({ daynight_enabled: true });
      } else {
        updateHeartbeatUi({ daynight_mode: mode, daynight_enabled: false });
      }
    })
    .catch((err) => {
      console.error("DayNight toggle error", err);
      if (button) button.classList.remove("pending");
    });
}

function toggleAudio(device, state) {
  const button = $("#" + device);
  if (button) button.classList.add("pending");

  const param = device === "microphone" ? "mic_enabled" : "spk_enabled";
  const settingPath =
    device === "microphone"
      ? "/api/v1/settings/audio/mic-enabled"
      : "/api/v1/settings/audio/spk-enabled";

  agentJsonRequest(settingPath, {
    method: "PATCH",
    body: { [param]: state },
    cache: "no-store",
  })
    .then((data) => {
      console.log(ts(), "<===", JSON.stringify(data));
      if (data && data.resource && data.resource[param] !== undefined) {
        updateHeartbeatUi({ [param]: data.resource[param] });
        return;
      }
      if (data && data[param] !== undefined) {
        updateHeartbeatUi({ [param]: data[param] });
        return;
      }
      updateHeartbeatUi({ [param]: state });
    })
    .catch((err) => {
      console.error("Audio toggle error", err);
      if (button) button.classList.remove("pending");
    });
}

function toggleTheme() {
  const htmlEl = document.documentElement;
  const currentTheme = htmlEl.getAttribute("data-bs-theme");
  const newTheme = currentTheme === "dark" ? "light" : "dark";

  // This browser's choice: stored here, written nowhere else.
  rememberThemeState(newTheme);

  const themeBtn = $("#theme-toggle");
  if (themeBtn) {
    const img = themeBtn.querySelector("img");
    if (img) {
      img.src = newTheme === "dark" ? "/a/brilliance.svg" : "/a/brilliance.svg";
      img.alt = newTheme === "dark" ? "Light mode" : "Dark mode";
    }
  }
  syncThemeToggle();
}

async function toggleButton(el) {
  if (!el) return;
  const currentState = el.classList.contains("active") ? 1 : 0;
  let newState = currentState ? 0 : 1;

  // Special handling for color button: ISP mode 0=color, 1=b&w
  // When active (color mode), we want to send 1 to switch to b&w
  // When inactive (b&w mode), we want to send 0 to switch to color
  if (el.id === "color") {
    newState = currentState ? 1 : 0;
  }

  el.classList.add("pending");

  // Auto day/night uses the agent action; other ISP/light cmds stay on json-imp.
  if (el.id === "auto") {
    try {
      const daynightBtn = $("#daynight");
      const currentMode =
        daynightBtn && daynightBtn.classList.contains("is-night")
          ? "night"
          : "day";
      const mode = newState ? "auto" : currentMode;
      await agentJsonRequest("/api/v1/actions/daynight", {
        method: "POST",
        body: { mode },
        cache: "no-store",
      });
      const update = {
        daynight_enabled: !!newState,
      };
      if (!newState) update.daynight_mode = currentMode;
      updateHeartbeatUi(update);
    } catch (err) {
      console.error("toggleButton auto error", err);
      el.classList.remove("pending");
    }
    return;
  }

  const payload = JSON.stringify({ cmd: el.id, val: newState });
  console.log("Sending to json-imp.cgi:", payload);
  await CameraState.send("/x/json-imp.cgi", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: payload,
  })
    .then((res) => res.json())
    .then((data) => {
      console.log(data.message);
      // Map button IDs to their heartbeat UI keys and update immediately
      const keyMap = {
        color: { color_mode: newState },
        ircut: { ircut_state: newState },
        ir850: { ir850_state: newState },
        ir940: { ir940_state: newState },
        white: { white_state: newState },
      };
      const update = keyMap[el.id] ? { ...keyMap[el.id] } : {};
      // json-imp clears daynight.enabled for ircut/IR on daynightd images.
      if (
        el.id === "ircut" ||
        el.id === "ir850" ||
        el.id === "ir940" ||
        el.id === "white"
      ) {
        update.daynight_enabled = false;
      }
      if (Object.keys(update).length) {
        updateHeartbeatUi(update);
      } else {
        el.classList.remove("pending");
      }
    })
    .catch((err) => {
      console.error("toggleButton error", err);
      el.classList.remove("pending");
    });
}

const NetworkRestartDismissKey = "thingino.networkRestartDismissed";

function networkRestartDismissed() {
  try {
    return sessionStorage.getItem(NetworkRestartDismissKey) === "1";
  } catch (err) {
    return false;
  }
}

function setNetworkRestartDismissed() {
  try {
    sessionStorage.setItem(NetworkRestartDismissKey, "1");
  } catch (err) {
    /* ignore unavailable sessionStorage */
  }
}

function clearNetworkRestartDismissed() {
  try {
    sessionStorage.removeItem(NetworkRestartDismissKey);
  } catch (err) {
    /* ignore unavailable sessionStorage */
  }
}

function updateNetworkRestartNotice(pending, force) {
  const existing = document.getElementById("network-restart-notice");
  if (!pending) {
    if (existing) existing.remove();
    clearNetworkRestartDismissed();
    return;
  }
  if (force) clearNetworkRestartDismissed();
  if (existing || networkRestartDismissed()) return;

  const container =
    document.querySelector("main > .container") ||
    document.querySelector("main") ||
    document.body;
  if (!container) return;

  const notice = document.createElement("div");
  notice.id = "network-restart-notice";
  notice.className =
    "alert alert-warning d-flex align-items-center gap-2 shadow-sm mb-3";
  notice.setAttribute("role", "alert");
  notice.innerHTML =
    '<i class="bi bi-exclamation-triangle-fill"></i>' +
    '<div class="flex-grow-1">Network settings changed. Restart to apply them.</div>' +
    '<a class="btn btn-sm btn-warning" href="/x/reboot.cgi">Reboot</a>' +
    '<button type="button" class="btn-close" aria-label="Dismiss"></button>';
  notice.querySelector(".btn-close").addEventListener("click", () => {
    setNetworkRestartDismissed();
    notice.remove();
  });
  container.insertBefore(notice, container.firstChild);
}

window.updateNetworkRestartNotice = updateNetworkRestartNotice;

const StreamerRestartDismissKey = "thingino.streamerRestartDismissed";
// Set by a restart from the notice: heartbeats built before it may still say
// pending, so they are ignored until the first one that does not.
let streamerRestartHeld = false;

function streamerRestartDismissed() {
  try {
    return sessionStorage.getItem(StreamerRestartDismissKey) === "1";
  } catch (err) {
    return false;
  }
}

function setStreamerRestartDismissed(value) {
  try {
    if (value) sessionStorage.setItem(StreamerRestartDismissKey, "1");
    else sessionStorage.removeItem(StreamerRestartDismissKey);
  } catch (err) {
    /* ignore unavailable sessionStorage */
  }
}

// force: a save just staged a change, which shows the notice again even if
// it was dismissed or a restart is being confirmed.
function updateStreamerRestartNotice(pending, force) {
  const existing = document.getElementById("streamer-restart-notice");
  if (!pending) {
    if (existing) existing.remove();
    setStreamerRestartDismissed(false);
    streamerRestartHeld = false;
    return;
  }
  if (force) {
    setStreamerRestartDismissed(false);
    streamerRestartHeld = false;
  }
  if (existing || streamerRestartDismissed() || streamerRestartHeld) return;

  const container =
    document.querySelector("main > .container") ||
    document.querySelector("main") ||
    document.body;
  if (!container) return;

  const notice = document.createElement("div");
  notice.id = "streamer-restart-notice";
  notice.className =
    "alert alert-warning d-flex align-items-center gap-2 shadow-sm mb-3";
  notice.innerHTML =
    '<i class="bi bi-exclamation-triangle-fill"></i>' +
    '<div class="flex-grow-1" role="status"></div>' +
    '<button type="button" class="btn btn-sm btn-warning">Restart streamer</button>' +
    '<button type="button" class="btn-close" aria-label="Dismiss"></button>';
  const restartBtn = notice.querySelector(".btn-warning");
  restartBtn.addEventListener("click", async () => {
    restartBtn.disabled = true;
    restartBtn.textContent = "Restarting...";
    try {
      const res = await fetch("/x/restart-streamer.cgi", { cache: "no-store" });
      const body = await res.json();
      if (!res.ok || body.error)
        throw new Error(
          (body.error && body.error.message) || "the camera refused",
        );
      streamerRestartHeld = true;
      notice.remove();
    } catch (err) {
      restartBtn.disabled = false;
      restartBtn.textContent = "Restart streamer";
      const message =
        "The streamer did not restart (" + err.message + "). Try again.";
      // A heartbeat may have removed the notice while the request ran.
      if (notice.isConnected) {
        notice.querySelector(".flex-grow-1").textContent = message;
      } else if (typeof window.showAlert === "function") {
        window.showAlert("danger", message);
      }
    }
  });
  notice.querySelector(".btn-close").addEventListener("click", () => {
    setStreamerRestartDismissed(true);
    notice.remove();
  });
  container.insertBefore(notice, container.firstChild);
  // Filled after the insert, so a screen reader announces it.
  setTimeout(() => {
    notice.querySelector(".flex-grow-1").textContent =
      "Streamer settings changed. Restart the streamer to apply them.";
  }, 50);
}
window.updateStreamerRestartNotice = updateStreamerRestartNotice;

function updateHeartbeatUi(json) {
  if (!json) return;

  if (typeof json.network_restart_pending !== "undefined") {
    updateNetworkRestartNotice(json.network_restart_pending === true);
  }

  if (typeof json.streamer_restart_pending !== "undefined") {
    updateStreamerRestartNotice(json.streamer_restart_pending === true);
  }

  const hasBrightness =
    typeof json.daynight_brightness !== "undefined" &&
    json.daynight_brightness !== null &&
    json.daynight_brightness !== "unknown" &&
    json.daynight_brightness !== "";
  const hasTotalGain =
    typeof json.total_gain !== "undefined" &&
    json.total_gain !== null &&
    json.total_gain !== "unknown" &&
    json.total_gain !== "" &&
    json.total_gain >= 0;
  const hasMode =
    typeof json.daynight_mode !== "undefined" &&
    json.daynight_mode !== "unknown" &&
    json.daynight_mode !== "";
  if (hasTotalGain || hasBrightness || hasMode) {
    // const icon = dayNightIcon(json.daynight_mode);
    // const label = hasTotalGain ? `${icon} ${json.total_gain}` : (hasBrightness ? `${icon} ${json.daynight_brightness}` : icon);
    const label = hasTotalGain
      ? json.total_gain
      : hasBrightness
        ? json.daynight_brightness
        : "---";
    $$(".dnd-gain").forEach((el) => (el.textContent = label));
  }

  const uptimeEl = $("#uptime");
  if (uptimeEl && typeof json.uptime !== "undefined" && json.uptime !== "")
    uptimeEl.textContent = "Uptime:️ " + json.uptime;

  updateRecordingState({
    ch0: json.rec_ch0 === true || json.rec_ch0 === 1,
    ch1: json.rec_ch1 === true || json.rec_ch1 === 1,
  });

  // Update motion detection icon
  if (typeof json.motion_enabled !== "undefined") {
    const motionBtn = $("#motion");
    if (motionBtn) {
      motionBtn.classList.remove("pending");
      setButtonPressed(
        motionBtn,
        json.motion_enabled === true || json.motion_enabled === 1,
      );
    }
  }

  // Update privacy icon
  if (typeof json.privacy_enabled !== "undefined") {
    const privacyBtn = $("#privacy");
    if (privacyBtn) {
      privacyBtn.classList.remove("pending");
      setButtonPressed(
        privacyBtn,
        json.privacy_enabled === true || json.privacy_enabled === 1,
      );
    }
  }

  // Update wireguard icon
  if (typeof json.wg_status !== "undefined") {
    const wireguardBtn = $("#wireguard");
    if (wireguardBtn) {
      wireguardBtn.classList.remove("pending");
      setButtonPressed(wireguardBtn, json.wg_status === 1);
    }
  }

  // Update daynight mode button
  if (typeof json.daynight_mode !== "undefined") {
    const daynightBtn = $("#daynight");
    if (daynightBtn) {
      daynightBtn.classList.remove("pending");
      const isNight = json.daynight_mode === "night";
      const isAutoEnabled =
        json.daynight_enabled === true || json.daynight_enabled === 1;
      setButtonPressed(daynightBtn, isAutoEnabled);
      daynightBtn.classList.toggle("is-night", isNight);
      daynightBtn.classList.toggle("is-day", !isNight);

      // Update button text and icon based on photosensing state
      const daynightText = $("#daynight-text");
      const daynightIcon = daynightBtn.querySelector("i");

      if (daynightText) {
        daynightText.textContent = isAutoEnabled
          ? "Auto"
          : isNight
            ? "Night"
            : "Day";
      }

      if (daynightIcon) {
        daynightIcon.className = isNight ? "bi bi-moon-stars" : "bi bi-sun";
      }
    }

    // Update Day button active state
    const dayBtn = $("#day");
    if (dayBtn) {
      const isAutoEnabled =
        json.daynight_enabled === true || json.daynight_enabled === 1;
      const isDay = json.daynight_mode === "day";
      setButtonPressed(dayBtn, !isAutoEnabled && isDay);
    }

    // Update Night button active state
    const nightBtn = $("#night");
    if (nightBtn) {
      const isAutoEnabled =
        json.daynight_enabled === true || json.daynight_enabled === 1;
      const isNight = json.daynight_mode === "night";
      setButtonPressed(nightBtn, !isAutoEnabled && isNight);
    }
  }

  // Update color mode button
  if (typeof json.color_mode !== "undefined" && json.color_mode !== null) {
    const colorBtn = $("#color");
    if (colorBtn) {
      colorBtn.classList.remove("pending");
      // ISP mode: 0 = color, 1 = b&w, so active when 0
      setButtonPressed(colorBtn, json.color_mode === 0);
    }
  }

  // Update ircut button
  if (typeof json.ircut_state !== "undefined" && json.ircut_state !== null) {
    const ircutBtn = $("#ircut");
    if (ircutBtn) {
      ircutBtn.classList.remove("pending");
      setButtonPressed(ircutBtn, json.ircut_state === 1);
    }
  }

  // Update ir850 button
  if (typeof json.ir850_state !== "undefined" && json.ir850_state !== null) {
    const ir850Btn = $("#ir850");
    if (ir850Btn) {
      ir850Btn.classList.remove("pending");
      setButtonPressed(ir850Btn, json.ir850_state === 1);
    }
  }

  // Update ir940 button
  if (typeof json.ir940_state !== "undefined" && json.ir940_state !== null) {
    const ir940Btn = $("#ir940");
    if (ir940Btn) {
      ir940Btn.classList.remove("pending");
      setButtonPressed(ir940Btn, json.ir940_state === 1);
    }
  }

  // Update white LED button
  if (typeof json.white_state !== "undefined" && json.white_state !== null) {
    const whiteBtn = $("#white");
    if (whiteBtn) {
      whiteBtn.classList.remove("pending");
      setButtonPressed(whiteBtn, json.white_state === 1);
    }
  }

  // Update microphone button
  if (typeof json.mic_enabled !== "undefined") {
    const micBtn = $("#microphone");
    if (micBtn) {
      micBtn.classList.remove("pending");
      const isActive =
        json.mic_enabled &&
        json.mic_enabled !== 0 &&
        json.mic_enabled !== "false";
      setButtonPressed(micBtn, isActive);
      const img = micBtn.querySelector("img");
      if (img) {
        img.src = isActive ? "/a/mic.svg" : "/a/mic-mute.svg";
      }
    }
  }

  // Update speaker button
  if (typeof json.spk_enabled !== "undefined") {
    const spkBtn = $("#speaker");
    if (spkBtn) {
      spkBtn.classList.remove("pending");
      const isActive =
        json.spk_enabled &&
        json.spk_enabled !== 0 &&
        json.spk_enabled !== "false";
      setButtonPressed(spkBtn, isActive);
      const img = spkBtn.querySelector("img");
      if (img) {
        img.src = isActive ? "/a/volume-up.svg" : "/a/volume-mute.svg";
      }
    }
  }

  // Update Auto button
  if (
    typeof json.daynight_enabled !== "undefined" &&
    json.daynight_enabled !== null
  ) {
    const autoBtn = $("#auto");
    if (autoBtn) {
      autoBtn.classList.remove("pending");
      setButtonPressed(
        autoBtn,
        json.daynight_enabled === true || json.daynight_enabled === 1,
      );
    }
  }
}

const StatePollMs = 2000;
const StatePollStaleMs = 500;
let statePoll = null;

function startStatePoll() {
  if (statePoll || heartbeatSource) return;
  const mine = { timer: null };
  statePoll = mine;
  const tick = async () => {
    let state = null;
    try {
      state = await CameraState.read(0);
    } catch (err) {
      // The login has ended.
      if (statePoll === mine) statePoll = null;
      window.thinginoCheckSession();
      return;
    }
    if (statePoll !== mine) return;
    if (!state && !CameraState.isOff()) {
      mine.timer = setTimeout(tick, StatePollMs);
      return;
    }
    if (!state || !state.data.status) {
      statePoll = null;
      startHeartbeatSse();
      startSlowHeartbeatStatus();
      return;
    }
    // Not what was so before a click: the button shows the click's answer.
    const current = CameraState.isCurrent(state, "status");
    if (current) updateHeartbeatUi(state.data.status);
    mine.timer = setTimeout(tick, current ? StatePollMs : StatePollStaleMs);
  };
  tick();
}

function startHeartbeatSse() {
  // Check password state before starting SSE
  if (!passwordCheckComplete || isDefaultPassword) {
    console.log(
      "startHeartbeatSse blocked: passwordCheckComplete=" +
        passwordCheckComplete +
        ", isDefaultPassword=" +
        isDefaultPassword,
    );
    return;
  }

  if (heartbeatSource) return;
  heartbeatSource = new EventSource(HeartBeatEndpoint);
  heartbeatSource.onmessage = (event) => {
    try {
      currentReconnectDelay = HeartBeatReconnectDelay;
      updateHeartbeatUi(JSON.parse(event.data));
    } catch (error) {
      console.error("Heartbeat SSE payload error", error);
    }
  };
  heartbeatSource.onerror = (error) => {
    console.error("Heartbeat SSE error", error);
    heartbeatSource.close();
    heartbeatSource = null;
    console.log(`Reconnecting in ${currentReconnectDelay / 1000}s`);
    setTimeout(heartbeat, currentReconnectDelay); // Use heartbeat() instead of startHeartbeatSse()
    // Double the delay for next failure, capped at max
    currentReconnectDelay = Math.min(
      currentReconnectDelay * 2,
      HeartBeatMaxReconnectDelay,
    );
  };
}

async function fetchSlowHeartbeatStatus() {
  if (
    slowHeartbeatInFlight ||
    !passwordCheckComplete ||
    isDefaultPassword ||
    document.hidden
  ) {
    return;
  }

  slowHeartbeatInFlight = true;

  try {
    const response = await fetch(SlowHeartbeatEndpoint, {
      cache: "no-store",
      credentials: "same-origin",
    });

    if (!response.ok) {
      throw new Error(`Slow heartbeat request failed: ${response.status}`);
    }

    updateHeartbeatUi(await response.json());
  } catch (error) {
    console.error("Slow heartbeat fetch error", error);
  } finally {
    slowHeartbeatInFlight = false;
  }
}

function startSlowHeartbeatStatus() {
  if (slowHeartbeatInFlight) return;
  fetchSlowHeartbeatStatus();
}

function cleanupHeartbeatResources() {
  if (statePoll) {
    clearTimeout(statePoll.timer);
    statePoll = null;
  }
  if (heartbeatSource) {
    heartbeatSource.close();
    heartbeatSource = null;
  }
  slowHeartbeatInFlight = false;
  currentReconnectDelay = HeartBeatReconnectDelay;
}

window.addEventListener("beforeunload", cleanupHeartbeatResources);
window.addEventListener("pagehide", cleanupHeartbeatResources);

document.addEventListener("visibilitychange", () => {
  if (document.hidden) {
    cleanupHeartbeatResources();
  } else {
    // Only restart heartbeat if password check is complete and password is OK
    if (passwordCheckComplete && !isDefaultPassword) {
      heartbeat();
    }
  }
});

function heartbeat() {
  console.trace("heartbeat() called");
  // Don't start heartbeat until password check is complete
  if (!passwordCheckComplete) {
    console.log("Heartbeat disabled: password check not complete");
    return;
  }
  // Don't start heartbeat if using default password
  if (isDefaultPassword) {
    console.log("Heartbeat disabled: default password in use");
    return;
  }
  startStatePoll();
}

function initCopyToClipboard(root = document) {
  const clipboard = window.thinginoClipboard;
  root.querySelectorAll(".cb").forEach(function (el) {
    el.title = "Click to copy to clipboard";
    el.addEventListener("click", function (ev) {
      ev.preventDefault();
      const target = ev.currentTarget || ev.target;
      const text = target && target.textContent ? target.textContent : "";
      if (!text || !clipboard || typeof clipboard.copy !== "function") return;
      if (target && typeof target.animate === "function") {
        target.animate({ backgroundColor: "#f80" }, 250);
      }
      clipboard.copy(text).catch((err) => {
        if (
          typeof console !== "undefined" &&
          typeof console.warn === "function"
        ) {
          console.warn("Clipboard copy failed", err);
        }
      });
    });
  });
}

// Shared quick actions for the Send modal to avoid duplicating markup.
const sendModalTargets = [
  { key: "email", label: "Email", icon: "bi bi-envelope-at" },
  { key: "ftp", label: "FTP", icon: "bi bi-postage" },
  { key: "mqtt", label: "MQTT", icon: "bi bi-postage" },
  { key: "ntfy", label: "Ntfy", icon: "bi bi-postage" },
  { key: "storage", label: "Storage", icon: "bi bi-sd-card" },
  { key: "telegram", label: "Telegram", icon: "bi bi-telegram" },
  { key: "webhook", label: "Webhook", icon: "bi bi-postage" },
];

let busyBarCtx = null;
let busyBarTimeout = null;
const BUSY_BAR_TTL = 20000; // 20 seconds

function ensureBusyBar() {
  if (busyBarCtx) return busyBarCtx;
  const barEl = document.createElement("div");
  barEl.id = "thinginoBusyBar";
  barEl.style.cssText =
    "position:fixed;top:0;left:0;right:0;height:4px;z-index:9999;background:#000;overflow:hidden;";
  barEl.innerHTML =
    '<div class="progress-bar" style="width:0;height:100%;background:linear-gradient(90deg,#0d6efd,#0dcaf0);transition:width 0.3s ease;"></div>';
  document.body.insertBefore(barEl, document.body.firstChild);
  const progressBar = barEl.querySelector(".progress-bar");
  busyBarCtx = { barEl, progressBar };
  return busyBarCtx;
}

function showBusy(message) {
  const ctx = ensureBusyBar();

  // Clear any existing timeout
  if (busyBarTimeout) {
    clearTimeout(busyBarTimeout);
    busyBarTimeout = null;
  }

  // Animate progress bar
  ctx.progressBar.style.width = "0%";
  setTimeout(() => (ctx.progressBar.style.width = "70%"), 10);

  // Set timeout to auto-hide with warning
  busyBarTimeout = setTimeout(() => {
    console.warn(
      "Busy bar timeout reached - auto-hiding after",
      BUSY_BAR_TTL / 1000,
      "seconds",
    );
    hideBusy();
    if (typeof showAlert === "function") {
      showAlert(
        "warning",
        "Operation timed out. Please try again or check your connection.",
        8000,
      );
    } else {
      alert("Operation timed out. Please try again or check your connection.");
    }
  }, BUSY_BAR_TTL);
}

function hideBusy() {
  // Clear the timeout when manually hiding
  if (busyBarTimeout) {
    clearTimeout(busyBarTimeout);
    busyBarTimeout = null;
  }

  if (!busyBarCtx) {
    console.warn("hideBusy: busyBarCtx is null");
    return;
  }

  // Complete the progress bar then hide
  busyBarCtx.progressBar.style.width = "100%";
  setTimeout(() => {
    if (busyBarCtx && busyBarCtx.progressBar) {
      busyBarCtx.progressBar.style.width = "0%";
    }
  }, 300);
}

window.showBusy = showBusy;
window.hideBusy = hideBusy;

// Universal slider modal system
let sliderModalInstance = null;
let sliderModalElement = null;

function ensureSliderModal() {
  if (sliderModalElement) return sliderModalElement;

  let modal = $("#thinginoSliderModal");
  if (modal) {
    sliderModalElement = modal;
    return modal;
  }

  modal = document.createElement("div");
  modal.className = "modal fade";
  modal.id = "thinginoSliderModal";
  modal.tabIndex = -1;
  modal.setAttribute("aria-hidden", "true");
  modal.innerHTML = `
		<div class="modal-dialog modal-dialog-centered">
			<div class="modal-content">
				<div class="modal-header">
					<h5 class="modal-title" id="sliderModalTitle"></h5>
					<button type="button" class="btn-close" data-bs-dismiss="modal" aria-label="Close"></button>
				</div>
				<div class="modal-body">
					<div class="d-flex justify-content-between mb-2">
						<span id="sliderModalMin"></span>
						<span class="fw-bold" id="sliderModalValue"></span>
						<span id="sliderModalMax"></span>
					</div>
					<input type="range" id="sliderModalRange" class="form-range">
				</div>
				<div class="modal-footer">
					<button type="button" class="btn btn-secondary" data-bs-dismiss="modal">Close</button>
				</div>
			</div>
		</div>`;
  document.body.appendChild(modal);
  sliderModalElement = modal;

  if (window.bootstrap && window.bootstrap.Modal) {
    sliderModalInstance = new bootstrap.Modal(modal);
  }

  return modal;
}

function openSliderModal(inputId) {
  const input = $("#" + inputId);
  if (!input) return;

  const min =
    parseInt(input.dataset.min) || parseInt(input.getAttribute("min")) || 0;
  const max =
    parseInt(input.dataset.max) || parseInt(input.getAttribute("max")) || 100;
  const step =
    parseInt(input.dataset.step) || parseInt(input.getAttribute("step")) || 1;
  const label =
    input.parentElement.parentElement.querySelector("label")?.textContent ||
    "Value";

  const modal = ensureSliderModal();
  const slider = $("#sliderModalRange");
  const valueDisplay = $("#sliderModalValue");
  const titleEl = $("#sliderModalTitle");
  const minEl = $("#sliderModalMin");
  const maxEl = $("#sliderModalMax");

  if (!slider) return;

  titleEl.textContent = label;
  minEl.textContent = min;
  maxEl.textContent = max;
  slider.min = min;
  slider.max = max;
  slider.step = step;
  slider.value = input.value || min;
  valueDisplay.textContent = slider.value;

  // Store initial value
  const initialValue = input.value;

  // Only update display while sliding, don't update input
  slider.oninput = function () {
    valueDisplay.textContent = this.value;
  };

  // Remove old hidden listener if exists
  const oldHiddenHandler = sliderModalElement?._hiddenHandler;
  if (oldHiddenHandler) {
    sliderModalElement.removeEventListener("hidden.bs.modal", oldHiddenHandler);
  }

  // Update input only when modal closes
  const hiddenHandler = function () {
    const finalValue = slider.value;
    if (finalValue !== initialValue) {
      input.value = finalValue;
      input.dispatchEvent(new Event("change", { bubbles: true }));
    }
  };

  // Store handler reference for cleanup
  if (sliderModalElement) {
    sliderModalElement._hiddenHandler = hiddenHandler;
    sliderModalElement.addEventListener("hidden.bs.modal", hiddenHandler, {
      once: true,
    });
  }

  if (sliderModalInstance) {
    sliderModalInstance.show();
  }
}

// Initialize slider buttons on page load
function attachSliderButtons(root = document) {
  root.querySelectorAll(".number-range .dropdown-toggle").forEach((button) => {
    if (button.dataset.sliderInitialized) return;
    button.dataset.sliderInitialized = "true";
    button.addEventListener("click", (e) => {
      e.preventDefault();
      const input = button
        .closest(".input-group")
        ?.querySelector('input[type="text"]');
      if (input && input.id) {
        openSliderModal(input.id);
      }
    });
  });
}

document.addEventListener("DOMContentLoaded", () => {
  attachSliderButtons();
});

window.attachSliderButtons = attachSliderButtons;

// Unified slider initialization function (deprecated - kept for compatibility)
function initSlider(id) {
  const input = $("#" + id);
  const slider = $("#" + id + "-slider");
  const sliderValue = $("#" + id + "-slider-value");

  if (!input || !slider || !sliderValue) return;

  const min = parseInt(slider.getAttribute("min")) || 0;
  const max = parseInt(slider.getAttribute("max")) || 100;

  slider.addEventListener("input", function () {
    input.value = this.value;
    sliderValue.textContent = this.value;
  });

  input.addEventListener("input", function () {
    const val = parseInt(this.value) || min;
    const clampedVal = Math.max(min, Math.min(max, val));
    slider.value = clampedVal;
    sliderValue.textContent = clampedVal;
  });
}

function initSliders(sliderIds) {
  if (Array.isArray(sliderIds)) {
    sliderIds.forEach(initSlider);
  }
}

window.initSlider = initSlider;
window.initSliders = initSliders;

function ensureSendModal() {
  if ($("#sendModal")) return;
  const modal = document.createElement("div");
  modal.className = "modal fade";
  modal.id = "sendModal";
  modal.tabIndex = -1;
  modal.setAttribute("aria-labelledby", "sendModalLabel");
  modal.setAttribute("aria-hidden", "true");
  modal.innerHTML = `
	  <div class="modal-dialog modal-lg">
	    <div class="modal-content">
	      <div class="modal-header">
	        <h5 class="modal-title" id="sendModalLabel">Send snapshot/videoclip to...</h5>
	        <button type="button" class="btn-close" data-bs-dismiss="modal" aria-label="Close"></button>
	      </div>
	      <div class="modal-body">
	        <div class="row g-2" id="send-modal-grid"></div>
	      </div>
	    </div>
	  </div>`;
  document.body.appendChild(modal);
}

function buildSendModalGrid() {
  ensureSendModal();
  const grid = $("#send-modal-grid");
  if (!grid) return;

  const triggerBlobDownload = (blob, filename) => {
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = filename;
    document.body.appendChild(link);
    link.click();
    link.remove();
    URL.revokeObjectURL(url);
  };

  const resolveSnapshotStreamEnabled = (mediaConfig, streamKey) => {
    const streams =
      mediaConfig && typeof mediaConfig === "object"
        ? mediaConfig.streams
        : null;
    if (!streams || typeof streams !== "object") {
      return true;
    }

    const altStreamKey = streamKey === "ch0" ? "stream0" : "stream1";
    const stream = streams[streamKey] || streams[altStreamKey] || null;
    if (!stream || typeof stream !== "object") {
      return false;
    }

    if (stream.available === false || stream.enabled === false) {
      return false;
    }

    if (stream.snapshot_url === "" || stream.snapshot_url === null) {
      return false;
    }

    return true;
  };

  const setDownloadLinkEnabled = (link, enabled, unavailableMessage) => {
    link.dataset.disabled = enabled ? "false" : "true";
    link.classList.toggle("disabled", !enabled);
    link.setAttribute("aria-disabled", enabled ? "false" : "true");
    if (enabled) {
      link.removeAttribute("tabindex");
      link.title = link.dataset.enabledTitle || "Download snapshot";
      return;
    }
    link.setAttribute("tabindex", "-1");
    link.title = unavailableMessage;
  };

  const downloadSnapshot = async (streamId, fallbackUrl, triggerEl) => {
    const button = triggerEl;
    if (button) {
      button.classList.add("disabled");
      button.setAttribute("aria-disabled", "true");
    }
    try {
      const response = await fetch(
        agentApiUrl(`/api/v1/actions/snapshot?stream_id=${streamId}`),
        {
          method: "POST",
          cache: "no-store",
          headers: {
            Accept: "image/jpeg, application/json",
          },
        },
      );

      if (!response.ok) {
        throw new Error(`HTTP ${response.status}`);
      }

      const blob = await response.blob();
      if (!blob || blob.size <= 0) {
        throw new Error("empty snapshot response");
      }

      const contentType = String(blob.type || "").toLowerCase();
      if (
        contentType.includes("application/json") ||
        contentType.startsWith("text/")
      ) {
        throw new Error(
          `unexpected snapshot content type: ${contentType || "unknown"}`,
        );
      }

      const stamp = new Date().toISOString().replace(/[.:]/g, "-");
      triggerBlobDownload(blob, `snapshot-ch${streamId}-${stamp}.jpg`);
    } catch (error) {
      if (
        typeof console !== "undefined" &&
        typeof console.warn === "function"
      ) {
        console.warn(
          "Agent snapshot download failed, falling back to legacy URL",
          error,
        );
      }
      if (typeof showAlert === "function") {
        showAlert(
          "warning",
          "Agent snapshot download failed. Falling back to legacy snapshot endpoint.",
          5000,
        );
      }
      window.open(fallbackUrl, "_blank", "noopener");
    } finally {
      if (button) {
        button.classList.remove("disabled");
        button.removeAttribute("aria-disabled");
      }
    }
  };

  const createIcon = (className) => {
    const icon = document.createElement("i");
    icon.className = className;
    return icon;
  };

  grid.innerHTML = "";

  sendModalTargets.forEach((target) => {
    const col = document.createElement("div");
    col.className = "col-12 col-lg-6";

    const group = document.createElement("div");
    group.className = "btn-group d-flex gap-1";
    group.setAttribute("role", "group");

    const mainBtn = document.createElement("button");
    mainBtn.type = "button";
    mainBtn.className = "btn btn-secondary text-start w-100";
    mainBtn.dataset.sendto = target.key;
    mainBtn.title = "Send as configured";
    mainBtn.appendChild(createIcon(target.icon));
    mainBtn.appendChild(document.createTextNode(` ${target.label}`));
    group.appendChild(mainBtn);

    const photoBtn = document.createElement("button");
    photoBtn.type = "button";
    photoBtn.className = "btn btn-secondary flex-shrink-0";
    photoBtn.dataset.sendto = target.key;
    photoBtn.dataset.type = "photo";
    photoBtn.title = "Send photo only";
    photoBtn.appendChild(createIcon("bi bi-image"));
    group.appendChild(photoBtn);

    const videoBtn = document.createElement("button");
    videoBtn.type = "button";
    videoBtn.className = "btn btn-secondary flex-shrink-0";
    videoBtn.dataset.sendto = target.key;
    videoBtn.dataset.type = "video";
    videoBtn.title = "Send video only";
    videoBtn.appendChild(createIcon("bi bi-film"));
    group.appendChild(videoBtn);

    const configLink = document.createElement("a");
    configLink.className = "btn btn-secondary flex-shrink-0";
    configLink.href = `/tool-send2.html`;
    configLink.title = "Configure";
    configLink.appendChild(createIcon("bi bi-gear"));
    group.appendChild(configLink);

    col.appendChild(group);
    grid.appendChild(col);
  });

  const downloadCol = document.createElement("div");
  downloadCol.className = "col-12 col-lg-6";
  const downloadGroup = document.createElement("div");
  downloadGroup.className = "btn-group d-flex gap-1";
  downloadGroup.setAttribute("role", "group");

  const downloadLinkCh0 = document.createElement("a");
  downloadLinkCh0.className = "btn btn-secondary w-100 text-start";
  downloadLinkCh0.href = "#";
  downloadLinkCh0.target = "_blank";
  downloadLinkCh0.title = "Download main stream";
  downloadLinkCh0.dataset.enabledTitle = "Download main stream";
  downloadLinkCh0.appendChild(createIcon("bi bi-download"));
  downloadLinkCh0.appendChild(document.createTextNode(" Download Ch0"));
  downloadLinkCh0.addEventListener("click", (event) => {
    event.preventDefault();
    if (downloadLinkCh0.dataset.disabled === "true") {
      if (typeof showAlert === "function") {
        showAlert(
          "info",
          "Download Ch0 is unavailable for this camera stream.",
          3500,
        );
      }
      return;
    }
    downloadSnapshot(0, "/x/dl0.jpg", downloadLinkCh0);
  });
  downloadGroup.appendChild(downloadLinkCh0);

  const downloadLinkCh1 = document.createElement("a");
  downloadLinkCh1.className = "btn btn-secondary w-100 text-start";
  downloadLinkCh1.href = "#";
  downloadLinkCh1.target = "_blank";
  downloadLinkCh1.download = "ch1-snapshot.jpg";
  downloadLinkCh1.title = "Download substream";
  downloadLinkCh1.dataset.enabledTitle = "Download substream";
  downloadLinkCh1.appendChild(createIcon("bi bi-download"));
  downloadLinkCh1.appendChild(document.createTextNode(" Download Ch1"));
  downloadLinkCh1.addEventListener("click", (event) => {
    event.preventDefault();
    if (downloadLinkCh1.dataset.disabled === "true") {
      if (typeof showAlert === "function") {
        showAlert(
          "info",
          "Download Ch1 is unavailable for this camera stream.",
          3500,
        );
      }
      return;
    }
    downloadSnapshot(1, "/x/dl1.jpg", downloadLinkCh1);
  });
  downloadGroup.appendChild(downloadLinkCh1);

  // The links start enabled; the first open of the modal corrects them.
  const loadSendModalMedia = () => {
    agentJsonRequest("/api/v1/runtime/media", { cache: "no-store" })
      .then((mediaConfig) => {
        const ch0Enabled = resolveSnapshotStreamEnabled(mediaConfig, "ch0");
        const ch1Enabled = resolveSnapshotStreamEnabled(mediaConfig, "ch1");
        setDownloadLinkEnabled(
          downloadLinkCh0,
          ch0Enabled,
          "Download main stream is not available on this camera.",
        );
        setDownloadLinkEnabled(
          downloadLinkCh1,
          ch1Enabled,
          "Download substream is not available on this camera.",
        );
      })
      .catch((error) => {
        if (
          typeof console !== "undefined" &&
          typeof console.warn === "function"
        ) {
          console.warn(
            "Could not load media capabilities for send modal downloads",
            error,
          );
        }
        setDownloadLinkEnabled(downloadLinkCh0, true, "");
        setDownloadLinkEnabled(downloadLinkCh1, true, "");
      });
  };
  const sendModalEl = document.getElementById("sendModal");
  if (sendModalEl) {
    let mediaLoaded = false;
    sendModalEl.addEventListener("show.bs.modal", () => {
      if (mediaLoaded) return;
      mediaLoaded = true;
      loadSendModalMedia();
    });
  } else {
    loadSendModalMedia();
  }

  downloadCol.appendChild(downloadGroup);
  grid.appendChild(downloadCol);
}

function ensureDebugControl(attempt = 0) {
  const debugPanels = $$(".ui-debug");
  if (!debugPanels.length) return;
  debugPanels.forEach((panel) => panel.classList.add("d-none"));
  const footerStack = $("#footer-action-stack");
  if (!footerStack) {
    if (attempt < 20) {
      window.setTimeout(() => ensureDebugControl(attempt + 1), 150);
    }
    return;
  }
  let debugBtn = $("#debug");
  if (!debugBtn) {
    debugBtn = document.createElement("button");
    debugBtn.type = "button";
    debugBtn.id = "debug";
    debugBtn.value = "1";
    debugBtn.title = "Debug info";
    debugBtn.className = "btn btn-outline-secondary btn-sm w-100";
    debugBtn.innerHTML = '<i class="bi bi-bug"></i> Debug';
    footerStack.appendChild(debugBtn);
  } else if (debugBtn.parentElement !== footerStack) {
    footerStack.appendChild(debugBtn);
  }
  if (debugBtn.dataset.bound === "true") return;
  debugBtn.dataset.bound = "true";
  debugBtn.addEventListener("click", (ev) => {
    ev.preventDefault();
    const ctx = ensureDebugModalStructure();
    const isVisible = ctx.modalEl.classList.contains("show");
    if (isVisible) {
      hideDebugModal(ctx);
      return;
    }
    ctx.buttonRef = debugBtn;
    populateDebugModalContent();
    debugBtn.classList.add("active");
    showDebugModal(ctx);
  });
}

const ConfirmDefaults = {
  title: "Confirm action",
  message: "Are you sure you want to continue?",
  confirmLabel: "Continue",
  cancelLabel: "Cancel",
  intent: "danger",
};

let confirmModalCtx = null;
const confirmProcessedElements = new WeakSet();
const confirmFormSubmitters = new WeakMap();
let confirmMutationObserver = null;
let confirmScanScheduled = false;

function ensureConfirmModalStructure() {
  if (confirmModalCtx) return confirmModalCtx;
  const modalEl = document.createElement("div");
  modalEl.id = "thinginoConfirmModal";
  modalEl.className = "modal fade";
  modalEl.tabIndex = -1;
  modalEl.setAttribute("aria-hidden", "true");
  modalEl.innerHTML = `
	  <div class="modal-dialog modal-dialog-centered">
	    <div class="modal-content">
	      <div class="modal-header">
	        <h5 class="modal-title" data-confirm-title>${ConfirmDefaults.title}</h5>
	        <button type="button" class="btn-close" data-confirm-close aria-label="Close"></button>
	      </div>
	      <div class="modal-body">
	        <p class="mb-0" data-confirm-message>${ConfirmDefaults.message}</p>
	      </div>
	      <div class="modal-footer gap-2">
	        <button type="button" class="btn btn-outline-secondary" data-confirm-cancel>${ConfirmDefaults.cancelLabel}</button>
	        <button type="button" class="btn btn-primary" data-confirm-accept>${ConfirmDefaults.confirmLabel}</button>
	      </div>
	    </div>
	  </div>`;
  const mountTarget = document.body || document.documentElement;
  mountTarget.appendChild(modalEl);
  const ctx = {
    modalEl,
    titleEl: modalEl.querySelector("[data-confirm-title]"),
    messageEl: modalEl.querySelector("[data-confirm-message]"),
    confirmBtn: modalEl.querySelector("[data-confirm-accept]"),
    cancelBtn: modalEl.querySelector("[data-confirm-cancel]"),
    closeBtn: modalEl.querySelector("[data-confirm-close]"),
    modalInstance: null,
  };
  if (window.bootstrap && window.bootstrap.Modal) {
    ctx.modalInstance = window.bootstrap.Modal.getOrCreateInstance(modalEl);
  }
  if (ctx.closeBtn && (!window.bootstrap || !window.bootstrap.Modal)) {
    ctx.closeBtn.addEventListener("click", (ev) => {
      ev.preventDefault();
      hideConfirmModalInstant(ctx);
    });
  }
  confirmModalCtx = ctx;
  return ctx;
}

function hideConfirmModalInstant(ctx) {
  if (!ctx || !ctx.modalEl) return;
  ctx.modalEl.classList.remove("show");
  ctx.modalEl.style.display = "none";
  ctx.modalEl.setAttribute("aria-hidden", "true");
  ctx.modalEl.removeAttribute("aria-modal");
}

function resolveConfirmIntentClass(intent) {
  switch ((intent || ConfirmDefaults.intent).toLowerCase()) {
    case "warning":
      return "btn-warning";
    case "success":
      return "btn-success";
    case "primary":
      return "btn-primary";
    case "danger":
    default:
      return "btn-danger";
  }
}

function normalizeConfirmOptions(messageOrOptions, extraOptions) {
  const normalized = { ...ConfirmDefaults };
  const assignFrom = (source) => {
    if (!source) return;
    if (typeof source === "string") {
      normalized.message = source;
      return;
    }
    if (typeof source !== "object") return;
    if (source.title) normalized.title = source.title;
    if (source.message) normalized.message = source.message;
    if (source.confirmLabel) normalized.confirmLabel = source.confirmLabel;
    if (source.cancelLabel) normalized.cancelLabel = source.cancelLabel;
    if (source.intent) normalized.intent = source.intent;
  };
  assignFrom(messageOrOptions);
  assignFrom(extraOptions);
  if (!normalized.message) normalized.message = ConfirmDefaults.message;
  return normalized;
}

function showConfirmDialog(options) {
  const ctx = ensureConfirmModalStructure();
  if (!ctx) {
    return Promise.resolve(true);
  }
  ctx.titleEl.textContent = options.title || ConfirmDefaults.title;
  ctx.messageEl.textContent = options.message || ConfirmDefaults.message;
  ctx.confirmBtn.textContent =
    options.confirmLabel || ConfirmDefaults.confirmLabel;
  ctx.cancelBtn.textContent =
    options.cancelLabel || ConfirmDefaults.cancelLabel;
  ctx.confirmBtn.className = "btn " + resolveConfirmIntentClass(options.intent);
  return new Promise((resolve) => {
    let finished = false;
    const handleConfirm = (ev) => {
      if (ev) ev.preventDefault();
      finalize(true);
    };
    const handleCancel = (ev) => {
      if (ev) ev.preventDefault();
      finalize(false);
    };
    const handleHidden = () => finalize(false);
    const cleanup = () => {
      ctx.confirmBtn.removeEventListener("click", handleConfirm);
      ctx.cancelBtn.removeEventListener("click", handleCancel);
      if (ctx.closeBtn) ctx.closeBtn.removeEventListener("click", handleCancel);
      ctx.modalEl.removeEventListener("hidden.bs.modal", handleHidden);
    };
    const hideModal = () => {
      if (ctx.modalInstance && window.bootstrap && window.bootstrap.Modal) {
        ctx.modalInstance.hide();
      } else {
        hideConfirmModalInstant(ctx);
      }
    };
    const finalize = (result) => {
      if (finished) return;
      finished = true;
      cleanup();
      hideModal();
      resolve(result);
    };
    ctx.confirmBtn.addEventListener("click", handleConfirm);
    ctx.cancelBtn.addEventListener("click", handleCancel);
    if (ctx.closeBtn) ctx.closeBtn.addEventListener("click", handleCancel);
    ctx.modalEl.addEventListener("hidden.bs.modal", handleHidden, {
      once: true,
    });
    if (window.bootstrap && window.bootstrap.Modal) {
      ctx.modalInstance = window.bootstrap.Modal.getOrCreateInstance(
        ctx.modalEl,
      );
      ctx.modalInstance.show();
    } else {
      ctx.modalEl.classList.add("show");
      ctx.modalEl.style.display = "block";
      ctx.modalEl.removeAttribute("aria-hidden");
      ctx.modalEl.setAttribute("aria-modal", "true");
    }
  });
}

function getElementConfirmOptions(element) {
  if (!element || !element.dataset) return {};
  const opts = {};
  const { dataset } = element;
  if (dataset.confirmMessage) opts.message = dataset.confirmMessage;
  else if (dataset.confirm) opts.message = dataset.confirm;
  if (dataset.confirmTitle) opts.title = dataset.confirmTitle;
  if (dataset.confirmIntent) opts.intent = dataset.confirmIntent;
  if (dataset.confirmConfirm) opts.confirmLabel = dataset.confirmConfirm;
  else if (dataset.confirmAction) opts.confirmLabel = dataset.confirmAction;
  if (dataset.confirmCancel) opts.cancelLabel = dataset.confirmCancel;
  return opts;
}

function isSubmitControl(element) {
  if (!element) return false;
  const tag = element.tagName;
  const type = (element.getAttribute("type") || "").toLowerCase();
  if (tag === "BUTTON") {
    return type === "" || type === "submit";
  }
  if (tag === "INPUT") {
    return type === "submit" || type === "image";
  }
  return false;
}

function attachConfirmTrigger(element) {
  if (!element || confirmProcessedElements.has(element)) return;
  const skip =
    element.dataset &&
    (element.dataset.confirmSkip === "true" ||
      element.dataset.confirmSkip === "1");
  if (skip) return;
  confirmProcessedElements.add(element);
  const form = element.closest("form");
  if (form && isSubmitControl(element)) {
    bindConfirmFormSubmit(form, element);
    return;
  }
  bindConfirmClick(element);
}

function bindConfirmClick(element) {
  element.addEventListener("click", (ev) =>
    handleConfirmableClick(ev, element),
  );
}

function bindConfirmFormSubmit(form, trigger) {
  let submitters = confirmFormSubmitters.get(form);
  if (!submitters) {
    submitters = new Set();
    confirmFormSubmitters.set(form, submitters);
    form.addEventListener(
      "submit",
      (ev) => handleConfirmableSubmit(ev, form),
      true,
    );
  }
  submitters.add(trigger);
}

async function handleConfirmableClick(ev, element) {
  if (element.dataset.confirmBypass === "1") {
    delete element.dataset.confirmBypass;
    return;
  }
  if (element.disabled) return;
  ev.preventDefault();
  ev.stopImmediatePropagation();
  const options = getElementConfirmOptions(element);
  const confirmed = await window.confirm(options.message, options);
  if (!confirmed) return;
  element.dataset.confirmBypass = "1";
  window.setTimeout(() => {
    if (typeof element.click === "function") {
      element.click();
      return;
    }
    if (element.tagName === "A" && element.href) {
      if (element.target && element.target !== "_self") {
        window.open(element.href, element.target, "noopener");
      } else {
        window.location.href = element.href;
      }
    }
  }, 0);
}

async function handleConfirmableSubmit(ev, form) {
  if (form.dataset.confirmBypass === "1") {
    delete form.dataset.confirmBypass;
    return;
  }
  const submitters = confirmFormSubmitters.get(form);
  if (!submitters || !submitters.size) return;
  const trigger = ev.submitter;
  if (!trigger || !submitters.has(trigger)) return;
  ev.preventDefault();
  ev.stopImmediatePropagation();
  const options = getElementConfirmOptions(trigger);
  const confirmed = await window.confirm(options.message, options);
  if (!confirmed) return;
  form.dataset.confirmBypass = "1";
  const submitAgain = () => {
    if (typeof form.requestSubmit === "function") {
      form.requestSubmit(trigger);
    } else {
      form.submit();
    }
  };
  window.setTimeout(submitAgain, 0);
}

function scanConfirmTriggers(root = document) {
  if (!root || typeof root.querySelectorAll !== "function") return;
  root.querySelectorAll(".confirm").forEach(attachConfirmTrigger);
}

function scheduleConfirmScan() {
  if (confirmScanScheduled) return;
  confirmScanScheduled = true;
  const run = () => {
    confirmScanScheduled = false;
    scanConfirmTriggers();
  };
  if (typeof window.requestAnimationFrame === "function") {
    window.requestAnimationFrame(run);
  } else {
    window.setTimeout(run, 100);
  }
}

function initConfirmObserver() {
  if (confirmMutationObserver || !window.MutationObserver) return;
  const target = document.body || document.documentElement;
  if (!target) return;
  confirmMutationObserver = new MutationObserver((mutations) => {
    for (const mutation of mutations) {
      if (
        mutation.type === "childList" &&
        mutation.addedNodes &&
        mutation.addedNodes.length
      ) {
        scheduleConfirmScan();
        break;
      }
    }
  });
  confirmMutationObserver.observe(target, { childList: true, subtree: true });
}

const nativeConfirm =
  typeof window !== "undefined" && typeof window.confirm === "function"
    ? window.confirm.bind(window)
    : () => true;

function thinginoConfirm(messageOrOptions, extraOptions) {
  const options = normalizeConfirmOptions(messageOrOptions, extraOptions);
  return showConfirmDialog(options);
}

thinginoConfirm.defaults = ConfirmDefaults;
thinginoConfirm.normalize = normalizeConfirmOptions;
thinginoConfirm.fromElement = getElementConfirmOptions;
thinginoConfirm.scan = scanConfirmTriggers;

window.nativeConfirm = nativeConfirm;
window.confirm = thinginoConfirm;
window.confirmAsync = thinginoConfirm;
window.thinginoConfirm = thinginoConfirm;

function initPasswordRevealToggles(root = document) {
  if (!root || typeof root.querySelectorAll !== "function") return;

  root
    .querySelectorAll(
      "input[type='password']:not([data-password-reveal-ready])",
    )
    .forEach((input) => {
      if (!input.parentNode) return;

      const wrapper = document.createElement("div");
      wrapper.className = "password-reveal-wrapper";
      input.parentNode.insertBefore(wrapper, input);
      wrapper.appendChild(input);

      const button = document.createElement("button");
      button.type = "button";
      button.className = "password-reveal-toggle";
      button.setAttribute("aria-label", "Show password");
      button.innerHTML = '<i class="bi bi-eye"></i>';

      button.addEventListener("click", () => {
        const reveal = input.type === "password";
        input.type = reveal ? "text" : "password";
        button.setAttribute(
          "aria-label",
          reveal ? "Hide password" : "Show password",
        );
        button.setAttribute(
          "title",
          reveal ? "Hide password" : "Show password",
        );
        button.innerHTML = reveal
          ? '<i class="bi bi-eye-slash"></i>'
          : '<i class="bi bi-eye"></i>';
        input.focus();
      });

      wrapper.appendChild(button);
      input.dataset.passwordRevealReady = "1";
    });
}

(() => {
  function initContent(root = document) {
    const within = (sel) => [
      ...(root !== document && root.matches(sel) ? [root] : []),
      ...root.querySelectorAll(sel),
    ];

    function toggleAuto(el) {
      const id = el.dataset.for;
      const p = $("#" + id);
      const s = $("#" + id + "-show");
      if (el.checked) {
        el.dataset.value = p.value;
        p.value = "auto";
        p.disabled = true;
        s.textContent = "--";
      } else {
        p.value = el.dataset.value;
        p.disabled = false;
        s.textContent = p.value;
      }
    }

    within("form,input").forEach((el) => (el.autocomplete = "off"));

    within('[data-bs-toggle="tooltip"]').forEach((el) =>
      bootstrap.Tooltip.getOrCreateInstance(el),
    );

    // ranges
    within("input[type=range]").forEach((el) => {
      el.addEventListener("change", (ev) => {
        if ($("#" + ev.target.id + "-show"))
          $("#" + ev.target.id + "-show").textContent = ev.target.value;
      });
      el.addEventListener("input", (ev) => {
        if ($("#" + ev.target.id + "-show"))
          $("#" + ev.target.id + "-show").textContent = ev.target.value;
      });
    });

    // scan for confirmable buttons
    scanConfirmTriggers(root);

    // toggle auto value
    within("input.auto-value").forEach((el) => {
      el.addEventListener("click", (ev) => toggleAuto(ev.target));
      toggleAuto(el);
    });

    // add password reveal toggles for password fields
    initPasswordRevealToggles(root);

    // reload window when refresh button is clicked
    within(".refresh").forEach((el) => {
      el.addEventListener("click", (ev) => {
        window.location.reload();
      });
    });

    // set links to external resources to open in a new window.
    within("a[href^=http]").forEach((el) => (el.target = "_blank"));

    // handle sendto buttons
    within("button[data-sendto]").forEach((el) => {
      if (el.dataset.sendtoBypass === "1" || el.dataset.sendtoBypass === "true")
        return;
      el.addEventListener("click", async (ev) => {
        ev.preventDefault();
        const options = getElementConfirmOptions(el);
        const confirmed = await confirm(
          options.message || "Send this action now?",
          options,
        );
        if (!confirmed) return;
        const params = { to: el.dataset.sendto };
        if (el.dataset.type) {
          params.type = el.dataset.type;
        }
        fetch("/x/send.cgi", {
          method: "POST",
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams(params).toString(),
        })
          .then((res) => res.json())
          .then((data) => console.log(data));
      });
    });

    // async output of a command running on camera
    const outputEl = within("pre#output")[0];
    if (outputEl) {
      let commandInFlight = false;
      let streamAbort = null;
      let pageLeft = false;

      document.addEventListener(
        "thingino:page-leave",
        () => {
          pageLeft = true;
          if (streamAbort) streamAbort.abort();
        },
        { once: true },
      );

      async function* makeLineIterator(reader) {
        const td = new TextDecoder("utf-8");
        let { value: chunk, done: readerDone } = await reader.read();
        chunk = chunk ? td.decode(chunk) : "";
        const re = /\r\n|\n|\r/gm;
        let startIndex = 0;
        let result;
        for (;;) {
          result = re.exec(chunk);
          if (!result) {
            if (readerDone) break;
            let remainder = chunk.substring(startIndex);
            ({ value: chunk, done: readerDone } = await reader.read());
            chunk = remainder + (chunk ? td.decode(chunk) : "");
            startIndex = re.lastIndex = 0;
            continue;
          }
          const lineContent = chunk.substring(startIndex, result.index);
          const lineEnding = result[0];
          yield { line: lineContent, ending: lineEnding };
          startIndex = re.lastIndex;
        }
        if (startIndex < chunk.length)
          yield { line: chunk.substring(startIndex), ending: "" };
      }

      const finalizeStream = () => {
        commandInFlight = false;
        if (pageLeft) return;
        if ("true" === outputEl.dataset["reboot"]) {
          window.location.href = "/x/reboot.cgi";
        } else {
          outputEl.innerHTML += "\n--- finished ---\n";
        }
        outputEl.dispatchEvent(new CustomEvent("thingino:command-finished"));
      };

      async function streamCommand(url) {
        if (!url || commandInFlight || pageLeft) return;
        commandInFlight = true;
        streamAbort = new AbortController();
        try {
          const streamResponse = await fetch(url, {
            signal: streamAbort.signal,
          });
          if (!streamResponse.ok) {
            outputEl.innerHTML =
              "Error: server returned " +
              streamResponse.status +
              " " +
              streamResponse.statusText +
              "\n";
            return;
          }
          for await (let { line, ending } of makeLineIterator(
            streamResponse.body.getReader(),
          )) {
            const re1 = /\u001b\[1;(\d+)m/;
            const re2 = /\u001b\[0m/;
            line = line
              .replace(re1, '<span class="ansi-$1">')
              .replace(re2, "</span>");

            // Handle carriage return - replace last line instead of adding new
            if (ending === "\r") {
              // Carriage return: replace the last line
              const lines = outputEl.innerHTML.split("\n");
              if (lines.length > 0) {
                lines[lines.length - 1] = line;
                outputEl.innerHTML = lines.join("\n");
              } else {
                outputEl.innerHTML = line;
              }
            } else {
              // Normal newline: add new line
              outputEl.innerHTML += line + "\n";
            }

            outputEl.scrollTop = outputEl.scrollHeight;
          }
        } catch (err) {
          if (!pageLeft) throw err;
        } finally {
          finalizeStream();
        }
      }

      const startStreaming = (command, options = {}) => {
        if (commandInFlight) return;
        const streamOverride =
          options.stream || outputEl.dataset["stream"] || "";
        const encodedOverride =
          options.encoded || outputEl.dataset["encoded"] || "";
        const resolvedCommand = command || outputEl.dataset["cmd"] || "";
        let streamUrl = "";
        let encodedValue = "";

        if (streamOverride) {
          streamUrl = streamOverride;
        } else if (encodedOverride) {
          encodedValue = encodedOverride;
          streamUrl = "/x/run.cgi?cmd=" + encodedOverride;
        } else if (resolvedCommand) {
          encodedValue = btoa(resolvedCommand);
          streamUrl = "/x/run.cgi?cmd=" + encodedValue;
        } else {
          return;
        }
        if (options.reboot !== undefined) {
          outputEl.dataset["reboot"] = options.reboot ? "true" : "false";
        }
        outputEl.dataset["cmd"] = resolvedCommand;
        outputEl.dataset["stream"] = streamOverride || "";
        outputEl.dataset["encoded"] = encodedValue;
        outputEl.innerHTML = "";
        outputEl.dispatchEvent(
          new CustomEvent("thingino:command-start", {
            detail: { cmd: resolvedCommand },
          }),
        );
        streamCommand(streamUrl);
      };

      if (
        outputEl.dataset["cmd"] ||
        outputEl.dataset["stream"] ||
        outputEl.dataset["encoded"]
      ) {
        startStreaming(outputEl.dataset["cmd"] || "", {
          stream: outputEl.dataset["stream"] || "",
          encoded: outputEl.dataset["encoded"] || "",
        });
      }

      outputEl.addEventListener("thingino:start-command", (ev) => {
        const detail = ev.detail || {};
        if (detail.reboot !== undefined) {
          outputEl.dataset["reboot"] = detail.reboot ? "true" : "false";
        }
        if (detail.cmd || detail.stream || detail.encoded) {
          startStreaming(detail.cmd || "", {
            reboot: detail.reboot,
            stream: detail.stream,
            encoded: detail.encoded,
          });
        }
      });
    }

    initCopyToClipboard(root);
    attachSliderButtons(root);
  }

  window.thinginoInitContent = initContent;

  function initAll() {
    // Populate the shared Send modal before its buttons are bound.
    buildSendModalGrid();
    initContent(document);
    initConfirmObserver();

    // Don't start heartbeat here - wait for password check to complete

    // setup recording button handlers
    $$("#recorder-ch0, #recorder-ch1").forEach((button) => {
      button.addEventListener("click", function (e) {
        e.preventDefault();
        const channel = parseInt(this.dataset.channel);
        // State is managed by recordingState and will be toggled by toggleRecording
        toggleRecording(channel);
      });
    });

    // setup motion button handler
    const motionBtn = $("#motion");
    if (motionBtn) {
      motionBtn.addEventListener("click", (ev) => {
        ev.preventDefault();
        toggleMotion(!motionBtn.classList.contains("active"));
      });
    }

    // setup privacy button handler
    const privacyBtn = $("#privacy");
    if (privacyBtn) {
      privacyBtn.addEventListener("click", (ev) => {
        ev.preventDefault();
        togglePrivacy(!privacyBtn.classList.contains("active"));
      });
    }

    // setup wireguard button handler
    const wireguardBtn = $("#wireguard");
    if (wireguardBtn) {
      wireguardBtn.addEventListener("click", (ev) => {
        ev.preventDefault();
        toggleWireGuard(!wireguardBtn.classList.contains("active"));
      });
    }

    // setup daynight button handler
    const daynightBtn = $("#daynight");
    if (daynightBtn) {
      daynightBtn.addEventListener("click", (ev) => {
        ev.preventDefault();
        const currentlyNight = daynightBtn.classList.contains("is-night");
        const newMode = currentlyNight ? "day" : "night";
        toggleDayNight(newMode);
      });
    }

    // setup day mode button handler
    const dayBtn = $("#day");
    if (dayBtn) {
      dayBtn.addEventListener("click", (ev) => {
        ev.preventDefault();
        toggleDayNight("day");
      });
    }

    // setup night mode button handler
    const nightBtn = $("#night");
    if (nightBtn) {
      nightBtn.addEventListener("click", (ev) => {
        ev.preventDefault();
        toggleDayNight("night");
      });
    }

    // setup microphone button handler
    const micBtn = $("#microphone");
    if (micBtn) {
      micBtn.addEventListener("click", (ev) => {
        ev.preventDefault();
        toggleAudio("microphone", !micBtn.classList.contains("active"));
      });
    }

    // setup speaker button handler
    const spkBtn = $("#speaker");
    if (spkBtn) {
      spkBtn.addEventListener("click", (ev) => {
        ev.preventDefault();
        toggleAudio("speaker", !spkBtn.classList.contains("active"));
      });
    }

    ensureDebugControl();

    // setup camera control buttons (color, ircut, ir850, ir940, white)
    $$("#auto, #color, #ircut, #ir850, #ir940, #white").forEach((el) => {
      if (el) {
        el.addEventListener("click", (ev) => {
          ev.preventDefault();
          toggleButton(el);
        });
      }
    });

    // setup theme toggle link handler
    const themeBtn = $("#theme-toggle");
    if (themeBtn) {
      themeBtn.addEventListener("click", (ev) => {
        ev.preventDefault();
        toggleTheme();
      });
    }

    updateRecordingIcons();
  }

  // Create universal alert area (uses existing global-message-overlay)
  function createAlertArea() {
    // The global-message-overlay is created by footer.js
    // This is just for compatibility - can be removed later
  }

  // Universal alert function - delegates to global message overlay
  window.showAlert = function (type, message, timeout = 6000) {
    if (!message) return;

    // Map alert types to variants
    const variantMap = {
      success: "success",
      danger: "danger",
      warning: "info",
      info: "info",
      primary: "info",
      secondary: "info",
    };

    const variant = variantMap[type] || "info";

    // Use the global message system from footer.js
    if (
      window.thinginoFooter &&
      typeof window.thinginoFooter.showMessage === "function"
    ) {
      window.thinginoFooter.showMessage(message, variant);
    } else {
      // Fallback: create and show message directly
      let el = $("#global-message-overlay");
      if (!el) {
        el = document.createElement("div");
        el.id = "global-message-overlay";
        el.className = "global-message-overlay";
        el.setAttribute("role", "status");
        el.setAttribute("aria-live", "polite");
        document.body.appendChild(el);
      }
      el.textContent = message;
      el.dataset.variant = variant;
      el.classList.add("show");
      setTimeout(() => el.classList.remove("show"), timeout);
    }
  };

  window.clearAlerts = function () {
    const el = $("#global-message-overlay");
    if (el) el.classList.remove("show");
    if (
      window.thinginoFooter &&
      typeof window.thinginoFooter.hideMessage === "function"
    ) {
      window.thinginoFooter.hideMessage();
    }
  };

  // Shared overlay message helper - delegates to footer or falls back to showAlert.
  // Exposed globally so per-page scripts don't need to duplicate this function.
  window.showOverlayMessage = function (message, variant = "info") {
    if (
      window.thinginoFooter &&
      typeof window.thinginoFooter.showMessage === "function"
    ) {
      window.thinginoFooter.showMessage(message, variant);
      return;
    }
    const fallbackType = variant === "danger" ? "danger" : "info";
    window.showAlert(fallbackType, message);
  };

  // ---- Shared helpers for tool-send2-*.js service modules ----
  const _send2Endpoint = "/x/json-send2.cgi";

  // Load send2 config and call populateFn(data) with the parsed JSON.
  window.send2Load = async function (serviceName, populateFn) {
    showBusy(`Loading ${serviceName} settings...`);
    try {
      const response = await fetch(_send2Endpoint, {
        headers: { Accept: "application/json" },
      });
      if (!response.ok) throw new Error("Failed to load configuration");
      const data = await response.json();
      await populateFn(data);
    } catch (err) {
      console.error(`Failed to load ${serviceName} config:`, err);
      showAlert(
        "danger",
        `Failed to load ${serviceName} settings: ${err.message || err}`,
      );
    } finally {
      hideBusy();
    }
  };

  // Handle form submit: validate, POST the payload returned by buildPayloadFn(), show result.
  window.send2Save = async function (serviceName, form, event, buildPayloadFn) {
    event.preventDefault();
    if (!form.checkValidity()) {
      event.stopPropagation();
      form.classList.add("was-validated");
      return;
    }
    showBusy(`Saving ${serviceName} settings...`);
    try {
      const payload = buildPayloadFn();
      const response = await fetch(_send2Endpoint, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
      });
      if (!response.ok) throw new Error("Failed to save settings");
      const result = await response.json();
      if (result.error)
        throw new Error(result.error.message || "Failed to save settings");
      showAlert("success", `${serviceName} settings saved successfully.`, 3000);
      form.classList.remove("was-validated");
    } catch (err) {
      console.error(`Failed to save ${serviceName} settings:`, err);
      showAlert("danger", `Failed to save settings: ${err.message || err}`);
    } finally {
      hideBusy();
    }
  };

  // Wire up a reload button to re-run loadConfigFn and show a confirmation message.
  window.send2SetupReload = function (button, serviceName, loadConfigFn) {
    if (!button) return;
    button.addEventListener("click", async () => {
      try {
        button.disabled = true;
        await loadConfigFn();
        showAlert(
          "info",
          `${serviceName} settings reloaded from camera.`,
          3000,
        );
      } catch (err) {
        showAlert("danger", `Failed to reload ${serviceName} settings.`);
      } finally {
        button.disabled = false;
      }
    });
  };

  window.addEventListener("load", initAll);
  window.addEventListener("DOMContentLoaded", createAlertArea);

  document.addEventListener("visibilitychange", () => {
    if (document.hidden) {
      if ($("#preview")) $("#preview").src = ImageNoStream;
    } else {
      if ($("#preview")) $("#preview").src = "/x/ch0.mjpg";
    }
  });

  // Global modal focus management - prevent aria-hidden focus conflicts for all modals
  document.addEventListener("hide.bs.modal", (event) => {
    const modal = event.target;

    // Check if the modal element itself has focus
    if (document.activeElement === modal) {
      modal.blur();
    }

    // Also check for any focused elements within the modal
    const focusedElement = modal.querySelector(":focus");
    if (focusedElement) {
      focusedElement.blur();
    }
  });

  window.thinginoCheckSession = () => {
    passwordCheckComplete = false;
    return checkSessionAndPassword();
  };

  // The state is sent to a good login only, and not while its password is
  // the default one: whoever gets it needs no other check.
  async function sessionHolds() {
    try {
      return (await CameraState.read()) !== null;
    } catch (err) {
      return false;
    }
  }

  // Check session status and default password
  async function checkSessionAndPassword() {
    try {
      if (await sessionHolds()) {
        isDefaultPassword = false;
        passwordCheckComplete = true;
        if (!document.hidden) heartbeat();
        return;
      }

      const response = await fetch("/x/session-status.cgi", {
        cache: "no-store",
      });

      if (!response.ok) {
        // Session check failed - redirect to login
        window.location.href = "/login.html";
        return;
      }

      const data = await response.json();

      if (!data.authenticated) {
        // Not authenticated - redirect to login
        window.location.href = "/login.html";
        return;
      }

      // Check if using default password
      if (data.is_default_password) {
        isDefaultPassword = true;
        passwordCheckComplete = true;
        showPasswordWarningModal();
      } else {
        isDefaultPassword = false;
        // Set by a page with a live view, so that its video starts first.
        await window.thinginoVideoStarted;
        passwordCheckComplete = true;
        if (!document.hidden) heartbeat();
      }
    } catch (err) {
      console.error("Session check failed:", err);
      // On error, redirect to login
      window.location.href = "/login.html";
    }
  }

  function showPasswordWarningModal() {
    // Don't show on password change page itself
    if (window.location.pathname.includes("config-webui.html")) {
      return;
    }

    const modalId = "passwordWarningModal";
    let modal = $("#" + modalId);

    if (!modal) {
      modal = document.createElement("div");
      modal.id = modalId;
      modal.className = "modal fade";
      modal.setAttribute("data-bs-backdrop", "static");
      modal.setAttribute("data-bs-keyboard", "false");
      modal.innerHTML = `
				<div class="modal-dialog modal-dialog-centered">
					<div class="modal-content border-warning">
						<div class="modal-header bg-warning text-dark">
							<h5 class="modal-title"><i class="bi bi-exclamation-triangle-fill me-2"></i>Security Warning</h5>
						</div>
						<div class="modal-body">
							<div id="password-warning-message">
								<p><strong>You are using the default password "root".</strong></p>
								<p>For security reasons, you must change the password immediately.</p>
							</div>
							<div id="password-change-alert" class="alert d-none" role="alert"></div>
							<form id="password-change-form">
								<div class="mb-3">
									<label for="new-password" class="form-label">New Password</label>
									<input type="password" class="form-control" id="new-password" required minlength="4">
									<div class="form-text">Minimum 4 characters</div>
								</div>
								<div class="mb-3">
									<label for="confirm-password" class="form-label">Confirm Password</label>
									<input type="password" class="form-control" id="confirm-password" required minlength="4">
								</div>
							</form>
						</div>
						<div class="modal-footer">
							<button type="button" class="btn btn-warning" id="change-password-btn">Change Password</button>
						</div>
					</div>
				</div>
			`;
      document.body.appendChild(modal);

      // Add event handler for password change
      const form = modal.querySelector("#password-change-form");
      const newPasswordInput = modal.querySelector("#new-password");
      const confirmPasswordInput = modal.querySelector("#confirm-password");
      const changeBtn = modal.querySelector("#change-password-btn");
      const alertDiv = modal.querySelector("#password-change-alert");

      function showAlert(message, type) {
        alertDiv.className = `alert alert-${type}`;
        alertDiv.textContent = message;
        alertDiv.classList.remove("d-none");
      }

      function hideAlert() {
        alertDiv.classList.add("d-none");
      }

      changeBtn.addEventListener("click", async (e) => {
        e.preventDefault();
        hideAlert();

        const newPassword = newPasswordInput.value;
        const confirmPassword = confirmPasswordInput.value;

        if (!newPassword || newPassword.length < 4) {
          showAlert("Password must be at least 4 characters long.", "danger");
          return;
        }

        if (newPassword !== confirmPassword) {
          showAlert("Passwords do not match.", "danger");
          return;
        }

        if (newPassword === "root") {
          showAlert(
            'Please choose a password different from "root".',
            "danger",
          );
          return;
        }

        // Close SSE connection BEFORE changing password to prevent auth prompts
        if (typeof cleanupHeartbeatResources === "function") {
          cleanupHeartbeatResources();
        }

        // Disable button and show loading state
        changeBtn.disabled = true;
        changeBtn.innerHTML =
          '<span class="spinner-border spinner-border-sm me-2"></span>Changing...';

        try {
          const response = await CameraState.send("/x/json-config-webui.cgi", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ password: newPassword }),
          });

          const result = await response.json();

          if (!response.ok || (result && result.error)) {
            const message =
              result && result.error && result.error.message
                ? result.error.message
                : "Failed to change password";
            throw new Error(message);
          }

          // Success!
          showAlert(
            "Password changed successfully! Closing dialog...",
            "success",
          );
          changeBtn.textContent = "Password Changed";

          // Password changed - mark as secure and close modal
          isDefaultPassword = false;

          // Close modal and start heartbeat
          setTimeout(() => {
            const bsModal = bootstrap.Modal.getInstance(modal);
            if (bsModal) bsModal.hide();
            // Start heartbeat now that password is secure
            heartbeat();
          }, 1500);
        } catch (err) {
          showAlert(err.message || "Failed to change password.", "danger");
          changeBtn.disabled = false;
          changeBtn.textContent = "Change Password";
        }
      });
    }

    const bsModal = new bootstrap.Modal(modal);
    bsModal.show();
  }

  // Run session and password check after page loads
  if (
    window.location.pathname !== "/401.html" &&
    window.location.pathname !== "/login.html"
  ) {
    window.addEventListener("load", () => {
      setTimeout(checkSessionAndPassword, 100);
    });
  }
})();
