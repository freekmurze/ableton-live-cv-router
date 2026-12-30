# CV Router for Ableton Live

I wanted to play several voices on my modular synth without adding a track with CV Instrument for each MIDI channel. CV Router is a Max for Live device that turns notes and control changes on up to 16 MIDI channels into control voltages from one track.

![Two voices and CC 74 on output 14](docs/cv-output-running.png)

## Usage at a glance

Here's how I'd patch two voices. On channel 1, output 9 opens the envelope, 10 sets the oscillator's pitch and 11 controls how loud the note is. On channel 2, outputs 12 and 13 play the second voice. I'd patch output 14 into the filter's cutoff input so I can open it up with CC 74.

Both pictures are renders of the device with example settings. Check your interface's routing before using those numbers.

## Installation

You'll need an Intel or Apple silicon Mac running macOS 11.7.10 or later, Ableton Live with Max for Live and Max 9, a MIDI source and an audio interface with DC-coupled outputs. The voltage calculations assume ±10 V at full scale, as on the Expert Sleepers ES-9.

1. [Download CV-Router.zip](https://github.com/freekmurze/ableton-live-cv-router/releases/latest/download/CV-Router.zip) and unzip it in Finder.
2. Move the entire `CV Router` folder somewhere you'll keep it. The device needs the other files in that folder.
3. Drag `CV Router.amxd` onto an empty audio track in Live and choose `No Input`.

## Usage

Disconnect speakers, headphones and modules first. CV Router writes directly to the interface. Live's volume, mute and transport won't stop it. Saved routes start when you reopen the Set, even if you saved it while paused.

1. Leave all rows off. Choose your audio output and MIDI input. CV Router listens to the MIDI port directly, so it knows which channel each note came in on.
2. Check which Core Audio output feeds the jack you want. On an ES-9, USB output 9 can feed jack 1. Make sure the mixer doesn't also send it to your monitors.
3. Set that row to `Ch 1` and `Gate`, then switch it on. With a meter, check for about 5 V while you hold a note and 0 V when you release it. Press `Pause` while holding a note and check for 0 V again before patching your synth.

![CV Router paused with the amber Unpause button](docs/cv-output-paused.png)

Click `Unpause` and play a new note. Add `Pitch` on the same channel for 1 V per octave. MIDI note 60 gives you 0 V and 72 gives you 1 V. `Velocity` goes up to 5 V at 127. Both keep their last value when you release the key. For drums, a gate per channel is often enough.

To control the filter in the example, choose `Ch 2` and `CC` on output 14. Drag or type the number next to `CC` to set it to 74. Send CC 74 on channel 2 from your controller or a Kenter Mod lane. Values 0 to 127 give you 0 to 5 V, even when no notes are playing.

The `Outputs` menu changes which eight rows you see. The other pages keep playing. If you use Kenter, choose `Kenter CV` to let Kenter Bridge send notes early for tighter timing. You don't need Kenter to use the device.

## Troubleshooting

An amber line marks a missing connection. If you switch to another interface, you'll need to turn the outputs back on. If Live asks you to reinstall, quit Live and replace the whole folder with a fresh copy from the zip. The [setup guide](docs/setup.md) covers routing, retriggers and timing.

## Testing

I loaded the version before CC support in Ableton Live on a Mac with an ES-9 connected. My output settings survived the upgrade, and Pause and Unpause stopped and restarted audio. The CC tests used virtual CoreMIDI and a simulated Kenter connection with BlackHole 2ch. I haven't measured this version's voltages at the jacks.

## Changelog

See the [commit history](https://github.com/freekmurze/ableton-live-cv-router/commits/main/) for changes.

## Contributing

Pull requests are welcome. If you're reporting a routing issue, please include your interface, its channel mapping and your versions of macOS and Live.

## Security

Please report security issues privately to [Freek Van der Herten](https://freek.dev) rather than opening a public issue.

## Credits

[Freek Van der Herten](https://github.com/freekmurze). The device generator uses [py2max](https://github.com/shakfu/py2max).

## License

CV Router is available under the [MIT license](LICENSE.md).

## Building from source

The `.amxd` is already in the repo. If you change the layout, regenerate it with [uv](https://docs.astral.sh/uv/). Run these commands from the project folder on a Mac with Apple's command line tools and Node.js installed.

```sh
uv run MaxForLive/device.py
sh MaxForLive/build.sh test
node MaxForLive/test-control.cjs
```

For a local build, `build.sh` signs the universal helper ad hoc. To prepare a release, set `SIGN_IDENTITY` to your full Developer ID Application identity when running `sh MaxForLive/build.sh`, then run `sh MaxForLive/package.sh`. Notarize `CV-Router.zip` before publishing it.
