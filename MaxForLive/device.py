# /// script
# dependencies = ["py2max==0.7.1"]
# ///
"""Regenerate the unfrozen device with `uv run device.py`. No Python needed in Live."""
import json
import struct
from pathlib import Path
from py2max.m4l import ensure_amxd_project_block, read_amxd

path = Path(__file__).with_name('CV Router.amxd')
boxes, lines, parameters = [], [], {}


def box(kind, x, y, width, text=None, height=18, visible=True, **attributes):
    ident = f'obj-{attributes.pop("number", 1000 + len(boxes))}'
    rect = [x, y, width, height]
    item = dict(id=ident, maxclass=kind, patching_rect=rect, **attributes)
    if visible:
        item.update(presentation=1, presentation_rect=rect)
    if text is not None:
        item['text'] = text
    boxes.append({'box': item})
    return ident


def param(kind, name, label, rect, initial, options=None, **attrs):
    data = dict(parameter_longname=label, parameter_shortname=label, parameter_invisible=1,
                parameter_initial_enable=1, parameter_initial=[initial])
    if options:
        data.update(parameter_type=2, parameter_enum=options, parameter_mmax=len(options) - 1)
    elif kind == 'live.numbox':
        data.update(parameter_type=1, parameter_mmin=0, parameter_mmax=127, parameter_unitstyle=0)
    else:
        data.update(parameter_type=3)
    x, y, w, h = rect
    ident = box(kind, x, y, w, height=h, varname=name, parameter_enable=1, fontsize=11.,
                saved_attribute_attributes={'valueof': data}, **attrs)
    parameters[ident] = [label, label, 0]
    return ident


def wire(source, dest, port=0):
    lines.append({'patchline': {'source': [source, port], 'destination': [dest, 0]}})


def obj(x, y, text):
    return box('newobj', x, y, 225, text, visible=False, height=22)


def label(name, x, y, w, text, h=17, **attrs):
    return box('live.comment', x, y, w, text, height=h, varname=name, fontsize=11., **attrs)


pause = box('live.text', 225, 3, 140, 'Pause', height=19, texton='Pause', mode=0, rounded=0,
            varname='pauseButton', parameter_enable=0, fontsize=11.,
            activebgcolor=[.83, .83, .83, 1.], activebgoncolor=[.83, .83, .83, 1.],
            activetextcolor=[.1, .1, .1, 1.], activetextoncolor=[.1, .1, .1, 1.])
label('audioLabel', 225, 22, 140, 'Audio output')
audio = box('umenu', 225, 39, 140, height=19, items=['Choose interface'], varname='interfaces', fontsize=11.)
label('midiLabel', 225, 63, 140, 'MIDI input')
source = box('umenu', 225, 80, 140, height=19, items=['Choose MIDI input'], varname='ports', fontsize=11.)
label('bankLabel', 225, 107, 58, 'Outputs', hidden=1)
bank = box('umenu', 284, 106, 81, height=19, items=['1–8'], varname='bank', fontsize=11., hidden=1)
status = label('status', 225, 134, 140, '', 17)
for i, key in enumerate(['source', 'outputUID']):
    param('textedit', key, key, (480, 458 + i * 20, 176, 18), '-', visible=False, number=15 + i)

for name, x, w, caption in [('dest', 5, 68, 'Output'), ('channel', 77, 55, 'MIDI'),
                            ('send', 136, 84, 'Send')]:
    label(name, x, 2, w, caption)

