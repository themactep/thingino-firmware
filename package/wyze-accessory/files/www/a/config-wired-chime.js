(function () {
  const API = "/x/json-wired-chime.cgi";
  const NUMBERS = {
    pulse_ms: "#chime-pulse-ms",
    digital_ms: "#chime-digital-ms",
    delay_ms: "#chime-delay-ms",
    cooldown_ms: "#chime-cooldown-ms",
    step_ms: "#chime-step-ms",
    recover_ms: "#chime-recover-ms",
  };

  function $(sel) {
    return document.querySelector(sel);
  }

  async function apiFetch(body) {
    const opts = { headers: { Accept: "application/json" } };
    if (body) {
      opts.method = "POST";
      opts.headers["Content-Type"] = "application/json";
      opts.body = JSON.stringify(body);
    }
    const res = await fetch(API, opts);
    const data = await res.json();
    if (data.error) throw new Error(data.error.message);
    return data;
  }

  function showMsg(text, type, timeout) {
    if (typeof showAlert === "function") {
      showAlert(type, text, timeout);
    }
  }

  const RESULTS = {
    rang: "rang",
    power_low: "skipped, backup power low",
    cooldown: "skipped, cooldown",
    error: "failed",
  };

  function renderStatus(st) {
    if (!st) return;
    $("#chime-unconfigured").hidden = st.configured !== false;
    $("#chime-test").disabled = st.configured === false || st.busy === true;
    let ok = "no input configured";
    if (st.power_ok === true) ok = "ready";
    else if (st.power_ok === false) ok = "low";
    $("#chime-power-ok").textContent = ok;
    const levels = Object.entries(st.levels || {})
      .map(([pin, v]) => "gpio" + pin + "=" + (v === null ? "?" : v))
      .join("  ");
    $("#chime-levels").textContent = levels || "-";
    const last = st.last;
    if (last) {
      const when = new Date(last.time * 1000).toLocaleString();
      const what = RESULTS[last.result] || last.result;
      $("#chime-last").textContent =
        when + ": " + what + " (" + last.source + ", " + last.hold_ms + " ms)";
      $("#chime-count").textContent = last.count;
    } else {
      $("#chime-last").textContent = "none";
      $("#chime-count").textContent = "0";
    }
  }

  async function load() {
    try {
      const data = await apiFetch();
      const s = data.settings;
      $("#chime-disabled").hidden = s.enabled;
      $("#chime-enabled").checked = s.enabled;
      $("#chime-type").value = s.type;
      $("#chime-require-ok").checked = s.require_ok;
      for (const [key, sel] of Object.entries(NUMBERS)) {
        $(sel).value = s[key];
      }
      renderStatus(data.status);
      $("#chime-log").textContent = data.log || "(no entries)";
    } catch (err) {
      showMsg("Failed to load wired chime status: " + err.message, "danger");
    }
  }

  async function testRing() {
    const btn = $("#chime-test");
    const body = { action: "test" };
    const ms = $("#chime-test-ms").value.trim();
    if (ms !== "") body.ms = Number(ms);
    btn.disabled = true;
    try {
      const data = await apiFetch(body);
      showMsg(data.message || "Chime rang.", "success", 3000);
    } catch (err) {
      showMsg("Test ring failed: " + err.message, "danger");
    }
    load();
  }

  async function safe() {
    try {
      const data = await apiFetch({ action: "safe" });
      renderStatus(data.state);
    } catch (err) {
      showMsg("Failed to switch the outputs off: " + err.message, "danger");
    }
  }

  async function save(ev) {
    ev.preventDefault();
    const body = {
      action: "save",
      enabled: $("#chime-enabled").checked,
      type: $("#chime-type").value,
      require_ok: $("#chime-require-ok").checked,
    };
    for (const [key, sel] of Object.entries(NUMBERS)) {
      body[key] = Number($(sel).value);
    }
    try {
      await apiFetch(body);
      showMsg("Wired chime settings saved.", "success", 3000);
      load();
    } catch (err) {
      showMsg("Failed to save settings: " + err.message, "danger");
    }
  }

  $("#chime-test").addEventListener("click", testRing);
  $("#chime-safe").addEventListener("click", safe);
  $("#chime-form").addEventListener("submit", save);
  $("#reload-btn").addEventListener("click", load);

  load();
})();
