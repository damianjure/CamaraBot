# Churchfront Video

A simple ATEM control surface for church booths, with PTZ camera control and live
camera previews. Part of the Churchfront App Suite (Churchfront Cues, Churchfront Screens,
Churchfront Lights, Churchfront Tracks). Native macOS 14+, SwiftUI.

- `Sources/CueATEM`: the shared engine. `ATEM.swift` speaks the ATEM network
  protocol (UDP 9910) with two-way state; `PTZ.swift` drives Canon cameras over
  Canon's HTTP control and VISCA cameras (VISCA over IP UDP 52381, or VISCA over
  TCP 5678); `CameraLogin.swift` keeps the cameras' admin login in the Keychain.
  Meant to be used by Churchfront Screens (slide actions) and Churchfront Cues too.
- `Sources/NDIBridge`: copied from Churchfront Screens; loads the NDI runtime at run time.
- `Sources/CueVideo`: the app.
  - One window with two views, switched in the top bar or the View menu:
    - **Operator** (⌘1, where it always opens), for the booth volunteer: Next and
      Live monitors, the source row, then exposure, saved shots, the joystick and
      Fade / Cut / Black / key buttons. Camera controls always act on the camera on Next.
    - **Engineer** (⌘2), for whoever sets the system up, with a page each for Stage
      scan (⇧⌘S), Routing (⇧⌘R), the Full switcher (⇧⌘K: keys, DSKs, styles, T-bar,
      macros, aux), Setup (⌘,: switcher, source row, key buttons, cameras and their
      shots, the camera admin login) and Status (a log of every command sent). A strip
      across the top shows what's Live and Next. Space, Return, the number keys and
      the arrows do nothing here.
  - Menu bar: **View** (Operator, Engineer), **Switcher** (Cut, Fade, Fade to Black,
    key buttons), **Camera** (Track ⌘T, Stop All Tracking ⌘., Follow by Name, Focus
    ⇧⌘F) and **Engineer** (its pages). Switcher and Camera only act from the Operator view.
- `Sources/CueVideoMCP`: the MCP server Claude uses (see below).

Build: `./build.sh` (or `./build.sh debug`) makes `Churchfront Video.app`. Inside it, the
executable is still `CueVideo` and the bundle ID is still `com.churchfront.cuevideo`, and
the Swift package, targets and folders keep their CueVideo names, so existing setups,
permissions and scripts keep working.

## Editing a free template

In **Templates**, use a background image or no background to place each window
freely. Drag its numbered bar to move it, or select it and drag a corner to
resize it. The outline shows the proposed position during the drag; the layout
is applied when you release. Drag inside the window to frame the camera picture,
not to move the window. The selected window also has position and size sliders.

**Enlarge** opens the same editor in a larger preview without changing the
output resolution. Use **Done** or Escape to return. Imported PNG frames still
get their fixed windows from the transparent openings in the frame.

## Setup file

Everything set up in the app is saved as plain JSON in
`~/Library/Application Support/CueVideo/config.json`: the switcher address, the
M/E volunteers run, the source row, key buttons, cameras and each camera's saved
shots. The app picks up edits to the file within a second, so a person or Claude
can set Churchfront Video up by editing it. The camera admin login is never in this file.

## Claude (MCP)

`Churchfront Video.app/Contents/MacOS/cuevideo-mcp` is an MCP server with a tool for every
action in the app (status, Next/Live/Cut/Fade/Black, keys, record and stream,
camera moves, exposure, shots and presets, the full switcher, setup). It passes
calls to the running app over 127.0.0.1:9911, using the key in
`~/Library/Application Support/CueVideo/control-token`. Calling a tool opens
Churchfront Video if it isn't running; listing the tools (which every Claude session does
when it starts) does not. `.mcp.json` registers it for Claude Code sessions in this folder.

