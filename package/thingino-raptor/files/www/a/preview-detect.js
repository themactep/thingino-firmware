(function () {
  "use strict";

  const FEED = "/x/json-detect.cgi";
  const LABELS = "/api/v1/settings/motion/labels";
  const DOWN_RETRY_MS = 15000;

  if (!window.thinginoDetectOverlay || typeof EventSource !== "function")
    return;

  let source = null;
  let timer = null;
  let labels = [];

  function objects(ev) {
    const w = ev.width;
    const h = ev.height;
    if (!w || !h) return [];
    return (ev.detections || []).map((d) => ({
      label: d.class < 0 ? "motion" : labels[d.class] || "class " + d.class,
      score: d.confidence,
      box: [d.x0 / w, d.y0 / h, d.x1 / w, d.y1 / h],
    }));
  }

  function shut() {
    if (source) source.close();
    source = null;
  }

  function open() {
    clearTimeout(timer);
    timer = null;
    if (source) return;
    source = new EventSource(FEED);
    source.onmessage = (msg) => {
      let ev = null;
      try {
        ev = JSON.parse(msg.data);
      } catch (e) {
        return;
      }
      if (ev.running === false) {
        shut();
        overlay.draw(null);
        timer = setTimeout(open, DOWN_RETRY_MS);
        return;
      }
      overlay.draw(objects(ev));
    };
    source.onerror = () => overlay.draw(null);
  }

  const overlay = window.thinginoDetectOverlay.create({
    canvasId: "detect-overlay",
    buttonId: "detect-overlay-toggle",
    storeKey: "thingino.detectOverlay",
    title: "Show the camera's detections over the picture",
    start() {
      open();
      if (typeof agentJsonRequest === "function")
        agentJsonRequest(LABELS, { cache: "no-store" })
          .then((l) => {
            labels = (l && l.labels) || [];
          })
          .catch(() => {});
    },
    stop() {
      clearTimeout(timer);
      timer = null;
      shut();
    },
  });
})();
