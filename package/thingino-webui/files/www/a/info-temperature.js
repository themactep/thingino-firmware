(function () {
  "use strict";

  const endpoint = "/x/json-temperature.cgi";
  const period = 5000;
  const span = 10 * 60 * 1000;
  const alertBox = $("#temp-warning");
  const errorBox = $("#temp-error");
  const list = $("#temp-sensors");
  const input = $("#temp-limit");
  const history = new Map();
  const cards = new Map();
  let limit = null;
  let timer = null;
  let stopped = false;

  const degrees = (milli) =>
    milli === null ? "n/a" : (milli / 1000).toFixed(1) + " °C";

  function show(el, text) {
    el.textContent = text;
    el.classList.toggle("d-none", !text);
  }

  function node(tag, className, text) {
    const el = document.createElement(tag);
    if (className) el.className = className;
    if (text !== undefined) el.textContent = text;
    return el;
  }

  function svg(tag, attrs, text) {
    const el = document.createElementNS("http://www.w3.org/2000/svg", tag);
    for (const key in attrs) el.setAttribute(key, attrs[key]);
    if (text !== undefined) el.textContent = text;
    return el;
  }

  function createCard(sensor) {
    const root = node("div", "mb-4");
    const head = node(
      "div",
      "d-flex justify-content-between align-items-baseline flex-wrap gap-2",
    );
    const name = node("h6", "mb-0 text-break", sensor.name);
    const value = node("span", "fs-3 fw-semibold");
    head.append(name, value);
    const graph = svg("svg", {
      width: "100%",
      height: 160,
      role: "img",
      "aria-label": "Temperature of " + sensor.name + ", last 10 minutes",
    });
    graph.style.display = "block";
    graph.style.touchAction = "pan-y";
    const readout = node("div", "small text-secondary");
    const trips = node("div", "d-flex flex-wrap gap-2 mt-1");
    root.append(head, graph, readout, trips);
    list.appendChild(root);
    const card = { value, graph, readout, trips, pointer: null };
    graph.addEventListener("pointermove", (ev) => {
      card.pointer = ev.clientX - graph.getBoundingClientRect().left;
      draw(card);
    });
    graph.addEventListener("pointerleave", () => {
      card.pointer = null;
      draw(card);
    });
    return card;
  }

  // One line over the last ten minutes, with the limits that are in range.
  function draw(card) {
    const { graph, samples, marks } = card;
    const width = graph.clientWidth || 600;
    const left = 44;
    const right = width - 8;
    const top = 8;
    const bottom = 140;
    graph.textContent = "";
    card.readout.textContent = " ";
    const values = samples.filter((s) => s.v !== null).map((s) => s.v / 1000);
    if (!values.length) {
      graph.appendChild(
        svg(
          "text",
          {
            x: width / 2,
            y: 76,
            "text-anchor": "middle",
            fill: "currentColor",
          },
          "No reading",
        ),
      );
      return;
    }
    let low = Math.min(...values);
    let high = Math.max(...values);
    // a limit close to the readings widens the scale to show it
    marks.forEach((m) => {
      if (m.at > high && m.at - high <= 15) high = m.at;
    });
    const pad = Math.max(1, (10 - (high - low)) / 2);
    low = Math.floor((low - pad) / 5) * 5;
    high = Math.ceil((high + pad) / 5) * 5;
    const now = samples[samples.length - 1].t;
    const x = (t) => right - ((now - t) / span) * (right - left);
    const y = (v) => bottom - ((v - low) / (high - low)) * (bottom - top);
    const label = (attrs, text) =>
      graph.appendChild(
        svg(
          "text",
          Object.assign(
            { fill: "var(--bs-secondary-color)", "font-size": 11 },
            attrs,
          ),
          text,
        ),
      );
    const line = (y1, stroke, dash) =>
      graph.appendChild(
        svg("line", {
          x1: left,
          x2: right,
          y1,
          y2: y1,
          stroke,
          "stroke-dasharray": dash || "none",
        }),
      );

    [low, (low + high) / 2, high].forEach((v) => {
      line(y(v), "var(--bs-border-color)");
      label({ x: left - 6, y: y(v) + 4, "text-anchor": "end" }, v + "°");
    });
    label({ x: left, y: 156 }, "10 min ago");
    label({ x: right, y: 156, "text-anchor": "end" }, "now");
    marks.forEach((m) => {
      if (m.at < low || m.at > high) return;
      line(y(m.at), m.color, "6 4");
      label({ x: right, y: y(m.at) - 3, "text-anchor": "end" }, m.text);
    });

    let path = "";
    let pen = false;
    samples.forEach((s, i) => {
      // no line across a failed reading or a pause
      if (s.v === null || (i && s.t - samples[i - 1].t > 3 * period)) {
        pen = false;
      }
      if (s.v === null) return;
      path +=
        (pen ? "L" : "M") + x(s.t).toFixed(1) + " " + y(s.v / 1000).toFixed(1);
      pen = true;
    });
    graph.appendChild(
      svg("path", {
        d: path,
        fill: "none",
        stroke: "var(--bs-primary)",
        "stroke-width": 2,
        "stroke-linejoin": "round",
        "stroke-linecap": "round",
      }),
    );

    let mark = null;
    samples.forEach((s) => {
      if (s.v === null) return;
      if (
        card.pointer !== null &&
        mark &&
        Math.abs(x(s.t) - card.pointer) >= Math.abs(x(mark.t) - card.pointer)
      ) {
        return;
      }
      mark = s;
    });
    graph.appendChild(
      svg("circle", {
        cx: x(mark.t),
        cy: y(mark.v / 1000),
        r: 4,
        fill: "var(--bs-primary)",
        stroke: "var(--bs-body-bg)",
        "stroke-width": 2,
      }),
    );
    if (card.pointer !== null) {
      card.readout.textContent =
        degrees(mark.v) + " at " + new Date(mark.t).toLocaleTimeString();
    }
  }

  function update(sensors) {
    const now = Date.now();
    const over = [];
    sensors.forEach((sensor) => {
      let card = cards.get(sensor.id);
      if (!card) {
        card = createCard(sensor);
        cards.set(sensor.id, card);
        history.set(sensor.id, []);
      }
      const samples = history.get(sensor.id);
      samples.push({ t: now, v: sensor.temp });
      while (now - samples[0].t > span) samples.shift();
      card.samples = samples;
      card.value.textContent = degrees(sensor.temp);
      card.marks = sensor.trips
        .filter((trip) => trip.temp !== null)
        .map((trip) => ({
          at: trip.temp / 1000,
          text: trip.type,
          color: "var(--bs-danger)",
        }));
      if (limit > 0) {
        card.marks.push({
          at: limit,
          text: "your limit",
          color: "var(--bs-warning-text-emphasis)",
        });
        if (sensor.temp !== null && sensor.temp >= limit * 1000) {
          over.push(sensor.name + " is " + degrees(sensor.temp));
        }
      }
      card.value.classList.toggle(
        "text-warning-emphasis",
        limit > 0 && sensor.temp !== null && sensor.temp >= limit * 1000,
      );
      card.trips.textContent = "";
      sensor.trips.forEach((trip) => {
        const reached =
          trip.temp !== null &&
          sensor.temp !== null &&
          sensor.temp >= trip.temp;
        card.trips.appendChild(
          node(
            "span",
            "badge " + (reached ? "text-bg-danger" : "text-bg-secondary"),
            trip.type + " " + degrees(trip.temp),
          ),
        );
      });
      draw(card);
    });
    show(
      alertBox,
      over.length ? over.join(", ") + ". Your limit is " + limit + " °C." : "",
    );
  }

  async function poll() {
    // a hidden tab costs the camera nothing
    if (!document.hidden) {
      try {
        const response = await fetch(
          endpoint + (limit === null ? "?limit" : ""),
          { headers: { Accept: "application/json" } },
        );
        if (!response.ok) throw new Error("HTTP " + response.status);
        const data = await response.json();
        if (stopped) return;
        $("#temp-spinner").classList.add("d-none");
        show(errorBox, "");
        if (limit === null) {
          limit = data.warn || 0;
          input.value = limit || "";
        }
        if (!data.sensors.length) {
          $("#temp-none").classList.remove("d-none");
          return;
        }
        $("#temp-form").classList.remove("d-none");
        update(data.sensors);
      } catch (err) {
        if (stopped) return;
        $("#temp-spinner").classList.add("d-none");
        show(errorBox, "Unable to read the temperature: " + err.message);
      }
    }
    timer = setTimeout(poll, period);
  }

  $("#temp-form").addEventListener("submit", async (ev) => {
    ev.preventDefault();
    const value = Math.round(Number(input.value) || 0);
    try {
      const response = await fetch(endpoint, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: "warn=" + value,
      });
      const result = await response.json();
      if (!response.ok)
        throw new Error(result.error || "HTTP " + response.status);
      limit = value;
      input.value = value || "";
      showAlert(
        "success",
        value ? "Warning limit saved." : "Warning turned off.",
      );
    } catch (err) {
      showAlert("danger", "Failed to save the limit: " + err.message);
    }
  });

  document.addEventListener(
    "thingino:page-leave",
    () => {
      stopped = true;
      clearTimeout(timer);
    },
    { once: true },
  );

  poll();
})();
