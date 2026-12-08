(function () {
  "use strict";

  const ENDPOINT = "/x/json-ipud.cgi?a=stream";
  // ipud off: the stream sends {"running":false} and ends; retry after this
  const DOWN_RETRY_MS = 15000;

  if (!window.thinginoDetectOverlay) return;

  let source = null;
  let timer = null;

  function shut() {
    if (source) source.close();
    source = null;
  }

  function open() {
    clearTimeout(timer);
    timer = null;
    if (source) return;
    source = new EventSource(ENDPOINT);
    source.onmessage = (ev) => {
      let status = null;
      try {
        status = JSON.parse(ev.data);
      } catch (e) {
        return;
      }
      if (status.running === false) {
        shut();
        overlay.draw(null);
        timer = setTimeout(open, DOWN_RETRY_MS);
        return;
      }
      overlay.draw(status.objects || []);
    };
    source.onerror = () => overlay.draw(null);
  }

  const overlay = window.thinginoDetectOverlay.create({
    canvasId: "ipud-overlay",
    buttonId: "ipud-overlay-toggle",
    storeKey: "thingino.ipudOverlay",
    title: "Show the IPU's detections over the picture",
    start: open,
    stop() {
      clearTimeout(timer);
      timer = null;
      shut();
    },
  });
})();
