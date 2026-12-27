// Plays one of rmr's recordings through Media Source, reading only the part
// that is watched: new Mp4Source(video, url), and close().
(function () {
  "use strict";

  const HEAD = 65536; // bytes that hold ftyp, moov and an hour's sidx
  const AHEAD = 40; // seconds to read ahead, then the request ends
  const AGAIN = 15; // seconds left when the next one starts
  const BEHIND = 30; // seconds kept behind the picture
  // Chromium shows no picture with less than some 0.2 s of sound after it
  const EDGE = 0.35; // how far before a loss a step back goes
  const HEADS = 20; // files whose head is kept, for coming back to them
  const heads = new Map();
  const KEEP = 96e6; // bytes of fragments kept, the ones used last
  const kept = new Map();
  let keeps = 0;

  function keep(key, parts, size) {
    if (kept.has(key)) return;
    const data = new Uint8Array(size);
    let at = 0;
    parts.forEach((part) => {
      data.set(part, at);
      at += part.length;
    });
    kept.set(key, data);
    keeps += size;
    for (const [old, was] of kept) {
      if (keeps <= KEEP) break;
      kept.delete(old);
      keeps -= was.length;
    }
  }

  function recall(key) {
    const data = kept.get(key);
    if (data) {
      kept.delete(key);
      kept.set(key, data);
    }
    return data;
  }

  // "away": no answer. "broken": an answer that stopped. "refused": a no.
  // "short": the file ends before its index does.
  function fault(kind) {
    return Object.assign(new Error(kind), { kind });
  }

  function name(view, at) {
    return String.fromCharCode(
      view.getUint8(at),
      view.getUint8(at + 1),
      view.getUint8(at + 2),
      view.getUint8(at + 3),
    );
  }

  // Where a box's type stands in the moov, or -1
  function find(view, from, to, type) {
    for (let at = from; at + 4 <= to; at++)
      if (name(view, at) === type) return at;
    return -1;
  }

  // Wi-Fi that is gone refuses nothing: after 10 s without a word it is "away"
  function soon(promise) {
    let timer = 0;
    const late = new Promise((done, no) => {
      timer = setTimeout(() => no(fault("away")), 10000);
    });
    return Promise.race([promise, late]).finally(() => clearTimeout(timer));
  }

  function hex(n) {
    return n.toString(16).padStart(2, "0");
  }

  // RFC 6381's names of the tracks, or "" for one not known here
  function codecs(view, from, to) {
    const list = [];
    let at = find(view, from, to, "avcC");
    if (at >= 0)
      list.push(
        "avc1." + [5, 6, 7].map((i) => hex(view.getUint8(at + i))).join(""),
      );
    at = find(view, from, to, "hvcC");
    if (at >= 0) {
      const entry = find(view, from, to, "hev1") >= 0 ? "hev1" : "hvc1";
      const first = view.getUint8(at + 5);
      let flags = view.getUint32(at + 6);
      let turned = 0;
      for (let i = 0; i < 32; i++) {
        turned = turned * 2 + (flags & 1);
        flags >>>= 1;
      }
      const limits = [];
      for (let i = 0; i < 6; i++) limits.push(view.getUint8(at + 10 + i));
      while (limits.length && !limits[limits.length - 1]) limits.pop();
      list.push(
        [
          entry,
          ["", "A", "B", "C"][first >> 6] + (first & 31),
          turned.toString(16),
          (first & 32 ? "H" : "L") + view.getUint8(at + 16),
        ]
          .concat(limits.map((n) => n.toString(16)))
          .join("."),
      );
    }
    if (!list.length) return "";
    if (find(view, from, to, "soun") < 0) return list.join();
    at = find(view, from, to, "esds");
    if (at >= 0) {
      // the first five bits of the DecoderSpecificInfo (tag 5) after the
      // DecoderConfigDescriptor (tag 4)
      let i = at + 8;
      while (i < to && view.getUint8(i) !== 4) i++;
      i += 14;
      while (i < to && view.getUint8(i) !== 5) i++;
      do i++;
      while (i < to && view.getUint8(i) & 128);
      if (i + 1 >= to) return "";
      list.push("mp4a.40." + (view.getUint8(i + 1) >> 3));
    } else if (find(view, from, to, "Opus") >= 0) list.push("opus");
    else return "";
    return list.join();
  }

  // { mime, init, refs: [{ time, offset }], length, shift }, or null
  function readHead(buffer) {
    const view = new DataView(buffer);
    let at = 0;
    let mime = "";
    let init = 0;
    while (at + 8 <= view.byteLength) {
      const size = view.getUint32(at);
      const type = name(view, at + 4);
      if (size < 8 || at + size > view.byteLength) return null;
      if (type === "moov") {
        const list = codecs(view, at, at + size);
        if (!list) return null;
        mime = `video/mp4; codecs="${list}"`;
        init = at + size;
      } else if (type === "sidx" && init) {
        const long = view.getUint8(at + 8) > 0;
        const scale = view.getUint32(at + 16);
        const first = long
          ? Number(view.getBigUint64(at + 20))
          : view.getUint32(at + 20);
        let offset =
          at +
          size +
          (long ? Number(view.getBigUint64(at + 28)) : view.getUint32(at + 24));
        const table = at + (long ? 36 : 28);
        const count = view.getUint16(table + 2);
        if (!scale || !count || table + 4 + count * 12 > at + size) return null;
        const refs = [];
        let time = 0;
        for (let i = 0; i < count; i++) {
          const entry = table + 4 + i * 12;
          refs.push({ time: time / scale, offset });
          offset += view.getUint32(entry) & 0x7fffffff;
          time += view.getUint32(entry + 4);
        }
        return {
          mime,
          init,
          refs,
          end: offset,
          length: time / scale,
          shift: -first / scale,
        };
      } else if (type === "moof" || type === "mdat") return null;
      at += size;
    }
    return null;
  }

  function Mp4Source(video, url) {
    this.video = video;
    this.url = url;
    this.closed = false;
    this.run = null; // the request being read
    this.got = { from: 0, at: 0 }; // what the last one brought, in seconds
    this.tries = 0;
    this.outs = 0; // times the camera did not answer, in a row
    this.later = 0; // the timer until the next request
    this.at = this.ran = NaN; // where hop() was last, and what it ran into
    this.goal = null; // the step back that waits for a fragment
    this.backs = NaN; // where the last one went
    this.bad = new Set(); // fragments that cannot be read
    this.pump = this.pump.bind(this);
    // as a new src does: what the page asks from here on is for this file
    if (video.hasAttribute("src")) {
      video.removeAttribute("src");
      video.load();
    }
    this.open();
  }

  Mp4Source.prototype.open = async function () {
    const Source = window.MediaSource;
    this.asking = new AbortController();
    let head = null;
    let buffer;
    try {
      if (Source) {
        buffer = heads.get(this.url);
        if (!buffer)
          buffer = await this.read(0, HEAD - 1, this.asking.signal).then((r) =>
            soon(r.arrayBuffer()),
          );
        head = readHead(buffer);
        if (head) {
          heads.delete(this.url);
          heads.set(this.url, buffer);
          if (heads.size > HEADS) heads.delete(heads.keys().next().value);
        }
      }
    } catch (e) {
      if (this.closed) return;
      if (e.kind === "away") {
        this.asking.abort();
        this.again(this.waits(), () => this.open());
        return;
      }
      // the video's own request says what is wrong
    }
    if (this.closed) return;
    if (!head || !Source.isTypeSupported(head.mime)) {
      this.video.src = this.url;
      return;
    }
    this.head = head;
    this.media = new Source();
    this.object = URL.createObjectURL(this.media);
    this.media.addEventListener(
      "sourceopen",
      async () => {
        URL.revokeObjectURL(this.object);
        const known = new Promise((done) =>
          this.video.addEventListener("loadedmetadata", done, { once: true }),
        );
        try {
          this.sink = this.media.addSourceBuffer(head.mime);
          this.sink.timestampOffset = head.shift;
          this.media.duration = head.length;
          await this.append(buffer.slice(0, head.init), null);
        } catch (e) {
          this.giveUp();
          return;
        }
        // that is when the page puts the video where it wants it
        await known;
        setTimeout(this.pump, 0);
      },
      { once: true },
    );
    ["timeupdate", "seeking", "waiting"].forEach((type) =>
      this.video.addEventListener(type, this.pump),
    );
    this.watching = setInterval(() => this.sink && this.watch(), 500);
    this.video.src = this.object;
  };

  // The fragment that holds t
  Mp4Source.prototype.indexAt = function (t) {
    const refs = this.head.refs;
    let i = refs.length - 1;
    while (i > 0 && refs[i].time > t) i--;
    return i;
  };

  // The place at or a little before t whose picture comes first: a fragment's
  // start. From inside one the camera sends all that is before it too.
  Mp4Source.prototype.quick = function (t) {
    if (this.closed || !this.head || !this.sink) return t;
    const b = this.sink.buffered;
    for (let i = 0; i < b.length; i++)
      if (t >= b.start(i) && t < b.end(i) - 0.5) return t;
    return this.head.refs[this.indexAt(t)].time + 0.001;
  };

  Mp4Source.prototype.read = async function (from, to, signal) {
    let response = null;
    try {
      response = await soon(
        fetch(this.url, {
          headers: { Range: `bytes=${from}-${to}` },
          cache: "no-store",
          signal,
        }),
      );
    } catch (e) {
      if (e.kind) throw e;
      // no answer, or it was given up
    }
    // To Firefox an answer that breaks off in its first bytes is none
    const broken =
      !response &&
      !signal.aborted &&
      (await soon(
        fetch(this.url, {
          method: "HEAD",
          cache: "no-store",
          signal,
        }),
      ).then(
        (r) => r.status < 500,
        () => false,
      ));
    if (!broken && (!response || response.status >= 500)) throw fault("away");
    if (this.outs && !signal.aborted) {
      this.outs = 0;
      this.video.dispatchEvent(new Event("back"));
    }
    if (broken) throw fault("broken");
    if (response.status === 416) {
      const size = /\/(\d+)$/.exec(response.headers.get("Content-Range"));
      throw Object.assign(fault("short"), { size: size ? +size[1] : from });
    }
    if (response.status !== 206) throw fault("refused");
    return response;
  };

  // Tells the page that the camera does not answer; how long to wait then
  Mp4Source.prototype.waits = function () {
    this.outs++;
    this.video.dispatchEvent(new Event("away"));
    return Math.min(5, this.outs);
  };

  Mp4Source.prototype.again = function (seconds, what) {
    clearTimeout(this.later);
    this.later = setTimeout(() => {
      this.later = 0;
      if (!this.closed) what();
    }, 1000 * seconds);
  };

  // The event of the append before can still come after a new one began
  Mp4Source.prototype.settled = async function () {
    while (this.sink.updating)
      await new Promise((done) =>
        this.sink.addEventListener("updateend", done, { once: true }),
      );
  };

  // What a request that was given up still brings must not go in: it would
  // stand in the middle of the next one's fragments.
  Mp4Source.prototype.append = async function (data, run) {
    await this.settled();
    if (this.closed || this.run !== run) return;
    this.sink.appendBuffer(data);
    await this.settled();
  };

  // The end of what is there from t on, or t with nothing there. What was
  // read counts as there, though the file may miss frames in it.
  Mp4Source.prototype.readTo = function (t) {
    if (t >= this.got.from && t < this.got.at) return this.got.at;
    const b = this.sink.buffered;
    for (let i = 0; i < b.length; i++) {
      const start = b.start(i);
      // its frames can begin a little after the index says, but what is
      // before that belongs to a fragment that is not here
      const near =
        t >= start - 0.2 &&
        this.indexAt(t + 0.01) === this.indexAt(start + 0.1);
      if ((t >= start || near) && t < b.end(i)) return b.end(i);
    }
    return t;
  };

  // Where a step back to t goes: there, or to the last pictures before it. If
  // that takes a fragment that is not here, a place to wait at until it is.
  Mp4Source.prototype.back = function (t) {
    const { goal, video } = this;
    // one more press while the last one waits counts from where that one goes
    if (goal && video.paused && Math.abs(video.currentTime - goal.at) < 0.01)
      t += goal.t - goal.at;
    this.goal = null;
    if (this.closed || !this.head || !this.sink || t < 0) return t;
    this.goal = { t, i: this.indexAt(t), at: t };
    const to = this.find();
    if (to === null) return this.goal.at;
    this.goal = null;
    this.backs = to;
    return to;
  };

  // The goal's place, or null while its fragment has to be read. What was read
  // and has no pictures before the goal is passed over, one after the other.
  Mp4Source.prototype.find = function () {
    const { goal, got, head } = this;
    const { refs } = head;
    const b = this.sink.buffered;
    goal.i = Math.min(goal.i, refs.length - 1);
    for (;;) {
      let k = b.length - 1;
      while (k >= 0 && b.start(k) > goal.t) k--;
      const start = k < 0 ? 0 : b.start(k);
      const end = k < 0 ? -1 : b.end(k);
      if (end > goal.t + EDGE) return goal.t;
      const from = refs[goal.i].time;
      const next = refs[goal.i + 1];
      const to = next ? next.time : head.length;
      if (got.from > from + 0.001 || got.at < to) {
        // near enough for trim() to leave the fragment's start
        goal.at = goal.t - from < 20 ? goal.t : from + 0.001;
        return null;
      }
      // what comes next is not lost, only not here yet, or the file ends
      if (end > goal.t && k === b.length - 1 && end > to - 0.3) return goal.t;
      if (end > from && (end - start >= EDGE || !goal.i))
        return Math.max(start, Math.min(goal.t, end - EDGE));
      if (!goal.i) return b.length ? b.start(0) + 0.001 : goal.t;
      // The start of a fragment can be without sound until the one before is
      // there, and is then no place to stand either
      goal.i--;
      goal.t = Math.min(goal.t, from - 0.001);
    }
  };

  // Goes on with a step back that waits. What is a little before the frames
  // that are here shows the first of those, and still does when its own come:
  // then the place is asked for once more.
  Mp4Source.prototype.settle = function () {
    const { goal, video } = this;
    if (!goal) return;
    if (!video.paused || Math.abs(video.currentTime - goal.at) > 0.01) {
      this.goal = null;
      return;
    }
    const at = goal.at;
    const to = this.find();
    if (to !== null) {
      this.goal = null;
      this.backs = to;
      video.currentTime = to;
    } else if (goal.at !== at) video.currentTime = goal.at;
  };

  // Where the picture goes on in range i: pictures after lost ones may need
  // those, the next fragment's do not
  Mp4Source.prototype.after = function (i) {
    const start = this.sink.buffered.start(i);
    const next = this.head.refs.find((r) => r.time > start - 0.2);
    return Math.max(next ? next.time : 0, start);
  };

  // A browser waits at a place with no frames for ever, Chromium after its
  // clock ran on for 3 s. The picture goes on at the next frames there are.
  Mp4Source.prototype.hop = function () {
    const video = this.video;
    const b = this.sink.buffered;
    const t = video.currentTime;
    const rate = Math.max(1, video.playbackRate);
    // the start of the range the clock ran into, from before it
    if (video.seeking) this.ran = NaN;
    else
      for (let i = 1; i < b.length; i++)
        if (this.at < b.start(i) && t >= b.start(i)) this.ran = b.start(i);
    this.at = t;
    const plays = video.readyState > 2;
    if (this.goal || (video.paused && !video.seeking)) return;
    if (plays && video.seeking) return;
    // What plays stops short of the end, and shorter the faster it is. A
    // place that was asked for is where it is.
    const near = video.seeking || plays ? 0 : 0.2 * rate;
    // less than back()'s, which would else be sent on from where it went
    const edge = (i) => Math.min(EDGE - 0.05, (b.end(i) - b.start(i)) / 2);
    // after lost frames the last pictures can be later than the index's end
    const all = this.got.at >= this.head.length;
    for (let i = 0; i < b.length; i++) {
      const start = b.start(i);
      if (t >= start && t < b.end(i) - (plays ? 0 : near || edge(i))) {
        if (!plays && start === this.ran && t - start < 5 * rate)
          video.currentTime = this.after(i) + 0.001;
        return;
      }
      if (start > t) {
        if (plays && (!i || start - t < 0.3)) return;
        if (t < this.got.from - near || t >= this.got.at) return;
        const to = this.after(i);
        if (all || to < this.got.at) video.currentTime = to + 0.001;
        return;
      }
    }
  };

  // Whether it stands where frames were lost: what was read has none for it,
  // however far the index says that goes
  Mp4Source.prototype.dry = function () {
    const t = this.video.currentTime;
    if (this.video.readyState > 2) return false;
    const near = 0.2 * Math.max(1, this.video.playbackRate); // as in hop()
    const b = this.sink.buffered;
    for (let i = 0; i < b.length; i++)
      if (t >= b.start(i) - 0.1 && t < b.end(i) - near) return false;
    return true;
  };

  // Firefox calls lost frames buffered when a frame before them lasted longer
  // than they do, and waits there for ever. What stands though the fragment
  // after it is here goes on at that one. A slow device can need seconds for
  // the picture of a place that was asked for.
  Mp4Source.prototype.watch = function () {
    const { video, got } = this;
    const { refs, length } = this.head;
    const b = this.sink.buffered;
    const t = video.currentTime;
    const now = performance.now();
    const waits = video.readyState < 3 && (video.seeking || !video.paused);
    const holds = (x) => {
      for (let i = 0; i < b.length; i++)
        if (x >= b.start(i) && x < b.end(i)) return true;
      return false;
    };
    if (t !== this.stood || !waits || this.held || this.goal) {
      this.stood = t;
      this.since = now;
      return;
    }
    // A step back whose place is here, by the browser's word, and has no
    // picture: to the start of its fragment, then to the one before
    const back = Math.abs(t - this.backs) < 0.001 && holds(t);
    if (now - this.since < (video.seeking ? 5000 : 2000)) return;
    this.since = now;
    const first = refs[this.indexAt(t)].time;
    if (back && t > 0.01) {
      if (t > first + 0.01) video.currentTime = this.backs = first + 0.001;
      else video.currentTime = this.back(first - 0.001);
      return;
    }
    const next = refs.find((r) => r.time > t + 0.1);
    const read = t >= got.from && (next ? next.time : length) < got.at;
    if (next && (read || (holds(t) && holds(next.time + 0.2))))
      video.currentTime = next.time + 0.001;
  };

  // No reading while something else needs what the camera can send
  Mp4Source.prototype.hold = function (on) {
    this.held = on;
    this.at = NaN; // where it is then is no place the clock ran to
    if (on) this.stop();
    else this.pump();
  };

  Mp4Source.prototype.pump = function () {
    if (this.closed || !this.sink || this.held) return;
    this.settle();
    this.hop();
    if (this.later) return;
    if (this.goal) {
      const from = this.head.refs[this.goal.i].time;
      if (this.run && this.got.from <= from + 0.001 && this.got.at >= from)
        return;
      this.stop();
      this.start(from);
      return;
    }
    const t = this.video.currentTime;
    const end = this.readTo(t);
    if (this.run) {
      // it goes on while it brings what is wanted, or will soon
      if (end > t || (t >= this.got.from && t < this.got.at + 3)) return;
      this.stop();
    }
    if (end < this.head.length - 0.1) {
      if (end - t < AGAIN || this.outs || this.dry()) this.start(end);
    } else if (end > t) {
      // all is here up to the end, and without this a browser waits there
      if (this.media.readyState === "open" && !this.sink.updating) {
        // without the part of a fragment that a stopped request left: once
        // the stream has ended, start() cannot drop it
        this.sink.abort();
        this.media.endOfStream();
      }
    } else if (this.video.seeking) this.start(t); // its very end
  };

  Mp4Source.prototype.stop = function () {
    if (this.run) this.run.abort();
    this.run = null;
  };

  Mp4Source.prototype.start = async function (t) {
    const refs = this.head.refs;
    let i = this.indexAt(t + 0.01);
    const run = new AbortController();
    const from = refs[i].time;
    const got = this.got;
    const joined = from >= got.from && from <= got.at + 0.01;
    this.got = { from: joined ? got.from : from, at: from };
    this.run = run;
    try {
      await this.settled();
      if (this.run !== run) return;
      // drops the part of a fragment the request before left
      if (this.media.readyState === "open") this.sink.abort();
      // true: there is enough for now, or another request took over
      const add = async (data) => {
        await this.trim();
        await this.append(data, run);
        return this.run !== run;
      };
      const next = () => {
        i++;
        this.got.at = i < refs.length ? refs[i].time : this.head.length;
        this.settle();
        this.hop();
        if (i === refs.length) return false;
        if (this.got.at - this.video.currentTime <= AHEAD || this.dry())
          return false;
        this.stop();
        return true;
      };
      while (i < refs.length) {
        if (this.bad.has(i)) {
          if (next()) return;
          continue;
        }
        const data = recall(this.keyOf(i));
        if (data) {
          if ((await add(data)) || next()) return;
          continue;
        }
        // up to the next one that is here
        let last = i;
        while (
          last + 1 < refs.length &&
          !this.bad.has(last + 1) &&
          !kept.has(this.keyOf(last + 1))
        )
          last++;
        const response = await this.read(
          refs[i].offset,
          this.endOf(last) - 1,
          run.signal,
        );
        const reader = response.body.getReader();
        let left = Number(response.headers.get("Content-Length"));
        let parts = [];
        let size = 0;
        while (i <= last) {
          const { done, value } = await soon(reader.read()).catch((e) => {
            throw e.kind ? e : fault("broken");
          });
          if (this.run !== run) return;
          if (done) {
            // Firefox ends an answer that broke off as if it were whole
            if (left > 0) throw fault("broken");
            throw fault("short");
          }
          left -= value.length;
          if (await add(value)) return;
          let at = 0;
          while (at < value.length && i <= last) {
            const whole = this.endOf(i) - refs[i].offset;
            const part = value.subarray(at, at + whole - size);
            parts.push(part);
            size += part.length;
            at += part.length;
            if (size < whole) break;
            keep(this.keyOf(i), parts, whole);
            this.tries = 0;
            parts = [];
            size = 0;
            if (next()) return;
          }
        }
      }
      this.run = null;
      await this.settled();
      if (!this.closed && this.media.readyState === "open")
        this.media.endOfStream();
    } catch (e) {
      if (this.run !== run || this.closed) return;
      while (e.size && i && e.size < this.endOf(i - 1)) i--;
      if (e.kind === "short" && i) {
        this.cut(i, run);
        return;
      }
      run.abort();
      this.run = null;
      if (e.kind === "away") this.again(this.waits(), this.pump);
      else if (e.kind === "refused" || e.kind === "short") this.giveUp();
      else if (++this.tries <= (this.bad.size ? 1 : 3))
        this.again(this.tries, this.pump);
      else if (e.kind === "broken") {
        // the card cannot read it: the picture goes on after it
        this.bad.add(i);
        this.tries = 0;
        this.pump();
      } else this.giveUp();
    }
  };

  // Fragment i is not whole in the file, which ends before it
  Mp4Source.prototype.cut = async function (i, run) {
    const { head, media, sink } = this;
    head.length = head.refs[i].time;
    head.end = head.refs[i].offset;
    head.refs.length = i;
    await this.settled();
    if (this.run !== run || this.closed) return;
    if (media.readyState === "open") {
      // the part of a fragment, and the pictures it brought
      sink.abort();
      sink.remove(head.length, Infinity);
      await this.settled();
      if (this.run !== run || this.closed) return;
      const b = sink.buffered;
      const end = b.length ? b.end(b.length - 1) : 0;
      if (end > head.length - 0.1) media.endOfStream();
      else media.duration = Math.max(end, head.length);
    }
    this.run = null;
    this.pump();
  };

  // A file being written has another URL each time, and the same fragments
  Mp4Source.prototype.keyOf = function (i) {
    const from = this.head.refs[i].offset;
    return `${this.url.split("&at=")[0]} ${from}-${this.endOf(i)}`;
  };

  // Where a fragment ends in the file
  Mp4Source.prototype.endOf = function (i) {
    const next = this.head.refs[i + 1];
    return next ? next.offset : this.head.end;
  };

  Mp4Source.prototype.trim = async function () {
    await this.settled();
    const b = this.sink.buffered;
    const keep = this.video.currentTime - BEHIND;
    if (b.length && b.start(0) < keep - 10) {
      this.sink.remove(0, keep);
      this.got.from = Math.max(this.got.from, keep);
      await this.settled();
    }
  };

  // Whether the length is the index's, not what the browser found so far
  Mp4Source.prototype.indexed = function () {
    return !!this.head && !this.closed;
  };

  // The browser's own way, from where it was
  Mp4Source.prototype.giveUp = function () {
    const t = this.video.currentTime;
    this.close();
    this.video.src = this.url;
    if (t) this.video.currentTime = t;
  };

  Mp4Source.prototype.close = function () {
    this.closed = true;
    this.asking.abort();
    clearTimeout(this.later);
    clearInterval(this.watching);
    this.stop();
    ["timeupdate", "seeking", "waiting"].forEach((type) =>
      this.video.removeEventListener(type, this.pump),
    );
  };

  Mp4Source.readHead = readHead;
  Mp4Source.soon = soon;
  window.Mp4Source = Mp4Source;
})();
