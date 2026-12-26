# thingino-detect

The common part of on-camera object detection, whichever detector a camera
has: one event front end (a status file, a socket, MQTT, ONVIF events, Home
Assistant entities, Frigate events) and the Detection page of the web UI.

raptor runs the detector, and `detectd` (this package) publishes what it
finds:

| Platform | Detector | Select with |
|---|---|---|
| Ingenic | raptor's IVS detection in `rvd` (`[motion] algorithm` `persondet` or `yolo`) | `BR2_PACKAGE_THINGINO_RAPTOR_IVS_DETECT` |
| SigmaStar | raptor's `rai`, a model on the IPU (`algorithm` `ring`) | `BR2_PACKAGE_THINGINO_RAPTOR_RAI` |

Nothing selects this package on its own; `detectd` is built only with one of
the two.

## Files

| Installed as | From | When |
|---|---|---|
| `/usr/libexec/detect-events` | `detect-events` | always (sourced, not run) |
| `/usr/libexec/ipud-onvif`, `ipud-ha`, `ipud-frigate` | the same | always |
| `/usr/sbin/detectd`, `/etc/init.d/S36detectd` | `detectd.c`, `detfront.c`, `S36detectd` | raptor's detection |
| `/etc/raptor.d/detectd` | `raptor-hook` | raptor's detection |
| `/usr/share/thingino-defaults/46-detect.json` | `detect.json` | raptor's detection |
| `/var/www/x/json-detectd.cgi` | `www/x/json-detectd.cgi` | raptor's detection and the web UI |
| `/var/www/config-detect.html`, `/var/www/a/config-detect.js`, `/var/www/a/detect-overlay.js`, `/var/www/a/plugins/detect.webui.json` | `www/`, `detect.webui.json` | the web UI |

`detfront.c` and `detfront.h` are not installed: they are built into `detectd`.

## Settings

The `detect` block of `/etc/thingino.json`. Its defaults are in
`46-detect.json`; a key that is missing or empty takes its default.

| Key | Default | Meaning |
|---|---|---|
| `report` | `person,car` | the classes to report, comma-separated; a name the model lacks is skipped with a warning, and when none matches every class is reported. `car` also takes a model's single class `vehicle`. Empty takes the default, as for every key (`detectd -k ''`, which `S36detectd` never passes, reports every class) |
| `hold_ms` | `3000` | how long a class stays present after its last detection |
| `mqtt` | `false` | publish to the broker of `/etc/send2.json` (`mqtt.host`, `port`, `username`, `password`, `client_id`) |
| `mqtt_topic` | empty | the MQTT base topic; empty is `thingino/<hostname>/ipud` |
| `mqtt_interval_ms` | `500` | the shortest time between two `detections` messages |
| `onvif` | `false` | ONVIF events for the reported classes |
| `ha` | `false` | Home Assistant entities on the camera's device (uses `thingino-ha`'s broker; takes precedence over `mqtt`) |
| `frigate` | `false` | a Frigate event per class while it is present |
| `frigate_url` | empty | Frigate's internal API, `http://<frigate-host>:5000` |
| `frigate_camera` | empty | this camera's name in Frigate's config |

`detectd` runs only when raptor detects objects (`[motion] enabled = true` in
`/etc/raptor.conf`, with `algorithm` `persondet`, `yolo` or `ring`) and at least one of
`mqtt`, `onvif`, `ha` or `frigate` is on. Otherwise `S36detectd` writes the
reason to `/run/detectd/status.json` and starts nothing. The class names are
`person` for `persondet`, else the agent's `motion/labels`. A name is at most
23 characters, and a quote, backslash or control character in it becomes `_`;
`detectd` logs a warning for each name it changes, since its MQTT topics and
events then carry the changed name.

## The event front end

A detector hands `detfront` the objects of each inference, with boxes as
fractions of the full frame (`[x0,y0,x1,y1]`). It keeps a presence state per
class, with the hold, so a missed frame does not end a detection, and feeds:

| Output | What |
|---|---|
| status | a JSON file rewritten at most once a second (`/run/detectd/status.json`); the page reads it |
| socket | a UNIX stream socket (`/run/detectd.sock`): one JSON line per inference to every client |
| MQTT | `<topic>/status` `online`/`offline` (the will), `<topic>/<label>` `ON`/`OFF` on a presence change (retained), `<topic>/detections` one JSON line while objects are present |
| ONVIF | `/run/motion/ipud_person`, `ipud_vehicle`, `ipud_pet`, each present while a reported class of its group is |
| hook | `<hook> <label> ON` or `OFF` on each presence change, with `IPUD_SCORE` and `IPUD_DRAW` in the environment |

The broker comes from `IPUD_MQTT_HOST`, `IPUD_MQTT_PORT`, `IPUD_MQTT_USER`,
`IPUD_MQTT_PASS` and `IPUD_MQTT_CLIENT_ID`.

`detectd` asks `ivs-detections` every 250 ms on the detector's control socket:
`/var/run/rss/rvd.sock`, or `/var/run/rss/rai.sock` with `algorithm = ring`.
`detectd -h` lists its options.

## The model on SigmaStar

`rai` runs a YOLOv5 compiled with the vendor's SDK (`.img`); none is shipped.
The Detection page lists the model files in `/usr/share/models` and in a
`models` folder at the top of a card. A card's model loads only while its
SHA-256 is the one it had when it was saved on the page (`[motion]
model_sha256`, `[rai] model_search = card`); turning detection on saves it again.
A path on a card written into `raptor.conf` by hand, without `model_sha256`, is
loaded unchecked.