channels = [f'Ch {i + 1}' for i in range(16)]
# Each output owns its controls. Paging only changes visibility, never parameter values.
for jack in range(1, 129):
    y = 20 + (jack - 1) % 8 * 18
    # Keep the IDs used in Sets saved with the two-tab device.
    base = 217 + (jack - 1) * 4
    hidden = int(jack > 8)
    label(f'number{jack}', 5, y, 28, str(jack), 17, hidden=hidden)
    param('live.text', f'on{jack}', f'Jack {jack} Enabled', (33, y, 40, 17), 0,
          ['Off', 'On'], text='Off', texton='On', hidden=hidden, number=base)
    param('live.menu', f'midi{jack}', f'Jack {jack} Channel', (77, y, 55, 17),
          ((jack - 1) // 3) % 16, channels, hidden=hidden, number=base + 1)
    param('live.menu', f'send{jack}', f'Jack {jack} Send', (136, y, 84, 17),
          (jack - 1) % 3, ['Gate', 'Pitch', 'Velocity', 'CC'], hidden=hidden, number=base + 2)

controller = obj(10, 350, 'js cv-router-control-v14.js')
host = obj(10, 398, 'node.script cv-router-host-v14.js @autostart 1')

wire(pause, click := box('message', 10, 175, 110, 'togglePause', visible=False))
wire(click, controller)
for i, (control, name) in enumerate([(audio, 'selectAudio'), (source, 'choose'), (bank, 'selectBank')]):
    prefix = box('newobj', 10 + i * 120, 200, 110, 'prepend ' + name, visible=False)
    wire(control, prefix)
    wire(prefix, controller)
wire(obj(10, 245, 'live.thisdevice'), init := box('message', 10, 280, 50, 'init', visible=False))
wire(init, controller)
wire(controller, dispatch := obj(245, 350, 'route initialized'))
wire(dispatch, host, 1)
wire(host, deferred := obj(245, 398, 'deferlow'))
wire(deferred, controller)
# Start polling only if the controller loaded. The fallback needs no JS at all.
wire(obj(480, 245, 'loadbang'), timeout := obj(480, 295, 'delay 5000'))
wire(dispatch, cancel := box('message', 350, 260, 80, 'stop', visible=False))
wire(cancel, timeout)
wire(timeout, error := box('message', 480, 335, 220, 'set Reload from folder', visible=False))
wire(error, status)
wire(dispatch, start := box('message', 245, 260, 50, '1', visible=False))
wire(start, clock := obj(245, 300, 'qmetro 50'))
wire(clock, controller)
# Never connect hardware CV to the track, even with Live's default Main routing.
wire(obj(480, 390, 'sig~ 0.'), obj(480, 440, 'plugout~'))

# Keep the menus in Live's theme. Only the underline signals a missing connection.
for name, y in [('missingAudio', 59), ('missingMidi', 100)]:
    box('panel', 225, y, 140, height=3, varname=name, hidden=1, ignoreclick=1,
        rounded=0, border=1, bordercolor=[1., .73, .09, 1.], bgfillcolor=[1., .73, .09, 1.])
param('textedit', 'lastOutputUID', 'Last output interface', (480, 520, 176, 18), '-', visible=False, number=823)
param('live.text', 'sourceCleared', 'MIDI input cleared', (480, 180, 94, 18), 0, ['No', 'Yes'], visible=False, number=824)

for jack in range(1, 129):
    y = 20 + (jack - 1) % 8 * 18
    param('live.numbox', f'cc{jack}', f'Jack {jack} CC', (181, y, 39, 17), 74, hidden=1, number=2000 + jack)

patch = dict(fileversion=1, appversion=dict(major=9, minor=0, revision=0, architecture='x64', modernui=1),
             classnamespace='box', rect=[0, 0, 712, 540], openinpresentation=1, devicewidth=370.,
             boxes=boxes, lines=lines, parameters=parameters)
# Keep the scripts and native executable next to the device. A frozen mx@c archive
# makes Max look for them in its extracted project instead.
document = {'patcher': patch}
ensure_amxd_project_block(document, device_type='audio_effect', mtime=3881520000)
payload = json.dumps(document, indent=4).encode() + b'\n\0'
header = struct.pack('<4sI4s4sII4sI', b'ampf', 4, b'aaaa', b'meta', 4, 0, b'ptch', len(payload))
path.write_bytes(header + payload)
decoded, kind = read_amxd(path)
assert kind == 'audio_effect' and decoded == document
names = [entry['box']['varname'] for entry in boxes if 'varname' in entry['box']]
assert len(parameters) == 516 and len(set(names)) == len(names)
assert len({entry['box']['id'] for entry in boxes}) == len(boxes)
