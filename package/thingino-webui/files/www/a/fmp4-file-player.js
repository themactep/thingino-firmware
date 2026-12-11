// Plays a recorded fMP4 file through MSE. The recorder writes fragmented MP4
// (init segment plus moof/mdat fragments), which a plain <video> element cannot
// play; the browser needs Media Source Extensions, exactly as the live preview.
//
// The file is streamed and each fragment is appended as it arrives, so playback
// starts after the init segment rather than after the whole clip, and only a
// window of the recording is ever held in the SourceBuffer. A playback that is
// superseded (modal closed, another file opened) is aborted, so a slow fetch
// cannot come back later and take over the element.
(function () {
  "use strict";

  const MSE = window.ManagedMediaSource || window.MediaSource;
  const F = window.ThinginoFmp4;
  const SETTLE_TIMEOUT_MS = 15000;
  // Drop played ranges once the play head is this far past them.
  const EVICT_MARGIN_S = 10;
  // Stop appending while this much is buffered ahead of the play head.
  const MAX_AHEAD_S = 60;

  let current = null; // AbortController of the running playback
  let generation = 0;

  function settle(target, evt) {
    return new Promise((resolve) => {
      const cleanup = () => {
        target.removeEventListener(evt, done);
        target.removeEventListener("error", fail);
        clearTimeout(timer);
      };
      const done = () => {
        cleanup();
        resolve(true);
      };
      const fail = () => {
        cleanup();
        resolve(false);
      };
      target.addEventListener(evt, done, { once: true });
      target.addEventListener("error", fail, { once: true });
      const timer = setTimeout(fail, SETTLE_TIMEOUT_MS);
    });
  }

  // Next whole box at `off`, or null when it is not fully buffered yet.
  function boxAt(buf, off) {
    if (off + 8 > buf.length) return null;
    let size =
      (buf[off] << 24) |
      (buf[off + 1] << 16) |
      (buf[off + 2] << 8) |
      buf[off + 3];
    let header = 8;
    if (size === 1) {
      if (off + 16 > buf.length) return null;
      size = Number(
        (BigInt(buf[off + 8]) << 56n) |
          (BigInt(buf[off + 9]) << 48n) |
          (BigInt(buf[off + 10]) << 40n) |
          (BigInt(buf[off + 11]) << 32n) |
          (BigInt(buf[off + 12]) << 24n) |
          (BigInt(buf[off + 13]) << 16n) |
          (BigInt(buf[off + 14]) << 8n) |
          BigInt(buf[off + 15]),
      );
      header = 16;
    } else if (size === 0) {
      size = buf.length - off;
    }
    if (size < header || off + size > buf.length) return null;
    return {
      type: String.fromCharCode(
        buf[off + 4],
        buf[off + 5],
        buf[off + 6],
        buf[off + 7],
      ),
      size: size,
    };
  }

  // Read the file as a stream, calling onInit with the init segment as soon as
  // ftyp+moov are complete and onFrag for every moof+mdat that follows.
  async function streamFile(url, signal, onInit, onFrag) {
    const resp = await fetch(url, { cache: "no-store", signal: signal });
    if (!resp.ok || !resp.body) throw new Error("http " + resp.status);
    const reader = resp.body.getReader();
    let buf = new Uint8Array(0);
    let pos = 0;
    let initDone = false;
    for (;;) {
      const step = await reader.read();
      if (signal.aborted) throw new Error("aborted");
      if (step.done) break;
      const value = step.value;
      const merged = new Uint8Array(buf.length - pos + value.length);
      merged.set(buf.subarray(pos), 0);
      merged.set(value, buf.length - pos);
      buf = merged;
      pos = 0;
      for (;;) {
        const box = boxAt(buf, pos);
        if (!box) break;
        if (!initDone) {
          if (box.type === "ftyp" || box.type === "moov") {
            pos += box.size;
            continue;
          }
          // Everything up to here is the init segment; buf still holds the
          // boxes parsed in earlier chunks, so they are not lost.
          onInit(buf.slice(0, pos));
          initDone = true;
        }
        if (box.type === "moof") {
          const mdat = boxAt(buf, pos + box.size);
          if (!mdat) break;
          onFrag(buf.slice(pos, pos + box.size + mdat.size));
          pos += box.size + mdat.size;
        } else {
          pos += box.size;
        }
      }
      // Only the unparsed tail is kept; before the init segment is complete
      // nothing is dropped, since those bytes are part of it.
      if (initDone) buf = buf.slice(pos);
      pos = 0;
    }
    if (!initDone) throw new Error("no init segment");
  }

  function cancel() {
    generation++;
    if (current) {
      current.abort();
      current = null;
    }
  }

  async function play(video, url) {
    if (!MSE || !F) return false;
    cancel();
    const ctrl = new AbortController();
    const gen = ++generation;
    current = ctrl;
    const stale = () => gen !== generation || ctrl.signal.aborted;

    const mediaSource = new MSE();
    const msUrl = URL.createObjectURL(mediaSource);

    let sourceBuffer = null;
    let lastEvict = -1;
    const evict = () => {
      if (!sourceBuffer || !sourceBuffer.buffered.length) return;
      const now = video.currentTime;
      if (now - lastEvict < 5) return;
      lastEvict = now;
      const end = now - EVICT_MARGIN_S;
      if (end > 0) {
        try {
          sourceBuffer.remove(0, end);
        } catch (e) {
          /* range already gone */
        }
      }
    };

    const fail = () => {
      video.removeEventListener("timeupdate", evict);
      try {
        URL.revokeObjectURL(msUrl);
      } catch (e) {
        /* already gone */
      }
      if (current === ctrl) current = null;
      return false;
    };

    video.addEventListener("timeupdate", evict);

    const opened = settle(mediaSource, "sourceopen");
    video.src = msUrl;
    if (!(await opened)) return fail();
    if (stale()) return fail();

    const append = async (data) => {
      if (stale()) throw new Error("superseded");
      try {
        sourceBuffer.appendBuffer(data);
      } catch (e) {
        throw new Error("append");
      }
      if (!(await settle(sourceBuffer, "updateend"))) throw new Error("append");
      // Keep the buffered window bounded: wait for the play head to catch up.
      // Skip the cap while paused, or a blocked autoplay would stall the load.
      for (;;) {
        if (video.paused) break;
        if (!sourceBuffer.buffered.length) break;
        const ahead =
          sourceBuffer.buffered.end(sourceBuffer.buffered.length - 1) -
          video.currentTime;
        if (ahead <= MAX_AHEAD_S) break;
        await new Promise((resolve) => setTimeout(resolve, 250));
        if (stale()) throw new Error("superseded");
      }
    };

    try {
      await streamFile(
        url,
        ctrl.signal,
        async (init) => {
          const info = F.codecFromInit(init);
          if (!info || !info.mime) throw new Error("codec");
          try {
            sourceBuffer = mediaSource.addSourceBuffer(info.mime);
          } catch (e) {
            throw new Error("addSourceBuffer");
          }
          sourceBuffer.mode = "segments";
          await append(init);
        },
        async (frag) => {
          await append(frag);
        },
      );
      if (stale()) return fail();
      mediaSource.endOfStream();
    } catch (e) {
      return fail();
    }

    return true;
  }

  window.ThinginoFmp4FilePlayer = {
    available: !!(MSE && F),
    play: play,
    cancel: cancel,
  };
})();
