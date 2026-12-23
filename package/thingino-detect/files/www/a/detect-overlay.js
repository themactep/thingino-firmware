(function () {
  "use strict";

  const COLORS = {
    person: "#ff4d4d",
    bicycle: "#ffd24d",
    car: "#4da6ff",
    motorcycle: "#ff9f40",
    bus: "#4dffb8",
    truck: "#b84dff",
    vehicle: "#4da6ff",
  };
  const OTHER = "#ffd24d";

  function create(opts) {
    const canvas = document.getElementById(opts.canvasId);
    if (!canvas) return null;
    let feeding = false;

    function media() {
      const wrap = canvas.parentElement;
      return (
        (wrap && wrap.querySelector("video, img#preview")) ||
        document.getElementById("raptor-webrtc-video") ||
        document.getElementById("preview")
      );
    }

    function hasPicture(el) {
      if (!el) return false;
      if (el.tagName === "VIDEO")
        return el.videoWidth > 0 && el.readyState >= 2;
      return true;
    }

    // the letterboxed picture (object-fit: contain), in el's offset coordinates
    function contentRect(el) {
      if (!hasPicture(el)) return null;
      const w = el.clientWidth;
      const h = el.clientHeight;
      const nw = el.videoWidth || el.naturalWidth || w;
      const nh = el.videoHeight || el.naturalHeight || h;
      if (!w || !h || !nw || !nh) return null;
      const s = Math.min(w / nw, h / nh);
      const dw = nw * s;
      const dh = nh * s;
      return {
        x: el.offsetLeft + (w - dw) / 2,
        y: el.offsetTop + (h - dh) / 2,
        w: dw,
        h: dh,
      };
    }

    function place() {
      const el = media();
      const r = el && contentRect(el);
      if (!r) return false;
      canvas.style.left = r.x + "px";
      canvas.style.top = r.y + "px";
      canvas.style.width = r.w + "px";
      canvas.style.height = r.h + "px";
      const cw = Math.round(r.w);
      const ch = Math.round(r.h);
      if (canvas.width !== cw) canvas.width = cw;
      if (canvas.height !== ch) canvas.height = ch;
      return true;
    }

    function draw(objects) {
      if (!objects || !place()) {
        canvas.style.display = "none";
        return;
      }
      canvas.style.display = "";
      const ctx = canvas.getContext("2d");
      const w = canvas.width;
      const h = canvas.height;
      ctx.clearRect(0, 0, w, h);
      ctx.lineWidth = 2;
      ctx.font = "12px sans-serif";
      objects.forEach((o) => {
        const [x0, y0, x1, y1] = o.box;
        const color = COLORS[o.label] || OTHER;
        ctx.strokeStyle = color;
        ctx.strokeRect(x0 * w, y0 * h, (x1 - x0) * w, (y1 - y0) * h);
        const text = `${o.label} ${Math.round(o.score * 100)}%`;
        const tw = ctx.measureText(text).width + 6;
        ctx.fillStyle = color;
        ctx.fillRect(x0 * w, Math.max(0, y0 * h - 16), tw, 16);
        ctx.fillStyle = "#000";
        ctx.fillText(text, x0 * w + 3, Math.max(12, y0 * h - 4));
      });
    }

    function enabled() {
      try {
        return localStorage.getItem(opts.storeKey) === "1";
      } catch (e) {
        return false;
      }
    }

    function setEnabled(on) {
      try {
        if (on) localStorage.setItem(opts.storeKey, "1");
        else localStorage.removeItem(opts.storeKey);
      } catch (e) {
        /* no storage: the button still works for this page */
      }
    }

    function open() {
      if (feeding || !enabled() || document.hidden || !hasPicture(media()))
        return;
      feeding = true;
      opts.start();
    }

    function close() {
      if (feeding) opts.stop();
      feeding = false;
      draw(null);
    }

    const button = document.createElement("button");
    button.type = "button";
    button.id = opts.buttonId;
    button.className = "btn btn-outline-secondary";
    button.title = opts.title;
    button.innerHTML = '<i class="bi bi-bounding-box"></i> Detections';

    function render() {
      const on = enabled();
      button.classList.toggle("active", on);
      button.setAttribute("aria-pressed", String(on));
    }

    button.addEventListener("click", () => {
      setEnabled(!enabled());
      render();
      if (enabled()) open();
      else close();
    });

    const bar = document.querySelector(".preview-header-actions");
    if (bar) bar.appendChild(button);
    else if (canvas.parentElement)
      canvas.parentElement.insertAdjacentElement("beforebegin", button);

    function onVisibility() {
      if (document.hidden) close();
      else open();
    }

    const player = media();
    const PICTURE_EVENTS = ["loadeddata", "playing"];

    function leave() {
      close();
      document.removeEventListener("visibilitychange", onVisibility);
      window.removeEventListener("resize", place);
      if (player && player.removeEventListener) {
        PICTURE_EVENTS.forEach((t) => player.removeEventListener(t, open));
        player.removeEventListener("emptied", close);
      }
    }

    document.addEventListener("visibilitychange", onVisibility);
    document.addEventListener("thingino:page-leave", leave, { once: true });
    window.addEventListener("resize", place);
    if (player && player.addEventListener) {
      PICTURE_EVENTS.forEach((t) => player.addEventListener(t, open));
      player.addEventListener("emptied", close);
    }
    render();
    open();

    return { draw, enabled };
  }

  window.thinginoDetectOverlay = { create };
})();
