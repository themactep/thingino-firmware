# thingino-ipud

On-camera object detection on the Infinity6C IPU, the SoC's neural-network unit.

## Pipeline

```text
SCL output port (model size, NV12) -> MI_IPU_Invoke -> YOLOv5 decode + NMS -> sinks
```

- **Frames.** raptor owns SCL device 0, channel 0, and configures ports 0-3 as
  its streams need. ipud configures, enables and drains a port raptor left
  unconfigured (the highest free one), at the model's input size, NV12, no
  compression. A second process may do this on raptor's channel; the frames
  arrive at the sensor rate and raptor's own ports are not disturbed. Ports 2
  and 3 take at most 1920 wide. If raptor restarts, the port goes with its
  channel; ipud notices and opens it again.
- **Inference.** `libmi_ipu.so` from the SigmaStar drop, dlopened after its MI
  dependencies, after `MI_SYS_Init(0)`. `CreateDevice` opens the IPU (it also
  takes a firmware file, which this runtime never reads: below), `CreateCHN`
  loads the compiled model. `DevAttr.work_buf_bytes` must cover the model's
  variable buffer; ipud reads it from the model header with
  `MI_IPU_GetOfflineModeStaticInfo` (word 0 of a 92-byte info on this drop). The
  model must be compiled for the runtime the drop carries: a model from an older
  SGS release is refused at `CreateCHN` (error 54).
- **Memory.** With an 800x480 model ipud takes 4.27 MB of the MMA heap at a cap
  of 12 a second or less, 4.85 MB at full rate, all returned when it exits:
  the model (913 KB), its variable buffer (1.66 MB), the output tensors
  (532 KB) and the port's frames (576 KB each, two at depth 1, three at depth 2;
  `-D`). Check the heap's free space
  (`/proc/mi_modules/mi_sys_mma/mma_heap_name0`) before enabling it on a unit
  with a small heap.
- **Zero copy.** The model's input tensor is one NV12 plane. When the SCL frame is
  packed (stride equal to the width, UV right after Y), ipud points the input
  tensor at the frame's own buffer. On the first frame it runs both the copy and
  the zero-copy path and keeps zero copy only if the outputs are byte-identical.
  MI allocates the channel's input buffer at `CreateCHN` and keeps it until the
  channel goes (`PutInputTensors` does not return it), so once zero copy has
  passed ipud re-creates the channel with input depth 0, which allocates none,
  checks the new channel on the same frame, and keeps it only if the outputs are
  again byte-identical (576 KB less). A frame that is not packed later sends it
  back to the copy path, with the buffer.
- **Port depth.** One frame queued for ipud (depth 1, two frames in MI) keeps up
  with a 10 a second cap; at full rate depth 1 holds ipud to about 15 a second,
  depth 2 (three frames) keeps 24-25. ipud picks 1 for a cap of 12 or less.
- **Decode.** Anchor-based YOLOv5 heads `[1, 3, H, W, 5 + nc]` of quantised
  logits (`real = (q - q_zero) * q_scale`), decoded the v6+ way
  (`xy = (2s - 0.5 + grid) * stride`, `wh = (2s)^2 * anchor`, score =
  `sig(obj) * sig(best class)`), the stock YOLOv5 anchors, then per-class NMS.

## Facts found on hardware

- `MI_IPU_Invoke` does not write the input tensor back from the CPU cache. After
  the CPU fills the input, call `MI_SYS_FlushInvCache` on it before `Invoke`, or
  the IPU reads part of the previous frame and the same input gives different
  outputs on every call (`ipu_rt.c`, `cache_mode`).
- `MI_SYS_ChnOutputPortGetBuf(port*, bufinfo*, handle*)` takes no SoC id and
  copies out a 488-byte `MI_SYS_BufInfo_t`; `MI_SYS_GetFd(port*, int*)` takes
  none either, `MI_SYS_SetChnOutputPortDepth` does. The frame fields' offsets in
  that struct are in `scl_src.c`.
- The output descriptor's `inner_bytes` is in bytes (22 for 11 INT16 channels).
- The drop's `libmi_ipu.so` never reads the IPU firmware file `CreateDevice` is
  given. On an SSC378DE camera an empty and an all-zero file ran the model just
  as SigmaStar's Infinity6E firmware file did, and no read moved the file's
  access time; on an SSC378QE and an SSC377D camera ipud ran with no file at
  all, at the same `Invoke` time as with one. So ipud needs none: it passes a
  file only when one is there (`-f`), and the built-in set has none. The
  Infinity6E library opens `/config/dla/ipu_firmware.bin` itself, so a port to
  that SoC would need one.

## Outputs

Box coordinates are normalised to the full frame.

- **Status file** `/run/ipud/status.json`, rewritten every 500 ms: rate, IPU time,
  port, the latest objects. The web UI page and the preview overlay read it.
- **Socket** `/run/ipud.sock`: one JSON line per inference to every client
  (`ipucat` prints them), with the frame's MI pts, for local consumers that need
  low latency.
