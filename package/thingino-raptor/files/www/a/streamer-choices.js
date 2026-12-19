/**
 * Pulldowns for the raptor stream pages, from the camera's profile.
 *
 * Runs before preview.js, which binds its change handlers when it loads, so the
 * selects must already be in place. /a/stream-choices.js (written at build)
 * holds the lists; a setting without one stays a text box.
 *
 * A value the camera already has is never lost: what preview.js assigns to a
 * select that is not in its list becomes an option of its own.
 */
(function () {
  "use strict";

  const choices = window.thinginoStreamChoices;
  if (!choices || typeof choices !== "object") return;

  const selectValue = Object.getOwnPropertyDescriptor(
    HTMLSelectElement.prototype,
    "value",
  );

  function bitrateLabel(value) {
    const n = Number(value);
    if (!Number.isFinite(n) || n <= 0) return String(value);
    if (n >= 1000000) {
      return String(n / 1000000).replace(/\.0+$/, "") + " Mbit/s";
    }
    return String(n / 1000).replace(/\.0+$/, "") + " kbit/s";
  }

  function addOption(select, value, label) {
    const option = document.createElement("option");
    option.value = value;
    option.textContent = label ? label(value) : value;
    select.appendChild(option);
    return option;
  }

  function unique(values) {
    const seen = new Set();
    return values.filter((value) => {
      const key = value.toLowerCase();
      if (seen.has(key)) return false;
      seen.add(key);
      return true;
    });
  }

  // The input's place is taken by a select with the same id and name, so
  // preview.js finds it where it expects the box. `onSet` runs after every
  // value assignment.
  function toSelect(id, values, label, onSet) {
    const input = document.getElementById(id);
    if (!input || input.tagName !== "INPUT" || !values || !values.length) {
      return null;
    }

    const select = document.createElement("select");
    select.id = input.id;
    select.name = input.name;
    select.className = input.className.replace(
      /\bform-control\b/,
      "form-select",
    );
    if (!/\bform-select\b/.test(select.className)) {
      select.className += " form-select";
    }
    select.disabled = input.disabled;

    const placeholder = addOption(select, "", () => "- Select -");
    placeholder.disabled = true;
    unique(values.map(String)).forEach((value) =>
      addOption(select, value, label),
    );

    Object.defineProperty(select, "value", {
      configurable: true,
      get() {
        return selectValue.get.call(this);
      },
      set(value) {
        let text = value === null || value === undefined ? "" : String(value);
        if (text !== "") {
          const wanted = text.toLowerCase();
          const match = Array.from(this.options).find(
            (o) => o.value.toLowerCase() === wanted,
          );
          if (match) text = match.value;
          else addOption(this, text, label);
        }
        selectValue.set.call(this, text);
        if (onSet) onSet();
      },
    });

    input.replaceWith(select);
    return select;
  }

  function sizeLabel(value) {
    return String(value).replace(/[xX]/, " \u00d7 ");
  }

  // Width and height become one Resolution pulldown of the listed sizes, and a
  // change sends both in one request: sent apart, the first half is tried with
  // the other's old value, a size the encoder may refuse (2560x1440 to
  // 3840x2160 asked for 3840x1440 first). The two boxes stay in the page,
  // hidden, as preview.js's place for the camera's values.
  function sizeSelect(id, resolutions, nojpeg) {
    // Sizes the board holds only without this stream's JPEG: choosing one turns
    // the JPEG off (snapshots and MJPEG then come from the other stream), and
    // choosing any other turns it back on.
    const noJpeg = (nojpeg || []).map((r) => String(r).toLowerCase());
    const label = (value) =>
      sizeLabel(value) +
      (noJpeg.includes(String(value).toLowerCase())
        ? ", snapshots from the other stream"
        : "");
    const sizes = unique(
      (resolutions || [])
        .map((r) => String(r).match(/^(\d+)[xX](\d+)$/))
        .filter(Boolean)
        .map((m) => m[1] + "x" + m[2]),
    );
    const width = document.getElementById("stream" + id + "_width");
    const height = document.getElementById("stream" + id + "_height");
    if (!sizes.length || !width || !height) return;
    if (width.tagName !== "INPUT" || height.tagName !== "INPUT") return;

    const select = document.createElement("select");
    select.id = "stream" + id + "_resolution";
    select.className = "form-select";
    select.disabled = true;
    const placeholder = addOption(select, "", () => "- Select -");
    placeholder.disabled = true;
    sizes.forEach((size) => addOption(select, size, label));

    const inputValue = Object.getOwnPropertyDescriptor(
      HTMLInputElement.prototype,
      "value",
    );
    function show() {
      const w = inputValue.get.call(width);
      const h = inputValue.get.call(height);
      if (!w || !h) return;
      const size = w + "x" + h;
      if (!Array.from(select.options).some((o) => o.value === size)) {
        addOption(select, size, label);
      }
      selectValue.set.call(select, size);
      select.disabled = width.disabled || height.disabled;
    }
    // The page sets width, then height: show the pair once both are in, so a
    // moved size does not add the new width with the old height as an option.
    let pending = false;
    function showLater() {
      if (pending) return;
      pending = true;
      Promise.resolve().then(() => {
        pending = false;
        show();
      });
    }
    [width, height].forEach((input) => {
      Object.defineProperty(input, "value", {
        configurable: true,
        get() {
          return inputValue.get.call(this);
        },
        set(value) {
          inputValue.set.call(this, value);
          showLater();
        },
      });
    });

    select.addEventListener("change", () => {
      const m = select.value.match(/^(\d+)x(\d+)$/);
      if (!m) return;
      inputValue.set.call(width, m[1]);
      inputValue.set.call(height, m[2]);
      const send = window.sendToEndpoint;
      if (typeof send !== "function") return;
      const restart =
        typeof ThreadRtsp !== "undefined" && typeof ThreadVideo !== "undefined"
          ? ThreadRtsp | ThreadVideo
          : undefined;
      const payload = {
        ["stream" + id]: { width: Number(m[1]), height: Number(m[2]) },
      };
      if (noJpeg.length) {
        payload["stream" + id].jpeg = !noJpeg.includes(
          select.value.toLowerCase(),
        );
      }
      if (restart !== undefined) payload.action = { restart_thread: restart };
      send(payload);
    });

    // The Width box's place takes the pulldown; the Height box's is hidden.
    const widthLabel = document.querySelector('label[for="' + width.id + '"]');
    if (widthLabel) {
      widthLabel.htmlFor = select.id;
      widthLabel.textContent = "Resolution";
    }
    width.type = "hidden";
    height.type = "hidden";
    width.after(select);
    const heightBox = height.closest("p");
    const heightLabel = document.querySelector(
      'label[for="' + height.id + '"]',
    );
    if (heightBox && !heightBox.contains(width)) {
      heightBox.classList.add("d-none");
    } else if (heightLabel) {
      heightLabel.classList.add("d-none");
    }
    show();
  }

  [0, 1].forEach((id) => {
    const c = choices["stream" + id];
    if (!c) return;
    sizeSelect(id, c.resolutions, c.nojpeg);
    toSelect("stream" + id + "_bitrate", c.bitrates, bitrateLabel);
    toSelect("stream" + id + "_profile", c.profiles);
  });
})();
