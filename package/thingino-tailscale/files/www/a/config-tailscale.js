(function () {
  const ENDPOINT = "/x/json-config-tailscale.cgi";
  const POLL_MS = 3000;
  const STATES = {
    NoState: "Starting",
    Starting: "Connecting",
    NeedsLogin: "Not logged in",
    NeedsMachineAuth: "Waiting for approval on the server",
    Stopped: "Disconnected",
    Running: "Connected",
  };

  const form = $("#tailscaleForm");
  const hostnameInput = $("#ts_hostname");
  const loginServerInput = $("#ts_login_server");
  const authKeyInput = $("#ts_auth_key");
  const enabledSwitch = $("#ts_enabled");
  const submitButton = $("#ts_submit");
  const loginButton = $("#ts-login");
  const logoutButton = $("#ts-logout");
  const reloadButton = $("#tailscale-reload");
  const stateField = $("#ts_state");
  const ipField = $("#ts_ip");
  const dnsNameField = $("#ts_dns_name");
  const authBox = $("#ts-auth");
  const authLink = $("#ts-auth-link");
  const loginError = $("#ts-login-error");
  const ctrl = $("#ts-ctrl");
  const ctrlMessage = $("#ts-ctrl-message");
  const toggleButton = $("#btn-ts-toggle");
  const toggleLabel = $("#ts-toggle-label");
  let status = {};
  let isBusy = false;
  let pollTimer = null;

  function updateControls() {
    const loggedIn = status.state === "Running";
    [
      hostnameInput,
      loginServerInput,
      authKeyInput,
      enabledSwitch,
      submitButton,
      reloadButton,
      toggleButton,
    ].forEach((el) => (el.disabled = isBusy));
    loginButton.disabled =
      isBusy || !status.state || loggedIn || status.login_pending === true;
    logoutButton.disabled = isBusy || !loggedIn;
  }

  function toggleBusy(state, label) {
    isBusy = state;
    updateControls();
    if (state) {
      showBusy(label || "Working...");
    } else {
      hideBusy();
    }
  }

  function updateStatus(data) {
    status = data;
    const running = data.running === true;

    if (!running) {
      stateField.value = "Switched off";
    } else {
      stateField.value = STATES[data.state] || data.state || "Starting";
    }
    ipField.value = data.ip || "";
    dnsNameField.value = data.dns_name || "";

    const hasLink =
      data.state !== "Running" && /^https?:\/\//.test(data.auth_url || "");
    authBox.classList.toggle("d-none", !hasLink);
    if (hasLink) {
      authLink.href = data.auth_url;
      authLink.textContent = data.auth_url;
    } else {
      authLink.removeAttribute("href");
      authLink.textContent = "";
    }

    const error =
      hasLink || data.state === "Running" ? "" : data.login_error || "";
    loginError.textContent = error;
    loginError.classList.toggle("d-none", !error);

    ctrl.classList.remove("d-none", "alert-success", "alert-danger");
    toggleButton.classList.remove("btn-success", "btn-danger");
    if (running) {
      ctrl.classList.add("alert-danger");
      toggleButton.classList.add("btn-danger");
      ctrlMessage.textContent =
        "Attention! Switching Tailscale off while working over the VPN connection will render this camera inaccessible! Make sure you have a backup plan.";
      toggleLabel.textContent = "OFF";
    } else {
      ctrl.classList.add("alert-success");
      toggleButton.classList.add("btn-success");
      ctrlMessage.textContent =
        "Please click the button below to switch Tailscale VPN on.";
      toggleLabel.textContent = "ON";
    }

    updateControls();
    schedulePoll();
  }

  function schedulePoll() {
    clearTimeout(pollTimer);
    const settled =
      !status.running ||
      status.state === "Running" ||
      status.state === "Stopped" ||
      (status.state === "NeedsLogin" &&
        !status.auth_url &&
        !status.login_pending);
    if (!settled) {
      pollTimer = setTimeout(poll, POLL_MS);
    }
  }

  async function poll() {
    if (!isBusy && !document.hidden) {
      try {
        updateStatus(await fetchConfig());
        return;
      } catch (err) {
        console.warn("Tailscale status error", err);
      }
    }
    schedulePoll();
  }

  async function fetchConfig() {
    const response = await fetch(ENDPOINT, {
      headers: { Accept: "application/json" },
    });
    if (!response.ok) throw new Error("Failed to load Tailscale configuration");
    return response.json();
  }

  async function post(payload) {
    const response = await fetch(ENDPOINT, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
    const result = await response.json();
    if (!response.ok || (result && result.error)) {
      throw new Error(
        (result && result.error && result.error.message) || "Request failed",
      );
    }
    return result;
  }

  async function loadConfig() {
    const data = await fetchConfig();
    if (data.supported !== true) {
      $("#ts-not-supported").classList.remove("d-none");
      form.classList.add("d-none");
      return;
    }
    hostnameInput.value = data.hostname || "";
    loginServerInput.value = data.login_server || "";
    enabledSwitch.checked = data.enabled === true;
    updateStatus(data);
  }

  async function run(label, task) {
    clearTimeout(pollTimer);
    toggleBusy(true, label);
    try {
      const message = await task();
      showAlert("", "");
      if (message) showOverlayMessage(message, "success");
    } catch (err) {
      showAlert("danger", err.message || "Request failed.");
      schedulePoll();
    } finally {
      toggleBusy(false);
    }
  }

  function saveSettings() {
    return post({
      enabled: enabledSwitch.checked,
      hostname: hostnameInput.value.trim(),
      login_server: loginServerInput.value.trim(),
    });
  }

  form.addEventListener("submit", (ev) => {
    ev.preventDefault();
    run("Saving Tailscale settings...", async () => {
      const result = await saveSettings();
      await loadConfig();
      return result.message;
    });
  });

  loginButton.addEventListener("click", () =>
    run("Logging in...", async () => {
      await saveSettings();
      const result = await post({
        action: "login",
        auth_key: authKeyInput.value.trim(),
      });
      authKeyInput.value = "";
      await loadConfig();
      return result.message;
    }),
  );

  logoutButton.addEventListener("click", () => {
    if (
      !confirm(
        "Log out of Tailscale? The camera will not be reachable over the VPN until you log in again.",
      )
    ) {
      return;
    }
    run("Logging out...", async () => {
      const result = await post({ action: "logout" });
      updateStatus(await fetchConfig());
      return result.message;
    });
  });

  toggleButton.addEventListener("click", () =>
    run("Switching Tailscale...", async () => {
      const result = await post({ action: status.running ? "stop" : "start" });
      updateStatus(await fetchConfig());
      return result.message;
    }),
  );

  reloadButton.addEventListener("click", () =>
    run("Loading Tailscale settings...", async () => {
      await loadConfig();
      return "Tailscale settings reloaded from camera.";
    }),
  );

  run("Loading Tailscale settings...", loadConfig);
})();