**Connecting Claude on a church's Mac:** Setup > AI assistant > **Connect Claude** adds a
`churchfront-video` entry to the Claude desktop app's `claude_desktop_config.json` (everything
else in that file is kept, and a copy of it is saved first). After Claude restarts, asking it
to "help me set up Churchfront Video" works: `find_devices` finds the ATEM (UDP 9910 hello to
the local /24), Canon cameras (their HTTP page) and anything on Bonjour (NDI sources,
Blackmagic devices, web pages), and `update_config` saves what the person confirms.
ChatGPT's desktop app can't use local MCP servers, so this is Claude only for now.
Camera tools refuse a camera that's on Live unless the call says `allow_live: true`.

## Safeguards

- **A camera is never left moving.** If Next is cut to Live while the joystick or an arrow key is held, the camera that was moving is stopped. Quitting Churchfront Video stops every camera it is moving, tracking included. Arrow keys let go when another window or app comes to the front. A stop that is waiting for a Canon camera is kept and re-sent if the request before it fails.
- **Keys only work in the main window.** Space, Return, the number keys and the arrows do nothing in Setup, Video Routing, the Full Switcher, or while a dialog or popover is open.
- **The setup file is protected.** Every setup that loads or saves cleanly is copied to `config.last-good.json`. If `config.json` has a mistake when Churchfront Video opens, it runs on that copy and says so on the main screen. Before Churchfront Video saves over a file it couldn't read, it keeps that file as `config.unreadable-<date>.json`.
- **Claude's tools don't guess.** `set_recording` and `set_streaming` need a clear `on: true` or `on: false`. A part of a name is accepted only when it fits exactly one source, screen or routing button.

`swift test` runs the camera code against pretend cameras on this Mac and checks the stops go out.

## Camera speed, exposure and color matching

- **Manual speed:** a tortoise-to-hare dial under the joystick (0.25× to 2×) sets how fast the joystick, zoom and arrow keys move every camera (config `ptzSpeed`).
- **Tracking speed:** auto tracking works in real angles. It reads each camera's angle of view and position about four times a second. It drives the camera at the person's own speed plus a correction toward the framing mark, and speeds up sharply near the frame edge. It also learns how fast the camera really turns for the speed it was asked for, so zoomed-in shots, or camera modes that slow panning at tele, still keep up.
- **White balance:** a row under gain, shutter and iris. Cooler and warmer step the color temperature, and the middle picks auto, daylight, tungsten, 3200, 4300 or 5600 K, or matches another camera. Exposure shots save white balance too.
- **For Claude:**
  - `set_exposure` takes `white_balance`.
  - `match_exposure` copies gain, shutter, iris and white balance from one camera to the others, snapped to each model's values.
  - `camera_snapshots` returns a picture from each camera with color measurements (average RGB, red÷green and blue÷green cast, brightness, clipping), so cameras can be compared and matched.

## Video routing

**Engineer → Routing** (⇧⌘R) shows how pictures reach the screens:

- **Mixes:** what each M/E is for (M/E 1 the live stream, M/E 2 the side screens), what's on it, and quick buttons to switch the mix the volunteer doesn't run.
- **Screens and outputs:** every aux output, as picture → aux → the screen it feeds and how it's wired. Pick a new picture from the menu and it changes right away. Linked auxes (such as a pair of lobby TVs) switch together. Outputs that feed encoders, recorders or the patch bay can be hidden from volunteers.
- **Volunteer routing buttons:** route the screens the way you want, then save that as a button. The buttons sit in the bottom right of the main window, work like macros (one press can change several screens), and light up while the screens match them. Below them, a short summary says what each volunteer-facing screen is showing.

In the config file, this is `mixNames`, `screens` and `routes`. Claude can use `get_routing`, `route_screen` and `run_route_button`. `route_screen` refuses hidden outputs, such as the stream encoder, unless the call says `allow_hidden: true`.

## Graphics and lower thirds previews (NDI)

