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
 * fills them and saves them through preview.js's queueImageSave() to the agent
 * settings image/noise-reduction and image/temporal-nr, which map to the
 * sinter/temper tuning controls. Where the agent reports null the fields stay
 * hidden, as do Backlight, WDR, Highlights and Defog, which preview.js saves.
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

  // noise-reduction fields, named as the agent's config keys are
  var NR_FIELDS = ["noise_reduction", "temporal_noise_reduction"];

  // preview.js wires the other sliders
  var SLIDER_FIELDS = [
    "noise_reduction",
    "temporal_noise_reduction",
    "image_ae_compensation",
    "image_wb_bgain",
    "image_wb_rgain",
  ];

  // tone and haze field id -> agent config key; preview.js saves them
  var KNOB_FIELDS = {
    backlight: "backlight_comp",
    wide_dynamic_range: "drc_strength",
    tone: "highlight_depress",
    defog: "defog_strength",
  };

  var WB_FIELDS = ["image_core_wb_mode", "image_wb_bgain", "image_wb_rgain"];

  // field id -> rvd's name in /capabilities/image "ranges"
  var RANGE_KEYS = {
    noise_reduction: "sinter",
    temporal_noise_reduction: "temper",
    image_ae_compensation: "ae_comp",
    backlight: "backlight_comp",
    wide_dynamic_range: "drc_strength",
    tone: "highlight_depress",
    defog: "defog_strength",
  };

  function el(id) {
    return document.getElementById(id);
  }

  function wrapperOf(node) {
    return node.closest("p, .select, .boolean, .mb-3") || node.parentElement;
  }

  function slider(id) {
    return el(id + "-slider");
  }

  function enable(id) {
    var node = el(id);
    if (!node) return;
    node.disabled = false;
    if (slider(id)) slider(id).disabled = false;
    var wrap = wrapperOf(node);
    if (wrap) wrap.classList.remove("disabled", "d-none");
  }

  function hide(id) {
    var node = el(id);
    if (!node) return;
    node.disabled = true;
    if (slider(id)) slider(id).disabled = true;
    var wrap = wrapperOf(node);
    if (wrap) wrap.classList.add("d-none");
  }

  function populate(id, value) {
    var node = el(id);
    if (!node) return;
    if (value === null || value === undefined || value === "") return;
    node.value = value;
    if (slider(id)) slider(id).value = value;
  }

  // the dblclick reset reads data-min, data-max and the neutral value
  function applyRange(id, range) {
    var node = el(id);
    if (!node || !range) return;
    var min = Number(range.min);
    var max = Number(range.max);
    if (!Number.isFinite(min) || !Number.isFinite(max)) return;
    node.dataset.min = min;
    node.dataset.max = max;
    var s = slider(id);
    if (Number.isFinite(Number(range.neutral))) {
      node.dataset.defaultValue = range.neutral;
      if (s) s.dataset.defaultValue = range.neutral;
    }
    if (s) {
      s.min = min;
      s.max = max;
      if (node.value !== "") s.value = node.value;
    }
  }

  function notApplied(id, text) {
    var node = el(id);
    if (!node) return;
    node.disabled = true;
    if (slider(id)) slider(id).disabled = true;
    var wrap = wrapperOf(node);
    if (!wrap) return;
    wrap.classList.add("disabled");
    // the row takes the hover; its disabled controls do not
    node.style.pointerEvents = "none";
    if (slider(id)) slider(id).style.pointerEvents = "none";
    if (typeof window.reasonTooltip === "function") {
      window.reasonTooltip(wrap, text);
    } else {
      wrap.style.pointerEvents = "auto";
      wrap.title = text;
    }
  }

  function wireSlider(id) {
    var node = el(id);
    var s = slider(id);
    if (!node || !s) return;
    s.addEventListener("input", function () {
      node.value = s.value;
    });
    s.addEventListener("change", function () {
      node.value = s.value;
      node.dispatchEvent(new Event("change", { bubbles: true }));
    });
    node.addEventListener("change", function () {
      if (node.value !== "") s.value = node.value;
    });
  }

  function saveNr(id) {
    var node = el(id);
    if (!node || node.value === "") return;
    window.queueImageSave(id, Number(node.value));
  }

  function resetNr(id) {
    var node = el(id);
    if (!node || node.disabled) return;
    var min = Number(node.dataset.min || 0);
    var max = Number(node.dataset.max || 255);
    var neutral = Number(node.dataset.defaultValue);
    node.value = Number.isFinite(neutral)
      ? neutral
      : Math.round((min + max) / 2);
    if (slider(id)) slider(id).value = node.value;
    saveNr(id);
  }

  async function load() {
    var helper = window.thinginoStreamer;
    if (!helper || typeof helper.agentRequest !== "function") return;
    var asked = helper
      .agentRequest("/api/v1/capabilities/image")
      .catch(function () {
        return null;
      });
    var config = await helper.agentRequest("/api/v1/config");
    var image = (config && config.image) || {};
    // before the ranges: these fields are open, and a change made while the
    // ranges load must stay
    Object.keys(FIELD_MAP).forEach(function (id) {
      populate(id, image[FIELD_MAP[id]]);
    });
    var caps = (await asked) || {};
    var ranges = caps.ranges || null;
    var wb = caps.wb !== false;
    // the agent's gain range, if any; otherwise the page's 0-1024
    var wbGain = caps.wb_gain || null;
    var overridden = {};
    if (ranges) {
      Object.keys(RANGE_KEYS).forEach(function (id) {
        var range = ranges[RANGE_KEYS[id]];
        applyRange(id, range);
        if (range && range.overridden) overridden[id] = true;
      });
    }
    if (wbGain) {
      applyRange("image_wb_rgain", wbGain);
      applyRange("image_wb_bgain", wbGain);
    }
    Object.keys(FIELD_MAP).forEach(enable);
    NR_FIELDS.forEach(function (id) {
      var value = image[id];
      if (value === null || value === undefined) {
        hide(id);
        return;
      }
      populate(id, value);
      enable(id);
    });
    Object.keys(KNOB_FIELDS).forEach(function (id) {
      var value = image[KNOB_FIELDS[id]];
      if (value === null || value === undefined) {
        hide(id);
        return;
      }
      populate(id, value);
      enable(id);
    });
    if (!wb) {
      WB_FIELDS.forEach(function (id) {
        notApplied(id, "Not supported on this camera.");
      });
    }
    Object.keys(overridden).forEach(function (id) {
      notApplied(
        id,
        "Not applied: this camera's image tuning overrides it, so a value would change nothing.",
      );
    });
  }

  function init() {
    SLIDER_FIELDS.forEach(wireSlider);
    // Re-enable immediately; values arrive when the config fetch resolves.
    // A slider waits for its range: until then it can stand at the end of the
    // page's own, and one key press would save that.
    Object.keys(FIELD_MAP).forEach(function (id) {
      enable(id);
      if (slider(id)) slider(id).disabled = true;
    });
    // The noise-reduction fields stay disabled until the agent reports a
    // value for them.
    NR_FIELDS.forEach(function (id) {
      var node = el(id);
      if (!node) return;
      node.disabled = true;
      if (slider(id)) slider(id).disabled = true;
      node.addEventListener("change", function () {
        saveNr(id);
      });
      node.addEventListener("dblclick", function () {
        resetNr(id);
      });
    });
    // The tone and haze fields stay hidden until the agent reports a value.
    Object.keys(KNOB_FIELDS).forEach(hide);
    load();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
