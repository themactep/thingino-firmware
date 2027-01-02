(function () {
  const ENDPOINT = "/x/json-config-rtsp.cgi";
  const form = $("#rtspForm");
  const usernameInput = $("#rtsp_username");
  const passwordInput = $("#rtsp_password");
  const passwordReveal = $("#rtsp_password_reveal");
  const submitButton = $("#rtsp_submit");
  const reloadButton = $("#rtsp-reload");
  const host = window.location.hostname || "localhost";
  // Printable ASCII without spaces, as the camera's CGI accepts.
  const CREDENTIAL = /^[!-~]{1,64}$/;

  function ipv6Wrap(h) {
    return h && h.includes(":") && !h.startsWith("[") ? `[${h}]` : h;
  }

  function withPort(h, port, defaultPort) {
    const n = parseInt(port, 10);
    return !n || n === defaultPort ? h : `${h}:${n}`;
  }

  function toggleBusy(state, label) {
    usernameInput.disabled = state;
    passwordInput.disabled = state;
    submitButton.disabled = state;
    if (state) {
      showBusy(label || "Working...");
    } else {
      hideBusy();
    }
  }

  async function readJson(response) {
    const data = await response.json().catch(() => ({}));
    if (!response.ok || data.error) {
      throw new Error(
        (data.error && data.error.message) || `HTTP ${response.status}`,
      );
    }
    return data;
  }

  function updateSamples(data) {
    const h = ipv6Wrap(host);
    const scheme = data.tls ? "rtsps" : "rtsp";
    const rtspHost = withPort(h, data.rtsp_port, data.tls ? 322 : 554);
    const auth =
      data.username && data.password
        ? `${encodeURIComponent(data.username)}:${encodeURIComponent(data.password)}@`
        : "";
    $("#url-onvif").textContent =
      `http://${withPort(h, data.onvif_port, 80)}/onvif/device_service`;
    $("#url-rtsp-main").textContent =
      `${scheme}://${auth}${rtspHost}/${data.endpoint_main}`;
    $("#url-rtsp-sub").textContent =
      `${scheme}://${auth}${rtspHost}/${data.endpoint_sub}`;
  }

  async function loadConfig(options = {}) {
    const keepBusy = options.keepBusy === true;
    if (!keepBusy) toggleBusy(true, "Loading RTSP settings...");
    try {
      const data = await readJson(
        await fetch(ENDPOINT, { headers: { Accept: "application/json" } }),
      );
      usernameInput.value = data.username || "";
      passwordInput.value = data.password || "";
      updateSamples(data);
    } catch (err) {
      showAlert("danger", "Unable to load RTSP settings: " + err.message);
    } finally {
      if (!keepBusy) toggleBusy(false);
    }
  }

  async function saveConfig(payload) {
    toggleBusy(true, "Saving and restarting the RTSP server...");
    try {
      await readJson(
        await fetch(ENDPOINT, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(payload),
        }),
      );
      showAlert("", "");
      showOverlayMessage(
        "RTSP/ONVIF login saved. RTSP server restarted.",
        "success",
      );
      await loadConfig({ keepBusy: true });
    } catch (err) {
      showAlert("danger", "Failed to save: " + err.message);
    } finally {
      toggleBusy(false);
    }
  }

  form.addEventListener("submit", function (ev) {
    ev.preventDefault();
    const payload = {
      username: usernameInput.value,
      password: passwordInput.value,
    };
    if (!CREDENTIAL.test(payload.username)) {
      showAlert(
        "warning",
        "Username: 1 to 64 printable characters, no spaces.",
      );
      return;
    }
    if (/[:"\\]/.test(payload.username)) {
      showAlert("warning", "Username: no colon, double quote or backslash.");
      return;
    }
    if (!CREDENTIAL.test(payload.password)) {
      showAlert(
        "warning",
        "Password: 1 to 64 printable characters, no spaces.",
      );
      return;
    }
    saveConfig(payload);
  });

  passwordReveal.addEventListener("change", function () {
    passwordInput.type = passwordReveal.checked ? "text" : "password";
  });

  reloadButton.addEventListener("click", async function () {
    reloadButton.disabled = true;
    try {
      await loadConfig();
    } finally {
      reloadButton.disabled = false;
    }
  });

  loadConfig();
})();