Tiles and the Next and Live monitors can show any NDI source, typically a Churchfront Screens screen with an NDI output added. In Setup, under Volunteer source row, pick the NDI picture for a non-camera source such as Graphics. Under Key buttons, pick an NDI source with alpha (such as Churchfront Screens' lower thirds sent with alpha). It is laid over the Next and Live pictures when the key is on them: on Live when it's on air, and on Next when it will be on air after the next Cut or Fade (a tied DSK or a key selected in the next transition).

Previews use NDI's low-bandwidth preview stream, so they cost little network or processor time. They need the NDI runtime on this Mac (NDI Tools). In the config file, it's the `ndi` field on a source or key, with the exact name from Setup or Claude's `list_ndi_sources`. The preview shows what Churchfront Screens is drawing, not the switcher's actual output.

## Auto tracking

**Track** (under the joystick) makes the Canon camera on Next follow the person nearest the middle of its shot. Click a person on the Next picture to follow them instead. Churchfront Video finds people and their body landmarks (eyes, shoulders, hips, ankles) in the camera's preview picture with Apple's Vision framework. It works out whether the shot is **shoulders up**, **waist up** or **full length**, and frames it the way a broadcast operator would:

- Eyes near the upper third line, with headroom to suit the shot size.
- Frame edges between joints: mid-chest, just below the waist, or a little room under the feet.
- Lead room on the side the person faces or walks toward.
- A dead zone, so the camera doesn't chase small moves, with eased starts and stops.
- Slow zooms that hold the shot size as the person comes nearer or moves away.

The Close / Waist / Full buttons under Track reframe the shot. Zooming by hand keeps tracking going and holds the new size. Moving the joystick, recalling a shot or preset, or clicking the badge on a monitor stops tracking. The person being followed is outlined on every picture of that camera, and tracking carries on when the camera goes Live.

The preview runs slightly behind real time, so tracking suits someone walking the stage, not running. Follow speed (0.5 to 2), tilt on/off and zoom-to-hold-size are in Setup and the config file (`trackSpeed`, `trackTilt`, `trackZoom`). The framing numbers live in `ShotSize` in `Tracker.swift`. Claude can use `start_tracking`, `set_tracking_shot` and `stop_tracking`.

### Telling people apart

Tracking keeps to one person by what they look like (clothes, build and colouring, worked out on this Mac with Apple's Vision framework), as well as by where they were. When two people cross it stays with the one it was following. After losing sight it waits for that person and does not pick up whoever is nearest; the badge says "Lost them, looking" until they're back, and clicking a person on the picture follows them instead. It is not face recognition and stores nothing between runs. People dressed alike are harder to tell apart: then it carries on by position while they're in sight.

## Virtual cameras (USB capture, tracked by cropping, sent out over NDI)

A fixed camera on a USB capture box (a Blackmagic HDMI to USB box, say) can follow a speaker with no motors: Churchfront Video finds the person, crops the picture with the same framing rules as auto tracking (shoulders, waist, full length; eye line, lead room, dead zone), and sends the crop out as an NDI source for vMix or Zoom. Cropping is digital zoom, so how tight it can go depends on the input: a 4K input to a 1080p output zooms to 2.5x, a 1080p input to 1080p only 1.25x (set `maxZoom` to override).

In the app: **Engineer > Setup > Virtual cameras**. Each camera has an On/Off switch, an Input switch (USB capture or NDI source) with a capture device menu or an NDI source menu, an Input quality switch (Automatic takes the largest picture the device gives, or pick 4K or 1080p by hand), 1080p or 720p output, the NDI name, an NDI group (empty is the public one anyone on the network sees; a group only filters who sees the source, it is not a lock), the follow shot, a start mode (follow, wide, or a saved shot: a camera set to wide is a fixed general shot, so a second virtual camera on the same device can be the close shot that follows), an automatic or manual zoom limit, and live status with Follow, Wide and Hold buttons. On **Operate** each running camera shows its full picture with the crop drawn on it, plus Close/Waist/Full, Follow, Wide, Hold and saved-shot buttons (with or without a switcher connected). A red banner on the main screens, and the **Status** page, report a lost picture, a stopped NDI output or many dropped frames. If a capture device's ID changes (plugged into another USB port) it is found again by its saved `deviceName`.

Or add them to the setup file (or with Claude's `update_config`; `list_capture_devices` gives the `device` ids and the formats macOS really offers, since many capture boxes take 4K over HDMI but only deliver 1080p over USB):

```json
"virtualCameras": [
  { "name": "Pulpit", "device": "<id from list_capture_devices>", "ndiName": "Pulpit Tracked",
    "output": "p1080", "shotSize": "waist", "inputFormat": "3840x2160",
    "shots": [ { "name": "Lectern", "crop": { "x": 0.1, "y": 0.2, "w": 0.4, "h": 0.4 } } ] }
]
```

Only `ndiName` and an input are needed: `device` (a USB capture device) or `ndiSource` (an NDI source such as `"PC (vMix - Camera)"`, taken at full size over the network; a source that is this camera's own output is refused).  It follows the person nearest the middle when it starts. Claude can steer it with `virtual_follow`, `virtual_shot` (a saved crop, `wide` or `hold`), `save_virtual_shot` and `list_virtual_cameras`. In vMix add an NDI input; for Zoom use NDI Tools' NDI Virtual Input. The first run asks for camera access. Only external devices (capture boxes, USB webcams) are offered: the Mac's own camera can't be sent out as an NDI source.

### Operating a virtual camera

On **Operate**, each running camera has a tile with the whole picture and the crop drawn on it. Click a person in the picture to follow them (the followed one is outlined green); drag on the picture to frame it by hand, which holds the crop where you put it; **Zoom +** and **Zoom −** change the size of the crop; **Save shot** keeps the crop as it is (named Shot 1, Shot 2…, renamed or removed under Setup > Virtual cameras > Saved shots), and its button goes back to it. Right-click a saved shot's button to remove it.

### Video file input

Setting a camera's Input to **Video file** plays a recorded clip in a loop as its picture, at the clip's own speed. It is for tuning tracking and trying the setup without the camera: record a rehearsal once, then change framing rules and watch the same clip. In the setup file it is `"videoFile": "/path/to/clip.mov"`.

### Speed

Status > Virtual cameras shows how many milliseconds a frame takes to crop and send, and how long finding people takes. Those are the numbers to watch when adding cameras or moving to 4K: a frame has 20 ms at 50 fps, and the crop and send should stay well under that.

### Colour format

NDI output is BGRA by default. **Colour format** UYVY (`"sendUYVY": true`) sends half the data, converted with Rec. 709, which is what most receivers work in anyway. A test sends a known colour through a real NDI loopback to check it comes back the same. Audio is not sent: the picture and the room's sound already travel separately in a church booth, and carrying audio would need a clock to keep the two in step.

### Network control (vMix, Stream Deck)

Off by default. Switch it on in Setup > Virtual cameras > Network control (`"networkControl": true`) and other computers can steer the cameras with plain web requests, on port 9912:

```
http://<this Mac>.local:9912/cameras
http://<this Mac>.local:9912/camera/Pulpit/follow?key=<key>
http://<this Mac>.local:9912/camera/Pulpit/follow/full?key=<key>     shoulders, waist or full
http://<this Mac>.local:9912/camera/Pulpit/wide?key=<key>            also hold
http://<this Mac>.local:9912/camera/Pulpit/shot/Lectern?key=<key>
http://<this Mac>.local:9912/camera/Pulpit/zoom/in?key=<key>         or out
```

The key (Copy key in Setup, New key to replace it) goes in the address or in an `x-cuevideo-key` header. It has its own key, apart from the one Claude's link uses, and it can only steer: it can't change the setup or reach any other tool. It is not encrypted, so use it on a closed network such as a switch only the streaming computers are on.

### Start with the Mac

Setup > Virtual cameras > Start with this Mac registers a launch agent that opens the app at login and opens it again if it crashes (launchd restarts it only after a crash; quitting it yourself keeps it quit). It needs the built app (`./build.sh`) and may ask you to allow it in System Settings > Login Items. For a Mac with no one at it, also set the Mac to log in by itself.

### Language of the help texts

The help texts (what a button does, what a setting is for, why something failed) come in English and Spanish. Pick **Español** or **English** at the right of the Setup tabs, or set `"language": "es"` (or `"en"`) in the setup file; with no choice it follows the Mac's language. Only the help changes: names of programs and technical terms (NDI, ATEM, vMix, UYVY…) and the labels on controls stay in English. In the code, a help text is `tr("English", es: "Español")`, and a test fails if one is left without its Spanish version.

### vMix link (read only)

Setup > Virtual cameras > vMix reads which input vMix has on air, from its web controller (vMix Settings > Web Controller, port 8088; check that `http://<vMix PC>:8088/api` shows XML). Each camera is matched to a vMix input whose title carries the camera's NDI name, and its tile on Operate shows **ON AIR** or **NEXT**. With "Rest at the whole picture when vMix isn't using the camera" on, a camera that is neither on air nor next and is following goes to the whole picture, and goes back to following when vMix needs it; a camera you steered by hand is left alone. The link only reads: nothing is ever sent to vMix. If vMix stops answering for two seconds, or the link is switched off, rested cameras go back to following. In the setup file: `"vmix": { "enabled": true, "host": "192.168.1.50", "port": 8088, "wideWhenOffAir": false }`.

## Stage scan

**Engineer → Stage scan** (⇧⌘S), for before a service with everyone in place (rehearsal or soundcheck):

1. Each Canon camera that isn't on Live, tracking or held by another controller goes to a wide shot, and comes back afterwards. The wide shot is that camera's shot named **Stage** or **Wide** if it has one (worth making: frame the stage as tightly as covers everyone, so people are bigger in the picture). Otherwise it's where the camera points now, zoomed all the way out.
2. Churchfront Video finds the people in each wide shot and works out the shot that frames each one from that camera (waist up by default), from the camera's own angles and angle of view.
3. It shows a small picture of each person per camera. A letter marks its guess at the same person on another camera. Type a name or role under one and the others with that letter fill in; fix any it got wrong.
4. **Save shots and names** adds a shot per labelled person to each camera's row in the shot grid (replacing the last scan's; shots made by hand are kept, and marked `"auto": true` in the config file), and remembers each person's look. Under Track, **Follow by name** then follows that person wherever they are in the shot. Names last until Churchfront Video quits.

The shots are for where people stood during the scan. Claude can use `scan_stage`, `label_stage_scan` and `start_tracking` with `person`.

## Canon cameras take one controller at a time

Only one session controls a Canon camera at a time. If another controller (another
copy of Churchfront Video or Churchfront Cues, a Companion Canon connection, an RC-IP100) keeps
claiming the same cameras, the two trade control and the joystick seems broken.
Churchfront Video shows "waiting for control" when this happens; close the other one.

## Testing without hardware

`python3 Tools/fake_atem.py 9910 --cams` starts a pretend ATEM and three pretend
VISCA cameras, then
`CUEVIDEO_HOST=127.0.0.1 CUEVIDEO_FAKECAMS=127.0.0.1 CUEVIDEO_SELFTEST=1 CUEVIDEO_SNAPSHOT=<folder> "./Churchfront Video.app/Contents/MacOS/CueVideo"`
runs every command, prints the state after each, and writes screenshots. Self-tests
never write to the setup file. Their diagnostics go to `~/Library/Logs/CueVideo/cuevideo-selftest.log`,
separate from the normal `cuevideo.log` and its run marker. Never run the self-test against a switcher
that is live on a service.

Keys: 1 to 0 put that source-row tile on Next, Shift plus a number cuts it to Live,
Space cuts, Return fades, arrows move the camera on Next.

## License

Apache License 2.0 (see `LICENSE` and `NOTICE`). The bundled Figtree font is under the SIL Open Font License 1.1 (`Resources/OFL.txt`). The Churchfront name and logo are trademarks of Churchfront LLC and aren't covered by the license. Test with your own gear before using it in a service; it's provided as is.