- **MQTT** (`ipud.mqtt`), with the broker of `/etc/send2.json`:
  `<topic>/status` online/offline (retained, and the last will),
  `<topic>/<label>` ON/OFF on presence change (retained, with a hold), and
  `<topic>/detections` (the socket line) while something is detected, at most
  every `mqtt_interval_ms`, and one line with no objects when the last one goes.
  On every (re)connect ipud republishes each reported class's state, and on
  exit it turns off what was on, so no retained ON outlives a run.
- **Home Assistant** (`ipud.ha`): `ipud-ha` (in `/usr/libexec/`) publishes MQTT
  discovery through thingino-ha's library for the camera's own HA device: a
  `<Class> detected` occupancy sensor per reported class and an "Objects"
  sensor (the count, the boxes as attributes). ipud then publishes on
  thingino-ha's broker under `cameras/<hostname>/ipud/`, in place of
  `ipud.mqtt`'s topic. What was published is listed in `/etc/ipud-ha.list`;
  turning it off clears exactly that.
- **Hook** (`ipud -x cmd`): `cmd <label> ON|OFF` on each presence change, with
  `IPUD_SCORE` and `IPUD_DRAW` (the class's boxes, as Frigate's `draw` object)
  in its environment.
- **Frigate events** (`ipud.frigate`, `frigate_url`, `frigate_camera`): the hook
  `ipud-frigate` opens a Frigate manual event while a class is present (sub
  label `ipud`, the boxes drawn on its snapshot) and ends it after, through
  Frigate's API on its internal port 5000.
- **ONVIF events** (`ipud.onvif`): `ipud-onvif` (installed in `/usr/libexec/`)
  adds one event per object group to `/etc/onvif.json`, and ipud keeps
  `/run/motion/ipud_<group>` while any reported class of the group is present
  (with the presence hold); `onvif_notify_server` raises the event while the
  file exists. The groups and topics are person (`PeopleDetect`), vehicle
  (bicycle, car, motorcycle, bus, truck: `VehicleDetect`) and pet (cat, dog:
  `DogCatDetect`), all under `tns1:RuleEngine/MyRuleDetector/`, the set Home
  Assistant's ONVIF integration turns into Person, Vehicle and Pet Detection
  sensors. Only the groups of the reported classes are added. The ONVIF server
  takes at most 8 events, relays included; a group that does not fit is skipped
  with a warning rather than break the server's config.

## Settings

The `ipud` block of `/etc/thingino.json` (defaults in `ipud.json`); `S35ipud`
reads it at start, and the web UI page writes it and restarts ipud.

`json-ipud.cgi`, signed in:

| Request | Answer |
|---|---|
| `GET` | `{"config":{<the ipud block over the defaults>},"resolved":{..},"available":{..},"files":{..},"status":{..}}`: the settings, the model and firmware the source resolves to, what the camera and its SD card hold, whether the resolved files exist, and ipud's status |
| `GET ?a=status` | ipud's status file (`/run/ipud/status.json`) alone |
| `GET ?a=stream` | server-sent events: one `data:` line per inference from `/run/ipud.sock` (through `ipucat`), and `{"running":false}` when ipud is not running or stops |
| `POST {"ipud":{...}}` | merges the block into `/etc/thingino.json`, restarts ipud in the background, answers as `GET` |

## Where the model comes from

`ipud.source` picks it; `ipud-paths` (installed in `/usr/libexec/`) resolves it
for both `S35ipud` and the web UI's CGI:

| `source` | Model |
|---|---|
| `builtin` (default) | `/usr/share/ipud/model.img` |
| `sdcard` | `<sd_dir>/<sd_model>`, the first `*.img` there when `sd_model` is empty; `sd_dir` defaults to `/mnt/mmcblk0p1/ipud` |
| `custom` | `model` |

A config from before `source` that names its own `model` counts as `custom`.
The class names come from a `<model>.labels` file beside the model (one
comma-separated line) when there is one, else from `labels`, else ipud's
default, the built-in model's six classes in COCO order:
`person,bicycle,car,motorcycle,bus,truck`.

No IPU firmware is needed ([Facts found on hardware](#facts-found-on-hardware)).
A firmware file that is there is still passed on (`ipud -f`):
`<sd_dir>/ipu_firmware.bin` for `sdcard`, `firmware` for `custom`, and
otherwise `/usr/share/ipud/ipu_firmware.bin`, which this package does not
install.

The model is never in this repository: no license lets us publish a vendor
model. A private build stages it, with its `model.labels`, in this package's
`vendor/` folder (git-ignored) before it builds, and the package installs both
to `/usr/share/ipud/`; an image built without it has no built-in model, and
the web UI page says so. New models, ours or a vendor's, go on the SD card with
no rebuild: drop the `.img` (and a `.labels`) in the folder and pick it on the
page.

## Getting the vendor files

An image built without the model can use one from the camera itself. The
SigmaStar cameras that ship an IPU detector carry their compiled model in the
stock firmware; taken from a full flash read of the camera or from its vendor
firmware download, it is the `model.img` ipud runs, with its class names as
`model.labels`. Copy the two into this package's `vendor/` before a build, or
the folder onto the SD card as `ipud/` and set the source to `sdcard`. No IPU
firmware is needed.
