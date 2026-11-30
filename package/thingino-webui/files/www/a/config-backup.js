(function () {
  const exportBtn = document.getElementById("exportBtn");
  const importBtn = document.getElementById("importBtn");
  const importFile = document.getElementById("importFile");
  const statusEl = document.getElementById("backupStatus");
  const rebootWrap = document.getElementById("rebootWrap");
  const MAX_BYTES = 1048576;

  function setStatus(message, variant) {
    if (!statusEl) return;
    statusEl.textContent = message;
    statusEl.className = "alert alert-" + (variant || "info") + " mt-3";
    statusEl.classList.remove("d-none");
  }

  async function exportConfig() {
    if (rebootWrap) rebootWrap.classList.add("d-none");
    setStatus("Exporting…", "info");
    exportBtn.disabled = true;
    try {
      const res = await fetch("/x/config-backup.cgi", {
        method: "GET",
        credentials: "same-origin",
        cache: "no-store",
      });
      if (!res.ok) {
        const text = await res.text();
        let msg = "Export failed (HTTP " + res.status + ")";
        try {
          const data = JSON.parse(text);
          if (data.error && data.error.message) msg = data.error.message;
        } catch (e) {
          /* keep msg */
        }
        throw new Error(msg);
      }
      const blob = await res.blob();
      const disp = res.headers.get("Content-Disposition") || "";
      let name = "thingino-config.tgz";
      const m = /filename="?([^";]+)"?/i.exec(disp);
      if (m) name = m[1];
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = name;
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(function () { URL.revokeObjectURL(url); }, 2000);
      setStatus("Export downloaded (" + blob.size + " bytes).", "success");
    } catch (err) {
      setStatus(err.message || "Export failed", "danger");
    } finally {
      exportBtn.disabled = false;
    }
  }

  async function importConfig() {
    if (rebootWrap) rebootWrap.classList.add("d-none");
    const file = importFile && importFile.files && importFile.files[0];
    if (!file) {
      setStatus("Choose a .tgz export first.", "warning");
      return;
    }
    if (file.size > MAX_BYTES) {
      setStatus("Archive is larger than the 1 MiB limit.", "danger");
      return;
    }
    if (
      !window.confirm(
        "Import this archive? Current cfg-backup files will be overwritten after a local backup is written on the camera.",
      )
    ) {
      return;
    }
    setStatus("Importing…", "info");
    importBtn.disabled = true;
    try {
      const res = await fetch("/x/config-backup.cgi", {
        method: "POST",
        credentials: "same-origin",
        cache: "no-store",
        headers: { "Content-Type": "application/gzip" },
        body: file,
      });
      const text = await res.text();
      let data = {};
      try {
        data = JSON.parse(text);
      } catch (e) {
        throw new Error("Import failed (HTTP " + res.status + ")");
      }
      if (!res.ok || data.error) {
        throw new Error(
          (data.error && data.error.message) ||
            "Import failed (HTTP " + res.status + ")",
        );
      }
      const n = (data.applied && data.applied.length) || 0;
      setStatus(
        "Imported " +
          n +
          " file(s). Camera backup: " +
          (data.backup || "written") +
          ".",
        "success",
      );
      if (rebootWrap) rebootWrap.classList.remove("d-none");
    } catch (err) {
      setStatus(err.message || "Import failed", "danger");
    } finally {
      importBtn.disabled = false;
    }
  }

  if (exportBtn) exportBtn.addEventListener("click", exportConfig);
  if (importBtn) importBtn.addEventListener("click", importConfig);
})();
