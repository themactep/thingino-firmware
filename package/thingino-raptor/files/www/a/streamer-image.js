/**
 * Raptor Image Quality page.
 *
 * The raptor /a/preview.js wires brightness/contrast/sharpness/saturation
 * and the WB/AE/flip saves through the agent, but disables the WB/AE/flip
 * fields on load expecting the prudynt json-imaging.cgi bridge to re-enable
 * them later. Raptor has no such CGI, so this module loads the live image
 * settings from the agent and re-enables/populates those fields.
 *
 * The two noise-reduction fields belong to this module alone: it shows them,
 * fills them and saves them through the agent settings endpoints
 * (image/noise-reduction, image/temporal-nr), which map to the sinter/temper
 * tuning controls. Those controls exist only on T20-T31; elsewhere the agent
 * reports null and the fields stay hidden.
 *
 * WDR, defog and HDR are switches handled the same way: shown only once the
 * agent reports a value (null means the camera lacks the control). HDR is
 * read by the streamer at start, so the agent restarts it on change, and HDR
 * only exists at 30 fps or less (the 2K 60 fps preset forces it off).
 */
(function () {
  "use strict";

  // page field id -> agent config key
  var FIELD_MAP = {
    image_core_wb_mode: "core_wb_mode",
    image_wb_bgain: "wb_bgain",
    image_wb_rgain: "wb_rgain",
    image_ae_compensation: "ae_compensation",
    image_hflip: "hflip",
    image_vflip: "vflip",
  };

  // noise-reduction field id -> [agent config key, settings endpoint]
  var NR_FIELDS = {
    noise_reduction: ["noise_reduction", "image/noise-reduction"],
    temporal_noise_reduction: ["temporal_noise_reduction", "image/temporal-nr"],
  };

  // switch id -> [agent config key, settings endpoint]
  var SWITCHES = {
    image_wide_dynamic_range: ["wide_dynamic_range", "image/wdr"],
    image_defog: ["defog", "image/defog"],
    image_hdr: ["hdr", "image/hdr"],
  };

  var HDR_MAX_FPS = 30;

  function el(id) {
    return document.getElementById(id);
  }

  function wrapperOf(node) {
    return node.closest("p, .select, .boolean, .mb-3") || node.parentElement;
  }

  function enable(id) {
    var node = el(id);
    if (!node) return;
    node.disabled = false;
    var wrap = wrapperOf(node);
    if (wrap) wrap.classList.remove("disabled", "d-none");
  }

  function hide(id) {
    var node = el(id);
    if (!node) return;
    node.disabled = true;
    var wrap = wrapperOf(node);
    if (wrap) wrap.classList.add("d-none");
  }

  function populate(id, value) {
    var node = el(id);
    if (!node) return;
    if (value === null || value === undefined || value === "") return;
    node.value = value;
  }

  function saveNr(id) {
    var helper = window.thinginoStreamer;
    var node = el(id);
    if (!helper || !node) return;
    var body = {};
    body[NR_FIELDS[id][0]] = Number(node.value);
    helper
      .agentRequest("/api/v1/settings/" + NR_FIELDS[id][1], {
        method: "PATCH",
        body: body,
      })
      .catch(function (err) {
        console.warn("Failed to save " + id, err);
      });
  }

  function resetNr(id) {
    var node = el(id);
    if (!node || node.disabled) return;
    var min = Number(node.dataset.min || 0);
    var max = Number(node.dataset.max || 255);
    node.value = Math.round((min + max) / 2);
    saveNr(id);
  }

  function notify(type, message) {
    if (typeof window.showAlert === "function") {
      window.showAlert(type, message);
    } else if (type === "danger") {
      console.warn(message);
    }
  }

  function saveSwitch(id) {
    var helper = window.thinginoStreamer;
    var node = el(id);
    if (!helper || !node) return;
    var wanted = node.checked;
    var body = {};
    body[SWITCHES[id][0]] = wanted;
    node.disabled = true;
    helper
      .agentRequest("/api/v1/settings/" + SWITCHES[id][1], {
        method: "PATCH",
        body: body,
      })
      .then(function (res) {
        if (res && Array.isArray(res.restart_required) && res.restart_required.length) {
          notify("info", "The streamer is restarting to apply this (about 10 seconds).");
        }
      })
      .catch(function (err) {
        node.checked = !wanted;
        notify("danger", "Failed to save: " + ((err && err.message) || err));
      })
      .then(function () {
        node.disabled = false;
      });
  }

  function showSwitch(id, value) {
    var node = el(id);
    if (!node) return;
    var wrap = el(id + "_wrap");
    if (value === null || value === undefined) {
      node.disabled = true;
      if (wrap) wrap.classList.add("d-none");
      return;
    }
    node.checked = value === true || value === 1 || value === "true";
    node.disabled = false;
    if (wrap) wrap.classList.remove("d-none");
  }

  function applyHdrFpsRule(config) {
    var node = el("image_hdr");
    var note = el("image_hdr_note");
    if (!node) return;
    var streams = (config && config.streams) || [];
    var stream0 = streams.find(function (s) {
      return s && Number(s.id) === 0;
    });
    var fps = stream0 ? Number(stream0.fps) : 0;
    if (fps > HDR_MAX_FPS) {
      node.checked = false;
      node.disabled = true;
      if (note) {
        note.textContent =
          "HDR needs 30 fps or less. Choose the 4K 30 fps preset on the main stream page to use it.";
      }
    }
  }

  async function load() {
    var helper = window.thinginoStreamer;
    if (!helper || typeof helper.agentRequest !== "function") return;
    var config = await helper.agentRequest("/api/v1/config");
    var image = (config && config.image) || {};
    Object.keys(FIELD_MAP).forEach(function (id) {
      populate(id, image[FIELD_MAP[id]]);
    });
    Object.keys(NR_FIELDS).forEach(function (id) {
      var value = image[NR_FIELDS[id][0]];
      if (value === null || value === undefined) {
        hide(id);
        return;
      }
      populate(id, value);
      enable(id);
    });
    Object.keys(SWITCHES).forEach(function (id) {
      showSwitch(id, image[SWITCHES[id][0]]);
    });
    if (image.hdr !== null && image.hdr !== undefined) applyHdrFpsRule(config);
    if (image.anti_flicker === null || image.anti_flicker === undefined) {
      hide("image_anti_flicker");
    } else {
      populate("image_anti_flicker", String(image.anti_flicker));
      enable("image_anti_flicker");
    }
  }

  function saveAntiFlicker() {
    var helper = window.thinginoStreamer;
    var node = el("image_anti_flicker");
    if (!helper || !node) return;
    helper
      .agentRequest("/api/v1/settings/image/anti-flicker", {
        method: "PATCH",
        body: { anti_flicker: Number(node.value) },
      })
      .catch(function (err) {
        console.warn("Failed to save anti-flicker", err);
      });
  }

  function init() {
    // Re-enable immediately; values arrive when the config fetch resolves.
    Object.keys(FIELD_MAP).forEach(enable);
    // The noise-reduction fields stay disabled until the agent reports a
    // value for them.
    Object.keys(NR_FIELDS).forEach(function (id) {
      var node = el(id);
      if (!node) return;
      node.disabled = true;
      node.addEventListener("change", function () {
        saveNr(id);
      });
      node.addEventListener("dblclick", function () {
        resetNr(id);
      });
    });
    Object.keys(SWITCHES).forEach(function (id) {
      var node = el(id);
      if (!node) return;
      node.addEventListener("change", function () {
        saveSwitch(id);
      });
    });
    var af = el("image_anti_flicker");
    if (af) af.addEventListener("change", saveAntiFlicker);
    load();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
