(function () {
  "use strict";

  const KN_TO_KMH = 1.852;
  const KN_TO_MPH = 1.15078;
  const IMPACT_SCALE_G = 2; // full bar
  let speedUnit = "kmh";
  let lastStatus = null;

  const SNR_FULL = 50; // dB-Hz at the top of the chart
  const SYS_COLOR = {
    GPS: "#0d6efd",
    GLONASS: "#dc3545",
    Galileo: "#198754",
    BeiDou: "#fd7e14",
    QZSS: "#8e5bd8",
    "?": "#8a929a",
  };

  const el = (id) => document.getElementById(id);
  const set = (id, text) => {
    const e = el(id);
    if (e) e.textContent = text;
  };

  function badge(state) {
    const b = el("gpsState");
    const map = {
      fix: ["text-bg-success", "Fix"],
      nofix: ["text-bg-warning", "No fix"],
      nogps: ["text-bg-secondary", "No GPS"],
    };
    const [cls, text] = map[state];
    b.className = "badge " + cls;
    b.textContent = text;
  }

  function coord(v, pos, neg) {
    return Math.abs(v).toFixed(5) + "° " + (v >= 0 ? pos : neg);
  }

  function make(tag, cls, text) {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }

  function renderSky(s) {
    const card = el("satCard");
    // Older rtd has no sky: no card
    card.classList.toggle("d-none", !Array.isArray(s.sky));
    if (!Array.isArray(s.sky)) return;

    const sky = s.sky;
    const used = sky.filter((x) => x.used).length;
    let line = sky.length + " in view, " + used + " used";
    if (s.fix_type > 1) line += " · " + s.fix_type + "D fix";
    if (s.pdop > 0) line += " · PDOP " + Number(s.pdop).toFixed(1);
    set("satCount", line);

    const empty = sky.length === 0;
    el("satChartWrap").classList.toggle("d-none", empty);
    el("satLegend").classList.toggle("d-none", empty);
    el("satNone").classList.toggle("d-none", !empty);

    const cols = sky.map((x) => {
      const col = make("div", "sat-col");
      col.style.setProperty("--c", SYS_COLOR[x.sys] || SYS_COLOR["?"]);
      const parts = [x.sys + " " + x.prn];
      if (x.snr != null) parts.push(x.snr + " dB-Hz");
      else parts.push("not tracked");
      if (x.el != null) parts.push("el " + x.el + "°");
      if (x.az != null) parts.push("az " + x.az + "°");
      parts.push(x.used ? "used in fix" : "not in fix");
      col.title = parts.join(", ");

      const bars = make("div", "sat-bars");
      const fill = make("div", "sat-fill" + (x.used ? " used" : ""));
      if (x.snr == null) {
        fill.className = "sat-fill none";
      } else {
        const pct = Math.max(0, Math.min(100, (x.snr / SNR_FULL) * 100));
        fill.style.height = pct + "%";
        const v = make("div", "sat-snr", x.snr);
        v.style.bottom = "calc(" + pct + "% + 1px)";
        bars.appendChild(v);
      }
      bars.appendChild(fill);
      col.appendChild(bars);
      col.appendChild(make("div", "sat-prn", x.prn));
      return col;
    });
    el("satPlot").replaceChildren(make("div", "sat-grid"), ...cols);
    const grid = el("satPlot").firstChild;
    [0, 50, 100].forEach((p) => {
      const i = make("i");
      i.style.bottom = p + "%";
      grid.appendChild(i);
    });

    const seen = [];
    sky.forEach((x) => {
      if (!seen.includes(x.sys)) seen.push(x.sys);
    });
    el("satSystems").replaceChildren(
      ...seen.map((name) => {
        const item = make("span");
        item.style.setProperty("--c", SYS_COLOR[name] || SYS_COLOR["?"]);
        item.append(make("span", "sat-swatch used"), " " + name);
        return item;
      })
    );
  }

  function render(s) {
    el("gpsUnavailable").classList.add("d-none");
    badge(!s.gps ? "nogps" : s.fix ? "fix" : "nofix");
    el("gpsEvent").classList.toggle("d-none", !s.event);

    set("gpsSats", s.gps ? s.sats : "–");
    set("gpsHdop", s.fix ? Number(s.hdop).toFixed(1) : "–");
    if (s.fix) {
      const mph = speedUnit === "mph";
      const v = s.speed_kn * (mph ? KN_TO_MPH : KN_TO_KMH);
      set("gpsSpeed", Math.round(v) + (mph ? " mph" : " km/h"));
      set("gpsCourse", Math.round(s.course) + "°");
      set("gpsLat", coord(s.lat, "N", "S"));
      set("gpsLon", coord(s.lon, "E", "W"));
      set("gpsAlt", Math.round(s.alt) + " m");
      const map = el("gpsMap");
      map.href =
        "https://www.openstreetmap.org/?mlat=" + s.lat + "&mlon=" + s.lon + "#map=16/" + s.lat + "/" + s.lon;
      map.classList.remove("d-none");
      el("gpsMapNone").classList.add("d-none");
    } else {
      ["gpsSpeed", "gpsCourse", "gpsLat", "gpsLon", "gpsAlt"].forEach((id) => set(id, "–"));
      el("gpsMap").classList.add("d-none");
      el("gpsMapNone").classList.remove("d-none");
    }

    const now = Date.now() / 1000;
    set("gpsClock", new Date(now * 1000).toISOString().replace("T", " ").slice(0, 19));
    if (s.utc > 0) {
      set("gpsUtc", new Date(s.utc * 1000).toISOString().replace("T", " ").slice(0, 19));
      const diff = Math.round(now - s.utc);
      set("gpsClockDiff", Math.abs(diff) <= 2 ? "in step" : (diff > 0 ? "+" : "") + diff + " s");
    } else {
      set("gpsUtc", "–");
      set("gpsClockDiff", "");
    }

    renderSky(s);

    const hasAccel = Array.isArray(s.accel);
    el("gsensorAxes").classList.toggle("d-none", !hasAccel);
    el("gDevBar").parentElement.classList.toggle("d-none", !hasAccel);
    el("gsensorNone").classList.toggle("d-none", hasAccel);
    if (hasAccel) {
      set("gX", s.accel[0].toFixed(2));
      set("gY", s.accel[1].toFixed(2));
      set("gZ", s.accel[2].toFixed(2));
      set("gDev", Number(s.accel_dev).toFixed(2));
      const bar = el("gDevBar");
      const pct = Math.min(100, (s.accel_dev / IMPACT_SCALE_G) * 100);
      bar.style.width = pct + "%";
      bar.className = "progress-bar " + (s.event ? "bg-danger" : pct > 50 ? "bg-warning" : "bg-success");
    }
  }

  // One small CGI straight to rtd, never overlapping: the agent chain
  // forks about 20 processes per request.
  const POLL_MS = 2000;

  async function poll() {
    try {
      const r = await fetch("/x/json-telematics.cgi", { cache: "no-store" });
      const s = r.ok ? await r.json() : null;
      if (s && s.status === "ok") {
        lastStatus = s;
        render(s);
      }
      else throw new Error("no status");
    } catch (err) {
      el("gpsUnavailable").classList.remove("d-none");
      badge("nogps");
    }
  }

  async function loop() {
    if (!document.hidden) await poll();
    setTimeout(loop, POLL_MS);
  }

  function start() {
    loop();
    // The unit setting takes the agent a second or more; the GPS figures
    // don't wait for it (km/h until it answers)
    const helper = window.thinginoStreamer;
    if (helper && helper.agentRequest) {
      helper
        .agentRequest("/api/v1/settings/telematics/speed-unit", { cache: "no-store" })
        .then((leaf) => {
          if (leaf && leaf.speed_unit) speedUnit = leaf.speed_unit;
          if (lastStatus) render(lastStatus);
        })
        .catch(() => {});
    }
  }

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start);
  else start();
})();
