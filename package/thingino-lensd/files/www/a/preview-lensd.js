(function () {
  "use strict";

  const ENDPOINT = "/x/json-lensd.cgi";
  const HOLD_MS = 1500;
  const REPEAT_MS = 300;
  const STEP_MS = 250;
  const BIG_STEP_MS = 1000;

  const DIRECTIONS = {
    uc: "up",
    ur: "up_right",
    cr: "right",
    dr: "down_right",
    dc: "down",
    dl: "down_left",
    cl: "left",
    ul: "up_left",
  };

  let settings = { speed: 10, preview_control_mode: "continuous" };

  async function call(params) {
    const res = await fetch(`${ENDPOINT}?${new URLSearchParams(params)}`, {
      cache: "no-store",
    });
    const payload = await res.json().catch(() => null);
    if (!res.ok || !payload || payload.result !== "success") {
      const message = payload && payload.error && payload.error.message;
      throw new Error(message || `HTTP ${res.status}`);
    }
    return payload.message;
  }

  const MESSAGES = {
    "home-not-set":
      "No home position yet. Move the camera there, then PTZ > Presets > Home > the pin button.",
    "lensd-not-running": "The lens board daemon (lensd) is not running.",
  };

  function report(err) {
    console.error("PTZ:", err);
    if (typeof showAlert === "function")
      showAlert(
        MESSAGES[err.message] ? "warning" : "danger",
        `PTZ: ${MESSAGES[err.message] || err.message}`,
        6000,
      );
  }

  function send(params) {
    return call(params).catch(report);
  }

  function action(el) {
    if (el.dataset.dir)
      return { a: "move", d: DIRECTIONS[el.dataset.dir], s: settings.speed };
    if (el.dataset.lens) {
      const [a, d] = el.dataset.lens.split("_");
      return { a, d };
    }
    return null;
  }

  const SECTORS = [
    "right",
    "down_right",
    "down",
    "down_left",
    "left",
    "up_left",
    "up",
    "up_right",
  ];
  const INNER = 0.36;

  function joystickParams(ev) {
    const r = $("#motor").getBoundingClientRect();
    const dx = ev.clientX - (r.left + r.width / 2);
    const dy = ev.clientY - (r.top + r.height / 2);
    const angle = (Math.atan2(dy, dx) * 180) / Math.PI + 360;
    const d = SECTORS[Math.round(angle / 45) % 8];
    const reach = Math.min(1, Math.hypot(dx, dy) / (r.width / 2));
    const t = Math.max(0, (reach - INNER) / (1 - INNER));
    const s = Math.max(1, Math.round(1 + t * (settings.speed - 1)));
    return { a: "move", d, s };
  }

  let holding = false;
  let holdTimer = null;
  let holdParams = null;
  let holdSeq = 0;
  let inflight = null;

  function holdMove() {
    const req = send({ ...holdParams, ms: HOLD_MS });
    inflight = req;
    req.finally(() => {
      if (inflight === req) inflight = null;
    });
    return req;
  }

  // The next repeat waits for this one's answer, then for the rest of
  // REPEAT_MS since it went out.
  function holdLoop(seq) {
    if (!holding || seq !== holdSeq) return;
    const sent = Date.now();
    holdMove().finally(() => {
      if (!holding || seq !== holdSeq) return;
      holdTimer = setTimeout(
        () => holdLoop(seq),
        Math.max(0, REPEAT_MS - (Date.now() - sent)),
      );
    });
  }

  function startHold(params) {
    stopHold(false);
    holdParams = params;
    holding = true;
    holdLoop(++holdSeq);
  }

  function steerHold(params) {
    if (!holding || (params.d === holdParams.d && params.s === holdParams.s))
      return;
    holdParams = params;
    holdMove();
  }

  function stopHold(sendStop = true) {
    if (!holding) return;
    holding = false;
    holdSeq++;
    clearTimeout(holdTimer);
    holdTimer = null;
    if (!sendStop) return;
    send({ a: "stop" });
    // a move still on its way could land after the stop and restart it
    if (inflight) inflight.finally(() => send({ a: "stop" }));
  }

  // The joystick captures the pointer, so only a release ends its move.
  function bindHold(el) {
    const joystick = !!el.dataset.dir;
    const params = joystick ? null : action(el);
    if (!joystick && !params) return;
    el.addEventListener("pointerdown", (ev) => {
      ev.preventDefault();
      if (el.setPointerCapture && ev.pointerId !== undefined)
        el.setPointerCapture(ev.pointerId);
      startHold(joystick ? joystickParams(ev) : params);
    });
    if (joystick)
      el.addEventListener("pointermove", (ev) => steerHold(joystickParams(ev)));
    const ends = ["pointerup", "pointercancel", "lostpointercapture"];
    if (!joystick) ends.push("pointerleave");
    ends.forEach((type) => el.addEventListener(type, () => stopHold()));
    el.addEventListener("contextmenu", (ev) => ev.preventDefault());
  }

  function bindStep(el) {
    const params = action(el);
    if (!params) return;
    let timer;
    el.addEventListener("click", (ev) => {
      if (ev.detail === 1)
        timer = setTimeout(() => send({ ...params, ms: STEP_MS }), 200);
    });
    el.addEventListener("dblclick", () => {
      clearTimeout(timer);
      send({ ...params, ms: BIG_STEP_MS });
    });
  }

  const MODAL_HTML =
    '<div class="modal fade" id="ptzModal" tabindex="-1" aria-labelledby="ptzModalLabel" aria-hidden="true" data-page-extra>' +
    '  <div class="modal-dialog modal-lg">' +
    '    <div class="modal-content">' +
    '      <div class="modal-header">' +
    '        <h5 class="modal-title" id="ptzModalLabel">PTZ Settings</h5>' +
    '        <button type="button" class="btn-close" data-bs-dismiss="modal" aria-label="Close"></button>' +
    "      </div>" +
    '      <div class="modal-body">' +
    '        <ul class="nav nav-tabs" role="tablist">' +
    '          <li class="nav-item" role="presentation">' +
    '            <button class="nav-link active" id="ptz-settings-tab" data-bs-toggle="tab" data-bs-target="#ptz-settings-pane" type="button" role="tab" aria-controls="ptz-settings-pane" aria-selected="true">Movement</button>' +
    "          </li>" +
    '          <li class="nav-item" role="presentation">' +
    '            <button class="nav-link" id="ptz-presets-tab" data-bs-toggle="tab" data-bs-target="#ptz-presets-pane" type="button" role="tab" aria-controls="ptz-presets-pane" aria-selected="false">Presets</button>' +
    "          </li>" +
    "        </ul>" +
    '        <div class="tab-content pt-3">' +
    '          <div class="tab-pane fade show active" id="ptz-settings-pane" role="tabpanel" aria-labelledby="ptz-settings-tab">' +
    '            <p class="row">' +
    '              <label class="form-label col-4" for="ptz-preview-control-mode">Preview controls</label>' +
    '              <select class="form-select col" id="ptz-preview-control-mode">' +
    '                <option value="continuous">Continuous move (press and hold)</option>' +
    '                <option value="step">Step move (click / double-click)</option>' +
    "              </select>" +
    "            </p>" +
    '            <p class="row">' +
    '              <label class="form-label col-4" for="ptz-speed">Pan/tilt speed</label>' +
    '              <input class="form-control col" type="number" id="ptz-speed" min="1" max="10" placeholder="10">' +
    "            </p>" +
    '            <p class="row"><span class="col-4"></span>' +
    '              <small class="col text-secondary">1-10. Holding the joystick, speed grows from 1 next to the centre to this at the rim; steps use it as is.</small>' +
    "            </p>" +
    '            <div class="row">' +
    '              <span class="col-4">Direction</span>' +
    '              <div class="col">' +
    '                <p class="boolean form-switch mb-1">' +
    '                  <input type="checkbox" id="ptz-reverse-pan" role="switch" class="form-check-input">' +
    '                  <label for="ptz-reverse-pan" class="form-check-label">Reverse pan (left/right)</label>' +
    "                </p>" +
    '                <p class="boolean form-switch mb-1">' +
    '                  <input type="checkbox" id="ptz-reverse-tilt" role="switch" class="form-check-input">' +
    '                  <label for="ptz-reverse-tilt" class="form-check-label">Reverse tilt (up/down)</label>' +
    "                </p>" +
    "              </div>" +
    "            </div>" +
    '            <p class="row"><span class="col-4"></span>' +
    '              <small class="col text-secondary">For a camera mounted upside down: both on, and H-Flip and V-Flip on the Image Quality page. Applies to the preview, ONVIF and lensctl alike, at once.</small>' +
    "            </p>" +
    '            <p class="row mb-0">' +
    '              <span class="col-4">Zoom</span>' +
    '              <span class="col text-secondary" id="ptz-zoom-status">-</span>' +
    "            </p>" +
    "          </div>" +
    '          <div class="tab-pane fade" id="ptz-presets-pane" role="tabpanel" aria-labelledby="ptz-presets-tab">' +
    '            <div class="d-flex gap-2 mb-3">' +
    '              <input type="text" class="form-control" id="ptz-preset-name" placeholder="Preset description, e.g. Front door" maxlength="64">' +
    '              <button type="button" class="btn btn-outline-primary text-nowrap" id="ptz-preset-save" title="Save current position as a preset">' +
    '                <i class="bi bi-plus-circle me-1"></i>Save' +
    "              </button>" +
    "            </div>" +
    '            <ul class="list-group mb-2">' +
    '              <li class="list-group-item d-flex align-items-center gap-2">' +
    '                <i class="bi bi-house text-secondary"></i>' +
    '                <span class="flex-grow-1">Home</span>' +
    '                <button type="button" class="btn btn-sm btn-outline-secondary" id="ptz-home-set" title="Make the current position home">' +
    '                  <i class="bi bi-geo-alt"></i></button>' +
    '                <button type="button" class="btn btn-sm btn-outline-primary" id="ptz-home-go" title="Move home">' +
    '                  <i class="bi bi-play-fill"></i></button>' +
    "              </li>" +
    "            </ul>" +
    '            <ul id="ptz-presets-list" class="list-group"></ul>' +
    '            <small id="ptz-presets-empty" class="text-secondary d-block mt-2">No presets yet. Move the camera (preview overlay) and save a position above.</small>' +
    "          </div>" +
    "        </div>" +
    "      </div>" +
    '      <div class="modal-footer">' +
    '        <button type="button" class="btn btn-secondary" data-bs-dismiss="modal">Cancel</button>' +
    '        <button type="button" class="btn btn-primary" id="ptz-save">Save settings</button>' +
    "      </div>" +
    "    </div>" +
    "  </div>" +
    "</div>";

  function iconButton(cls, icon, title, onClick) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = `btn btn-sm ${cls}`;
    btn.title = title;
    btn.innerHTML = `<i class="bi ${icon}"></i>`;
    btn.addEventListener("click", onClick);
    return btn;
  }

  function createPresetRow(p) {
    const li = document.createElement("li");
    li.className = "list-group-item d-flex align-items-center gap-2";

    const nameInput = document.createElement("input");
    nameInput.type = "text";
    nameInput.className = "form-control form-control-sm flex-grow-1";
    nameInput.value = p.description || "";
    nameInput.maxLength = 64;
    nameInput.placeholder = `Preset ${p.id}`;

    li.append(
      nameInput,
      iconButton(
        "btn-outline-success",
        "bi-check-lg",
        "Save the description",
        () => {
          const name = nameInput.value.trim();
          if (!name) {
            if (typeof showAlert === "function")
              showAlert("warning", "Enter a description for the preset.", 3000);
            return;
          }
          presetAction({ a: "rename", n: p.id, name }, "Preset renamed.");
        },
      ),
      iconButton(
        "btn-outline-secondary",
        "bi-geo-alt",
        "Store the current position in this preset",
        () =>
          presetAction(
            {
              a: "save",
              n: p.id,
              name: nameInput.value.trim() || p.description,
            },
            "Position stored.",
          ),
      ),
      iconButton(
        "btn-outline-primary",
        "bi-play-fill",
        "Move to this preset",
        () => send({ a: "goto", n: p.id }),
      ),
      iconButton("btn-outline-danger", "bi-trash", "Delete preset", () =>
        presetAction({ a: "clear", n: p.id }, "Preset deleted."),
      ),
    );
    return li;
  }

  function renderPresets(presets) {
    const list = $("#ptz-presets-list");
    list.innerHTML = "";
    $("#ptz-presets-empty").classList.toggle("d-none", presets.length > 0);
    presets.forEach((p) => list.appendChild(createPresetRow(p)));
  }

  async function refreshPresets() {
    try {
      renderPresets((await call({ a: "presets" })).presets || []);
    } catch (err) {
      report(err);
    }
  }

  async function presetAction(params, done) {
    try {
      renderPresets((await call(params)).presets || []);
      if (typeof showAlert === "function") showAlert("success", done, 3000);
    } catch (err) {
      report(err);
    }
  }

  function showStatus(status) {
    settings = status;
    $("#ptz-preview-control-mode").value = status.preview_control_mode;
    $("#ptz-speed").value = status.speed;
    $("#ptz-reverse-pan").checked = !!status.reverse_pan;
    $("#ptz-reverse-tilt").checked = !!status.reverse_tilt;
    $("#ptz-zoom-status").textContent =
      status.zoom >= 0
        ? `${Math.round((status.zoom / 65535) * 100)}% toward tele`
        : "not reported yet";
  }

  async function saveSettings() {
    const mode = $("#ptz-preview-control-mode").value;
    const speed = $("#ptz-speed").value.trim();
    if (!/^([1-9]|10)$/.test(speed)) {
      if (typeof showAlert === "function")
        showAlert("warning", "Speed is a whole number from 1 to 10.", 4000);
      return;
    }
    const btn = $("#ptz-save");
    btn.disabled = true;
    try {
      const status = await call({
        a: "settings",
        mode,
        speed,
        reverse_pan: $("#ptz-reverse-pan").checked ? 1 : 0,
        reverse_tilt: $("#ptz-reverse-tilt").checked ? 1 : 0,
      });
      const reload =
        status.preview_control_mode !== settings.preview_control_mode;
      settings = status;
      if (typeof showAlert === "function")
        showAlert("success", "PTZ settings saved.", 4000);
      bootstrap.Modal.getInstance($("#ptzModal")).hide();
      // The overlay binds hold or step handlers once, at load.
      if (reload) window.location.reload();
    } catch (err) {
      report(err);
    } finally {
      btn.disabled = false;
    }
  }

  async function init() {
    const uiConfig = window.thinginoUIConfig || {};
    if (!uiConfig.device || uiConfig.device.ptz !== true) return;

    try {
      settings = await call({ a: "status" });
    } catch (err) {
      console.error("PTZ: lensd status unavailable", err);
    }

    $("#motor-overlay").style.display = "";
    $("#lens-overlay").style.display = "";
    const bind = settings.preview_control_mode === "step" ? bindStep : bindHold;
    $$(".jst a.s, #lens-overlay [data-lens]").forEach(bind);
    $(".jst a.b").title = "Home";
    $(".jst a.b").addEventListener("click", () => send({ a: "home" }));
    document.addEventListener("thingino:page-leave", () => stopHold(), {
      once: true,
    });

    document.body.insertAdjacentHTML("beforeend", MODAL_HTML);
    const host =
      document.querySelector(".preview-header-actions") || $("#frame");
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "btn btn-outline-secondary";
    btn.id = "preview-ptz";
    btn.title = "PTZ settings";
    btn.innerHTML = '<i class="bi bi-arrows-move"></i> PTZ';
    host.appendChild(btn);

    btn.addEventListener("click", async () => {
      try {
        showStatus(await call({ a: "status" }));
      } catch (err) {
        report(err);
      }
      await refreshPresets();
      new bootstrap.Modal($("#ptzModal")).show();
    });
    $("#ptz-save").addEventListener("click", saveSettings);
    $("#ptz-home-go").addEventListener("click", () => send({ a: "home" }));
    $("#ptz-home-set").addEventListener("click", async () => {
      if ((await send({ a: "home_set" })) && typeof showAlert === "function")
        showAlert("success", "Home set to the current position.", 3000);
    });
    $("#ptz-preset-save").addEventListener("click", async () => {
      const name = $("#ptz-preset-name").value.trim();
      if (!name) {
        if (typeof showAlert === "function")
          showAlert(
            "warning",
            "Enter a description for the preset first.",
            3000,
          );
        return;
      }
      await presetAction({ a: "save", name }, "Preset saved.");
      $("#ptz-preset-name").value = "";
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
