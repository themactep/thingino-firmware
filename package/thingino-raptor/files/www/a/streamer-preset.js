/**
 * Main stream preset: "4K 30 fps" / "2K 60 fps" on cameras with sensor HDR.
 *
 * The agent reports image.hdr as null where the camera has no HDR sensor
 * mode, and the selector then stays hidden. Choosing a preset is one agent
 * call (streams/0/preset): it sets width, height, fps and HDR together and
 * the streamer restarts once. The free-form width/height/fps boxes keep
 * working; a combination that matches no preset shows as "Custom".
 */
(function () {
  "use strict";

  var RESTART_WAIT_MS = 12000;

  function el(id) {
    return document.getElementById(id);
  }

  function alertUser(type, message) {
    if (typeof window.showAlert === "function") {
      window.showAlert(type, message);
    } else if (type === "danger") {
      console.warn(message);
    }
  }

  function currentPreset(stream) {
    var w = Number(stream.width);
    var h = Number(stream.height);
    var fps = Number(stream.fps);
    if (w === 3840 && h === 2160 && fps === 30) return "4k30";
    if (w === 2560 && h === 1440 && fps === 60) return "2k60";
    return "custom";
  }

  async function init() {
    var helper = window.thinginoStreamer;
    var select = el("stream0_preset");
    var wrap = el("stream0_preset_wrap");
    if (!helper || typeof helper.agentRequest !== "function" || !select) return;

    var config;
    try {
      config = await helper.agentRequest("/api/v1/config");
    } catch (err) {
      console.warn("preset: config unavailable", err);
      return;
    }
    var hdr = config && config.image ? config.image.hdr : null;
    if (hdr === null || hdr === undefined) return;
    var streams = Array.isArray(config.streams) ? config.streams : [];
    var stream0 = streams.find(function (s) {
      return s && Number(s.id) === 0;
    });
    if (!stream0) return;

    // The 60 fps preset is above the generic FPS slider's range.
    var fps = el("stream0_fps");
    if (fps) fps.dataset.max = "60";

    select.value = currentPreset(stream0);
    select.disabled = false;
    if (wrap) wrap.classList.remove("d-none");

    var applied = select.value;
    select.addEventListener("change", async function () {
      var choice = select.value;
      if (choice === applied || choice === "custom") return;
      select.disabled = true;
      try {
        var res = await helper.agentRequest("/api/v1/settings/streams/0/preset", {
          method: "PATCH",
          body: { preset: choice },
        });
        applied = choice;
        var restarting =
          res && Array.isArray(res.restart_required) && res.restart_required.length;
        alertUser(
          "info",
          restarting
            ? "Preset applied. The streamer is restarting (about 10 seconds)."
            : "Preset already active.",
        );
        if (restarting) {
          setTimeout(function () {
            window.location.reload();
          }, RESTART_WAIT_MS);
          return;
        }
      } catch (err) {
        select.value = applied;
        alertUser("danger", "Failed to apply preset: " + (err.message || err));
      }
      select.disabled = false;
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