The class count, names and thresholds come from `/etc/raptor.conf`, else from
the model's own conf beside it, `<name>.img.conf`:

```ini
[motion]
num_classes = 2
class_names = person,vehicle
conf_threshold = 45
```

Drawing the boxes into the sub stream takes a region of its whole frame from
the media memory the model needs too, so the page turns that off when this method is
chosen for the first time.

## detect-events

Sourced by `S36detectd`, which defines `get KEY` for its block.

- `detect_events NAME REPORT LABELS` turns each output on or off from the
  block. It sets `DE_DIR` (the ONVIF event folder), `DE_TOPIC` (the MQTT base
  topic) and `DE_HOOK` (the presence hook), each empty when off, for the
  daemon's `-O`, `-q` and `-x`, and exports the `IPUD_MQTT_*` and
  `IPUD_FRIGATE_*` variables. `LABELS` empty is the six default classes
  (`person,bicycle,car,motorcycle,bus,truck`).
- `detect_events_off` removes the ONVIF events and the Home Assistant
  entities an earlier start made.

The outputs keep `ipud`'s names on every platform (the event files, the Home
Assistant topics, Frigate's `sub_label`, the default MQTT topic), so a
controller sees one kind of camera, whichever detector found the object.

### ipud-onvif

`ipud-onvif on GROUP...` adds one event per group (`person`, `vehicle`,
`pet`) to `/etc/onvif.json`, and drops the ones not named; `ipud-onvif off`
drops them all. The topics are `tns1:RuleEngine/MyRuleDetector/PeopleDetect`,
`VehicleDetect` and `DogCatDetect`, which Home Assistant's ONVIF integration
turns into binary sensors. `onvif_notify_server` raises an event while the
group's file in `/run/motion` exists. The server takes at most 8 events, and
each relay in `onvif.json` counts against them; past that it refuses the whole
file, so a group that does not fit is skipped with a warning.
`onvif_notify_server` is restarted only when the events changed.

### ipud-ha

`ipud-ha on REPORT LABELS` publishes MQTT discovery for a binary sensor per
reported class ("Person detected", `occupancy`) and an "Objects" sensor (the
count, with the boxes as attributes), on the device `thingino-ha` registers.
The state is under `cameras/<id>/ipud/`: `<label>` `ON`/`OFF` and
`detections`; the entities are available while both `cameras/<id>/status`
and `cameras/<id>/ipud/status` are online. What was published is listed in
`/etc/ipud-ha.list`, and `ipud-ha off` clears exactly that. `ipud-ha env`
prints the broker and topic as shell assignments. Discovery runs in the
background, because at boot the init script runs before the network is up.

### ipud-frigate

`ipud-frigate LABEL ON` creates a manual Frigate event
(`POST /api/events/<camera>/<label>/create`, `sub_label` `ipud`, the score,
no duration, the recording kept, the boxes drawn on the snapshot);
`ipud-frigate LABEL OFF` ends it (`PUT /api/events/<id>/end`);
`ipud-frigate reset` ends every event an earlier run left open: the ids kept in
`/run/ipud/frigate/<label>`, and the `ipud` events Frigate reports in progress
for this camera, since a reboot empties `/run`. At boot it runs before the
network is up, so it asks Frigate again every 2 s until it answers, for up to
`IPUD_FRIGATE_WAIT` seconds (180), in the background; an event opened in the
meantime is left open. It reads `IPUD_FRIGATE_URL` and `IPUD_FRIGATE_CAMERA`.

## raptor's hook

`S31raptor` runs every executable in `/etc/raptor.d` with `stop` before any
raptor daemon goes down and with `start` once they are back.
`/etc/raptor.d/detectd` runs `S36detectd` with the same argument, so
`detectd` follows the restarted detector's method and class names.

## The web UI

The Detection page (Settings, Detection) shows the detector's status and
settings, the model, the preview boxes and the event outputs. The web UI's
feature flags say whether the camera has one: `detect` (from
`thingino-raptor`'s `raptor-detect.webui.json`, installed with raptor's
detection and this package). Without it, the page says "This camera has no on-camera
detection."

`json-detectd.cgi`, signed in:

| Request | Answer |
|---|---|
| `GET` | `{"config":{<the detect block over the defaults>},"status":{<detectd's status>}}` |
| `GET ?a=status` | the status alone |
| `POST {"detect":{...}}` | merges the block into `/etc/thingino.json`, restarts `detectd` in the background, answers as `GET` |

The detection itself (method, model, thresholds) is raptor's
`[motion]`, which the page saves through the agent's `settings/motion`. The
page's `rvd` back end also reads the preview feed `/x/json-detect.cgi`, which
`thingino-raptor` installs with raptor's detection, beside the overlay's feeder
`preview-detect.js`. `detectd` works without them.

`detect-overlay.js` draws the boxes on the preview page. A detector's own
script feeds it:

```js
const overlay = window.thinginoDetectOverlay.create({
  canvasId, buttonId, storeKey, title,
  start() {}, // begin feeding: call overlay.draw(objects)
  stop() {},  // stop feeding
});
```

`overlay.draw(objects)` takes a list of
`{ label, score, box: [x0, y0, x1, y1] }`, the box in fractions of the frame,
or `null` to hide the overlay. The overlay is off until the viewer turns it on
with its button (remembered per browser). `start()` runs while it is on, the
tab is visible and the player shows a picture; `stop()` runs when any of that
ends or the page is left.
