# CV Router for Live on Mac

**Disconnect speakers, headphones and modules before testing.** Use DC-coupled channels reserved for CV. Check the interface mixer for sends to speakers or headphones. Live's track mute and volume do not control this device.

**Pause** stops all outputs. The button turns amber and reads **Unpause**. Live’s transport does not control routing.

## Installation

1. [Download CV-Router.zip](https://github.com/freekmurze/ableton-live-cv-router/releases/latest/download/CV-Router.zip) for Intel or Apple silicon Macs running macOS 11.7.10 or later.
2. Unzip it in Finder. Keep the `CV Router` folder together, including the `build` folder.
3. In Live with Max for Live and Max 9, drag `CV Router.amxd` onto an empty audio track with **No Input**. One copy handles all channels.

Upgrading? Back up your Set and quit Live before replacing the whole folder in place. Open a copy of the Set and check the interface and outputs on every page before reconnecting anything.

**Reopening the Set activates saved routes**, even if you saved while paused. Turn unused rows **Off**. Pause before switching interfaces or repatching. The device now assumes [ES-9 levels](https://www.expert-sleepers.co.uk/es9.html) of approximately ±10 V at full scale.

## Test one gate

1. Choose the MIDI source and audio interface. For Kenter, open Kenter Bridge and choose Ableton Live as MIDI out on the iPad. CV Router selects **Kenter CV** automatically if it finds exactly one and you haven't chosen or cleared a source. This private connection doesn’t appear in Live’s MIDI settings. Live tracks receive the regular **Kenter** port.
2. Leave all outputs **Off** until you verify the Core Audio channel. There is no offset. On an ES-9, check the [hosted routing](https://expert-sleepers.co.uk/es9firmware.html): jack 1 may receive USB 9 (factory) or USB 1 (custom). Never assume outputs 1 and 2 are safe.
3. On the verified output, set **Ch 1** and **Gate**, then click **Off** to turn it on. Hold a note and measure the gate with a meter. Expect about +5 V. Release for 0 V. Hold again and press **Pause**. Verify 0 V before connecting a module. Click **Unpause** and play a new note.

## Add melody or drums

Each row controls the numbered Core Audio output. Above eight outputs, use **Outputs** to switch pages. All pages keep playing. Leave Live Main channels (for example 17 and 18) off.

If you turn on outputs first, an amber line marks each missing connection. Choosing the first interface keeps those switches on. **Routing starts as soon as both connections are available.** Switching to a different interface resets the output switches.

For one synth, assign Gate, Pitch and Velocity to three outputs on the same MIDI channel. All three follow every note. Use different MIDI channels for independent drums. Edits apply within about 50 ms plus audio buffering. Turning one output off sends zero there without interrupting other outputs.

Pitch uses 1 V/octave (C3 = 0 V, C4 = +1 V). Velocity scales linearly to 5 V at 127. Both follow the last held key and hold after release.

## Send a Mod lane to a jack

Set a Kenter Mod lane to MIDI CC, channel 2, controller 74. Choose **Kenter CV** in CV Router. On a verified output, choose **Ch 2** and **CC**, then drag or type the controller number next to **CC**. Turn the output on. You can use another row for Gate or a different controller on the same channel.

The output starts at 0 V and takes 3 ms to reach each new value. A value of 127 gives you 5 V. Releasing a note leaves the voltage alone. Pause and MIDI Stop clear it. Avoid CC 120 and 123 for modulation: these messages also silence the channel. Kenter uses CC 123 when the last connected player stops.

## Timing

**Kenter CV** receives notes and their target times directly from Bridge over a local socket. Disconnecting Bridge clears held notes. CV Router reconnects when Bridge returns. If an older Bridge still shows **Kenter CV** in Live’s MIDI settings, disable Track for that port to avoid doubled notes, or update Bridge. CV Router also accepts ordinary CoreMIDI sources such as the OXI One and preserves their MIDI channels.

CV Router schedules gates against Core Audio’s output time plus reported device latency and any common stream latency. Different stream delays within an aggregate and unreported converter delays can still shift the physical signal. With enough notice, Pitch and Velocity change 1 ms before the gate. Retriggers need 2 ms low. Use notes longer than 2 ms.

Late notes play at the first available frame, subject to the retrigger gap. Audio already buffered cannot change. For live playing, a smaller Core Audio buffer reduces delay and jitter. At 48 kHz, one block takes 1.33 ms at 64 samples or 10.67 ms at 512 samples.

MIDI Stop and queue overflow clear outgoing CV notes without disabling routing. After bypass or a lost port, affected routes resume automatically once available unless paused. Play a new note. The helper clears outputs on shutdown while callbacks still run. Software cannot reset disconnected hardware or detect a missing DIN cable behind a connected interface. Gates have no time limit, so use **Pause** if a note-off goes missing.

The device supports up to 128 output channels at 44.1–192 kHz. It excludes built-in audio, Bluetooth and AirPlay. A listed interface is not necessarily DC-coupled.
