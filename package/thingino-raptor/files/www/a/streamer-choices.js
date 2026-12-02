/**
 * Pulldowns for the raptor stream pages, from the camera's profile.
 *
 * /a/stream-choices.js is written at build from BR2_PACKAGE_THINGINO_RAPTOR_UI_*
 * and sets window.thinginoStreamChoices. For each list a camera has, the text
 * box of that setting becomes a <select>; a setting without a list stays a text
 * box. This runs before preview.js, which binds its change handlers to the
 * fields on load, so the select must already be in place.
 *
 * A value the camera already has is never lost: whatever preview.js assigns to a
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
    if (n >= 1000000)
      return String(n / 1000000).replace(/\.0+$/, "") + " Mbit/s";
    return String(n / 1000).replace(/\.0+$/, "") + " kbit/s";
  }

  function addOption(select, value, label) {
    const option = document.createElement("option");
    option.value = value;
    option.textContent = label ? label(value) : value;
    select.appendChild(option);
  }

  function unique(values) {
    return values.filter((value, i) => values.indexOf(value) === i);
  }

  function toSelect(id, values, label) {
    const input = document.getElementById(id);
    if (!input || input.tagName !== "INPUT" || !values || !values.length)
      return;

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
    select.className = select.className.replace(/\btext-end\b/, "").trim();
    select.disabled = input.disabled;

    addOption(select, "", () => "- Select -");
    values.forEach((value) => addOption(select, String(value), label));

    // preview.js sets el.value from the camera's config; keep a value that is
    // not in the list instead of showing an empty box.
    Object.defineProperty(select, "value", {
      configurable: true,
      get() {
        return selectValue.get.call(this);
      },
      set(value) {
        const text = value === null || value === undefined ? "" : String(value);
        if (
          text !== "" &&
          !Array.from(this.options).some((o) => o.value === text)
        ) {
          addOption(this, text, label);
        }
        selectValue.set.call(this, text);
      },
    });

    input.replaceWith(select);
  }

  [0, 1].forEach((id) => {
    const c = choices["stream" + id];
    if (!c) return;
    const sizes = (c.resolutions || [])
      .map((r) => String(r).match(/^(\d+)x(\d+)$/))
      .filter(Boolean);
    toSelect("stream" + id + "_width", unique(sizes.map((m) => m[1])));
    toSelect("stream" + id + "_height", unique(sizes.map((m) => m[2])));
    toSelect("stream" + id + "_bitrate", c.bitrates, bitrateLabel);
    toSelect("stream" + id + "_profile", c.profiles);
  });
})();
