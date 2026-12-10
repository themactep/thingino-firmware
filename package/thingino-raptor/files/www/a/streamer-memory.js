(function () {
  "use strict";

  const LABELS = [
    ["VBMPool0", "Frame buffers, main stream"],
    ["VBMPool1", "Frame buffers, substream"],
    ["VBMPool2", "Frame buffers, third channel"],
    ["ref", "Encoder reference frames"],
    ["stream", "Encoder bitstreams"],
    ["video", "Encoder buffers"],
    ["vpuBs", "Encoder bitstream"],
    ["ivpuBs", "Encoder (IVPU) bitstream"],
    ["ncubuf", "ISP noise reduction"],
    ["IspOsdMem", "ISP OSD"],
    ["osdDev", "OSD"],
    ["cmdlist", "Encoder command lists"],
    ["interm", "Intermediate buffers"],
    ["mi_venc", "Encoder"],
    ["mi_scl", "Scaler outputs"],
    ["mi_sys", "System buffers and rings"],
    ["mi_isp", "ISP"],
    ["mi_ipu", "Detection (IPU)"],
    ["mi_rgn", "OSD regions"],
    ["-", "Unnamed"],
  ];

  // exact name, else the longest key the name starts with at a word boundary
  // ("ncubuf-0", "ref + rec + mv"; not "VBMPool10" or "streaming")
  function label(name) {
    let best = null;
    for (const [key, text] of LABELS) {
      if (name === key) return text;
      if (
        key !== "-" &&
        name.startsWith(key) &&
        !/[A-Za-z0-9]/.test(name.charAt(key.length)) &&
        (!best || key.length > best[0].length)
      ) {
        best = [key, text];
      }
    }
    return best ? best[1] : "";
  }

  function mib(kib) {
    return (kib / 1024).toFixed(1);
  }

  function row(holder, kib) {
    const tr = document.createElement("tr");
    const name = document.createElement("td");
    const text = label(holder);
    name.textContent = text || holder;
    if (text && text !== holder) {
      const raw = document.createElement("span");
      raw.className = "text-body-secondary";
      raw.textContent = ` (${holder})`;
      name.appendChild(raw);
    }
    const size = document.createElement("td");
    size.className = "text-end text-nowrap";
    size.textContent = `${mib(kib)} MiB`;
    tr.append(name, size);
    return tr;
  }

  function show(vm) {
    const box = document.getElementById("vmem");
    if (!box || !vm || !vm.pool || !vm.total_kib) return;
    const mma = vm.pool === "mma";
    document.getElementById("vmem-title").textContent = mma
      ? "Video memory (MMA)"
      : "Video memory (rmem)";
    const text = document.getElementById("vmem-text");
    const bar = document.getElementById("vmem-used");
    const note = document.getElementById("vmem-note");
    if (vm.used_kib === null) {
      text.textContent = `${mib(vm.total_kib)} MiB`;
      bar.parentElement.classList.add("d-none");
      note.textContent =
        "The video library has not reported what it holds yet; it does when the stream starts.";
    } else {
      text.textContent = `${mib(vm.used_kib)} of ${mib(vm.total_kib)} MiB used`;
      bar.style.width = `${Math.min(100, (vm.used_kib / vm.total_kib) * 100)}%`;
      bar.parentElement.setAttribute("aria-valuenow", String(vm.used_kib));
      bar.parentElement.setAttribute("aria-valuemax", String(vm.total_kib));
      let msg = `${mib(vm.free_kib)} MiB free`;
      if (mma) {
        msg +=
          " of the MI heap, now; the live preview on this page holds part of it.";
      } else if (vm.updated) {
        const when = new Date(vm.updated * 1000).toLocaleTimeString();
        msg += ` of the kernel's rmem reservation, as the video library counted it when the stream started at ${when}.`;
      }
      const held = (vm.holders || []).reduce((sum, h) => sum + h.kib, 0);
      if (held > vm.used_kib + (vm.holders || []).length) {
        msg += ` The holders below add up to ${mib(held)} MiB, more than the ${mib(vm.used_kib)} MiB the pool reports used: their figures include memory outside it, and the bar follows the pool.`;
      }
      note.textContent = msg;
    }
    if (vm.holders && vm.holders.length) {
      const body = document.getElementById("vmem-holders-body");
      body.replaceChildren(...vm.holders.map((h) => row(h.name, h.kib)));
      document.getElementById("vmem-holders").classList.remove("d-none");
    }
    if (vm.nna && vm.nna.total_kib) {
      const nna = document.getElementById("vmem-nna");
      nna.textContent = `${mib(vm.nna.total_kib)} MiB more is reserved for the neural network accelerator (nmem).`;
      nna.classList.remove("d-none");
    }
    box.classList.remove("d-none");
  }

  // after the page's own settings, which share the agent with this read
  async function settled() {
    const field = document.querySelector('[id^="stream"][id$="_width"]');
    for (let i = 0; field && !field.value && i < 40; i++) {
      await new Promise((resolve) => setTimeout(resolve, 250));
    }
  }

  async function load() {
    if (!window.agentJsonRequest) return;
    await settled();
    try {
      show(await window.agentJsonRequest("/api/v1/runtime/video-memory"));
    } catch (_) {
      // an adapter without the endpoint: no panel
    }
  }

  window.addEventListener("load", load);
})();
