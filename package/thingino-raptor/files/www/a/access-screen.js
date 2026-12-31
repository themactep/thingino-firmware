(function () {
  "use strict";

  const API_BASE = "/x/json-access.cgi";
  const rtspDefaults = {
    username: "",
    password: "",
    rtsp_port: "554",
    endpoint_main: "ch0",
    endpoint_sub: "ch1",
    onvif_port: "80",
  };

  const usernameInput = document.getElementById("access_username");
  const passwordInput = document.getElementById("access_password");
  const passwordReveal = document.getElementById("access_password_reveal");
  const submitButton = document.getElementById("access_submit");
  const anonWarn = document.getElementById("access_anon_warn");
  const defaultHost =
    window.location.hostname || window.network_address || "localhost";

  function ipv6Wrap(host) {
    return host && host.includes(":") && !host.startsWith("[")
      ? `[${host}]`
      : host;
  }

  function toggleBusy(state) {
    usernameInput.disabled = state;
    passwordInput.disabled = state;
    submitButton.disabled = state;
  }

  function buildCredential(user, pass) {
    return `${encodeURIComponent(user)}:${encodeURIComponent(pass)}`;
  }

  function formatHostWithPort(host, port, defaultPorts = []) {
    const numericPort = parseInt(port, 10);
    if (
      !port ||
      Number.isNaN(numericPort) ||
      defaultPorts.includes(numericPort)
    ) {
      return host;
    }
    return `${host}:${numericPort}`;
  }

  function applyDefault(value, fallback) {
    return value === undefined || value === null || value === ""
      ? fallback
      : value;
  }

  function updatePasswordFieldVisibility() {
    if (!passwordReveal) return;
    passwordInput.type = passwordReveal.checked ? "text" : "password";
  }

  function updateSamples(data) {
    const host = ipv6Wrap(defaultHost);
    const auth =
      data.username && data.password
        ? buildCredential(data.username, data.password)
        : "";
    const userinfo = auth ? `${auth}@` : "";
    const rtspTarget = formatHostWithPort(host, data.rtsp_port, [554]);
    const onvifTarget = formatHostWithPort(host, data.onvif_port, [80, 443]);
    document.getElementById("url-onvif").textContent =
      `onvif://${userinfo}${onvifTarget}/onvif/device_service`;
    document.getElementById("url-rtsp-main").textContent =
      `rtsp://${userinfo}${rtspTarget}/${data.endpoint_main}`;
    document.getElementById("url-rtsp-sub").textContent =
      `rtsp://${userinfo}${rtspTarget}/${data.endpoint_sub}`;
  }

  function updateAnonWarning(data) {
    if (!anonWarn) return;
    anonWarn.checked = !(data.username && data.password);
  }

  async function loadConfig() {
    toggleBusy(true);
    try {
      const response = await fetch(API_BASE, {
        headers: { Accept: "application/json" },
        cache: "no-store",
      });
      if (!response.ok) throw new Error("Failed to load access configuration");
      const data = await response.json();
      const normalized = {
        username: applyDefault(data.username, rtspDefaults.username),
        password: applyDefault(data.password, rtspDefaults.password),
        rtsp_port: applyDefault(data.rtsp_port, rtspDefaults.rtsp_port),
        endpoint_main: applyDefault(
          data.endpoint_main,
          rtspDefaults.endpoint_main,
        ),
        endpoint_sub: applyDefault(
          data.endpoint_sub,
          rtspDefaults.endpoint_sub,
        ),
        onvif_port: applyDefault(data.onvif_port, rtspDefaults.onvif_port),
      };
      usernameInput.value = normalized.username;
      passwordInput.value = normalized.password;
      updateSamples(normalized);
      updateAnonWarning(normalized);
    } catch (err) {
      console.warn("Failed to load access configuration", err);
      if (window.showAlert)
        window.showAlert("danger", String(err.message || err), 6000);
    } finally {
      toggleBusy(false);
    }
  }

  async function saveCredentials() {
    const username = usernameInput.value.trim();
    const password = passwordInput.value;
    if (!username) {
      if (window.showAlert)
        window.showAlert("danger", "Username is required.", 6000);
      usernameInput.focus();
      return;
    }
    if (!password) {
      if (window.showAlert)
        window.showAlert(
          "danger",
          "Password is required: authentication needs both fields. Clearing either field is not supported here.",
          8000,
        );
      passwordInput.focus();
      return;
    }
    submitButton.disabled = true;
    try {
      const response = await fetch(API_BASE, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify({ username, password }),
        cache: "no-store",
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok || (payload.error && payload.error.message)) {
        throw new Error(
          (payload.error && payload.error.message) ||
            "Saving credentials failed",
        );
      }
      if (window.showAlert)
        window.showAlert(
          "success",
          "Credentials saved; streamer restarted.",
          6000,
        );
      await loadConfig();
    } catch (err) {
      console.warn("Failed to save credentials", err);
      if (window.showAlert)
        window.showAlert("danger", String(err.message || err), 8000);
    } finally {
      submitButton.disabled = false;
    }
  }

  function setupCopyButtons() {
    document.querySelectorAll("[data-copy]").forEach((button) => {
      button.addEventListener("click", () => {
        const field = document.getElementById(button.getAttribute("data-copy"));
        if (!field || !field.value) return;
        const done = () => {
          const icon = button.querySelector("i");
          if (icon) icon.className = "bi bi-check-lg";
          setTimeout(() => {
            if (icon) icon.className = "bi bi-clipboard";
          }, 1500);
        };
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard
            .writeText(field.value)
            .then(done)
            .catch(() => {
              field.select();
              document.execCommand("copy");
              done();
            });
        } else {
          field.select();
          document.execCommand("copy");
          done();
        }
      });
    });
  }

  if (passwordReveal)
    passwordReveal.addEventListener("change", updatePasswordFieldVisibility);
  if (submitButton) submitButton.addEventListener("click", saveCredentials);

  setupCopyButtons();
  loadConfig();
})();
