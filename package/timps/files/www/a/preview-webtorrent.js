(function () {
  "use strict";

  const $ = (id) => document.getElementById(id);
  const panel = $("wt-panel"),
    toggle = $("ms-wt-toggle");
  const badge = $("wt-badge"),
    badgeTxt = $("wt-badge-t");
  if (!panel || !toggle || !window.timpsApiReady) return;
  const sw = $("wt-on"),
    field = $("wt-url"),
    showBtn = $("wt-show"),
    copyBtn = $("wt-copy");
  const openA = $("wt-open"),
    rotBtn = $("wt-rotate"),
    dot = $("wt-dot"),
    stateEl = $("wt-state"),
    note = $("wt-note");
  const talkRow = $("wt-talk-row"),
    talkSw = $("wt-talk"),
    talkNote = $("wt-talk-note");
  const HINT_OFF =
    "Off. When on, the camera keeps connections to public WebTorrent trackers and asks a public " +
    "STUN server for its address; both see its public IP. Anyone with the link can then watch from the internet.";
  const HINT_ON =
    "While on, the camera keeps connections to public WebTorrent trackers (they see its public IP). " +
    "Anyone with the link can watch. A new link ends current remote viewers and the old link stops working.";
  const TALK_OFF =
    "Off. When on, the Talk button on the viewer page plays on the camera speaker: anyone with the link can speak.";
  const TALK_ON =
    "On: anyone with the link can speak through the camera speaker.";
  const HINT_NA =
    "Needs WebRTC on this camera: webrtc.enabled in /etc/timps.conf, then restart the streamer.";

  // link stays in this closure only: never logged, never stored
  let link = "",
    on = false,
    avail = false,
    busy = false,
    gone = false,
    viewers = 0,
    status = "",
    talkHas = false,
    talk = false,
    talkWhy = "";
  let timer = null,
    msg = "",
    msgErr = false,
    msgTimer = null,
    open = false;
  try {
    open = sessionStorage.getItem("ms.wt") === "1";
  } catch (e) {
    /* no storage */
  }

  const api = () => window.timpsApiReady();
  const errText = (c) =>
    window.timpsErrors ? window.timpsErrors.text(c) : "error " + c;
  const plural = (n, w) => n + " " + w + (n === 1 ? "" : "s");
  function host(u) {
    try {
      return new URL(u).host;
    } catch (e) {
      return u;
    }
  }

  function say(text, isErr) {
    msg = text || "";
    msgErr = !!isErr;
    clearTimeout(msgTimer);
    if (msg) msgTimer = setTimeout(() => say(""), isErr ? 15000 : 6000);
    paint();
  }

  function setLink(u) {
    link = u || "";
    field.value = link;
    if (link) openA.href = link;
    else openA.removeAttribute("href");
    paint();
  }

  function paint() {
    const live = on && !busy;
    sw.checked = on;
    sw.disabled = busy || (!avail && !on);
    field.disabled = !on;
    field.placeholder = on ? "Link hidden" : "Sharing is off";
    showBtn.disabled = !live;
    showBtn.title = link ? "Hide link" : "Show link";
    showBtn.firstElementChild.className = link
      ? "bi bi-eye-slash"
      : "bi bi-eye";
    copyBtn.disabled = !live || !link;
    openA.classList.toggle("disabled", !live || !link);
    openA.setAttribute("aria-disabled", !live || !link ? "true" : "false");
    openA.tabIndex = !live || !link ? -1 : 0;
    rotBtn.disabled = !live;
    if (talkRow) {
      talkRow.hidden = !talkHas;
      talkSw.checked = talk;
      talkSw.disabled = busy || (!talk && (!on || !!talkWhy));
      talkNote.textContent = talk
        ? TALK_ON
        : talkWhy || (on ? TALK_OFF : "Turn sharing on first.");
      talkNote.classList.toggle("text-danger", talk);
      talkNote.classList.toggle("text-secondary", !talk);
    }
    toggle.classList.toggle("wt-live", on && !gone);
    if (badge) {
      badge.hidden = !on || gone;
      badgeTxt.textContent =
        "Sharing" +
        (talk ? " + talk-back" : "") +
        (viewers > 0 ? " - " + plural(viewers, "viewer") : "");
      badge.title = "Remote sharing is on: " + status;
    }
    note.textContent = msg || (!on ? (avail ? HINT_OFF : HINT_NA) : HINT_ON);
    note.classList.toggle("text-danger", !!msg && msgErr);
    note.classList.toggle("text-secondary", !msg || !msgErr);
  }

  function render(j) {
    const caps = j && j.caps && j.caps.webtorrent;
    toggle.hidden = !caps;
    panel.hidden = !caps || !open;
    gone = !caps;
    if (!caps) return false;
    const w = j.webtorrent || {};
    avail = !!caps.available;
    on = !!w.enabled;
    talkHas = "talk" in w && !!talkRow;
    talk = on && !!w.talk;
    const bc = j.caps.backchannel || {};
    talkWhy = !bc.available
      ? "Needs the audio backchannel: audio.backchannel = 1 (Audio settings), then restart the streamer."
      : j.audio && !j.audio.spk_enabled
        ? "Needs the camera speaker on (Audio settings)."
        : w.audio !== "pcmu"
          ? "Needs G.711 PCMU audio for remote viewers (audio.codec or audio.codec2 = pcmu)."
          : "";
    if (!on && link) setLink("");
    const trk = w.trackers || [];
    const up = trk.filter((t) => t.state === "announced").length;
    let cls = "off",
      txt;
    if (!on) {
      txt = avail ? "Off" : "Off - WebRTC is not running";
    } else if (w.state === "error") {
      cls = "warn";
      txt = "Error: " + errText(w.error);
    } else if (!trk.length) {
      cls = "warn";
      txt = "Starting...";
    } else {
      cls = up === trk.length ? "" : "warn";
      txt = up
        ? "Connected to " + up + " of " + plural(trk.length, "tracker")
        : "No tracker connected yet";
      const bad = trk.filter((t) => t.state !== "announced" && t.last_error);
      if (bad.length)
        txt += " - " + host(bad[0].url) + ": " + errText(bad[0].last_error);
      if (w.sessions > 0) txt += " - " + plural(w.sessions, "remote viewer");
    }
    dot.className = "st-dot flex-shrink-0" + (cls ? " " + cls : "");
    toggle.title = "Remote share link: " + txt;
    stateEl.textContent = txt;
    status = txt;
    viewers = on ? w.sessions | 0 : 0;
    paint();
    return true;
  }

  function poll(delay) {
    clearTimeout(timer);
    timer = setTimeout(() => {
      if (document.hidden) return;
      api()
        .then((a) => a.get())
        .then((j) => {
          if (render(j) && (open || on)) poll(open && on ? 5000 : 15000);
        })
        .catch(() => poll(15000));
    }, delay || 0);
  }

  function post(body) {
    busy = true;
    paint();
    return api()
      .then((a) => a.set(body))
      .finally(() => {
        busy = false;
        paint();
      });
  }

  function replyErrors(r) {
    const e = (r && r.errors) || {};
    return Object.keys(e)
      .map((k) => errText(e[k]))
      .join("; ");
  }

  function takeLink(r, done) {
    const u = r && r.webtorrent && r.webtorrent.url;
    if (u) {
      setLink(u);
      say(done);
    } else {
      say(
        "No link: " + (replyErrors(r) || "the streamer did not return one"),
        true,
      );
    }
  }

  sw.addEventListener("change", async () => {
    const want = sw.checked;
    sw.checked = on;
    if (!want) {
      const ok = await window.confirm({
        title: "Turn off remote sharing",
        message:
          "This ends current remote viewers. The link stays the same and works again when switched on.",
        confirmLabel: "Turn off",
      });
      if (!ok) return;
    }
    post({ webtorrent: { enabled: want ? 1 : 0 } })
      .then((r) => {
        on = want;
        const err = replyErrors(r);
        if (err) say(err, true);
        else if (r && r.not_persisted > 0)
          say(
            "Applied, but not saved to /etc/timps.conf: lost at the next restart.",
            true,
          );
        else
          say(
            want
              ? "On: the camera now connects to public WebTorrent trackers."
              : "",
          );
        if (!want) setLink("");
      })
      .catch((e) => say(e.message, true))
      .then(() => poll(1500));
  });

  if (talkSw)
    talkSw.addEventListener("change", async () => {
      const want = talkSw.checked;
      talkSw.checked = talk;
      if (want) {
        const ok = await window.confirm({
          title: "Turn on talk-back",
          message:
            "Anyone with the share link can then speak through the camera speaker.",
          confirmLabel: "Turn on",
        });
        if (!ok) return;
      }
      post({ webtorrent: { talk: want ? 1 : 0 } })
        .then((r) => {
          const err = replyErrors(r);
          if (err) say(err, true);
          else if (r && r.not_persisted > 0)
            say(
              "Applied, but not saved to /etc/timps.conf: lost at the next restart.",
              true,
            );
        })
        .catch((e) => say(e.message, true))
        .then(() => poll(500));
    });

  showBtn.addEventListener("click", () => {
    if (link) {
      setLink("");
      return;
    }
    post({ webtorrent: { action: "share" } })
      .then((r) => takeLink(r, ""))
      .catch((e) => say(e.message, true));
  });

  rotBtn.addEventListener("click", async () => {
    const ok = await window.confirm({
      title: "Make a new share link",
      message:
        "This ends all current remote viewers, and the old link stops working at once. Only the new link works afterwards.",
      confirmLabel: "New link",
    });
    if (!ok) return;
    post({ webtorrent: { action: "rotate" } })
      .then((r) => takeLink(r, "New link made; the old link no longer works."))
      .catch((e) => say(e.message, true))
      .then(() => poll(1500));
  });

  copyBtn.addEventListener("click", async () => {
    if (!link) return;
    let ok = false;
    try {
      await navigator.clipboard.writeText(link);
      ok = true;
    } catch (e) {
      // no async clipboard on plain http
      field.focus();
      field.select();
      try {
        ok = document.execCommand("copy");
      } catch (e2) {
        ok = false;
      }
    }
    say(
      ok ? "Link copied." : "Copy failed: select the link and copy it by hand.",
      !ok,
    );
  });

  function place() {
    toggle.classList.toggle("active", open);
    panel.hidden = toggle.hidden || !open;
  }

  toggle.addEventListener("click", () => {
    open = !open;
    try {
      sessionStorage.setItem("ms.wt", open ? "1" : "0");
    } catch (e) {
      /* no storage */
    }
    if (!open) setLink("");
    place();
    poll(0);
  });

  document.addEventListener("visibilitychange", () => {
    if (!document.hidden && !gone) poll(0);
  });
  place();
  poll(0);
})();
