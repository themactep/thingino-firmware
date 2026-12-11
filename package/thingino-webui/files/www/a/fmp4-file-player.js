// Plays a recorded fMP4 file through MSE. The recorder writes fragmented MP4
// (init segment plus moof/mdat fragments), which a plain <video> element cannot
// play; the browser needs Media Source Extensions, exactly as the live preview.
(function () {
  "use strict";

  const MSE = window.ManagedMediaSource || window.MediaSource;
  const F = window.ThinginoFmp4;
  const SETTLE_TIMEOUT_MS = 15000;
  let objectUrl = null;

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

  // Split a complete file into its init segment (ftyp+moov) and the moof+mdat
  // fragments that follow it.
  function splitSegments(buf) {
    const frags = [];
    let off = 0;
    let ftypEnd = -1;
    let moovEnd = -1;
    while (true) {
      const box = F.boxAt(buf, off);
      if (!box) break;
      if (box.type === "ftyp") {
        ftypEnd = off + box.size;
      } else if (box.type === "moov" && ftypEnd >= 0 && off === ftypEnd) {
        moovEnd = off + box.size;
      } else if (box.type === "moof") {
        const mdat = F.boxAt(buf, off + box.size);
        if (!mdat || mdat.type !== "mdat") break;
        frags.push(buf.subarray(off, off + box.size + mdat.size).slice());
        off += box.size + mdat.size;
        continue;
      }
      off += box.size;
    }
    if (moovEnd <= 0) return null;
    return { init: buf.subarray(0, moovEnd).slice(), frags: frags };
  }

  async function play(video, url) {
    if (!MSE || !F) return false;

    let buf;
    try {
      const resp = await fetch(url, { cache: "no-store" });
      if (!resp.ok) return false;
      buf = new Uint8Array(await resp.arrayBuffer());
    } catch (e) {
      return false;
    }

    const parts = splitSegments(buf);
    if (!parts || !parts.frags.length) return false;
    const info = F.codecFromInit(parts.init);
    if (!info || !info.mime) return false;

    const mediaSource = new MSE();
    const url2 = URL.createObjectURL(mediaSource);
    const opened = settle(mediaSource, "sourceopen");
    video.src = url2;
    if (!(await opened)) {
      URL.revokeObjectURL(url2);
      return false;
    }

    let sourceBuffer;
    try {
      sourceBuffer = mediaSource.addSourceBuffer(info.mime);
    } catch (e) {
      URL.revokeObjectURL(url2);
      return false;
    }
    sourceBuffer.mode = "segments";

    try {
      sourceBuffer.appendBuffer(parts.init);
      if (!(await settle(sourceBuffer, "updateend"))) throw new Error("init");
      for (const frag of parts.frags) {
        sourceBuffer.appendBuffer(frag);
        if (!(await settle(sourceBuffer, "updateend"))) throw new Error("frag");
      }
      mediaSource.endOfStream();
    } catch (e) {
      URL.revokeObjectURL(url2);
      return false;
    }

    if (objectUrl) URL.revokeObjectURL(objectUrl);
    objectUrl = url2;
    return true;
  }

  window.ThinginoFmp4FilePlayer = {
    available: !!(MSE && F),
    play: play,
  };
})();
