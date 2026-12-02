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

  // Offer only the listed values that go with the other setting's value; the
  // value the camera has stays offered.
  function allow(select, values) {
    Array.from(select.options).forEach((option) => {
      if (option.value === "") return;
      option.disabled =
        !!values &&
        !values.includes(option.value) &&
        option.value !== select.value;
    });
  }

  function sizeSelects(id, resolutions) {
    const pairs = (resolutions || [])
      .map((r) => String(r).match(/^(\d+)[xX](\d+)$/))
      .filter(Boolean)
      .map((m) => [m[1], m[2]]);
    if (!pairs.length) return;

    // Width and height are two controls, and each change is its own request, so
    // after one of them changes the other offers only the sizes listed with it.
    // The one just changed keeps its whole list, so there is always a way on.
    let last = null;
    let width = null;
    let height = null;
    function refilter() {
      if (!width || !height) return;
      if (last === "height") {
        allow(
          width,
          pairs.filter((p) => p[1] === height.value).map((p) => p[0]),
        );
        allow(height, null);
      } else {
        allow(
          height,
          pairs.filter((p) => p[0] === width.value).map((p) => p[1]),
        );
        allow(width, null);
      }
    }

    width = toSelect(
      "stream" + id + "_width",
      unique(pairs.map((p) => p[0])),
      null,
      refilter,
    );
    height = toSelect(
      "stream" + id + "_height",
      unique(pairs.map((p) => p[1])),
      null,
      refilter,
    );
    if (width && height) {
      width.addEventListener("change", () => {
        last = "width";
        refilter();
      });
      height.addEventListener("change", () => {
        last = "height";
        refilter();
      });
    }
  }

  [0, 1].forEach((id) => {
    const c = choices["stream" + id];
    if (!c) return;
    sizeSelects(id, c.resolutions);
    toSelect("stream" + id + "_bitrate", c.bitrates, bitrateLabel);
    toSelect("stream" + id + "_profile", c.profiles);
  });
})();
