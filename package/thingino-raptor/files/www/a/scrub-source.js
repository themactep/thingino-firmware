// The picture under the pointer while the timeline is dragged, from keyframes
// alone: set files [{ start, len, path }], call aim(), and rest() or close().
(function () {
  "use strict";

  const PIECES = "/x/json-scrub.cgi?";
  const HEAD = 4096; // bytes that hold ftyp and moov
  const EACH = 14; // and a second of the sidx, with a keyframe in it
  const SHORT = 300; // seconds: rmr leaves room for the length it was set to
  const TOP = 1048576; // the most the camera sends in a piece
  const AT_ONCE = 2; // requests: one is read while the other's script starts
  const MOST = 16; // keyframes in a request
  const FILES = 4; // heads in a request
  const LATE = 0.35; // seconds a request should take, so it follows the pointer
  const KEEP = 90e6; // bytes in the Media Source: Firefox's holds 100 MB
  const HOLD = 0.2; // seconds a picture lasts in the Media Source
  const STUCK = 1500; // ms after which a seek is given up
  const PAUSE = 1000; // ms before asking again after a failure, then twice that
  const LONGEST = 8000; // and no longer than this
  const TRIES = 3; // failures of a piece, or of the Media Source, before it is left
  const SPOILT = 12; // keyframes the browser cannot take, before it is all left
  const HURT = 3; // of them in a file, before that file is left
  const SLOW = 5000; // ms for the browser to take a piece in
  const ASTRAY = "not a piece"; // an answer that is out of step

  const Mp4 = window.Mp4Source;

  function box(type, ...parts) {
    const size = parts.reduce((n, p) => n + p.byteLength, 8);
    const out = new Uint8Array(size);
    new DataView(out.buffer).setUint32(0, size);
    for (let i = 0; i < 4; i++) out[4 + i] = type.charCodeAt(i);
    let at = 8;
    parts.forEach((p) => {
      out.set(p, at);
      at += p.byteLength;
    });
    return out;
  }

  function words(...list) {
    const out = new DataView(new ArrayBuffer(list.length * 4));
    list.forEach((n, i) => out.setUint32(i * 4, n >>> 0));
    return new Uint8Array(out.buffer);
  }

  // Each box between two places: its type, start and end
  function* boxes(bytes, from, to) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    while (from + 8 <= to) {
      const size = view.getUint32(from);
      if (size < 8 || from + size > to) return;
      yield {
        type: String.fromCharCode(...bytes.subarray(from + 4, from + 8)),
        from,
        to: from + size,
        view,
      };
      from += size;
    }
  }

  function inner(bytes, outer, type) {
    for (const b of boxes(bytes, outer.from + 8, outer.to))
      if (b.type === type) return b;
    return null;
  }

  // How much of the file holds its index, where what was read ends inside it:
  // rmr leaves room for the length it was set to, not the one the file has
  function indexEnd(bytes) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    for (let at = 0; at + 8 <= bytes.length;) {
      const size = view.getUint32(at);
      if (size < 8) return 0;
      if (String.fromCharCode(...bytes.subarray(at + 4, at + 8)) === "sidx")
        return at + size > bytes.length ? at + size : 0;
      at += size;
    }
    return 0;
  }

  // The file's start with its video track alone: a Media Source waits for
  // sound where a track of it is promised. { init, track, scale }
  function pictureOnly(bytes) {
    let first = null;
    let track = 0;
    let scale = 0;
    for (const b of boxes(bytes, 0, bytes.length)) {
      if (b.type === "ftyp") first = bytes.subarray(b.from, b.to);
      if (b.type !== "moov") continue;
      const parts = [];
      for (const m of boxes(bytes, b.from + 8, b.to)) {
        if (m.type === "mvhd") parts.push(bytes.subarray(m.from, m.to));
        if (m.type !== "trak") continue;
        const mdia = inner(bytes, m, "mdia");
        const hdlr = mdia && inner(bytes, mdia, "hdlr");
        if (!hdlr || hdlr.view.getUint32(hdlr.from + 16) !== 0x76696465)
          continue; // not "vide"
        const tkhd = inner(bytes, m, "tkhd");
        const mdhd = inner(bytes, mdia, "mdhd");
        const long = (h) => (bytes[h.from + 8] ? 8 : 0);
        track = tkhd.view.getUint32(tkhd.from + 20 + long(tkhd));
        scale = mdhd.view.getUint32(mdhd.from + 20 + long(mdhd));
        parts.push(bytes.subarray(m.from, m.to));
      }
      if (!first || !track || !scale) return null;
      const trex = box("trex", words(0, track, 1, 0, 0, 0));
      const moov = box("moov", ...parts, box("mvex", trex));
      const init = new Uint8Array(first.length + moov.length);
      init.set(first);
      init.set(moov, first.length);
      return { init, track, scale };
    }
    return null;
  }

  // Where the first picture of a fragment is in it: { from, size }
  function keyframe(bytes, track) {
    const moof = boxes(bytes, 0, bytes.length).next().value;
    if (!moof || moof.type !== "moof") return null;
    for (const traf of boxes(bytes, moof.from + 8, moof.to)) {
      if (traf.type !== "traf") continue;
      const tfhd = inner(bytes, traf, "tfhd");
      const trun = inner(bytes, traf, "trun");
      if (!tfhd || !trun) continue;
      if (tfhd.view.getUint32(tfhd.from + 12) !== track) continue;
      const flags = trun.view.getUint32(trun.from + 8) & 0xffffff;
      if (!(flags & 1) || !(flags & 0x200)) return null;
      let at = trun.from + 16;
      const from = trun.view.getInt32(at);
      at += 4;
      if (flags & 4) at += 4;
      if (flags & 0x100) at += 4;
      return { from, size: trun.view.getUint32(at) };
    }
    return null;
  }

  // A fragment of one keyframe, twice: a hardware decoder (Chrome on Windows)
  // gives a picture out only when the next one comes.
  function single(head, number, time, data) {
    const at = Math.round(time * head.scale);
    const lasts = Math.round((HOLD / 2) * head.scale);
    const sample = [lasts, data.length, 0x02000000];
    const make = (offset) =>
      box(
        "moof",
        box("mfhd", words(0, number)),
        box(
          "traf",
          box("tfhd", words(0x020000, head.track)),
          box("tfdt", words(0x01000000, Math.floor(at / 2 ** 32), at)),
          // offset, then length, size and flags of each sample
          box("trun", words(0x000701, 2, offset, ...sample, ...sample)),
        ),
      );
    const moof = make(make(0).length + 8);
    return [moof, box("mdat", data, data)];
  }

  // The answer's pieces as they come: a line with the length, then the bytes
  async function* pieces(response) {
    const reader = response.body.getReader();
    let held = new Uint8Array(0);
    const more = async () => {
      const { done, value } = await reader.read();
      if (done) return false;
      const next = new Uint8Array(held.length + value.length);
      next.set(held);
      next.set(value, held.length);
      held = next;
      return true;
    };
    for (;;) {
      let end;
      while ((end = held.indexOf(10)) < 0) if (!(await more())) return;
      const size = Number(String.fromCharCode(...held.subarray(0, end)));
      if (!Number.isInteger(size)) throw new Error(ASTRAY);
      while (held.length < end + 1 + size) if (!(await more())) return;
      yield held.slice(end + 1, end + 1 + size);
      held = held.slice(end + 1 + size);
    }
  }

  function ScrubSource(video, dayFrom) {
    this.video = video;
    this.from = dayFrom;
    this.files = [];
    this.heads = new Map(); // by path; null for a file without an index
    this.asked = new Set(); // heads and keyframes on their way
    this.adding = new Set(); // keyframes on their way into the Media Source
    this.pictures = []; // { id, t, size } by time
    this.sought = null; // the id of the one last gone to
    this.spoilt = 0;
    this.hurt = new Map(); // how many of them, by path
    this.sizes = new Map(); // a stream's last keyframes, with their boxes
    this.rate = 0; // bytes a second, as measured
    this.runs = new Set();
    this.queue = Promise.resolve();
    this.number = 0;
    this.failed = new Map(); // failures by head or keyframe
    this.headSize = new Map(); // by path, where the usual was not enough
    this.pause = 0; // ms, while the camera refuses or does not answer
    this.notBefore = 0;
    this.resets = 0;
    this.quotas = 0;
    this.soughtAt = 0;
    this.want = null;
    this.closed = false;
    this.keep = KEEP;
    this.largest = 0; // of the pictures so far
    this.broken = !window.MediaSource || !Mp4 || !Mp4.readHead;
  }

  const P = ScrubSource.prototype;

  P.aim = function (t, width, pixel, first) {
    const was = this.want;
    const ahead = was ? t - was.t || was.ahead : 0;
    this.want = { t, width, pixel, ahead, first };
    this.show();
    this.pump();
  };

  P.rest = function () {
    this.want = null;
    this.runs.forEach((run) => run.abort());
  };

  P.close = function () {
    this.closed = true;
    this.rest();
    clearTimeout(this.timer);
    this.video.removeEventListener("seeked", this.onSeeked);
    this.video.removeEventListener("error", this.onError);
    this.video.removeAttribute("src");
    this.video.load();
  };

  // The picture nearest to a moment
  P.nearest = function (t) {
    const list = this.pictures;
    let low = 0;
    let high = list.length;
    while (low < high) {
      const middle = (low + high) >> 1;
      if (list[middle].t < t) low = middle + 1;
      else high = middle;
    }
    const a = list[low - 1];
    const b = list[low];
    return !a || (b && b.t - t < t - a.t) ? b : a;
  };

  // One seek at a time: the next goes to where the pointer is by then
  P.show = function () {
    if (!this.want || !this.sink) return;
    const now = performance.now();
    if (this.video.seeking && now - this.soughtAt < STUCK) return;
    const best = this.nearest(this.want.t);
    if (!best) return;
    const at = best.t - this.from + 0.001;
    if (Math.abs(this.video.currentTime - at) > 0.0005) {
      this.sought = best.id;
      this.soughtAt = now;
      this.video.currentTime = at;
    }
  };

  // Whether the place can be shown: false in a file that turned out to have
  // no index, or a codec this browser does not play
  P.can = function (t) {
    const file = this.files[this.fileAt(t)];
    return !file || this.heads.get(file.path) !== null;
  };

  P.fileAt = function (t) {
    return this.files.findIndex((f) => t >= f.start && t < f.start + f.len);
  };

  P.near = function (t, seconds) {
    const best = this.nearest(t);
    return !!best && Math.abs(best.t - t) <= seconds;
  };

  // The keyframe that is on screen at a moment, or null
  P.keyAt = function (t) {
    const file = this.files[this.fileAt(t)];
    const head = file && this.heads.get(file.path);
    if (!head) return null;
    const refs = head.refs;
    let low = 0;
    let high = refs.length - 1;
    while (low < high) {
      const middle = (low + high + 1) >> 1;
      if (refs[middle].time <= t - file.start) low = middle;
      else high = middle - 1;
    }
    // the Media Source begins with the day, a file can begin before it
    if (file.start + refs[low].time < this.from) return null;
    const next = refs[low + 1];
    return {
      id: file.path + " " + low,
      ref: low,
      known: refs[low].size,
      t: file.start + refs[low].time,
      path: file.path,
      offset: refs[low].offset,
      room: (next ? next.offset : head.end) - refs[low].offset,
      head,
    };
  };

  // What to ask for to have most keyframes of a stream whole
  P.sizeOf = function (stream) {
    const sizes = this.sizes.get(stream);
    if (!sizes) return 98304;
    const sorted = sizes.slice().sort((a, b) => a - b);
    return Math.ceil(sorted[Math.floor((sorted.length - 1) * 0.8)] * 1.06);
  };

  // What to ask for next: heads of the files around the pointer, the keyframe
  // under it and where it will soon be, then ever finer rows over the view.
  P.plan = function () {
    const { t, width, pixel, ahead, first } = this.want;
    const heads = [];
    const keys = [];
    const taken = new Set();
    const a = t - width;
    const b = t + width;
    this.files
      .filter((f) => f.start < b && f.start + f.len > a)
      .map((f) => ({
        f,
        far: Math.max(f.start - t, t - f.start - f.len, 0),
      }))
      .sort((x, y) => x.far - y.far)
      .forEach(({ f }) => {
        if (heads.length >= FILES) return;
        if (!this.heads.has(f.path) && !this.asked.has(f.path)) heads.push(f);
      });
    // Full, a picture comes in for the farthest one: only for a place much
    // nearer than that, or the two would take turns for as long as it is held
    const list = this.pictures;
    const room = this.keep - this.held();
    let budget = Math.max(65536, Math.min(this.rate * LATE, this.keep / 4));
    const largest = list.reduce((n, p) => Math.max(n, p.size), 0);
    const reach =
      list.length && room < Math.max(this.keep / 5, largest * 2)
        ? Math.max(t - list[0].t, list[list.length - 1].t - t) / 2
        : Infinity;
    const add = (at, apart) => {
      if (keys.length >= MOST || budget <= 0) return;
      if (Math.abs(at - t) > reach) return;
      const near = this.nearest(at);
      if (near && Math.abs(near.t - at) <= apart) return;
      const key = this.keyAt(at);
      if (!key || this.asked.has(key.id) || taken.has(key.id)) return;
      if (this.adding.has(key.id)) return;
      if (this.failed.get(key.id) >= TRIES) return;
      if (near && near.t === key.t) return;
      // a grid finer than the keyframes finds the same one again
      if (this.pictures.some((p) => p.t === key.t)) return;
      key.size = Math.min(
        key.room,
        TOP,
        key.known || this.sizeOf(key.head.stream),
      );
      taken.add(key.id);
      keys.push(key);
      budget -= key.size;
    };
    add(t, pixel);
    if (ahead) {
      const way = Math.sign(ahead) * pixel;
      for (const n of [24, 60, 120]) add(t + way * n, pixel * 8);
    }
    for (const parts of first ? [12] : [12, 24, 48, 96, 192]) {
      const each = width / parts;
      if (each < pixel * 2) break;
      const middle = Math.round(t / each);
      for (let i = 0; i <= parts / 2; i++) {
        add((middle + i) * each, each * 0.6);
        if (i) add((middle - i) * each, each * 0.6);
      }
      if (budget <= 0) break;
    }
    return { heads, keys };
  };

  P.pump = function () {
    if (this.closed || this.broken || !this.want) return;
    if (performance.now() < this.notBefore) return;
    while (this.runs.size < AT_ONCE) {
      const { heads, keys } = this.plan();
      if (!heads.length && !keys.length) return;
      this.run(heads, keys);
    }
  };

  P.run = async function (heads, keys) {
    const run = new AbortController();
    this.runs.add(run);
    const ids = heads.map((f) => f.path).concat(keys.map((k) => k.id));
    ids.forEach((id) => this.asked.add(id));
    const list = heads
      .map((f) => {
        const size =
          this.headSize.get(f.path) ||
          HEAD + Math.ceil(Math.max(f.len, SHORT)) * EACH;
        return `${f.path}:0-${Math.min(size, f.size, TOP)}`;
      })
      .concat(keys.map((k) => `${k.path}:${k.offset}-${k.size}`));
    let failed = false;
    let after = 0; // ms the camera asks to wait
    let short = false; // the answer ended early, and not the connection
    let i = -1; // the piece that is read: none before there is an answer
    try {
      const response = await fetch(PIECES + list.join(";"), {
        cache: "no-store",
        signal: run.signal,
      });
      if (!response.ok) {
        after = Number(response.headers.get("Retry-After")) * 1000 || 0;
        throw new Error("status " + response.status);
      }
      i = 0;
      let bytes = 0;
      const began = performance.now();
      for await (const data of pieces(response)) {
        this.failed.delete(ids[i]);
        const from = heads[i] || keys[i - heads.length];
        try {
          if (i < heads.length) this.takeHead(from, data);
          else this.takeKey(from, data);
        } catch (e) {
          this.heads.set(from.path, null); // not as rmr writes it
        }
        if (i >= heads.length) bytes += data.length;
        i++;
      }
      if (i < list.length) {
        short = true;
        throw new Error("not all of it");
      }
      const took = (performance.now() - began) / 1000;
      if (bytes > 65536 && took > 0.01)
        this.rate = this.rate
          ? this.rate * 0.6 + (bytes / took) * 0.4
          : bytes / took;
    } catch (e) {
      failed = !run.signal.aborted;
      if (e.message === ASTRAY) short = true;
      // a piece the card does not give is not asked for again and again
      if (failed && short) {
        const times = (this.failed.get(ids[i]) || 0) + 1;
        this.failed.set(ids[i], times);
        if (times >= TRIES && i < heads.length) this.heads.set(ids[i], null);
      }
    }
    ids.forEach((id) => this.asked.delete(id));
    this.runs.delete(run);
    if (failed) {
      const now = performance.now();
      if (now >= this.notBefore) {
        // once for the requests that ran at the same time
        this.pause = Math.min(LONGEST, this.pause ? this.pause * 2 : PAUSE);
        const wait = Math.max(this.pause, after);
        this.notBefore = now + wait;
        clearTimeout(this.timer);
        this.timer = setTimeout(() => this.pump(), wait + 10);
      }
    } else {
      if (i === list.length) this.pause = 0;
      this.pump();
    }
  };

  P.takeHead = function (file, data) {
    let head = null;
    const end = indexEnd(data);
    if (end && end <= TOP && !this.headSize.has(file.path)) {
      this.headSize.set(file.path, end); // it is asked for again
      return;
    }
    if (data.length) {
      const read = Mp4.readHead(data.slice().buffer);
      const only = read && pictureOnly(data.subarray(0, read.init));
      if (only) {
        head = Object.assign(read, only);
        head.mime = read.mime.replace(/,[^"]*/, "");
        head.stream = file.stream;
        if (!window.MediaSource.isTypeSupported(head.mime)) head = null;
      }
    }
    this.heads.set(file.path, head);
  };

  P.takeKey = function (key, data) {
    const place = data.length ? keyframe(data, key.head.track) : null;
    if (!place) {
      // not a fragment: the file is not read again
      this.heads.set(key.path, null);
      return;
    }
    const end = place.from + place.size;
    const sizes = this.sizes.get(key.head.stream) || [];
    this.sizes.set(key.head.stream, sizes.concat(end).slice(-8));
    if (end > data.length) {
      // it is asked for again, at the size it has
      if (end > TOP) this.heads.set(key.path, null);
      // more than its fragment has: a damaged one
      else if (end > key.room) this.failed.set(key.id, TRIES);
      else key.head.refs[key.ref].size = end;
      return;
    }
    this.put(key, data.subarray(place.from, end));
  };

  P.settled = function () {
    if (!this.sink.updating) return Promise.resolve();
    return new Promise((done, not) => {
      const timer = setTimeout(() => not(new Error("no end")), SLOW);
      const end = () => {
        clearTimeout(timer);
        done();
      };
      this.sink.addEventListener("updateend", end, { once: true });
    });
  };

  P.start = function (mime) {
    return new Promise((done, not) => {
      this.media = new window.MediaSource();
      const url = URL.createObjectURL(this.media);
      this.media.addEventListener(
        "sourceopen",
        () => {
          URL.revokeObjectURL(url);
          try {
            this.sink = this.media.addSourceBuffer(mime);
            this.mime = mime;
            // "updateend" comes after an error too
            this.refused = false;
            this.sink.addEventListener("error", () => (this.refused = true));
            this.media.duration = 90000 + 3600;
            done();
          } catch (e) {
            not(e);
          }
        },
        { once: true },
      );
      if (!this.onSeeked) {
        this.onSeeked = () => this.show();
        this.video.addEventListener("seeked", this.onSeeked);
        // a picture that was taken in and cannot be decoded
        this.onError = () => {
          this.queue = this.queue.then(() => {
            if (this.media && this.video.error) this.restart(this.sought);
          });
        };
        this.video.addEventListener("error", this.onError);
      }
      this.video.src = url;
    });
  };

  // A Media Source with an error is of no more use: a new one, and the pictures
  // are read again, without the one that did it where that is known
  P.restart = function (id) {
    if (this.closed) return;
    if (id) {
      this.failed.set(id, TRIES);
      const path = id.slice(0, id.lastIndexOf(" "));
      const hurt = (this.hurt.get(path) || 0) + 1;
      this.hurt.set(path, hurt);
      if (hurt >= HURT) this.heads.set(path, null);
    }
    if (id ? ++this.spoilt > SPOILT : ++this.resets > TRIES) this.broken = true;
    this.media = this.sink = this.init = this.mime = this.sought = null;
    this.pictures = [];
    this.refused = false;
    this.pump();
  };

  P.put = function (key, data) {
    this.adding.add(key.id);
    this.queue = this.queue
      .then(async () => {
        if (this.closed || this.broken) return;
        if (!this.heads.get(key.path)) return;
        if (!this.media) await this.start(key.head.mime);
        const add = async (bytes) => {
          this.sink.appendBuffer(bytes);
          await this.settled();
          if (this.refused) throw new Error("refused");
        };
        // main and sub can have a codec each
        if (this.mime !== key.head.mime) {
          this.sink.changeType(key.head.mime);
          this.mime = key.head.mime;
        }
        if (this.init !== key.head.init) {
          // where its start is not taken, none of the file's pictures are
          await add(key.head.init).catch((e) => {
            if (this.refused) this.heads.set(key.path, null);
            throw e;
          });
          this.init = key.head.init;
        }
        const [moof, mdat] = single(
          key.head,
          ++this.number,
          key.t - this.from,
          data,
        );
        try {
          await add(moof);
          await add(mdat);
        } catch (e) {
          if (e.name !== "QuotaExceededError" || ++this.quotas > 9) throw e;
          // this browser holds less: half of what is there, from now on. The
          // fragment may be there in part, so the parser starts anew
          this.limit(this.held() / 2);
          this.sink.abort();
          await this.trim();
          return;
        }
        const list = this.pictures;
        let i = list.length;
        while (i && list[i - 1].t > key.t) i--;
        list.splice(i, 0, { id: key.id, t: key.t, size: mdat.length });
        this.largest = Math.max(this.largest, mdat.length);
        this.compare();
        await this.trim();
        this.show();
      })
      .catch(() => {
        // this one, or the one on screen that could not be decoded
        const id = this.refused ? key.id : this.video.error && this.sought;
        this.restart(id);
      })
      .then(() => {
        this.adding.delete(key.id);
        this.pump();
      });
  };

  P.held = function () {
    return this.pictures.reduce((n, p) => n + p.size, 0);
  };

  // A browser with less room than KEEP can let go of pictures without a word:
  // they are taken off the list, and no more is kept than it does
  P.compare = function () {
    const { buffered } = this.sink;
    const ranges = [];
    for (let i = 0; i < buffered.length; i++)
      ranges.push([buffered.start(i), buffered.end(i)]);
    let i = 0;
    const list = this.pictures;
    const there = list.filter((p, n) => {
      const at = p.t - this.from;
      while (i < ranges.length && ranges[i][1] < at + HOLD - 0.01) i++;
      if (i < ranges.length && ranges[i][0] <= at + 0.001) return true;
      // one that begins within this one took a part of it
      const next = list[n + 1];
      const last = list[n - 1];
      return (next && next.t - p.t < HOLD) || (last && p.t - last.t < HOLD);
    });
    if (there.length === list.length) return;
    this.pictures = there;
    this.limit(this.held());
  };

  // Room for a few is always kept: fewer would be read over and over
  P.limit = function (size) {
    this.keep = Math.min(this.keep, Math.max(size, this.largest * 4));
  };

  // The pictures farthest from the pointer go first
  P.trim = async function () {
    const list = this.pictures;
    let sum = this.held();
    while (sum > this.keep && this.want && list.length > 1) {
      const last = list[list.length - 1];
      const far = this.want.t - list[0].t > last.t - this.want.t;
      const gone = far ? list.shift() : list.pop();
      sum -= gone.size;
      const at = gone.t - this.from;
      this.sink.remove(Math.max(0, at - 0.01), at + HOLD);
      await this.settled();
    }
  };

  window.ScrubSource = ScrubSource;
})();
