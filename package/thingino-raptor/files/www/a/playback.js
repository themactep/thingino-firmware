// A day of rmr's recordings along a timeline; see the package's PLAYBACK.md.
(function () {
  "use strict";

  if (!document.body || document.body.id !== "page-playback") return;

  const LIST = "/x/json-playback.cgi";
  const FILES = "/x/json-playback-file.cgi";
  const ZOOMS = [5, 15, 30, 60, 120]; // minutes across the timeline
  const AWAY = "The camera does not answer.";
  const JOIN = 1.5; // seconds between two files that play as one
  const LEAD = 3; // seconds shown before an event
  const RANK = { continuous: 0, motion: 1, detect: 2, alert: 3 };
  const NAMES = {
    continuous: "Continuous",
    motion: "Motion",
    detect: "Detect",
    alert: "Alert",
  };

  const el = (id) => document.getElementById(id);
  const timeline = el("pb-timeline");
  const listEl = el("pb-files");
  let [video, standby] = document.querySelectorAll("#pb-picture video");
  const scrubVideo = el("pb-scrub");
  let scrub = null; // keyframes of the day, shown while the timeline is dragged

  // Times are in seconds UTC.
  let day = null; // { name, from, to, now, days }
  let files = []; // every file of the day, by start
  let shown = []; // the ones the filters leave
  let events = [];
  let head = null; // the moment on screen, or wanted there
  let current = null; // the file in the player
  let target = null; // where in it to go once its length is known
  let coarse = false; // the place asked for is only as exact as a pixel
  let playing = false;
  let zoom = 60;
  let viewFrom = 0; // the timeline's left edge
  let dragging = false;
  let clock = null; // formats a moment in the camera's zone
  let frame = 0.04; // seconds, measured while playing
  let pending = null; // the list that is on its way
  let left = false; // the page is gone
  let feed = null; // the camera's word of what is new, while it comes
  let again = null; // the timer that asks for it once more
  let rollTo = ""; // the day that began while the last one's end plays
  let rolling = 0; // the timer that asks for it again
  let live = false; // the day shown was the camera's today
  let since = null; // when what is in view now came, for the camera
  let gone = null; // and when it left
  const picked = new Set();

  function toast(type, message) {
    if (typeof window.showAlert === "function") window.showAlert(type, message);
  }

  function warn(text) {
    el("pb-note").textContent = text || "";
    el("pb-note").hidden = !text;
  }

  // the day

  function pad(n) {
    return String(n).padStart(2, "0");
  }

  function hms(seconds) {
    const s = Math.max(0, Math.floor(seconds));
    return `${pad(Math.floor(s / 3600))}:${pad(Math.floor(s / 60) % 60)}:${pad(s % 60)}`;
  }

  // The camera's clock, not the browser's. A zone the browser does not know,
  // or that is not the one the day was cut by, leaves the time since midnight.
  function setClock(zone) {
    clock = (t) => hms(t - day.from);
    if (!zone) return;
    try {
      const format = new Intl.DateTimeFormat("en-GB", {
        timeZone: zone.replace(/ /g, "_"),
        hourCycle: "h23",
        hour: "2-digit",
        minute: "2-digit",
        second: "2-digit",
      });
      const at = (t) => format.format(t * 1000);
      const ends = [at(day.from), at(day.to)];
      // where the clock changes at midnight the day begins at 01:00
      if (
        ends.includes("00:00:00") &&
        ends.every((e) => e === "00:00:00" || e === "01:00:00")
      )
        clock = at;
    } catch (e) {
      // as above
    }
  }

  // The moment a file's name says, on a day whose clock may change
  function momentOf(path) {
    const m = path.match(/(\d\d)-(\d\d)-(\d\d)[^/]*$/);
    const want = Number(m[1]) * 3600 + Number(m[2]) * 60 + Number(m[3]);
    const t = day.from + want;
    const [h, min, s] = clock(t).split(":").map(Number);
    const off = want - (h * 3600 + min * 60 + s);
    // the hour less or more can put t on the other side of midnight
    return t + off - 86400 * Math.round(off / 86400);
  }

  function parse(text) {
    const lines = text.split("\n");
    if (lines.pop() !== "" || lines.pop() !== "end")
      throw new Error("The camera's answer was cut short.");
    return read(lines);
  }

  function read(lines) {
    const got = { closed: [], events: [], days: [], storage: true, zone: "" };
    const loose = [];
    lines.forEach((line) => {
      const f = line.split(" ");
      switch (f[0]) {
        case "day":
          Object.assign(got, { name: f[1], from: +f[2], to: +f[3] });
          break;
        case "now":
          got.now = +f[1];
          break;
        case "zone":
          got.zone = line.slice(5);
          break;
        case "storage":
          got.storage = f[1] === "ok";
          break;
        case "stalled":
        case "active":
        case "again":
          got[f[0]] = true;
          break;
        case "at":
          got.at = +f[1];
          break;
        case "today":
          got.today = f[1];
          break;
        case "days":
          got.days = f.slice(1).filter(Boolean);
          break;
        case "open":
        case "plain":
          loose.push({
            open: f[0] === "open",
            plain: f[0] === "plain",
            size: +f[1],
            path: f[2],
            written: +f[3] || 0,
          });
          break;
        default:
          if (/^\d+$/.test(f[2]) && f.length === 7)
            got.closed.push({
              start: f[0] / 1e6,
              len: f[1] / 1e6,
              size: +f[2],
              clip: f[3] === "clip",
              stream: f[4],
              tag: f[5] === "-" ? "" : f[5],
              path: f[6],
            });
          else if (/^-?\d+$/.test(f[4])) got.events.push(eventOf(f));
      }
    });
    got.loose = loose;
    return got;
  }

  function eventOf(f) {
    const extra = {};
    f.slice(5).forEach((pair) => {
      const eq = pair.indexOf("=");
      if (eq > 0) extra[pair.slice(0, eq)] = pair.slice(eq + 1);
    });
    const start = f[0] / 1e6;
    let name = extra.class || "";
    try {
      name = decodeURIComponent(name);
    } catch (e) {
      // as it is
    }
    return {
      kind: f[2],
      start,
      end: start + f[1] / 1e6,
      stream: f[3],
      value: +f[4],
      name,
      step: Number(extra.step) / 1000 || 0,
      levels: extra.s ? extra.s.split(",").map(Number) : [],
    };
  }

  // A file with no line in the catalog has no length: its last write ends it,
  // or the track's next file, or the clock the one being written.
  function placeLoose(got) {
    const streamOf = {};
    got.files.forEach((f) => {
      streamOf[f.tag] = f.stream;
    });
    got.loose.forEach((f) => {
      const tag = f.path.match(/_([\w-]+?)(\.\d)?\.mp4$/);
      f.tag = tag ? tag[1] : "";
      f.clip = f.path.startsWith("clips/");
      f.stream = streamOf[f.tag] || f.tag || "main";
      f.start = momentOf(f.path);
      f.loose = true;
      f.cut = f.open && got.stalled && f.written >= f.start;
      if (f.cut) f.open = false;
      got.files.push(f);
    });
    got.files.sort((a, b) => a.start - b.start);
    got.files.forEach((f, i) => {
      if (!f.loose) return;
      const next = got.files
        .slice(i + 1)
        .find((o) => o.tag === f.tag && o.clip === f.clip && o.start > f.start);
      // a few seconds before the next file are no gap; a clock that was set
      // since can put the last write anywhere
      const last =
        f.plain && f.written > f.start && f.written - f.start <= 3600
          ? f.written
          : 0;
      const end = f.cut
        ? Math.min(f.written, got.now)
        : f.open
          ? got.now
          : next && (!last || last + 3 >= next.start)
            ? next.start
            : last || f.start + 300;
      f.len = Math.max(1, Math.min(end - f.start, 3600));
    });
  }

  // main and sub are one sensor, s1_main and s1_sub the next
  function sensorOf(stream) {
    const m = /^(s\d+)_/.exec(stream);
    return m ? m[1] : "";
  }

  // What a file is comes from the events that overlap it
  function classify() {
    files.forEach((f) => {
      f.end = f.start + f.len;
      f.locked = f.path.startsWith("locked/");
      f.kind = f.clip ? "motion" : "continuous";
      f.has = new Set([f.kind]);
      f.names = new Set();
    });
    events.forEach((e) => {
      const sensor = sensorOf(e.stream);
      for (const f of files) {
        if (f.start >= e.end) break;
        if (f.end <= e.start || sensorOf(f.stream) !== sensor) continue;
        f.has.add(e.kind);
        if (e.name) f.names.add(e.name);
        if (RANK[e.kind] > RANK[f.kind]) f.kind = e.kind;
      }
    });
  }

  // The camera's list of a day, or throws what the page can say
  async function ask(name, asking) {
    const answer = (promise) =>
      window.Mp4Source.soon(promise).catch(() => {
        asking.abort();
        throw new Error(AWAY);
      });
    const response = await answer(
      fetch(LIST + (name ? "?day=" + name : ""), {
        cache: "no-store",
        signal: asking.signal,
      }),
    );
    // the script finds the files after it has sent the headers
    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let text = "";
    for (;;) {
      const { done, value } = await answer(reader.read());
      if (done) break;
      text += decoder.decode(value, { stream: true });
    }
    if (response.ok) return parse(text);
    let message = "Request failed with status " + response.status;
    try {
      message = JSON.parse(text).error.message;
    } catch (e) {
      // not ours
    }
    throw new Error(message);
  }

  // One list at a time: what a person asks for takes the place of the one on
  // its way; what the page wants by itself waits, and may be too late then.
  async function load(name, quiet) {
    while (quiet && pending) await pending.done;
    const wanted =
      !quiet || !day || name === day.name || (name && name === rollTo);
    if (left || !wanted) return false;
    if (pending) pending.asking.abort();
    const mine = { asking: new AbortController() };
    pending = mine;
    let got = null;
    let why = "";
    mine.done = ask(name, mine.asking).then(
      (list) => {
        got = list;
      },
      (err) => {
        why = err.message || "Could not read the recordings.";
      },
    );
    await mine.done;
    if (pending !== mine) return quiet ? load(name, quiet) : false;
    pending = null;
    if (got) take(got, quiet);
    else if (!quiet && day) {
      // the page stays on the day it has
      el("pb-day").value = day.name;
      toast("warning", why);
    } else if (!quiet) {
      listEl.textContent = "";
      warn(why);
    }
    return !!got;
  }

  function take(got, quiet) {
    const same = day && day.name === got.name;
    day = got;
    if (!same) {
      picked.clear();
      unload();
      if (scrub) scrub.close();
      scrub = new window.ScrubSource(scrubVideo, day.from);
      since = gone = null;
    }
    if (!same || !quiet) {
      rollTo = "";
      live = false;
    }
    setClock(got.zone);
    arrange();
    watch();
    if (got.now >= got.from && got.now < got.to) live = true;
    else if (live) dayOver(got.today);
    if (!same) {
      const first = shown[0];
      const last = shown[shown.length - 1];
      // today opens at its latest whole file, another day at its first
      const at =
        got.now < got.to ? shown.filter((f) => !f.open).pop() || last : first;
      if (at) seek(at.start, false);
      else {
        head = null;
        viewFrom = day.from;
        draw();
      }
    }
  }

  // Everything the page shows, from what is known of the day
  function arrange() {
    const got = Object.assign({}, day, {
      files: day.closed.slice(),
      loose: day.loose.map((f) => Object.assign({}, f)),
    });
    placeLoose(got);
    // the night's last file ends a few frames into the next day
    files = got.files.filter(
      (f) => f.start >= got.from || f.start + f.len > got.from + 1,
    );
    // an event has its line when it ends, so the lines are not in order
    events = got.events.sort((a, b) => a.start - b.start);
    classify();
    // the same file, with what is known of it now
    if (current)
      current = files.find((f) => f.path === current.path) || current;
    if (!trouble) noteStorage();
    fillControls();
    applyFilters();
  }

  let trouble = false; // the note is about the picture

  function noteStorage() {
    trouble = false;
    warn(
      !day.storage
        ? "No storage: the recordings' folder is not there."
        : day.stalled
          ? "Recording has stopped: the camera cannot write to its storage. Check the SD card."
          : "",
    );
  }

  function noteTrouble(text) {
    trouble = true;
    warn(text);
  }

  // as it happens

  function unwatch() {
    clearTimeout(again);
    if (feed) feed.close();
    feed = null;
  }

  // Today's recordings and events are sent as the camera notes them, from
  // where the day's list ended
  function watch() {
    unwatch();
    if (document.hidden || !day || day.at === undefined) return;
    if (day.now < day.from || day.now >= day.to) return;
    const mine = new EventSource(`${LIST}?day=${day.name}&watch=${day.at}`);
    let heard = false;
    mine.onmessage = (message) => {
      if (feed !== mine) return;
      heard = true;
      hear(read(message.data.split("\n")));
    };
    mine.onerror = () => {
      if (feed !== mine) return;
      unwatch();
      again = setTimeout(watch, heard ? 2000 : 15000);
    };
    feed = mine;
  }

  function hear(got) {
    if (got.again) {
      unwatch();
      load(day.name, true);
      return;
    }
    const known = new Set(day.events.map(eventKey));
    const fresh = got.events.filter((e) => !known.has(eventKey(e)));
    const closed = new Map(day.closed.map((f) => [f.path, f]));
    got.closed.forEach((f) => {
      closed.delete(moved(f.path));
      closed.set(f.path, f);
    });
    const open = new Set(got.loose.map((f) => f.path));
    // one that is no longer written has its line in a moment
    const loose = got.loose.concat(
      day.loose
        .filter((f) => !open.has(f.path))
        .map((f) => Object.assign(f, { open: false })),
    );
    const left = (f) => !closed.has(f.path) && !closed.has(moved(f.path));
    const still = (list) =>
      list
        .filter(left)
        .map((f) => f.path + f.open)
        .sort()
        .join();
    const change =
      fresh.length ||
      got.closed.length ||
      still(loose) !== day.openWas ||
      got.storage !== day.storage ||
      !!got.stalled !== !!day.stalled;
    Object.assign(day, {
      now: got.now,
      at: got.at,
      storage: got.storage,
      stalled: got.stalled,
      ahead: got.now - Date.now() / 1000,
      closed: [...closed.values()],
      events: day.events.concat(fresh),
      loose: loose.filter(left),
      openWas: still(loose),
    });
    if (got.active) {
      if (since === null || gone !== null) since = got.now;
      gone = null;
    } else if (since !== null && gone === null) gone = got.now;
    if (gone !== null && (fresh.length || got.now > gone + 15))
      since = gone = null;
    if (got.today > day.name) return newDay();
    if (change) arrange();
    else {
      files.forEach((f) => {
        const now = f.open && got.loose.find((o) => o.path === f.path);
        if (now) f.size = now.size;
      });
      grow();
    }
  }

  // Where a recording goes when it is locked, or its lock is taken off
  function moved(path) {
    return path.startsWith("locked/") ? path.slice(7) : "locked/" + path;
  }

  function eventKey(e) {
    return [e.start, e.end, e.kind, e.stream, e.value, e.name].join();
  }

  // Between two words from the camera the file being written gets longer
  function grow() {
    if (!feed || !day.ahead || dragging) return;
    day.now = Date.now() / 1000 + day.ahead;
    files.forEach((f) => {
      if (!f.open) return;
      f.len = Math.max(1, Math.min(day.now - f.start, 3600));
      f.end = f.start + f.len;
    });
    draw();
  }

  // Midnight: a page left open goes on to the new day, when what plays is over
  function newDay() {
    unwatch();
    load(day.name, true);
  }

  // Its list has come once more, with all that was recorded
  function dayOver(name) {
    live = false;
    rollTo = name;
    if (!playing) rollOver();
  }

  // Asks for the day in rollTo until the camera answers or another is chosen
  async function rollOver() {
    clearTimeout(rolling);
    const name = rollTo;
    if (await load(name, true)) return true;
    clearTimeout(rolling);
    if (rollTo === name) rolling = setTimeout(rollLater, 15000);
    return false;
  }

  function rollLater() {
    if (!rollTo) return;
    if (playing || document.hidden) rolling = setTimeout(rollLater, 15000);
    else rollOver();
  }

  // the filters

  function options(select, values, all) {
    const was = select.value;
    select.textContent = "";
    [["", all]]
      .concat(values.map((v) => [v, v.charAt(0).toUpperCase() + v.slice(1)]))
      .forEach(([value, text]) => select.add(new Option(text, value)));
    select.value = values.includes(was) ? was : "";
  }

  function fillControls() {
    const streams = [...new Set(files.map((f) => f.stream))].sort();
    options(el("pb-stream"), streams, "All streams");
    el("pb-stream").hidden = streams.length < 2;
    const names = [
      ...new Set(events.map((e) => e.name).filter(Boolean)),
    ].sort();
    options(el("pb-class"), names, "All classes");
    el("pb-class").hidden = !names.length;
    const days = day.days;
    el("pb-day").value = day.name;
    el("pb-day").min = days[0] || "";
    el("pb-day").max = days[days.length - 1] || "";
    el("pb-prev").disabled = !days.some((d) => d < day.name);
    el("pb-next").disabled = !days.some((d) => d > day.name);
  }

  function applyFilters() {
    const stream = el("pb-stream").value;
    const type = el("pb-type").value;
    const name = el("pb-class").value;
    shown = files.filter(
      (f) =>
        (!stream || f.stream === stream) &&
        (type === "all" ||
          (type === "continuous" ? !f.clip : f.has.has(type))) &&
        (!name || f.names.has(name)),
    );
    const there = new Set(shown.map((f) => f.path));
    picked.forEach((path) => there.has(path) || picked.delete(path));
    drawList();
    draw();
  }

  function eventShown(e) {
    const stream = el("pb-stream").value;
    const type = el("pb-type").value;
    const name = el("pb-class").value;
    return (
      (!stream || sensorOf(e.stream) === sensorOf(stream)) &&
      (type === "all" || type === e.kind) &&
      (!name || !e.name || e.name === name)
    );
  }

  // Where a file opens from the list: its start or, with the list down to a
  // type or a class of event, just before the first of those in it
  function startOf(file) {
    const type = el("pb-type").value;
    const name = el("pb-class").value;
    if (!name && (type === "all" || type === "continuous")) return 0;
    const first = events.find(
      (e) =>
        e.end > file.start &&
        e.start < file.end &&
        sensorOf(e.stream) === sensorOf(file.stream) &&
        eventShown(e) &&
        (!name || e.name === name),
    );
    return first ? Math.max(0, first.start - file.start - LEAD) : 0;
  }

  // the list

  function span(text, className) {
    const node = document.createElement("span");
    node.textContent = text;
    if (className) node.className = className;
    return node;
  }

  function button(icon, title, act) {
    const b = document.createElement("button");
    b.type = "button";
    b.title = title;
    b.setAttribute("aria-label", title);
    b.dataset.act = act;
    b.innerHTML = `<i class="bi ${icon}"></i>`;
    return b;
  }

  function lengthText(seconds) {
    const s = Math.round(seconds);
    return s < 3600
      ? `${Math.floor(s / 60)}:${pad(s % 60)}`
      : `${Math.floor(s / 3600)}:${pad(Math.floor(s / 60) % 60)}:${pad(s % 60)}`;
  }

  function sizeText(bytes) {
    const mb = bytes / 1048576;
    return mb >= 1024
      ? (mb / 1024).toFixed(1) + " GB"
      : mb >= 10
        ? Math.round(mb) + " MB"
        : mb >= 1
          ? mb.toFixed(1) + " MB"
          : Math.ceil(bytes / 1024) + " KB";
  }

  function check(label, act) {
    const box = document.createElement("input");
    box.type = "checkbox";
    box.className = "form-check-input m-0";
    box.setAttribute("aria-label", label);
    box.dataset.act = act;
    return box;
  }

  function drawList() {
    const top = listEl.scrollTop;
    const all = document.createDocumentFragment();
    const headRow = document.createElement("div");
    headRow.className = "pb-row pb-head";
    headRow.append(check("Select all", "all"));
    ["Time", "Length", "Stream", "Event", "Class", "Size", ""].forEach((t) =>
      headRow.append(span(t)),
    );
    all.append(headRow);
    shown.forEach((f) => {
      const row = document.createElement("div");
      row.className = "pb-row pb-file";
      row.dataset.path = f.path;
      const box = check("Select", "pick");
      box.checked = picked.has(f.path);
      box.disabled = !!f.open;
      const time = document.createElement("button");
      time.type = "button";
      time.className = "text-start";
      time.textContent = clock(f.start);
      const kind = span(NAMES[f.kind], "pb-" + f.kind);
      const actions = span("", "pb-actions");
      if (f.locked) actions.append(span("🔒"));
      actions.append(button("bi-download", "Download", "download"));
      if (!f.open) actions.append(button("bi-trash", "Delete", "delete"));
      row.append(
        box,
        time,
        span(
          f.open ? "recording" : f.loose && !f.cut ? "?" : lengthText(f.len),
        ),
        span(f.stream),
        kind,
        span([...f.names].join(", ")),
        span(sizeText(f.size)),
        actions,
      );
      all.append(row);
    });
    listEl.textContent = "";
    listEl.append(all);
    if (!shown.length)
      listEl.append(
        span(
          files.length
            ? "No recording of this kind on this day."
            : "No recordings on this day.",
          "d-block p-2 text-secondary",
        ),
      );
    listEl.scrollTop = top;
    markPicked();
    markCurrent(false);
  }

  function markPicked() {
    const b = el("pb-delete");
    b.hidden = !picked.size;
    b.lastElementChild.textContent = "Delete " + picked.size;
    const all = listEl.querySelector('[data-act="all"]');
    const can = shown.filter((f) => !f.open).length;
    all.checked = can > 0 && picked.size === can;
    all.indeterminate = picked.size > 0 && picked.size < can;
  }

  // Scrolls the list, never the page
  function markCurrent(reveal) {
    let row = null;
    listEl.querySelectorAll(".pb-file").forEach((node) => {
      const on = current && node.dataset.path === current.path;
      if (on) row = node;
      if (on) node.setAttribute("aria-current", "true");
      else node.removeAttribute("aria-current");
    });
    if (!row || !reveal) return;
    const top = row.offsetTop - listEl.offsetTop;
    const headHeight = listEl.firstElementChild.offsetHeight;
    if (top - headHeight < listEl.scrollTop)
      listEl.scrollTop = top - headHeight;
    else if (top + row.offsetHeight > listEl.scrollTop + listEl.clientHeight)
      listEl.scrollTop = top + row.offsetHeight - listEl.clientHeight;
  }

  listEl.addEventListener("click", (event) => {
    const act = event.target.closest("[data-act]")?.dataset.act;
    if (act === "all") {
      picked.clear();
      if (event.target.checked)
        shown.forEach((f) => f.open || picked.add(f.path));
      drawList();
      return;
    }
    const row = event.target.closest(".pb-file");
    const file = row && files.find((f) => f.path === row.dataset.path);
    if (!file) return;
    if (act === "pick") {
      if (event.target.checked) picked.add(file.path);
      else picked.delete(file.path);
      markPicked();
    } else if (act === "download") {
      const a = document.createElement("a");
      a.href = fileUrl(file) + "&dl=1";
      a.download = "";
      a.click();
    } else if (act === "delete") remove([file]);
    else {
      open(file, startOf(file));
      play();
    }
  });

  async function remove(list) {
    const ask =
      window.thinginoConfirm ||
      ((message) => Promise.resolve(window.confirm(message)));
    const locked = list.filter((f) => f.locked).length;
    const what =
      list.length === 1
        ? `Delete the recording of ${clock(list[0].start)}?`
        : `Delete ${list.length} recordings?`;
    if (!(await ask(what + (locked ? `\n${locked} locked.` : "")))) return;
    let failed = "";
    for (const file of list) {
      if (current && current.path === file.path) {
        pause();
        unload();
      }
      try {
        const response = await fetch(FILES, {
          method: "POST",
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({
            action: "delete",
            file: file.path,
          }).toString(),
        });
        const answer = await response.json();
        if (answer.error) throw new Error(answer.error.message);
        picked.delete(file.path);
        // should the list after this not come
        day.closed = day.closed.filter((f) => f.path !== file.path);
        day.loose = day.loose.filter((f) => f.path !== file.path);
      } catch (err) {
        failed = err.message || "Could not delete the recording.";
        break;
      }
    }
    if (failed) toast("danger", failed);
    arrange();
    await load(day.name, true);
  }

  // the player

  function fileUrl(file) {
    return FILES + "?file=" + encodeURIComponent(file.path);
  }

  // A file being written has more in it each time it is opened
  function sourceUrl(file) {
    return fileUrl(file) + (file.loose ? "&at=" + file.size : "");
  }

  function setSource(node, file) {
    const src = sourceUrl(file);
    if (node.dataset.src === src) return;
    if (node.source) node.source.close();
    node.dataset.src = src;
    node.opened = file.size;
    node.source = new window.Mp4Source(node, src);
  }

  function clearSource(node) {
    if (!node.dataset.src) return;
    node.source.close();
    delete node.source;
    delete node.dataset.src;
    node.removeAttribute("src");
    node.load();
  }

  function unload() {
    endScrub();
    trouble = false;
    current = null;
    target = null;
    clearSource(video);
    clearSource(standby);
    markCurrent(false);
  }

  function open(file, offset, rough) {
    coarse = !!rough;
    const change = !current || current.path !== file.path;
    current = file;
    // the part of a file being written that was opened will do for a place in it
    if (change || !(offset < video.duration - LEAD)) setSource(video, file);
    head = file.start + offset;
    goTo(offset);
    if (change) {
      clearSource(standby);
      markCurrent(true);
    }
    show(head);
    draw();
  }

  // Without an index a file can get longer as it loads, so the place waits for
  // it. With one the length is known, and a place past it never comes.
  function goTo(offset) {
    target = offset;
    const known = video.duration;
    // Firefox says Infinity until it has looked into a file with no index
    if (video.readyState < 1 || !isFinite(known)) return;
    const whole = !current.open && !current.loose;
    const last = video.source.indexed() || (whole && known > current.len - 1);
    if (offset > known - 0.2 && last)
      target = Math.max(
        0,
        known - (whole || caughtAt === placeOf(offset) ? 0.2 : LEAD),
      );
    if (target <= known) {
      if (coarse) target = video.source.quick(target);
      video.currentTime = target;
      target = null;
    } else if (!video.seeking && video.currentTime < known - 0.5) {
      // Firefox loads only a little ahead of the picture
      video.currentTime = Math.max(0, known - 0.2);
    }
  }

  function covering(t) {
    if (
      current &&
      shown.includes(current) &&
      t >= current.start &&
      t < current.end
    )
      return current;
    // a file can end a few frames into the next one: the later one first
    const all = shown.filter((f) => t >= f.start && t < f.end).reverse();
    return (
      all.find((f) => current && f.stream === current.stream && !f.clip) ||
      all.find((f) => !f.clip) ||
      all[0]
    );
  }

  // The recording nearest to a moment that has none; going back or ahead, the
  // one before or after it. Of two that begin together, the stream on show,
  // and a segment before a clip.
  function nearest(t, how) {
    let best = null;
    shown.forEach((f) => {
      const other = current && (f.clip || f.stream !== current.stream);
      const far = (f.start > t ? f.start - t : t - f.end) + (other ? 2 : 0);
      if (how === "back" && f.start > t) return;
      if (how === "ahead" && f.end <= t) return;
      if (!best || far < best.far) best = { file: f, far };
    });
    return best ? best.file : how ? nearest(t) : null;
  }

  // The playhead goes where it is put or, with nothing recorded there, to the
  // recording nearest to it.
  function seek(t, centre, how) {
    if (!day) return;
    head = Math.min(day.to - 1, Math.max(day.from, t));
    const file = covering(head) || nearest(head, how);
    if (file) {
      // the index of the file being written is a little behind its end
      const last = Math.max(0, file.len - (file.open ? 10 : LEAD));
      let offset = head < file.end ? Math.max(0, head - file.start) : last;
      if (file.open) offset = Math.min(offset, last);
      open(file, offset, how === "rough");
      // a file that has ended stands, wherever it is put
      if (playing && video.paused) play();
    } else {
      video.pause();
      unload();
      draw();
    }
    if (centre !== false) show(head);
    else {
      viewFrom = head - (zoom * 60) / 2;
      draw();
    }
  }

  function following(file) {
    return shown.find(
      (f) =>
        f.start > file.start &&
        f.end > file.end &&
        f.stream === file.stream &&
        f.clip === file.clip,
    );
  }

  function play() {
    holdPlayer(false);
    if (!current) {
      const next = shown.find((f) => head === null || f.end > head);
      if (!next) return;
      open(next, 0);
    } else if (!video.dataset.src)
      open(current, Math.max(0, head - current.start));
    playing = true;
    // a file that has ended would start from 0, and there is more to show
    if (
      video.ended &&
      (current.open || video.opened < current.size || following(current))
    ) {
      paintPlay();
      advance();
      return;
    }
    video.playbackRate = Number(el("pb-speed").value);
    video.play().catch((err) => {
      if (err.name === "NotAllowedError") pause();
    });
    paintPlay();
  }

  function pause() {
    playing = false;
    video.pause();
    paintPlay();
  }

  // The camera may take seconds to bring a picture
  function paintBusy() {
    const waits = video.seeking || video.readyState < (playing ? 3 : 2);
    el("pb-busy").hidden =
      !current || !video.dataset.src || video.ended || !waits || !!video.error;
  }

  function paintPlay() {
    const b = el("pb-play");
    b.firstElementChild.className = playing
      ? "bi bi-stop-fill"
      : "bi bi-play-fill";
    b.lastElementChild.textContent = playing ? "Stop" : "Play";
  }

  // Where the player was when it went on in a file that had more
  let caughtAt = "";
  let caughtSize = 0; // and the size, of one no longer written
  function placeOf(at) {
    return current.path + "@" + at;
  }

  // The rest of a file that was being written when it was opened, or the next
  // one, which waits in the second player so that there is no gap.
  function goOn(at) {
    const size = current.open ? 0 : current.size;
    const caught = caughtAt === placeOf(at) && caughtSize === size;
    if (video.opened < current.size && !caught) {
      caughtAt = placeOf(at);
      caughtSize = size;
      open(current, at);
      play();
      return true;
    }
    const next = following(current);
    if (!next) return false;
    if (
      next.start - current.end < JOIN &&
      standby.dataset.src &&
      standby.dataset.src === sourceUrl(next)
    ) {
      const old = video;
      video = standby;
      standby = old;
      standby.classList.add("is-standby");
      video.classList.remove("is-standby");
      current = next;
      target = null;
      video.muted = old.muted;
      play();
      clearSource(standby);
      markCurrent(true);
    } else {
      open(next, 0);
      play();
    }
    return true;
  }

  // Firefox can add a few ms to a file's length once it has played to its end.
  // It is not "ended" then, but play() still starts it from 0.
  function atEnd() {
    return (
      video.ended ||
      (video.paused && video.currentTime > Math.max(0, video.duration - 0.5))
    );
  }

  // At the end of what was opened
  async function advance() {
    if (!current || goOn(video.currentTime)) return;
    const { path } = current;
    const here = () => playing && current && current.path === path;
    if (current.open || day.now < day.to) {
      if (!feed) {
        await load(day.name, true);
        if (!here() || goOn(video.currentTime)) return;
      }
      if (current.open || (feed && day.now - current.end < 15)) {
        setTimeout(() => {
          // else it goes on already, and that place still counts
          if (!here() || !atEnd()) return;
          caughtAt = "";
          advance();
        }, 1500);
        return;
      }
    }
    if (!rollTo) return pause();
    const rolled = await rollOver();
    if (!playing) return;
    if (rolled && files.length) {
      seek(files[0].start);
      play();
    } else if (rolled || rollTo) pause();
  }

  function onTime(event) {
    if (event.target !== video || !current || dragging || video.seeking) return;
    if (!video.dataset.src || video.readyState < 1) return;
    if (target !== null) return goTo(target);
    head = current.start + video.currentTime;
    if (playing) {
      if (Math.abs(video.currentTime - lostAt.at) > 5) lostAt = {};
      show(head);
      const next = following(current);
      if (
        next &&
        !next.open &&
        next.start - current.end < JOIN &&
        video.duration - video.currentTime < 10 * video.playbackRate
      )
        setSource(standby, next);
    }
    draw();
  }

  function onLength(event) {
    if (event.target !== video || !current) return;
    if (target !== null) goTo(target);
    video.playbackRate = Number(el("pb-speed").value);
    if (playing && video.paused && !atEnd()) play();
  }

  let lostAt = {}; // where a file without an index was last opened again

  function onError(event) {
    if (event.target !== video) clearSource(event.target);
    else if (current && video.dataset.src)
      lost(video.error ? video.error.code : 4);
  }

  // A browser waits for ever for an answer that does not come. What it reads
  // itself has 10 s without a sign, as the page's own requests do.
  let heard = 0;
  function watchPlain() {
    if (!video.hasAttribute("src") || video.source.indexed()) return;
    // not by readyState: Firefox stands with all it has and says 4
    const wants =
      video.readyState < 2 || video.seeking || (playing && !video.ended);
    if (wants && Date.now() - heard > 10000) lost(2);
  }

  // The picture will not come; code as in MediaError
  async function lost(code) {
    const file = current;
    const url = video.dataset.src;
    const played = code !== 4 || !!video.source.head;
    const plain = !video.source.indexed();
    const at = Math.max(0, head - file.start);
    endScrub();
    // So that Play, or a place in it, opens it again. What was playing goes
    // on when there is a source again, from here or from the page.
    clearSource(video);
    // The browser's own request ends with the connection. At a place that
    // cannot be read it does so again.
    const again = lostAt.path === file.path && Math.abs(lostAt.at - at) < 5;
    if (plain && code === 2 && !again) {
      lostAt = { path: file.path, at };
      open(file, at);
      if (playing) play();
      return;
    }
    let status = 0;
    try {
      status = (
        await window.Mp4Source.soon(
          fetch(url, { method: "HEAD", cache: "no-store" }),
        )
      ).status;
    } catch (e) {
      // the camera does not answer
    }
    if (current !== file || video.dataset.src) return;
    if (plain && (!status || status >= 500)) {
      noteTrouble(AWAY);
      open(file, at);
      if (playing) play();
      return;
    }
    pause();
    if (status === 404) {
      toast("warning", "That recording is no longer on the storage.");
      unload();
      load(day.name, true);
    } else if (status === 200)
      noteTrouble(
        played
          ? "The recording cannot be played at this place."
          : "This browser cannot play the recording. H.265 needs a browser and a computer that decode it; the file can be downloaded.",
      );
    else noteTrouble(AWAY);
  }

  // How long a frame is: the middle one of the last five gaps between two that
  // follow each other. Played fast, a browser leaves out frames and counts none.
  function watchFrames(node) {
    if (!node.requestVideoFrameCallback) return;
    let last = null;
    let gaps = [];
    const seen = (now, meta) => {
      if (last && node === video && playing && node.playbackRate <= 1) {
        const frames = meta.presentedFrames - last.presentedFrames;
        const each = (meta.mediaTime - last.mediaTime) / frames;
        if (frames === 1 && each > 0.005 && each < 1)
          gaps = [...gaps, each].slice(-5);
        if (gaps.length > 2)
          frame = [...gaps].sort((a, b) => a - b)[gaps.length >> 1];
      }
      last = meta;
      node.requestVideoFrameCallback(seen);
    };
    node.requestVideoFrameCallback(seen);
  }

  function step(direction) {
    if (!current) return;
    pause();
    if (!video.dataset.src) open(current, Math.max(0, head - current.start));
    if (target !== null) return; // the picture there comes first
    let t = video.currentTime + direction * frame * Number(el("pb-step").value);
    if (direction < 0 && video.source) t = video.source.back(t);
    if (t < 0) {
      const before = shown.filter(
        (f) => f.stream === current.stream && f.end <= current.start + JOIN,
      );
      const last = before[before.length - 1];
      if (last) open(last, Math.max(0, last.len + t));
    } else if (t > video.duration) {
      const next = following(current);
      if (next) open(next, 0);
    } else {
      video.currentTime = t;
      head = current.start + t;
      show(head);
      draw();
    }
  }

  [video, standby].forEach((node) => {
    node.addEventListener("timeupdate", onTime);
    node.addEventListener("seeked", onTime);
    node.addEventListener("loadedmetadata", onLength);
    node.addEventListener("durationchange", onLength);
    node.addEventListener("error", onError);
    node.addEventListener("away", () => {
      if (node === video) noteTrouble(AWAY);
    });
    ["back", "loadeddata"].forEach((type) =>
      node.addEventListener(type, () => {
        if (node === video && trouble) noteStorage();
      }),
    );
    ["seeked", "loadeddata", "error"].forEach((type) =>
      node.addEventListener(type, dropScrub),
    );
    [
      "loadstart",
      "progress",
      "timeupdate",
      "durationchange",
      "seeking",
      "waiting",
      "play",
    ].forEach((type) =>
      node.addEventListener(type, () => {
        if (node === video) heard = Date.now();
      }),
    );
    [
      "emptied",
      "loadstart",
      "loadeddata",
      "canplay",
      "waiting",
      "playing",
      "seeking",
      "seeked",
      "ended",
      "error",
    ].forEach((type) => node.addEventListener(type, paintBusy));
    node.addEventListener("ended", () => {
      if (node === video) target = null; // it is shorter than was thought
      if (node === video && playing) advance();
    });
    watchFrames(node);
  });

  // the timeline

  const PAD = 14; // of the tick labels, below the bars

  function show(t) {
    const width = zoom * 60;
    if (t < viewFrom + width * 0.05 || t > viewFrom + width * 0.95)
      viewFrom = t - width / 2;
  }

  function draw() {
    const box = timeline.getBoundingClientRect();
    if (!day || !box.width) return;
    const scale = window.devicePixelRatio || 1;
    const w = timeline.clientWidth;
    const h = timeline.clientHeight;
    if (
      timeline.width !== Math.round(w * scale) ||
      timeline.height !== Math.round(h * scale)
    ) {
      timeline.width = Math.round(w * scale);
      timeline.height = Math.round(h * scale);
    }
    const width = zoom * 60;
    viewFrom = Math.max(day.from, Math.min(viewFrom, day.to - width));
    const viewTo = viewFrom + width;
    const x = (t) => ((t - viewFrom) / width) * w;
    const floor = h - PAD;
    const g = timeline.getContext("2d");
    g.setTransform(scale, 0, 0, scale, 0, 0);
    g.clearRect(0, 0, w, h);

    const bar = (from, to, height, color) => {
      const left = Math.max(-2, x(from));
      g.fillStyle = color;
      g.fillRect(
        left,
        floor - height,
        Math.max(2, Math.min(w + 2, x(to)) - left),
        height,
      );
    };
    const seen = events.filter(
      (e) => e.end > viewFrom && e.start < viewTo && eventShown(e),
    );
    seen.forEach((e) => {
      if (e.kind === "detect")
        bar(e.start, e.end, floor, "rgba(207, 94, 0, .55)");
    });
    seen.forEach((e) => {
      if (e.kind === "alert")
        bar(e.start, e.end, floor, "rgba(196, 40, 48, .65)");
    });
    // ticks 3 pixels apart, the highest of the samples each one stands for
    const ticks = (e, level, color) => {
      const each = (3 / w) * width;
      const first = Math.max(e.start, viewFrom - (viewFrom % each));
      g.fillStyle = color;
      for (let t = first; t < e.end && t < viewTo; t += each) {
        const height = Math.max(3, level(t, t + each) * (floor - 6));
        g.fillRect(x(t), floor - height, 2, height);
      }
    };
    seen.forEach((e) => {
      if (e.kind === "motion")
        ticks(
          e,
          (a, b) => {
            if (!e.step || !e.levels.length) return e.value / 100;
            const i = Math.floor((a - e.start) / e.step);
            const j = Math.max(i + 1, Math.ceil((b - e.start) / e.step));
            return Math.max(0, ...e.levels.slice(Math.max(0, i), j)) / 100;
          },
          "#f0c419",
        );
      if (e.kind === "sound")
        ticks(e, () => Math.max(0, (e.value + 60) / 60), "#8ed9a4");
    });
    // what is in view now has no line yet that says what it is
    if (
      since !== null &&
      el("pb-type").value === "all" &&
      !el("pb-class").value
    )
      bar(since, gone || day.now, floor, "rgba(108, 117, 125, .55)");
    shown.forEach((f) => {
      if (f.end > viewFrom && f.start < viewTo)
        bar(f.start, f.end, 3, f.clip ? "#f0c419" : "#3d8bfd");
    });

    // a mark a minute, and a time where there is room for one
    const label =
      [1, 5, 10, 15, 30, 60].find((m) => ((m * 60) / width) * w > 46) || 60;
    g.font = "11px sans-serif";
    g.textAlign = "center";
    const from = Math.ceil((viewFrom - day.from) / 60);
    for (let m = from; day.from + m * 60 <= viewTo; m++) {
      const at = x(day.from + m * 60);
      g.fillStyle = m % 5 ? "#6c757d" : "#ced4da";
      if ((60 / width) * w > 3 || m % 5 === 0)
        g.fillRect(at, floor, 1, m % 5 ? 2 : 4);
      if (m % label) continue;
      g.fillStyle = "#adb5bd";
      const text = clock(Math.min(day.from + m * 60, day.to - 1)).slice(0, 5);
      g.fillText(text, Math.min(w - 16, Math.max(16, at)), h - 1);
    }

    if (head !== null && head >= viewFrom && head <= viewTo) {
      const at = x(head);
      const text = clock(head);
      g.fillStyle = "#f80";
      g.fillRect(at - 1, 0, 2, floor);
      const half = g.measureText(text).width / 2 + 5;
      const middle = Math.min(w - half, Math.max(half, at));
      g.fillRect(middle - half, 0, half * 2, 14);
      g.fillStyle = "#1a1a1a";
      g.fillText(text, middle, 11);
    }

    timeline.setAttribute("aria-valuemin", 0);
    timeline.setAttribute("aria-valuemax", day.to - day.from);
    timeline.setAttribute(
      "aria-valuenow",
      head === null ? 0 : Math.round(head - day.from),
    );
    timeline.setAttribute("aria-valuetext", head === null ? "" : clock(head));
    el("pb-in").disabled = zoom === ZOOMS[0];
    el("pb-out").disabled = zoom === ZOOMS[ZOOMS.length - 1];
    el("pb-stage").textContent = current
      ? `${day.name} ${clock(head)} · ${current.stream}${current.open ? " · recording" : ""}`
      : files.length
        ? "Nothing recorded at this time"
        : "";
  }

  function setZoom(direction, around) {
    const i = Math.min(
      ZOOMS.length - 1,
      Math.max(0, ZOOMS.indexOf(zoom) + direction),
    );
    const was = zoom * 60;
    const middle = around ?? (head !== null ? head : viewFrom + was / 2);
    const place = Math.min(1, Math.max(0, (middle - viewFrom) / was));
    zoom = ZOOMS[i];
    viewFrom = middle - place * zoom * 60;
    draw();
  }

  function placeOn(event) {
    return Math.min(day.to - 1, Math.max(day.from, timeAt(event)));
  }

  function timeAt(event) {
    const box = timeline.getBoundingClientRect();
    const part = Math.min(
      1,
      Math.max(0, (event.clientX - box.left) / box.width),
    );
    return viewFrom + part * zoom * 60;
  }

  // Shows the nearest keyframe of the smallest stream there is. False where
  // that cannot be, and the player then follows inside the open file.
  function aimScrub(t) {
    if (!scrub) return false;
    const sensor = sensorOf(current ? current.stream : "main");
    if (scrub.sensor !== sensor) {
      // another lens: its files, and none of the pictures there are
      if (scrub.sensor !== undefined) {
        endScrub();
        scrub.close();
        scrub = new window.ScrubSource(scrubVideo, day.from);
      }
      scrub.sensor = sensor;
    }
    const whole = shown.filter(
      (f) => !f.open && !f.loose && !f.clip && sensorOf(f.stream) === sensor,
    );
    if (scrub.shownFrom !== shown) {
      scrub.shownFrom = shown;
      const all = files.filter(
        (f) => !f.open && !f.loose && !f.clip && sensorOf(f.stream) === sensor,
      );
      // a file gives way to a smaller one over the same time
      scrub.files = whole
        .map((f) =>
          all
            .filter((o) => Math.abs(o.start - f.start) < 2 && o.len > f.len - 4)
            .reduce((a, o) => (o.size < a.size ? o : a), f),
        )
        .filter((f, i, list) => list.indexOf(f) === i);
    }
    const file = covering(t);
    if (scrub.broken || !scrub.can(t) || (file && scrub.fileAt(t) < 0)) {
      endScrub();
      if (dragging) holdPlayer(false);
      return false;
    }
    const width = zoom * 60;
    scrub.aim(t, width, width / timeline.clientWidth, !dragging);
    if (scrub.pause && !scrub.near(t, width / 12)) {
      // the camera refuses, and there is no picture of about there
      scrubVideo.classList.remove("is-shown");
      if (dragging) holdPlayer(false);
      return false;
    }
    // the pointer only over the timeline takes nothing from the player
    if (dragging) holdPlayer(true);
    // it may be there already, from the pointer's way over the timeline
    if (!scrubVideo.seeking) showScrub();
    return true;
  }

  function holdPlayer(on) {
    if (video.source && !!video.source.held !== on) video.source.hold(on);
  }

  function showScrub() {
    if (dragging && scrubVideo.readyState >= 2)
      scrubVideo.classList.add("is-shown");
  }

  function endScrub() {
    scrubVideo.classList.remove("is-shown");
    if (scrub) scrub.rest();
  }
  scrubVideo.addEventListener("seeked", showScrub);

  // The keyframe stays until the player has its own picture
  function dropScrub(event) {
    if (
      event.target === video &&
      !dragging &&
      !video.seeking &&
      target === null
    )
      endScrub();
  }

  let pointer = null;
  let resume = false;
  let asked = 0;
  function dragFrame() {
    if (!dragging) return;
    const box = timeline.getBoundingClientRect();
    const edge = 24;
    const over =
      pointer.clientX > box.right - edge
        ? pointer.clientX - box.right + edge
        : pointer.clientX < box.left + edge
          ? pointer.clientX - box.left - edge
          : 0;
    if (over)
      viewFrom += (Math.max(-60, Math.min(60, over)) / 1200) * zoom * 60;
    viewFrom = Math.max(day.from, Math.min(viewFrom, day.to - zoom * 60));
    head = placeOn(pointer);
    draw();
    const file = covering(head);
    if (
      !aimScrub(head) &&
      file &&
      file === current &&
      !video.seeking &&
      Date.now() - asked > 250
    ) {
      asked = Date.now();
      goTo(head - file.start);
    }
    requestAnimationFrame(dragFrame);
  }

  // A mouse over the timeline is about to press: the first row of keyframes
  timeline.addEventListener("pointerenter", (event) => {
    // not while the last drag's keyframe waits for the player
    if (scrubVideo.classList.contains("is-shown")) return;
    if (day && !dragging && event.pointerType === "mouse")
      aimScrub(timeAt(event));
  });
  timeline.addEventListener("pointerleave", () => {
    if (scrub && !dragging) scrub.rest();
  });

  timeline.addEventListener("pointerdown", (event) => {
    if (!day || event.button) return;
    timeline.setPointerCapture(event.pointerId);
    pointer = event;
    resume = playing;
    if (playing) pause();
    dragging = true;
    dragFrame();
  });
  timeline.addEventListener("pointermove", (event) => {
    pointer = event;
  });
  ["pointerup", "pointercancel"].forEach((type) =>
    timeline.addEventListener(type, (event) => {
      if (!dragging) return;
      dragging = false;
      if (type === "pointerup") head = placeOn(event);
      if (scrub) scrub.rest();
      const pixel = (zoom * 60) / timeline.clientWidth;
      seek(head, true, pixel > 0.5 ? "rough" : "");
      holdPlayer(false); // from where it is now, not where it was
      if (resume) play();
    }),
  );
  timeline.addEventListener(
    "wheel",
    (event) => {
      if (!day) return;
      event.preventDefault();
      if (event.ctrlKey) setZoom(event.deltaY > 0 ? 1 : -1, timeAt(event));
      else {
        viewFrom +=
          ((event.deltaX || event.deltaY) / timeline.clientWidth) * zoom * 60;
        draw();
      }
    },
    { passive: false },
  );
  timeline.addEventListener("keydown", (event) => {
    const by = { ArrowLeft: -5, ArrowRight: 5, PageDown: -60, PageUp: 60 }[
      event.key
    ];
    if (event.key === " ") el("pb-play").click();
    else if (by && head !== null)
      seek(head + by, true, by < 0 ? "back" : "ahead");
    else return;
    event.preventDefault();
  });

  // the controls

  el("pb-play").addEventListener("click", () => (playing ? pause() : play()));
  el("pb-speed").addEventListener("change", () => {
    video.playbackRate = Number(el("pb-speed").value);
  });
  el("pb-back").addEventListener("click", () => step(-1));
  el("pb-ahead").addEventListener("click", () => step(1));
  el("pb-audio").addEventListener("click", () => {
    video.muted = !video.muted;
    standby.muted = video.muted;
    const b = el("pb-audio");
    b.setAttribute("aria-pressed", String(!video.muted));
    b.classList.toggle("active", !video.muted);
    b.firstElementChild.className = video.muted
      ? "bi bi-volume-mute"
      : "bi bi-volume-up";
  });
  function goDay(name) {
    pause();
    load(name);
  }
  el("pb-day").addEventListener("change", (event) => {
    if (event.target.value) goDay(event.target.value);
  });
  el("pb-prev").addEventListener("click", () => {
    if (day) goDay(day.days.filter((d) => d < day.name).pop());
  });
  el("pb-next").addEventListener("click", () => {
    if (day) goDay(day.days.find((d) => d > day.name));
  });
  ["pb-stream", "pb-type", "pb-class"].forEach((id) =>
    el(id).addEventListener("change", () => {
      applyFilters();
      if (!playing && head !== null) seek(head);
    }),
  );
  el("pb-delete").addEventListener("click", () =>
    remove(files.filter((f) => picked.has(f.path))),
  );
  el("pb-in").addEventListener("click", () => setZoom(-1));
  el("pb-out").addEventListener("click", () => setZoom(1));

  const resized = new ResizeObserver(draw);
  resized.observe(timeline);
  // What was deleted is not in the camera's word, and with none of that the
  // whole list is all there is
  let ticks = 0;
  const timer = setInterval(() => {
    if (document.hidden || dragging) {
      heard = Date.now();
      return;
    }
    watchPlain();
    if (!day) {
      if (++ticks % 15 === 0 && !pending) load("", true);
      return;
    }
    const over = day.now >= day.to;
    if (over && !live) return;
    if (++ticks % (feed ? 600 : over ? 15 : 60) === 0) {
      if (!pending) load(day.name, true);
    } else if (!over) grow();
  }, 1000);
  document.addEventListener("visibilitychange", watch);
  document.addEventListener(
    "thingino:page-leave",
    () => {
      clearInterval(timer);
      rollTo = "";
      unwatch();
      document.removeEventListener("visibilitychange", watch);
      resized.disconnect();
      left = true;
      if (pending) pending.asking.abort();
      pending = null;
      if (scrub) scrub.close();
      unload();
    },
    { once: true },
  );

  load("");
})();
