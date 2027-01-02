(function () {
  "use strict";

  var list = document.querySelector("#preview-endpoint-list");
  var dropdownMenu = document.querySelector("#preview-endpoint-dropdown-menu");
  if (!list && !dropdownMenu) return;

  var apiKey = "";

  function origin() {
    return (
      window.location.origin ||
      window.location.protocol + "//" + window.location.host
    );
  }

  function withToken(baseUrl) {
    if (!apiKey) return baseUrl;
    return (
      baseUrl +
      (baseUrl.indexOf("?") >= 0 ? "&" : "?") +
      "token=" +
      encodeURIComponent(apiKey)
    );
  }

  // The agent builds rtsp_url from the camera's own first non-loopback address,
  // which is not the address the client reached the UI on. Rebind it to the
  // host the browser used so every link points at the same address.
  function rebindRtspHost(rawUrl) {
    var host = window.location.hostname;
    if (!rawUrl || !host) return rawUrl;
    var schemeEnd = rawUrl.indexOf("://");
    if (schemeEnd < 0) return rawUrl;
    var rest = rawUrl.slice(schemeEnd + 3);
    var pathStart = rest.search(/[/?#]/);
    var authority = pathStart < 0 ? rest : rest.slice(0, pathStart);
    var tail = pathStart < 0 ? "" : rest.slice(pathStart);
    var at = authority.lastIndexOf("@");
    var userinfo = at >= 0 ? authority.slice(0, at + 1) : "";
    var hostport = at >= 0 ? authority.slice(at + 1) : authority;
    var port = "";
    if (hostport.charAt(0) === "[") {
      var bracket = hostport.indexOf("]");
      if (bracket >= 0 && hostport.charAt(bracket + 1) === ":") {
        port = hostport.slice(bracket + 1);
      }
    } else {
      var colon = hostport.lastIndexOf(":");
      if (colon >= 0) port = hostport.slice(colon);
    }
    var newHost =
      host.indexOf(":") >= 0 && host.charAt(0) !== "["
        ? "[" + host + "]"
        : host;
    return rawUrl.slice(0, schemeEnd + 3) + userinfo + newHost + port + tail;
  }

  function markCopied(link) {
    link.classList.add("copied");
    if (link._copyTimer) clearTimeout(link._copyTimer);
    link._copyTimer = window.setTimeout(function () {
      link.classList.remove("copied");
      link._copyTimer = null;
    }, 1200);
  }

  async function copyEndpoint(ev) {
    ev.preventDefault();
    var link = ev.currentTarget;
    var url = link && link.dataset ? link.dataset.copyUrl : "";
    var clipboard = window.thinginoClipboard;
    if (!url || !clipboard || typeof clipboard.copy !== "function") {
      if (typeof window.showAlert === "function") {
        window.showAlert("warning", "Clipboard copy is not available.", 3000);
      }
      return;
    }
    try {
      await clipboard.copy(url);
      markCopied(link);
    } catch (err) {
      if (typeof window.showAlert === "function") {
        window.showAlert("danger", "Unable to copy the endpoint.", 3000);
      }
    }
  }

  function addLink(container, entry, asDropdownItem) {
    var link = document.createElement("a");
    if (asDropdownItem) {
      link.className = "dropdown-item preview-endpoint-dropdown-item";
      link.innerHTML =
        '<span class="preview-endpoint-short">' +
        entry.label +
        '</span> <i class="bi bi-clipboard"></i>';
    } else {
      link.className = "preview-endpoint-link";
      var short = document.createElement("span");
      short.className = "preview-endpoint-short";
      short.textContent = entry.label;
      var hint = document.createElement("span");
      hint.className = "preview-endpoint-hint";
      hint.innerHTML = '<i class="bi bi-clipboard"></i>';
      link.appendChild(short);
      link.appendChild(hint);
    }
    link.href = entry.url;
    link.rel = "noopener";
    link.dataset.copyUrl = entry.url;
    link.title = entry.label + ": " + entry.url;
    link.setAttribute("aria-label", entry.label + " endpoint");
    link.addEventListener("click", copyEndpoint);

    if (asDropdownItem) {
      var item = document.createElement("li");
      item.appendChild(link);
      container.appendChild(item);
    } else {
      container.appendChild(link);
    }
  }

  function render(rtspUrls) {
    var entries = [];
    if (rtspUrls[0])
      entries.push({
        label: "RTSP Ch0",
        url: rebindRtspHost(rtspUrls[0]),
      });
    if (rtspUrls[1])
      entries.push({
        label: "RTSP Ch1",
        url: rebindRtspHost(rtspUrls[1]),
      });
    entries.push(
      { label: "MJPEG Ch0", url: withToken(origin() + "/x/ch0.mjpg") },
      { label: "MJPEG Ch1", url: withToken(origin() + "/x/ch1.mjpg") },
      { label: "Snapshot Ch0", url: withToken(origin() + "/x/ch0.jpg") },
      { label: "Snapshot Ch1", url: withToken(origin() + "/x/ch1.jpg") },
    );

    if (list) list.innerHTML = "";
    if (dropdownMenu) dropdownMenu.innerHTML = "";

    entries.forEach(function (entry) {
      if (list) addLink(list, entry, false);
      if (dropdownMenu) addLink(dropdownMenu, entry, true);
    });
  }

  async function loadApiKey() {
    apiKey = await thinginoApiKey();
  }

  async function loadRtspUrls() {
    var urls = [null, null];
    if (typeof window.agentJsonRequest === "function") {
      try {
        var runtime = await window.agentJsonRequest(
          "/api/v1/runtime/endpoints",
          {
            cache: "no-store",
          },
        );
        var streams = runtime && runtime.streams;
        if (Array.isArray(streams)) {
          if (streams[0] && streams[0].rtsp_url) urls[0] = streams[0].rtsp_url;
          if (streams[1] && streams[1].rtsp_url) urls[1] = streams[1].rtsp_url;
        }
      } catch (err) {
        console.warn("Could not load RTSP endpoints:", err);
      }
    }
    return urls;
  }

  async function init() {
    await window.thinginoVideoStarted;
    await loadApiKey();
    render(await loadRtspUrls());
  }

  init();
})();
