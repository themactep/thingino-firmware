# The Playback page

`/playback.html` shows one day of what `rmr` recorded. It is installed with
`BR2_PACKAGE_THINGINO_RAPTOR_RMR`, and `raptor-playback.webui.json` puts it in
the menu beside the live picture.

A PATH below is a recording's path from the storage folder, as `rmr` names it:
`[clips/|locked/]YYYY-MM-DD/[HH/]HH-MM-SS[_TAG][.N].mp4`. The scripts take no
other name, and none that a link leads to. `playback-lib.sh` holds that check
and finds the storage folder, which must be under `/mnt/`.

## `x/json-playback.cgi[?day=YYYY-MM-DD]`

One local day, without `day` the latest one with a recording. It is read from
rmr's catalog (`rmr/CATALOG.md` in raptor) and checked against the folders.
The answer is text, one thing a line, and the first word says what:

| Line | Meaning |
|---|---|
| `day DAY FROM TO` | the day, and its local midnights in seconds UTC |
| `now SECONDS` | the camera's clock |
| `today DAY` | the camera's day now |
| `zone NAME` | the camera's time zone, when it has a name |
| `storage ok` or `storage none` | `none`: the recordings' folder is not there |
| `days DAY...` | every day with a folder |
| `stalled` | rmr is to record and its storage takes nothing |
| `open SIZE PATH TIME` | a file rmr is writing, and when it last did |
| `plain SIZE PATH TIME` | a file with no line in the catalog, and when it was last written |
| `NUMBER ...` | a catalog line as it is, a file's or an event's |
| `at BYTES` | how long the day's catalog file is, for `watch` |
| `end` | the last line: without it the answer was cut short |

With `&watch=BYTES` it goes on as an event stream: what was added to the day's
catalog file from there on, with `now`, `today`, `storage`, `stalled` and
`open` as above, and

| Line | Meaning |
|---|---|
| `active` | rmd sees something at this moment |
| `again` | the catalog was written anew: ask for the whole day |

## `x/json-playback-file.cgi?file=PATH[&dl=1]`

The file, or the one range the request names; with `dl=1` as a download. A
POST of `action=delete&file=PATH` deletes it, unless rmr has it open.

## `x/json-scrub.cgi?PATH:OFFSET-LENGTH[,...][;PATH:...]`

Pieces of recordings in one answer: for each one, in the order asked, a line
with its length and then its bytes. The length is 0 for one that is not there.
A request for each keyframe would spend its time on starting the script.

A camera with little memory stands still when many scripts run at once, until
its watchdog restarts it. So two of these run at a time, whoever asks, and none
with less than 8 MB free. Any other request gets a 503, and the page asks
again.

## The player

`mp4-source.js` plays a file through Media Source. rmr's files begin with an
index of their fragments (`sidx`), so any place is one request away; Firefox
left to itself reads a file from its start to get to its middle. A file with no
index (from an rmr without one, or only just begun), a codec Media Source does
not take, or a browser without it: the video gets the address itself.

`scrub-source.js` has the picture under the pointer while the timeline is
dragged. Each fragment begins with a keyframe; it reads only those, up to 16 in
a request, and puts them in a Media Source of its own at their time of the
day. The first pass over an hour brings a coarse row of pictures, and staying
near a place the finer ones. Only a file with its line in the catalog is shown
like this, as its place in the day has to be exact. Any other is moved through
in the player.
