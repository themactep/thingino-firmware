(function () {
  const preview = $("#preview");
  if (preview) {
    // The stream dies with a camera reboot or a streamer restart. Reconnect
    // with a growing delay; a plain <img> keeps the last frame or stays blank.
    const previewSrc = preview.getAttribute("src");
    let retryMs = 2000;
    let retryTimer = null;
    const streamUrl = () =>
      `${previewSrc}${previewSrc.includes("?") ? "&" : "?"}_=${new Date().getTime()}`;
    const reconnect = () => {
      if (retryTimer || document.hidden) return;
      retryTimer = setTimeout(() => {
        retryTimer = null;
        preview.src = streamUrl();
      }, retryMs);
      retryMs = Math.min(retryMs * 2, 30000);
    };
    preview.addEventListener("load", () => {
      retryMs = 2000;
    });
    preview.addEventListener("error", reconnect);
    if (preview.complete && preview.naturalWidth === 0) reconnect();
    document.addEventListener("visibilitychange", () => {
      if (!document.hidden && preview.naturalWidth === 0) reconnect();
    });
  }

  const chartCanvas = $("#dataChart");
  const chartBanner = $("#chart-banner");
  const chartContainer = $("#chart-container");

  if (!chartCanvas || typeof Chart === "undefined") {
    // Chart.js not loaded: say why instead of always blaming paranoid mode.
    const paranoid = window.__paranoid === true;
    const icon = $("#chart-banner-icon");
    const title = $("#chart-banner-title");
    const text = $("#chart-banner-text");
    if (icon) {
      icon.className = `bi ${paranoid ? "bi-shield-shaded" : "bi-exclamation-triangle"}`;
    }
    if (title) {
      title.textContent = paranoid
        ? "Chart unavailable in Paranoid Mode"
        : "Chart library failed to load";
    }
    if (text) {
      text.innerHTML = paranoid
        ? 'This chart uses an online library. Disable Paranoid Mode in <a href="/config-webui.html">Web UI Settings</a> to load it, or view the live preview and stats on the left.'
        : 'The Chart.js library could not be loaded. Check this camera or browser internet access, or enable Paranoid Mode in <a href="/config-webui.html">Web UI Settings</a> to use a bundled copy. The live preview and stats still work.';
    }
    if (chartBanner) chartBanner.classList.add("visible");
    if (chartContainer) chartContainer.style.display = "none";
    return;
  }

  class SensorDataCollector {
    constructor() {
      this.sseUrl = "/x/json-heartbeat.cgi";
      this.historyUrl = "/x/json-daynight-history.cgi";
      this.sensorsUrl = "/x/json-daynight-sensors.cgi";
      /* the history and sensors CGIs come with thingino-daynightd */
      const uiConfig = window.thinginoUIConfig || {};
      this.hasDaynightd = !!(uiConfig.device && uiConfig.device.daynight);
      this.maxPoints = 300;
      this.data = {};
      this.chart = null;
      this.eventSource = null;
      this.isPaused = false;
      this.modeData = [];
      this.stats = {};
      this.thresholds = null; /* {night_pct, day_pct} */

      this.metrics = [
        { key: "daynight_brightness", label: "Brightness %", color: "#B8FF4D" },
      ];

      this.init();
    }

    init() {
      this.setupEventListeners();
      this.initChart();
      this.loadHistoryAndStartStream();
    }

    async loadHistoryAndStartStream() {
      await Promise.all([this.loadHistory(), this.loadThresholds()]);
      this.updateChart();
      this.startStream();
    }

    setupEventListeners() {
      const clearBtn = $("#clear-data");
      const pauseBtn = $("#toggle-pause");
      const exportJsonBtn = $("#export-json");
      const exportCsvBtn = $("#export-csv");
      const pointButtons = $$("#max-points button");

      if (clearBtn) {
        clearBtn.addEventListener("click", () => this.clearData());
      }
      if (pauseBtn) {
        pauseBtn.addEventListener("click", (e) => this.togglePause(e));
      }
      if (exportJsonBtn) {
        exportJsonBtn.addEventListener("click", () => this.exportJSON());
      }
      if (exportCsvBtn) {
        exportCsvBtn.addEventListener("click", () => this.exportCSV());
      }
      pointButtons.forEach((btn) => {
        btn.addEventListener("click", (e) => {
          pointButtons.forEach((b) => {
            b.classList.remove("btn-primary", "active");
            b.classList.add("btn-secondary");
          });
          e.target.classList.remove("btn-secondary");
          e.target.classList.add("btn-primary", "active");
          this.maxPoints = parseInt(e.target.dataset.points, 10) || 300;
          this.trimData();
        });
      });
    }

    initChart() {
      this.chart = new Chart(chartCanvas.getContext("2d"), {
        type: "line",
        data: {
          labels: [],
          datasets: [],
        },
        options: {
          responsive: true,
          maintainAspectRatio: false,
          interaction: {
            mode: "index",
            intersect: false,
          },
          plugins: {
            legend: {
              display: false,
            },
          },
          scales: {
            x: {
              display: true,
              title: {
                display: true,
                text: "Time",
              },
            },
            y: {
              display: true,
              min: 0,
              max: 100,
              title: {
                display: true,
                text: "Brightness %",
              },
            },
            y1: {
              display: false,
              type: "linear",
              min: 0,
              max: 1,
              position: "right",
            },
          },
        },
      });
    }

    startStream() {
      if (this.eventSource) return;

      this.eventSource = new EventSource(this.sseUrl);
      this.eventSource.onmessage = (event) => {
        if (this.isPaused) return;
        try {
          const json = JSON.parse(event.data);
          this.addDataPoint(json);
        } catch (error) {
          console.error("Failed to parse SSE data:", error);
        }
      };

      this.eventSource.onerror = (error) => {
        console.error("SSE connection error:", error);
        this.updateStreamStatus(false);
        this.eventSource.close();
        this.eventSource = null;
        setTimeout(() => this.startStream(), 5000);
      };

      this.updateStreamStatus(true);
    }

    async loadHistory() {
      if (!this.hasDaynightd) return;
      try {
        const response = await fetch(this.historyUrl);
        if (!response.ok) return;
        const history = await response.json();
        if (!Array.isArray(history) || history.length === 0) return;

        history.forEach((sample) => this.addDataPoint(sample, true, false));
        this.trimData();
        this.updateChart();
      } catch (error) {
        console.error("Failed to load daynight history:", error);
      }
    }

    /* Convert raw signal to brightness % using same formulas as daynightd */
    evToBrightness(ev) {
      const lo = 200000,
        hi = 2000000;
      if (ev <= lo) return 100;
      if (ev >= hi) return 0;
      return Math.round(
        100 *
          (1 - (Math.log(ev) - Math.log(lo)) / (Math.log(hi) - Math.log(lo))),
      );
    }

    tgToBrightness(tg) {
      const lo = 100,
        hi = 8000;
      if (tg <= lo) return 100;
      if (tg >= hi) return 0;
      return Math.round(100 - ((tg - lo) * 100) / (hi - lo));
    }

    async loadThresholds() {
      if (!this.hasDaynightd) return;
      try {
        /* Read brightness % thresholds directly from config.
           No conversion needed — config is the source of truth. */
        const response = await fetch(this.sensorsUrl);
        if (!response.ok) return;
        const s = await response.json();
        if (!s) return;

        const np = parseInt(s.night_threshold_pct, 10);
        const dp = parseInt(s.day_threshold_pct, 10);
        if (!Number.isNaN(np) && !Number.isNaN(dp) && np > 0 && dp > 0) {
          this.thresholds = { night_pct: np, day_pct: dp };
          this.updateStatsDisplay();
        }
      } catch (error) {
        console.error("Failed to load thresholds:", error);
      }
    }

    addDataPoint(jsonData, isHistory = false, updateChart = true) {
      /* History samples carry their own time_now; live SSE uses browser time */
      const timestamp =
        isHistory && jsonData.time_now
          ? new Date(parseInt(jsonData.time_now, 10) * 1000)
          : new Date();
      const timeStr = timestamp.toLocaleTimeString();

      this.chart.data.labels.push(timeStr);

      if (jsonData.daynight_mode !== undefined) {
        const currentMode = jsonData.daynight_mode === "night" ? 1 : 0;
        this.modeData.push(currentMode);
      }

      this.metrics.forEach((metric) => {
        if (!(metric.key in jsonData)) return;
        if (!this.data[metric.key]) {
          this.data[metric.key] = [];
        }
        const value = parseFloat(jsonData[metric.key]);
        if (!Number.isNaN(value) && value >= 0) {
          this.data[metric.key].push(value);
          this.updateStats(metric.key, value);
        }
      });

      this.trimData();
      if (updateChart) {
        this.updateChart();
      }
    }

    updateStats(metricKey, value) {
      if (!this.stats[metricKey]) {
        this.stats[metricKey] = {
          latest: value,
          min: value,
          max: value,
          avg: value,
          count: 1,
          sum: value,
        };
      } else {
        const stat = this.stats[metricKey];
        stat.latest = value;
        stat.min = Math.min(stat.min, value);
        stat.max = Math.max(stat.max, value);
        stat.count += 1;
        stat.sum += value;
        stat.avg = stat.sum / stat.count;
      }

      this.updateStatsDisplay();
    }

    updateStatsDisplay() {
      const container = $("#data-stats");
      if (!container) return;
      container.innerHTML = "";

      /* Night threshold card */
      if (this.thresholds) {
        const nightCard = document.createElement("div");
        nightCard.className = "stat-card night-threshold";
        nightCard.innerHTML = `
          <div class="stat-label">Night Thr</div>
          <div class="stat-value">${this.thresholds.night_pct}%</div>
          <div class="stat-detail">switch to night below</div>
        `;
        container.appendChild(nightCard);
      }

      /* Brightness card (from live data) */
      this.metrics.forEach((metric) => {
        const stat = this.stats[metric.key];
        if (!stat) return;
        const div = document.createElement("div");
        div.className = `stat-card ${metric.key}`;
        div.innerHTML = `
          <div class="stat-label">${metric.label}</div>
          <div class="stat-value">${stat.latest > 10 ? Math.round(stat.latest) : stat.latest.toFixed(1)}</div>
          <div class="stat-detail">Min: ${stat.min > 10 ? Math.round(stat.min) : stat.min.toFixed(1)} | Max: ${stat.max > 10 ? Math.round(stat.max) : stat.max.toFixed(1)}</div>
        `;
        container.appendChild(div);
      });

      /* Day threshold card */
      if (this.thresholds) {
        const dayCard = document.createElement("div");
        dayCard.className = "stat-card day-threshold";
        dayCard.innerHTML = `
          <div class="stat-label">Day Thr</div>
          <div class="stat-value">${this.thresholds.day_pct}%</div>
          <div class="stat-detail">switch to day above</div>
        `;
        container.appendChild(dayCard);
      }
    }

    updateChart() {
      this.chart.data.datasets = [];

      this.metrics.forEach((metric) => {
        if (!this.data[metric.key]) return;
        this.chart.data.datasets.push({
          label: metric.label,
          data: this.data[metric.key],
          borderColor: metric.color,
          backgroundColor: `${metric.color}20`,
          borderWidth: 2,
          tension: 0.4,
          fill: false,
          pointRadius: 1,
          pointBackgroundColor: metric.color,
          pointBorderColor: metric.color,
          pointBorderWidth: 1,
        });
      });

      /* Threshold reference lines */
      if (this.thresholds) {
        const len = this.chart.data.labels.length || 2;
        const addLine = (value, label, color) => {
          this.chart.data.datasets.push({
            label: label,
            data: Array(len).fill(value),
            borderColor: color,
            borderWidth: 1,
            borderDash: [6, 4],
            tension: 0,
            fill: false,
            pointRadius: 0,
          });
        };
        addLine(
          this.thresholds.night_pct,
          `${this.thresholds.night_pct}% night thr`,
          "rgba(255,100,100,0.6)",
        );
        addLine(
          this.thresholds.day_pct,
          `${this.thresholds.day_pct}% day thr`,
          "rgba(100,180,255,0.6)",
        );
      }

      if (this.modeData.length > 0) {
        this.chart.data.datasets.push({
          label: "Mode (0=Day, 1=Night)",
          data: this.modeData,
          borderColor: "rgba(128, 128, 128, 0.5)",
          backgroundColor: "rgba(128, 128, 128, 0.1)",
          borderWidth: 1,
          tension: 0,
          fill: false,
          pointRadius: 0,
          yAxisID: "y1",
        });
      }

      this.chart.update("none");
    }

    trimData() {
      if (this.chart.data.labels.length > this.maxPoints) {
        const excess = this.chart.data.labels.length - this.maxPoints;
        this.chart.data.labels.splice(0, excess);
        this.modeData.splice(0, excess);
        this.metrics.forEach((metric) => {
          if (this.data[metric.key]) {
            this.data[metric.key].splice(0, excess);
          }
        });
      }
    }

    async clearData() {
      const confirmed = await confirm("Clear all data?");
      if (!confirmed) return;
      this.data = {};
      this.modeData = [];
      this.stats = {};
      this.chart.data.labels = [];
      this.chart.data.datasets = [];
      this.chart.update();
      this.updateStatsDisplay();
    }

    togglePause(e) {
      this.isPaused = !this.isPaused;
      if (e && e.target) {
        e.target.textContent = this.isPaused ? "Resume" : "Pause";
        e.target.classList.toggle("btn-warning", this.isPaused);
        e.target.classList.toggle("btn-secondary", !this.isPaused);
      }
    }

    updateStreamStatus(connected) {
      const statusIcon = $("#stream-status");
      if (!statusIcon) return;
      if (connected) {
        statusIcon.classList.remove("disconnected");
        statusIcon.classList.add("connected");
        statusIcon.title = "Connected - Collecting sensor data";
      } else {
        statusIcon.classList.remove("connected");
        statusIcon.classList.add("disconnected");
        statusIcon.title = "Disconnected - Reconnecting...";
      }
    }

    exportJSON() {
      const payload = {
        exported_at: new Date().toISOString(),
        stats: this.stats,
        datapoints: this.data,
        labels: this.chart.data.labels,
      };
      this.downloadFile(
        JSON.stringify(payload, null, 2),
        "sensor-data.json",
        "application/json",
      );
    }

    exportCSV() {
      const headers = this.metrics.map((m) => m.label).join(",");
      const rows = this.chart.data.labels.map((label, idx) => {
        const values = this.metrics
          .map((m) => {
            const series = this.data[m.key];
            const value = series ? series[idx] : undefined;
            return typeof value === "number"
              ? value > 10
                ? Math.round(value)
                : value.toFixed(2)
              : "";
          })
          .join(",");
        return `"${label}",${values}`;
      });
      const csv = `Time,${headers}\n${rows.join("\n")}`;
      this.downloadFile(csv, "sensor-data.csv", "text/csv");
    }

    downloadFile(content, filename, type) {
      const blob = new Blob([content], { type });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = filename;
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      URL.revokeObjectURL(url);
    }
  }

  new SensorDataCollector();
})();
