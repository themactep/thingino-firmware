function runMotorCmd(args) {
  return fetch(`/x/json-motor.cgi?${args}`)
    .then((res) => res.json())
    .then(({ message }) => {
      const { x, y } = message || {};
      if (x !== undefined && y !== undefined) {
        console.log("Position:" + x + "," + y);
      }
      return message;
    });
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function normalizePreviewControlMode(value) {
  return value === "continuous" ? "continuous" : "step";
}

function getPreviewControlMode() {
  const motorParams = window.motorParams || {};
  return normalizePreviewControlMode(motorParams.preview_control_mode);
}

async function ensureMotorParams() {
  if (window.motorParams) {
    return window.motorParams;
  }
  try {
    await window.thinginoVideoStarted;
    const response = await fetch("/x/json-motor-params.cgi");
    const motorParams = await response.json();
    window.motorParams = motorParams;
    return motorParams;
  } catch (error) {
    console.error("Failed to load motor parameters:", error);
    window.motorParams = {
      steps_pan: 0,
      steps_tilt: 0,
      pos_0_x: 0,
      pos_0_y: 0,
      preview_control_mode: "step",
    };
    return window.motorParams;
  }
}

async function moveMotor(dir, steps = 100, d = "g") {
  // Use motor parameters loaded from backend
  const motorParams = window.motorParams || {
    steps_pan: 0,
    steps_tilt: 0,
    pos_0_x: 0,
    pos_0_y: 0,
  };
  const x_max = motorParams.steps_pan;
  const y_max = motorParams.steps_tilt;
  const x0 = Number(motorParams.pos_0_x);
  const y0 = Number(motorParams.pos_0_y);
  const step = x_max / steps;
  if (dir === "homing") {
    // calibrate drives into the end stop and ends at the home position
    await runMotorCmd("d=r");
  } else if (dir === "cc") {
    runMotorCmd("d=x&x=" + x_max / 2 + "&y=" + y_max / 2);
  } else {
    let y = dir.includes("d") ? -step : dir.includes("u") ? step : 0;
    let x = dir.includes("l") ? -step : dir.includes("r") ? step : 0;
    runMotorCmd("d=g&x=" + x + "&y=" + y);
  }
}

// Initialize motor controls when DOM is ready
document.addEventListener("DOMContentLoaded", async function () {
  const uiConfig = window.thinginoUIConfig || {};
  const hasMotors = uiConfig.device && uiConfig.device.motors === true;

  if (!hasMotors) {
    return;
  }
  await ensureMotorParams();

  const motorOverlay = $("#motor-overlay");
  if (motorOverlay) {
    motorOverlay.style.display = "";
  }

  let timer;
  const stepMode = getPreviewControlMode() === "step";

  function bindStepControls() {
    $$(".jst a.s").forEach((el) => {
      el.onclick = (ev) => {
        if (ev.detail === 1) {
          timer = setTimeout(() => {
            moveMotor(ev.target.dataset.dir, 100);
          }, 200);
        }
      };
      el.ondblclick = (ev) => {
        if (ev.detail === 2) {
          clearTimeout(timer);
          moveMotor(ev.target.dataset.dir, 10);
        }
      };
    });
  }

  function bindContinuousControls() {
    // Press: start a continuous move and renew its lease every 250 ms.
    // Release, or a page that goes away, stops it; if the renewals stop
    // arriving the daemon stops by itself when the 500 ms lease runs out.
    let moving = false;
    let renew = null;
    const leaseMs = 500;
    const renewMs = 250;

    const stopContinuousMove = () => {
      if (!moving) return;
      moving = false;
      clearInterval(renew);
      renew = null;
      runMotorCmd("d=s");
    };

    const startContinuousMove = (dir) => {
      if (!dir) return;
      const y = dir.includes("d") ? -1 : dir.includes("u") ? 1 : 0;
      const x = dir.includes("l") ? -1 : dir.includes("r") ? 1 : 0;
      const cmd = "d=c&l=" + leaseMs + "&x=" + x + "&y=" + y;
      moving = true;
      runMotorCmd(cmd);
      renew = setInterval(() => runMotorCmd(cmd), renewMs);
    };

    window.addEventListener("blur", stopContinuousMove);
    document.addEventListener("visibilitychange", () => {
      if (document.hidden) stopContinuousMove();
    });

    $$(".jst a.s").forEach((el) => {
      // A second press on the same direction within this window belongs to a
      // double tap, not to a new hold gesture.
      const doubleTapMs = 300;
      let lastReleaseAt = 0;
      el.style.touchAction = "manipulation";

      const stopHandler = () => {
        stopContinuousMove();
        lastReleaseAt = Date.now();
      };
      el.addEventListener("pointerdown", (ev) => {
        ev.preventDefault();
        if (Date.now() - lastReleaseAt < doubleTapMs) return;
        if (el.setPointerCapture && ev.pointerId !== undefined) {
          el.setPointerCapture(ev.pointerId);
        }
        startContinuousMove(el.dataset.dir);
      });
      el.addEventListener("pointerup", stopHandler);
      el.addEventListener("pointerleave", stopHandler);
      el.addEventListener("pointercancel", stopHandler);
      el.addEventListener("lostpointercapture", stopHandler);
      el.addEventListener("dblclick", (ev) => ev.preventDefault());
      el.addEventListener("contextmenu", (ev) => ev.preventDefault());
    });
  }

  if (stepMode) {
    bindStepControls();
  } else {
    bindContinuousControls();
  }

  $(".jst a.b").onclick = (ev) => {
    if (ev.detail === 1) {
      timer = setTimeout(() => {
        moveMotor("cc");
      }, 200);
    }
  };

  $(".jst a.b").ondblclick = (ev) => {
    clearTimeout(timer);
    moveMotor("homing");
  };

  runMotorCmd("d=j");
  showLivePosition(motorOverlay);
});

// Live position and movement from the daemon's status stream.
function showLivePosition(overlay) {
  if (!overlay || typeof EventSource !== "function") return;
  const label = document.createElement("div");
  label.id = "motor-pos";
  label.className = "small text-center";
  label.style.pointerEvents = "none";
  label.textContent = "--,--";
  overlay.appendChild(label);

  const source = new EventSource("/x/json-motor-stream.cgi");
  source.onmessage = (ev) => {
    try {
      const s = JSON.parse(ev.data);
      if (s.x === undefined) return;
      label.textContent =
        s.x +
        "," +
        s.y +
        (s.busy ? " \u25cf" : "") +
        (s.calibrated === false ? " (not calibrated)" : "") +
        (s.coils_on ? " (coils may be on)" : "");
      window.motorStatus = s;
    } catch (e) {
      /* a partial or error event: keep the last position */
    }
  };
  window.addEventListener("pagehide", () => source.close());
}
