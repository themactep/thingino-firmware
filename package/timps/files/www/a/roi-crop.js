// roi-crop.js - "ROI" and "Crop / zoom" tabs of streamer-overlays.html:
// encoder ROI regions (roi<S>.<N>.*) and the ISP FrontCrop (image.fcrop_*).
(function () {
  "use strict";

  if (
    !document.body ||
    document.body.id !== "page-streamer-overlays" ||
    !window.timpsUi
  )
    return;

  var MB = 16,
    FMIN = 64;
  var api = window.timpsApi;
  var S = window.timpsUi.stream();
  var W = 1920,
    H = 1080; // current stream picture
  var maxRoi = 4,
    regions = [],
    shown = {},
    sel = -1,
    dragging = false,
    roiTier = "",
    roiState = "ok";
  var qpDelta = [-25, 25],
    qpAbs = [0, 51],
    qpEff = null;
  var sw = 0,
    sh = 0,
    crop = { en: 0, x: 0, y: 0, w: 0, h: 0 },
    cropTier = "";

  var $ = function (id) {
    return document.getElementById(id);
  };
  var stage = $("frame"),
    img = $("preview"),
    list = $("roi-list"),
    addBtn = $("roi-add");

  function toast(t, m) {
    window.timpsUi.toast(t, m);
  }

  var TIER = {
    experimental:
      "Experimental on this camera: the streamer accepts it, but no effect has been verified on this SoC - it may do nothing.",
    unsupported:
      "Not available on this camera (SoC or libimp). Values cannot be changed here.",
    sim: "Simulator: values are stored, nothing is applied.",
  };
  function note(el, tier, extra) {
    var t = (TIER[tier] || "") + (extra ? (TIER[tier] ? " " : "") + extra : "");
    el.textContent = t;
    el.classList.toggle("d-none", !t);
    el.classList.toggle("alert-danger", tier === "unsupported");
    el.classList.toggle("alert-warning", tier !== "unsupported");
  }

  /* ---------------- ROI ---------------- */

  function snap(r) {
    var x1 = Math.min(W, Math.ceil((r.x + Math.max(r.w, 1)) / MB) * MB);
    var y1 = Math.min(H, Math.ceil((r.y + Math.max(r.h, 1)) / MB) * MB);
    r.x = Math.max(0, Math.min(W - MB, Math.floor(r.x / MB) * MB));
    r.y = Math.max(0, Math.min(H - MB, Math.floor(r.y / MB) * MB));
    r.w = Math.max(MB, x1 - r.x);
    r.h = Math.max(MB, y1 - r.y);
  }
  function qpRange(r) {
    return r.qp_mode ? qpDelta : qpAbs;
  }
  function pair(a, d) {
    return Array.isArray(a) &&
      a.length === 2 &&
      isFinite(a[0]) &&
      isFinite(a[1]) &&
      a[0] < a[1]
      ? [+a[0], +a[1]]
      : d;
  }

  function sendRoi(n) {
    var r = regions[n],
      b = {};
    b[S] = {};
    b[S][n] = {
      enabled: r.enabled ? 1 : 0,
      x: r.x,
      y: r.y,
      w: r.w,
      h: r.h,
      qp: r.qp,
      qp_mode: r.qp_mode,
    };
    api.set({ roi: b }).then(
      function (res) {
        var t = api.takeCorrections(res);
        if (t) toast("info", api.correctionsText(t));
      },
      function (e) {
        toast("danger", "ROI update failed: " + (e.message || e));
      },
    );
  }

  function scale() {
    var dw = img.clientWidth || stage.clientWidth || 1;
    var dh = img.clientHeight || (dw * H) / W;
    return { sx: dw / W, sy: dh / H };
  }
  function place(box, r, s) {
    box.style.left = r.x * s.sx + "px";
    box.style.top = r.y * s.sy + "px";
    box.style.width = r.w * s.sx + "px";
    box.style.height = r.h * s.sy + "px";
  }

  function renderBoxes() {
    Array.prototype.slice
      .call(stage.querySelectorAll(".rc-box:not(.rc-crop)"))
      .forEach(function (b) {
        b.remove();
      });
    var s = scale();
    regions.forEach(function (r, n) {
      if (!shown[n] || r.w <= 0 || r.h <= 0) return;
      var box = document.createElement("div");
      box.className =
        "rc-box" + (n === sel ? " sel" : "") + (r.enabled ? "" : " off");
      box.innerHTML =
        '<span class="pm-tag">ROI ' +
        (n + 1) +
        " · " +
        qpText(r) +
        '</span><div class="pm-handle"></div>';
      place(box, r, s);
      stage.appendChild(box);
      box.addEventListener("pointerdown", function (ev) {
        drag(
          ev,
          n,
          ev.target.classList.contains("pm-handle") ? "size" : "move",
          box,
        );
      });
    });
  }

  function roiOff() {
    return (
      roiTier === "unsupported" ||
      roiState === "rotated" ||
      roiState === "fixqp"
    );
  }
  function drag(ev, n, mode, box) {
    if (roiOff()) return;
    ev.preventDefault();
    ev.stopPropagation();
    dragging = true;
    select(n);
    var s = scale(),
      r = regions[n],
      o = { px: ev.clientX, py: ev.clientY, x: r.x, y: r.y, w: r.w, h: r.h };
    function move(e) {
      var dx = (e.clientX - o.px) / s.sx,
        dy = (e.clientY - o.py) / s.sy;
      if (mode === "move") {
        r.x = o.x + dx;
        r.y = o.y + dy;
        r.w = o.w;
        r.h = o.h;
      } else {
        r.x = o.x;
        r.y = o.y;
        r.w = o.w + dx;
        r.h = o.h + dy;
      }
      if (mode === "move") {
        r.x = Math.max(0, Math.min(W - r.w, r.x));
        r.y = Math.max(0, Math.min(H - r.h, r.y));
      }
      snap(r);
      place(box, r, s);
      syncRow(n);
    }
    function up() {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
      dragging = false;
      sendRoi(n);
      renderList();
    }
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
  }

  function qpText(r) {
    return (r.qp_mode ? "QP " + (r.qp > 0 ? "+" : "") : "QP =") + r.qp;
  }
  function pos(r) {
    return r.x + "," + r.y + " · " + r.w + "×" + r.h;
  }
  function syncRow(n) {
    var r = regions[n],
      row = list.querySelector('[data-n="' + n + '"]');
    if (!row) return;
    row.querySelector(".tv-pos").textContent = pos(r);
    ["x", "y", "w", "h"].forEach(function (k) {
      var e = $("roi-" + k + "-" + n);
      if (e) e.value = r[k];
    });
  }
  function select(n) {
    if (sel !== n) {
      sel = n;
      renderList();
      renderBoxes();
    }
  }

  function field(id, label, v, extra) {
    return (
      '<div><label for="' +
      id +
      '">' +
      label +
      '</label><input type="number" class="form-control" id="' +
      id +
      '" value="' +
      v +
      '"' +
      (extra || "") +
      "></div>"
    );
  }

  function renderList() {
    list.innerHTML = "";
    var count = 0,
      off = roiOff();
    regions.forEach(function (r, n) {
      if (!shown[n]) return;
      count++;
      var w = document.createElement("div");
      w.className = "tv-item mb-2" + (n === sel ? " open" : "");
      w.setAttribute("data-n", String(n));
      w.innerHTML =
        '<div class="tv-ih"><div class="form-check form-switch m-0"><input class="form-check-input" type="checkbox" role="switch" aria-label="Region on"' +
        (r.enabled ? " checked" : "") +
        (off ? " disabled" : "") +
        '></div><span></span><span class="tv-tx">Region ' +
        (n + 1) +
        " · " +
        qpText(r) +
        '</span><span class="tv-pos">' +
        pos(r) +
        "</span>" +
        (r.enabled
          ? '<span class="badge text-bg-success">On</span>'
          : '<span class="badge text-bg-secondary">Off</span>') +
        "</div>";
      if (n === sel) {
        var q = qpRange(r),
          ib = document.createElement("div");
        ib.className = "tv-ib";
        ib.innerHTML =
          '<div class="tv-fields">' +
          field("roi-x-" + n, "From left", r.x, ' min="0" step="16"') +
          field("roi-y-" + n, "From top", r.y, ' min="0" step="16"') +
          field("roi-w-" + n, "Width", r.w, ' min="16" step="16"') +
          field("roi-h-" + n, "Height", r.h, ' min="16" step="16"') +
          '<div><label for="roi-m-' +
          n +
          '">QP mode</label><select class="form-select" id="roi-m-' +
          n +
          '">' +
          '<option value="1"' +
          (r.qp_mode ? " selected" : "") +
          ">delta</option>" +
          '<option value="0"' +
          (r.qp_mode ? "" : " selected") +
          ">absolute</option></select></div>" +
          field(
            "roi-q-" + n,
            "QP " +
              q[0] +
              ".." +
              q[1] +
              (r.qp_mode && qpEff && (qpEff[0] !== q[0] || qpEff[1] !== q[1])
                ? ", effect " + qpEff[0] + ".." + qpEff[1]
                : "") +
              " (lower = sharper)",
            r.qp,
            ' min="' + q[0] + '" max="' + q[1] + '"',
          ) +
          "</div>" +
          '<div class="d-flex flex-wrap align-items-center gap-2 mt-2"><span class="tv-cfg me-auto">roi' +
          S +
          "." +
          n +
          '</span><button type="button" class="btn btn-sm btn-outline-danger" id="roi-del-' +
          n +
          '"><i class="bi bi-trash me-1"></i>Remove</button></div>';
        Array.prototype.forEach.call(
          ib.querySelectorAll("input,select,button"),
          function (e) {
            e.disabled = off;
          },
        );
        w.appendChild(ib);
      }
      w.querySelector(".tv-ih").addEventListener("click", function (e) {
        if (!e.target.closest(".form-check")) select(sel === n ? -1 : n);
      });
      w.querySelector(".form-check-input").addEventListener(
        "change",
        function () {
          r.enabled = this.checked ? 1 : 0;
          sendRoi(n);
          renderList();
          renderBoxes();
        },
      );
      list.appendChild(w);
      if (n === sel) wireRow(n);
    });
    $("roi-empty").classList.toggle("d-none", count > 0);
    addBtn.disabled = off || count >= maxRoi;
  }

  function wireRow(n) {
    var r = regions[n];
    ["x", "y", "w", "h"].forEach(function (k) {
      $("roi-" + k + "-" + n).addEventListener("change", function () {
        var v = parseInt(this.value, 10);
        if (isNaN(v)) return;
        r[k] = v;
        snap(r);
        sendRoi(n);
        renderList();
        renderBoxes();
      });
    });
    $("roi-m-" + n).addEventListener("change", function () {
      r.qp_mode = +this.value;
      var q = qpRange(r);
      r.qp = Math.max(q[0], Math.min(q[1], r.qp_mode ? -5 : 30));
      sendRoi(n);
      renderList();
      renderBoxes();
    });
    $("roi-q-" + n).addEventListener("change", function () {
      var v = parseInt(this.value, 10),
        q = qpRange(r);
      if (isNaN(v)) return;
      r.qp = Math.max(q[0], Math.min(q[1], v));
      sendRoi(n);
      renderList();
      renderBoxes();
    });
    $("roi-del-" + n).addEventListener("click", function () {
      r.enabled = 0;
      r.x = r.y = r.w = r.h = 0;
      delete shown[n];
      sel = -1;
      sendRoi(n);
      renderList();
      renderBoxes();
    });
  }

  addBtn.addEventListener("click", function () {
    var n = -1;
    for (var i = 0; i < regions.length; i++)
      if (!shown[i]) {
        n = i;
        break;
      }
    if (n < 0) return;
    var r = regions[n];
    r.enabled = 1;
    r.qp_mode = 1;
    r.qp = -5;
    r.w = Math.round(W / 4);
    r.h = Math.round(H / 4);
    r.x = Math.round((W - r.w) / 2);
    r.y = Math.round((H - r.h) / 2);
    snap(r);
    shown[n] = true;
    sel = n;
    sendRoi(n);
    renderList();
    renderBoxes();
  });

  /* ---------------- crop / zoom ---------------- */

  // pure geometry, host-tested by timps scripts/test_webui_crop.js
  // fmin: the smallest window, a number or caps.fcrop.min_win [w, h]
  function cropFit(c, sw, sh, fmin) {
    var e = function (v) {
      return Math.round(v / 2) * 2;
    };
    var mw = Math.min(sw, fmin[0] || fmin),
      mh = Math.min(sh, fmin[1] || fmin);
    var w = Math.max(mw, Math.min(sw, e(c.w))),
      h = Math.max(mh, Math.min(sh, e(c.h)));
    return {
      x: Math.max(0, Math.min(sw - w, e(c.x))),
      y: Math.max(0, Math.min(sh - h, e(c.y))),
      w: w,
      h: h,
    };
  }
  // "size" keeps the sensor aspect like the zoom slider; top-left stays put
  function cropDrag(o, mode, dx, dy, sw, sh, fmin) {
    if (mode === "move")
      return cropFit(
        { x: o.x + dx, y: o.y + dy, w: o.w, h: o.h },
        sw,
        sh,
        fmin,
      );
    var a = sh / sw,
      w = o.w + (dx + dy / a) / 2,
      mw = fmin[0] || fmin,
      mh = fmin[1] || fmin;
    w = Math.max(mw, mh / a, Math.min(w, sw - o.x, (sh - o.y) / a));
    return cropFit({ x: o.x, y: o.y, w: w, h: w * a }, sw, sh, fmin);
  }
  function cropFromZoom(z, px, py, sw, sh, fmin) {
    var w = Math.round(sw / z / 2) * 2,
      h = Math.round(sh / z / 2) * 2;
    return cropFit(
      { x: (sw - w) * px, y: (sh - h) * py, w: w, h: h },
      sw,
      sh,
      fmin,
    );
  }
  function zoomFromCrop(c, sw, sh, zmax) {
    var w = c.w > 0 ? c.w : sw,
      h = c.h > 0 ? c.h : sh;
    return {
      z: Math.min(zmax, sw / w),
      px: sw > w ? Math.round((c.x / (sw - w)) * 100) : 50,
      py: sh > h ? Math.round((c.y / (sh - h)) * 100) : 50,
    };
  }
  // window in % of a full-sensor surface (the map, or the preview while no crop is applied)
  function cropPct(c, sw, sh) {
    return {
      left: (c.x / sw) * 100,
      top: (c.y / sh) * 100,
      width: (c.w / sw) * 100,
      height: (c.h / sh) * 100,
    };
  }
  // drag on a view (vw x vh px) of the whole sensor
  function cropDragView(o, mode, dx, dy, vw, vh, sw, sh, fmin) {
    return cropDrag(
      o,
      mode,
      (dx * sw) / (vw || 1),
      (dy * sh) / (vh || 1),
      sw,
      sh,
      fmin,
    );
  }
  // zoom z (clamped to 1..zmax) around the point (fx, fy), 0..1 inside window c, which stays put
  function cropZoomAt(c, z, fx, fy, sw, sh, fmin, zmax) {
    z = Math.max(1, Math.min(zmax, z));
    var w = Math.round(sw / z / 2) * 2,
      h = Math.round(sh / z / 2) * 2;
    return cropFit(
      { x: c.x + fx * (c.w - w), y: c.y + fy * (c.h - h), w: w, h: h },
      sw,
      sh,
      fmin,
    );
  }
  // view rotation in clockwise degrees: 90 = clockwise on T40/T41 and on the old
  // T23 software path ("sw", timps <= 1.11.1), counter-clockwise on the framesource rotate
  function cropRotView(soc, rot, path) {
    if (rot !== 90 && rot !== 270) return rot === 180 ? 180 : 0;
    if (path === "sw") return rot;
    return /^t(31|10|20|21|23|30)/i.test(String(soc || "")) ? 360 - rot : rot;
  }
  // sensor window <-> the rotated view of the sensor (view is sh x sw for 90/270)
  function cropToView(c, rv, sw, sh) {
    if (rv === 90) return { x: sh - c.y - c.h, y: c.x, w: c.h, h: c.w };
    if (rv === 270) return { x: c.y, y: sw - c.x - c.w, w: c.h, h: c.w };
    if (rv === 180)
      return { x: sw - c.x - c.w, y: sh - c.y - c.h, w: c.w, h: c.h };
    return { x: c.x, y: c.y, w: c.w, h: c.h };
  }
  function cropFromView(r, rv, sw, sh) {
    if (rv === 90) return { x: r.y, y: sh - r.x - r.w, w: r.h, h: r.w };
    if (rv === 270) return { x: sw - r.y - r.h, y: r.x, w: r.h, h: r.w };
    return cropToView(r, rv, sw, sh);
  }
  // behind the cut-out while crop is on: the cached full frame or a grid
  function cropBackdrop(on, frame) {
    return !on ? "none" : frame ? "frame" : "grid";
  }
  // > 1: the stream upscales the window
  function cropScale(c, vw, vh) {
    return Math.max(vw / c.w, vh / c.h);
  }
  // zoom_max is rounded down to 0.01, so it only tightens min_win when clearly lower
  function cropEffMin(sw, sh, fmin, zcap) {
    if (!(zcap > 0) || zcap * 1.01 >= Math.min(sw / fmin[0], sh / fmin[1]))
      return fmin;
    return [
      Math.max(fmin[0], Math.ceil(sw / zcap / 2) * 2),
      Math.max(fmin[1], Math.ceil(sh / zcap / 2) * 2),
    ];
  }
  // end of the zoom slider: the smallest window
  function cropZoomMax(sw, sh, em) {
    return Math.max(1, Math.min(sw / em[0], sh / em[1]));
  }
  // above this zoom the window is smaller than a zoomed stream [w, h], which then upscales it
  function cropNative(sw, sh, sizes, zmax) {
    var z = zmax;
    sizes.forEach(function (s) {
      z = Math.min(z, sw / s[0], sh / s[1]);
    });
    return Math.max(1, z);
  }
  // timps fcrop_min_msca: window * (100 + p) >= out * 100 per axis, out = the largest enabled stream
  function cropMinAt(out, p) {
    p = Math.max(0, p);
    return out.map(function (o) {
      var v = Math.floor((o * 100 + 99 + p) / (100 + p));
      return Math.max(64, v + (v & 1));
    });
  }
  // the smallest window at pmax, only while out reproduces caps.fcrop.min_win at p
  function cropUpMin(out, p, pmax, fmin) {
    var m = cropMinAt(out, p);
    return pmax > p && m[0] === fmin[0] && m[1] === fmin[1]
      ? cropMinAt(out, pmax)
      : fmin;
  }
  // the upscaling window c needs, rounded up to the slider step, within 10..pmax
  function cropNeedUp(c, out, pmax) {
    if (!(c.w > 0 && c.h > 0)) return Math.min(10, pmax);
    var n =
      Math.max(
        Math.floor((out[0] * 100 + c.w - 1) / c.w),
        Math.floor((out[1] * 100 + c.h - 1) / c.h),
      ) - 100;
    return Math.max(10, Math.min(pmax, Math.ceil(n / 10) * 10));
  }

  // in the crop tab #frame has the sensor aspect; cropOn: the preview (stream S) shows the window,
  // so #preview sits inside the box over a backdrop (#crop-ed: the last full frame, cached while crop is off)
  var rv = 0,
    cropLive = 1,
    cropOn = false,
    cropSeq = 0,
    shot = false,
    sentAt = 0,
    savedAt = 0,
    wheelEnd = null;
  var fmin = [FMIN, FMIN],
    emin = fmin,
    zoomCap = 8,
    zmax = 1,
    upPct = -1,
    upMax = -1,
    upWant = -1,
    upOk = false,
    waitPoll = null;
  var vids = [],
    fcInfo = {},
    zs = $("crop-zoom");
  var ed = document.createElement("canvas");
  ed.id = "crop-ed";
  ed.className = "rc-crop";
  stage.insertBefore(ed, img);
  stage.classList.add("rc-sens");

  function zoomedSizes() {
    var a = [];
    vids.forEach(function (v, i) {
      if (v && v.en && showsCrop(i)) a.push([v.w, v.h]);
    });
    return a;
  }
  function showsCrop(i) {
    var a =
      fcInfo.state === "on" && Array.isArray(fcInfo.zoomed)
        ? fcInfo.zoomed
        : fcInfo.zoomable;
    return Array.isArray(a) ? !!a[i] : true;
  }
  function takeFc(fc) {
    fcInfo = fc;
    cropOn = shownOn(fc);
  }
  function setCrop(c) {
    crop.x = c.x;
    crop.y = c.y;
    crop.w = c.w;
    crop.h = c.h;
  }
  function q90() {
    return rv === 90 || rv === 270;
  }
  function vw() {
    return q90() ? sh : sw;
  }
  function vh() {
    return q90() ? sw : sh;
  }
  function vem() {
    return q90() ? [emin[1], emin[0]] : emin;
  }
  function toV(c) {
    return cropToView(c, rv, sw, sh);
  }
  function setV(r) {
    setCrop(cropFromView(r, rv, sw, sh));
  }
  function cropValid() {
    return crop.w >= FMIN && crop.h >= FMIN;
  }
  function shownOn(fc) {
    if (fc.state !== "on") return false;
    return Array.isArray(fc.zoomed) ? !!fc.zoomed[S] : true;
  }

  function cropFromSliders() {
    setV(
      cropFromZoom(
        +zs.value,
        +$("crop-px").value / 100,
        +$("crop-py").value / 100,
        vw(),
        vh(),
        vem(),
      ),
    );
  }
  function slidersFromCrop() {
    var v = zoomFromCrop(toV(crop), vw(), vh(), zmax);
    zs.value = String(v.z);
    $("crop-px").value = String(v.px);
    $("crop-py").value = String(v.py);
  }

  var box = document.createElement("div");
  box.className = "rc-box rc-crop sel";
  box.innerHTML =
    '<span class="pm-tag">Crop</span><div class="pm-handle"></div>';
  stage.appendChild(box);
  box.addEventListener("pointerdown", function (ev) {
    cropDragStart(
      ev,
      ev.target.classList.contains("pm-handle") ? "size" : "move",
    );
  });
  // wheel over the window zooms around the pointer
  box.addEventListener(
    "wheel",
    function (ev) {
      if (cropLocked() || !ev.deltaY || !cropValid()) return;
      ev.preventDefault();
      var rc = box.getBoundingClientRect(),
        c = toV(crop),
        z = (vw() / c.w) * (ev.deltaY < 0 ? 1.1 : 1 / 1.1);
      z = z >= zmax ? zmax : Math.round(z * 100) / 100;
      setV(
        cropZoomAt(
          c,
          z,
          (ev.clientX - rc.left) / (rc.width || 1),
          (ev.clientY - rc.top) / (rc.height || 1),
          vw(),
          vh(),
          vem(),
          zmax,
        ),
      );
      slidersFromCrop();
      sendCrop(false);
      if (!cropLive) {
        clearTimeout(wheelEnd);
        wheelEnd = setTimeout(function () {
          sendCrop(true);
        }, 500);
      }
    },
    { passive: false },
  );

  function inCrop() {
    return document.body.getAttribute("data-pane") === "crop";
  }
  function pip() {
    return cropOn && !!sw;
  }
  function cropLocked() {
    return cropTier === "unsupported" || !sw || zmax <= 1.005;
  }

  function cropDragStart(ev, mode) {
    if (cropLocked()) return;
    ev.preventDefault();
    ev.stopPropagation();
    if (!cropValid()) cropFromSliders();
    dragging = true;
    var bw = stage.clientWidth,
      bh = stage.clientHeight;
    var o = toV(crop),
      px = ev.clientX,
      py = ev.clientY,
      moved = false;
    function move(e) {
      moved = true;
      setV(
        cropDragView(
          o,
          mode,
          e.clientX - px,
          e.clientY - py,
          bw,
          bh,
          vw(),
          vh(),
          vem(),
        ),
      );
      slidersFromCrop();
      sendCrop(false);
    }
    function up() {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
      window.removeEventListener("pointercancel", up);
      dragging = false;
      if (moved && !cropLive) sendCrop(true);
    }
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
    window.addEventListener("pointercancel", up);
  }

  function renderCrop(state) {
    $("crop-en").checked = !!crop.en;
    ["x", "y", "w", "h"].forEach(function (k) {
      $("crop-" + k).value = crop[k];
    });
    $("crop-sensor").textContent =
      sw && sh
        ? sw +
          "×" +
          sh +
          (rv
            ? ", before the " +
              (rv === 180 ? 180 : 90) +
              "° rotation of this stream"
            : "")
        : "unknown";
    if (sw && sh) {
      stage.style.setProperty("--sa", vw() + " / " + vh());
      stage.style.setProperty("--sw", String(vw() / vh()));
    }
    var cv = sw && cropValid(),
      dis = cropLocked(),
      bd = cropBackdrop(pip() && cv, shot);
    document.body.classList.toggle("rc-pip", bd !== "none");
    ed.classList.toggle("has", bd === "frame");
    box.style.display = cv ? "" : "none";
    box.classList.toggle("off", dis);
    if (cv) {
      var p = cropPct(toV(crop), vw(), vh());
      ["left", "top", "width", "height"].forEach(function (k) {
        box.style[k] = p[k] + "%";
        stage.style.setProperty("--c" + k.charAt(0), p[k] + "%");
      });
    }
    renderZoom();
    renderScale();
    if (state !== undefined)
      $("crop-state").textContent =
        "State: " +
        state +
        (state === "failed"
          ? " (the SoC refused this window)"
          : state === "waiting"
            ? " (applies when a stream that can show this window is running)"
            : state === "rejected"
              ? " (smaller than " +
                fmin[0] +
                "×" +
                fmin[1] +
                ", outside the sensor, or no stream can show it)"
              : "");
    Array.prototype.forEach.call(
      document.querySelectorAll('[data-page-pane="crop"] input:not(.rc-up)'),
      function (e) {
        e.disabled = dis;
      },
    );
    if (dis && crop.en && cropTier !== "unsupported")
      $("crop-en").disabled = false;
  }

  // value + Crop / Crop + zoom; the track turns amber above the native threshold
  function renderZoom() {
    var out = $("crop-zoom-v"),
      sizes = zoomedSizes(),
      cv = sw && cropValid(),
      ups = [];
    var zn = cropNative(sw, sh, sizes, zmax),
      f = zmax > 1 ? Math.min(1, (zn - 1) / (zmax - 1)) : 1;
    zs.style.setProperty("--nat", String(f));
    zs.style.setProperty("--tk", f < 0.999 ? "#fff" : "transparent");
    if (cv)
      vids.forEach(function (v, i) {
        if (!v || !v.en || !showsCrop(i)) return;
        var k = cropScale(crop, v.w, v.h);
        if (k > 1.005)
          ups.push(
            "upscaled " + Math.round(k * 100) / 100 + "× on stream " + i,
          );
      });
    out.textContent =
      (cv ? zoomFromCrop(toV(crop), vw(), vh(), zmax).z : +zs.value).toFixed(
        2,
      ) +
      "× " +
      (ups.length ? "Crop + zoom, " + ups.join(", ") : "Crop");
    out.classList.toggle("text-warning", ups.length > 0);
    $("crop-zoom-h").textContent =
      !sw || zmax <= 1.005 || !sizes.length
        ? ""
        : zmax - zn < 0.005
          ? upPct === 0
            ? "Crop only (this camera does not upscale)"
            : "Crop only (no upscaling at these stream sizes)"
          : "1–" +
            zn.toFixed(2) +
            "×: crop at full resolution. Above the mark, up to " +
            zmax.toFixed(2) +
            "×: crop + zoom (upscaled, softer).";
  }

  function renderScale() {
    var el = $("crop-scale"),
      soft = false;
    el.innerHTML = "";
    if (!sw || !cropValid()) return;
    vids.forEach(function (v, i) {
      if (!v || !v.en) return;
      var d = document.createElement("div"),
        t = "Stream " + i + " " + v.w + "×" + v.h + ": ";
      if (!showsCrop(i)) t += "not zoomed (shows the full frame)";
      else {
        var f = cropScale(crop, v.w, v.h);
        t +=
          "window " +
          crop.w +
          "×" +
          crop.h +
          " → " +
          (f > 1.005
            ? "upscaled " + Math.round(f * 100) / 100 + "×"
            : "native");
        if (f > 1.005) {
          soft = true;
          d.className = "text-warning";
        }
      }
      d.textContent = t;
      el.appendChild(d);
    });
    if (!el.firstChild) return;
    if (!crop.en)
      el.insertAdjacentHTML("afterbegin", "<div>With crop enabled:</div>");
    if (soft)
      el.insertAdjacentHTML(
        "beforeend",
        '<div class="text-warning">Upscaled pictures get soft. A lower stream resolution lets you crop tighter onto an object without upscaling.</div>',
      );
  }

  // T23 (caps.fcrop.live 0) applies the window only at start: one POST on release, no live drag stream
  function sendCrop(final) {
    if (crop.en && cropValid() && upAuto()) {
      var p = cropNeedUp(crop, upOut(), upMax);
      if (p !== upWant) {
        upWant = p;
        $("crop-up-v").value = String(p);
        $("crop-up-o").textContent = upText(p);
      }
    }
    renderCrop();
    if (!cropLive && !final) return;
    sentAt = Date.now();
    // every merged setDebounced() call resolves; only the newest re-reads the state
    var n = ++cropSeq,
      body = {
        image: {
          fcrop_enable: crop.en ? 1 : 0,
          fcrop_x: crop.x,
          fcrop_y: crop.y,
          fcrop_w: crop.w,
          fcrop_h: crop.h,
        },
      };
    // timps writes fcrop_upscale_pct to the driver before it applies the window of the same request
    if (upAuto() && upWant !== upPct) body.image.fcrop_upscale_pct = upWant;
    (cropLive ? api.setDebounced(body, 400) : api.set(body))
      .then(function () {
        return n === cropSeq && cropLive ? api.get() : null;
      })
      .then(
        function (j) {
          if (n !== cropSeq) return;
          if (!j) {
            renderCrop("saved, applies after restart");
            return;
          }
          var fc = (j.caps && j.caps.fcrop) || {};
          if (fc.upscale_pct !== undefined && +fc.upscale_pct !== upPct)
            limits(fc, true);
          takeFc(fc);
          renderCrop(fc.state || "");
          watchWaiting(fc.state);
        },
        function (e) {
          if (n === cropSeq)
            toast("danger", "Crop update failed: " + (e.message || e));
        },
      );
  }

  // "waiting" turns "on" when a stream starts, without a config event: re-read a few times
  function watchWaiting(state) {
    clearTimeout(waitPoll);
    waitPoll = null;
    if (state !== "waiting") return;
    var left = 10;
    (function poll() {
      waitPoll = setTimeout(function () {
        if (dragging || document.hidden) {
          if (--left > 0) poll();
          return;
        }
        api.get().then(
          function (j) {
            var fc = (j.caps && j.caps.fcrop) || {};
            if (fc.state !== "waiting") {
              takeFc(fc);
              renderCrop(fc.state || "");
              waitPoll = null;
            } else if (--left > 0) poll();
          },
          function () {
            if (--left > 0) poll();
          },
        );
      }, 3000);
    })();
  }

  /* full-sensor frame: grabbed while crop is off, kept per camera + sensor in localStorage */
  function frameKey() {
    return (
      "timps-crop-full:" +
      location.host +
      ":" +
      sw +
      "x" +
      sh +
      (rv ? ":r" + rv : "")
    );
  }
  function fit(c) {
    var w = Math.min(640, vw()),
      h = Math.round((w * vh()) / vw());
    if (c.width !== w || c.height !== h) {
      c.width = w;
      c.height = h;
    }
    return c;
  }
  function paint(src) {
    fit(ed).getContext("2d").drawImage(src, 0, 0, ed.width, ed.height);
    shot = true;
  }
  // the preview <img> is cross-origin (timps port) and taints a canvas: then a CORS still is stored instead
  function store(src) {
    try {
      var c = fit(document.createElement("canvas"));
      c.getContext("2d").drawImage(src, 0, 0, c.width, c.height);
      localStorage.setItem(frameKey(), c.toDataURL("image/jpeg", 0.7));
      return true;
    } catch (e) {
      return false;
    }
  }
  function loadCache() {
    if (shot || !sw) return;
    try {
      var d = localStorage.getItem(frameKey()),
        i = new Image();
      if (!d) return;
      i.onload = function () {
        if (!shot) {
          paint(i);
          renderCrop();
        }
      };
      i.src = d;
    } catch (e) {}
  }
  function grabStill() {
    if (typeof timpsMediaUrl !== "function")
      return Promise.reject(new Error("no media url"));
    return fetch(timpsMediaUrl("still", S) + "&_=" + Date.now(), {
      cache: "no-store",
    })
      .then(function (r) {
        if (!r.ok) throw new Error("HTTP " + r.status);
        return r.blob();
      })
      .then(function (b) {
        return new Promise(function (res, rej) {
          var i = new Image(),
            u = URL.createObjectURL(b);
          i.onload = function () {
            URL.revokeObjectURL(u);
            res(i);
          };
          i.onerror = function () {
            URL.revokeObjectURL(u);
            rej(new Error("bad still"));
          };
          i.src = u;
        });
      });
  }
  function fresh() {
    return !cropOn && Date.now() - sentAt >= 3000;
  }
  function persist() {
    savedAt = Date.now();
    if (!store(img))
      grabStill().then(
        function (i) {
          if (fresh()) store(i);
        },
        function () {},
      );
  }
  // skipped right after a POST: the stream may already be cropped
  function grab() {
    if (
      !fresh() ||
      !sw ||
      document.hidden ||
      !inCrop() ||
      !img.naturalWidth ||
      /nostream\.svg$/.test(img.src)
    )
      return;
    try {
      paint(img);
    } catch (e) {
      return;
    }
    if (Date.now() - savedAt > 10000) persist();
  }
  setInterval(grab, 1500);

  $("crop-en").addEventListener("change", function () {
    crop.en = this.checked ? 1 : 0;
    if (crop.en && !cropValid()) cropFromSliders();
    sendCrop(true);
  });
  function upText(p) {
    return (1 + p / 100).toFixed(1) + "×";
  }
  function renderUp() {
    var w = $("crop-up-w"),
      t = $("crop-up"),
      r = $("crop-up-v"),
      max = upMax;
    if (!w) return;
    w.hidden = max < 0 || cropTier === "unsupported";
    if (w.hidden) return;
    t.disabled = max <= 0;
    t.checked = upPct > 0;
    r.max = String(Math.max(10, max));
    if (upWant > 0) r.value = String(upWant);
    $("crop-up-r").hidden = !t.checked || max <= 0;
    $("crop-up-o").textContent = upText(+r.value);
    $("crop-up-h").textContent =
      max <= 0
        ? "Upscaling is not released for this camera yet."
        : !t.checked
          ? ""
          : cropLive
            ? "Upscaled pictures get soft. This follows the frame: up when it gets smaller, down when it gets larger."
            : "Upscaled pictures get soft; the zoom slider reaches further.";
  }
  function upAuto() {
    var t = $("crop-up");
    return (
      !!t &&
      t.checked &&
      cropLive &&
      upOk &&
      upPct > 0 &&
      upMax > 0 &&
      cropTier !== "unsupported"
    );
  }
  function upOut() {
    var o = [0, 0];
    vids.forEach(function (v) {
      if (v && v.en) {
        o[0] = Math.max(o[0], v.w);
        o[1] = Math.max(o[1], v.h);
      }
    });
    return o;
  }
  // keep: an fcrop_upscale_pct not yet confirmed stays
  function limits(fc, keep) {
    var mn = fc.min_win;
    fmin =
      Array.isArray(mn) && mn[0] > 0 && mn[1] > 0
        ? [Math.max(FMIN, +mn[0]), Math.max(FMIN, +mn[1])]
        : [FMIN, FMIN];
    zoomCap = +fc.zoom_max > 0 ? +fc.zoom_max : 8;
    upPct = fc.upscale_pct === undefined ? -1 : +fc.upscale_pct;
    upMax = fc.upscale_max === undefined ? -1 : +fc.upscale_max;
    upWant = keep && upWant > 0 ? upWant : upPct;
    var m = cropMinAt(upOut(), upPct);
    upOk = !!(sw && sh) && m[0] === fmin[0] && m[1] === fmin[1];
    renderUp();
    emin = sw && sh ? cropEffMin(sw, sh, fmin, zoomCap) : fmin;
    if (upAuto()) {
      var u = cropUpMin(upOut(), upPct, upMax, fmin);
      emin = [Math.min(emin[0], u[0]), Math.min(emin[1], u[1])];
    }
    zmax = sw && sh ? cropZoomMax(sw, sh, emin) : 1;
    zs.max = String(zmax);
  }
  function sendUp(p) {
    api.set({ image: { fcrop_upscale_pct: p } }).then(load, function (e) {
      toast("danger", "Upscaling update failed: " + (e.message || e));
    });
  }
  if ($("crop-up")) {
    $("crop-up").addEventListener("change", function () {
      sendUp(this.checked ? +$("crop-up-v").value : 0);
    });
    $("crop-up-v").addEventListener("input", function () {
      $("crop-up-o").textContent = upText(+this.value);
    });
    $("crop-up-v").addEventListener("change", function () {
      sendUp(+this.value);
    });
  }

  ["crop-zoom", "crop-px", "crop-py"].forEach(function (id) {
    $(id).addEventListener("input", function () {
      cropFromSliders();
      crop.en = 1;
      sendCrop(false);
    });
    $(id).addEventListener("change", function () {
      if (!cropLive) sendCrop(true);
    });
  });
  ["x", "y", "w", "h"].forEach(function (k) {
    $("crop-" + k).addEventListener("change", function () {
      var v = parseInt(this.value, 10);
      if (isNaN(v) || !sw) return;
      var c = { x: crop.x, y: crop.y, w: crop.w || sw, h: crop.h || sh };
      c[k] = v;
      setCrop(cropFit(c, sw, sh, emin));
      slidersFromCrop();
      sendCrop(true);
    });
  });

  /* ---------------- load / sync ---------------- */

  function hideTab(name, off) {
    var t = document.querySelector('[data-page-tab="' + name + '"]');
    if (!t) return;
    (t.closest("li") || t).hidden = off;
    if (off && document.body.getAttribute("data-pane") === name) {
      var first = document.querySelector(
        '[data-page-tab]:not([data-page-tab="' + name + '"])',
      );
      if (first) first.click();
    }
  }

  function load() {
    if (!api) return;
    api
      .get()
      .then(function (j) {
        var c = j.caps || {},
          rc = c.roi || {},
          fc = c.fcrop || {};
        roiTier = rc.tier || "unsupported";
        roiState = (rc.streams && rc.streams[S]) || "ok";
        if (rc.regions > 0) maxRoi = Math.min(rc.regions, 8);
        qpDelta = pair(rc.qp_delta, [-25, 25]);
        qpAbs = pair(rc.qp_abs, [0, 51]);
        qpEff = pair(rc.qp_delta_eff, null);
        $("roi-max").textContent = String(maxRoi);
        var v = (j.video && (j.video[S] || j.video[String(S)])) || {},
          f = window.timpsUi.frame(v);
        if (f.w > 0 && f.h > 0) {
          W = f.w;
          H = f.h;
        }
        var orv = rv;
        rv =
          f.path === "off"
            ? 0
            : cropRotView(
                window.thinginoUIConfig &&
                  window.thinginoUIConfig.device &&
                  window.thinginoUIConfig.device.soc,
                f.rot,
                f.path,
              );
        if (rv !== orv) {
          shot = false;
          ed.width = 0;
        }
        var st =
          roiState === "h265"
            ? "This stream is H.265: ROI regions are ignored."
            : roiState === "rotated"
              ? "This stream is rotated: the encoder ignores ROI regions, so they cannot be edited here."
              : roiState === "fixqp"
                ? "This stream uses FixQP: the encoder on this camera ignores ROI regions. Switch the rate control to CBR or VBR to use them."
                : "";
        note($("roi-note"), roiTier === "effective" ? "" : roiTier, st);
        var src = (j.roi && (j.roi[S] || j.roi[String(S)])) || {};
        regions = [];
        shown = {};
        for (var n = 0; n < maxRoi; n++) {
          var r = src[n] || src[String(n)] || {};
          regions.push({
            enabled: +r.enabled || 0,
            x: +r.x || 0,
            y: +r.y || 0,
            w: +r.w || 0,
            h: +r.h || 0,
            qp: r.qp === undefined ? -5 : +r.qp,
            qp_mode: r.qp_mode === undefined ? 1 : +r.qp_mode,
          });
          if (regions[n].enabled || (regions[n].w > 0 && regions[n].h > 0))
            shown[n] = true;
        }
        if (!shown[sel]) sel = -1;
        renderList();
        renderBoxes();

        cropTier = fc.tier || "unsupported";
        hideTab("roi", roiTier === "unsupported");
        hideTab("crop", cropTier === "unsupported");
        sw = (fc.sensor && fc.sensor[0]) || 0;
        sh = (fc.sensor && fc.sensor[1]) || 0;
        cropLive = fc.live === undefined ? 1 : +fc.live;
        vids = [];
        for (var i = 0; i < 4; i++) {
          var vi = j.video && (j.video[i] || j.video[String(i)]);
          if (vi && vi.width > 0 && vi.height > 0)
            vids[i] = {
              en: vi.enabled === undefined ? 1 : +vi.enabled,
              w: +vi.width,
              h: +vi.height,
            };
        }
        limits(fc, false);
        var im = j.image || {};
        crop = {
          en: +im.fcrop_enable || 0,
          x: +im.fcrop_x || 0,
          y: +im.fcrop_y || 0,
          w: +im.fcrop_w || 0,
          h: +im.fcrop_h || 0,
        };
        takeFc(fc);
        $("crop-tier").textContent = cropTier;
        $("crop-live").textContent = cropLive ? "live" : "restart";
        $("crop-live").className = "tv-badge " + (cropLive ? "live" : "rst");
        var zl = [],
          zn = Array.isArray(fc.zoomable) ? fc.zoomable : null;
        if (zn)
          zn.forEach(function (z, i) {
            if (z) zl.push(i ? "substream" : "main stream");
          });
        var zt =
          !zn || zl.length === zn.length
            ? ""
            : !zl.length
              ? "No stream can show a crop window here."
              : "Only the " +
                zl.join(" and ") +
                " shows the crop; the others keep the full picture.";
        if (sw && zmax <= 1.005)
          zt =
            (zt ? zt + " " : "") +
            "Zoom is not possible with the current stream sizes" +
            (upPct === 0 ? " (this camera does not upscale)" : "") +
            ". Set the main stream below " +
            sw +
            "×" +
            sh +
            " on the Video page to crop.";
        var rl = [];
        if (Array.isArray(fc.restart))
          fc.restart.forEach(function (r, i) {
            if (r) rl.push(i ? "substream" : "main stream");
          });
        var rt = rl.length
          ? "The " +
            rl.join(" and ") +
            " takes the new window only after restarting timps."
          : "";
        note(
          $("crop-note"),
          cropTier === "effective" ? "" : cropTier,
          [
            fc.api === "autozoom" && cropTier !== "unsupported"
              ? "Crop runs through the ISP AutoZoom on this camera."
              : "",
            cropTier !== "unsupported" && !cropLive
              ? "Applies after restarting timps."
              : "",
            rt,
            zt,
          ]
            .filter(Boolean)
            .join(" "),
        );
        slidersFromCrop();
        if (!cropValid() && sw) cropFromSliders();
        renderCrop(fc.state);
        watchWaiting(fc.state);
        loadCache();
      })
      .catch(function () {
        note($("roi-note"), "unsupported", "The streamer is not reachable.");
        note($("crop-note"), "unsupported", "The streamer is not reachable.");
      });
  }

  var reload = null;
  if (api)
    api.events("config", function (t, d) {
      if (
        !d ||
        dragging ||
        !(d.resync || /^(roi\d|image\.fcrop_)/.test(d.key || ""))
      )
        return;
      var ae = document.activeElement;
      if (ae && ae.id && /^(roi|crop)-/.test(ae.id)) return;
      clearTimeout(reload);
      reload = setTimeout(load, 500);
    });
  document.addEventListener("timps-stream", function (e) {
    S = e.detail;
    sel = -1;
    load();
  });
  function relayout() {
    if (!dragging) {
      renderBoxes();
      renderCrop();
    }
  }
  img.addEventListener("load", relayout);
  window.addEventListener("resize", relayout);
  // #preview changes size in the crop tab: let every tab re-place its boxes
  new MutationObserver(function () {
    grab();
    window.dispatchEvent(new Event("resize"));
  }).observe(document.body, {
    attributes: true,
    attributeFilter: ["data-pane"],
  });
  if (document.readyState === "loading")
    document.addEventListener("DOMContentLoaded", load, { once: true });
  else load();
})();
