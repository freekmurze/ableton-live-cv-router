const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { PassThrough } = require('node:stream')
const { runInNewContext } = require('node:vm')

// node.script consumes attributes before max-api sees them. Avoid even the
// lifecycle subcommands normally prefixed by `script`.
const reserved = new Set(('script start stop restart watch autostart options args defer log_path ' +
  'node_bin_path npm_bin_path pm_path running api reveal stdin npm processStatus reboot status').split(' '))
const helper = new PassThrough()
helper.stdout = new PassThrough()
helper.stderr = new PassThrough()
helper.stdin = new PassThrough()
function commands() {
  return helper.stdin.read(helper.stdin.readableLength || undefined)?.toString() || null
}
const handlers = {}
const max = {
  addHandlers(map) { Object.assign(handlers, map) },
  outlet(name, ...args) { controller[name](...args) },
}
runInNewContext(readFileSync(`${__dirname}/cv-router-host-v14.js`, 'utf8'), {
  __dirname,
  require(name) {
    if (name === 'max-api') return max
    if (name === 'node:child_process') return { spawn: () => helper }
    return require(name)
  },
})

const patch = JSON.parse(readFileSync(`${__dirname}/CV Router.amxd`).subarray(32, -2)).patcher
const ui = {}
for (const { box } of patch.boxes) {
  if (!box.varname) continue
  ui[box.varname] = {
    items: box.items?.slice() ?? box.saved_attribute_attributes?.valueof.parameter_enum,
    value: box.saved_attribute_attributes?.valueof.parameter_initial?.[0] ?? 0,
    getvalueof() { return this.value },
    setvalueof(value) { this.value = value },
    message(key, value, ...rest) {
      if (key === 'clear') this.items = []
      else if (key === 'append') this.items.push(value)
      else if (key === '_parameter_range') assert.fail('Unexpected dynamic parameter range')
      else this[key === 'set' ? 'value' : key] = rest.length ? [value, ...rest] : value
    },
  }
}
let liveReady = false
const context = {
  patcher: { getnamed: name => ui[name] },
  LiveAPI: function (_, path) {
    return {
      id: liveReady ? 1 : 0,
      set path(value) { assert.equal(value, path); this.id = liveReady ? 1 : 0 },
      set property(key) { assert(this.id); assert.equal(key, 'is_active') },
      get(key) { assert(this.id); assert.equal(key, 'is_active'); return 1 },
    }
  },
  outlet(index, ...message) {
    const [name, ...args] = message.flat()
    if (name === 'initialized') return // consumed by route initialized
    assert(!reserved.has(name), `Reserved node.script selector: ${name}`)
    handlers[name](...args)
  },
}
// A momentary live.text sends the same bang on its left outlet every click.
function clickPause() {
  const button = patch.boxes.find(({box}) => box.varname === 'pauseButton').box
  assert.equal(button.mode, 0)
  function destination(box) {
    const wires = patch.lines.filter(({patchline: l}) => l.source[0] === box.id && l.source[1] === 0)
    assert.equal(wires.length, 1)
    return patch.boxes.find(({box}) => box.id === wires[0].patchline.destination[0]).box
  }
  const message = destination(button)
  assert.equal(message.maxclass, 'message')
  assert.equal(destination(message).text, 'js cv-router-control-v14.js')
  controller[message.text]()
}
const script = readFileSync(`${__dirname}/cv-router-control-v14.js`, 'utf8')
let controller = { ...context }
runInNewContext(script, controller)
controller.init()
helper.stdout.write('Ready 14\n')
controller.bang()
assert.equal(commands(), null)
liveReady = true
controller.bang()
assert.equal(commands(), 'watch -\n')
assert.equal(ui.status.value, '')
for (let i = 1; i <= 128; i++) {
  assert.equal(ui[`on${i}`].value, 0)
  assert.equal(ui[`on${i}`].hidden, i > 8)
  assert.equal(ui[`number${i}`].hidden, i > 8)
}
assert.equal(ui.bank.hidden, true)
assert(ui.missingMidi.hidden && ui.missingAudio.hidden)
for (let i = 1; i <= 4; i++) ui[`on${i}`].value = 1
controller.bang()
assert(!ui.missingMidi.hidden && !ui.missingAudio.hidden)
assert.equal(ui.status.value, '')
helper.stdout.write('audio [["uid","both",24],["small","Other",2]]\nports 0 ["Keys"]\n')
controller.selectAudio(1)
controller.bang()
assert(!ui.missingMidi.hidden && ui.missingAudio.hidden)
helper.stdout.write('ports 0 ["Keys","Kenter CV","Kenter CV"]\n')
assert.equal(commands(), null)
helper.stdout.write('ports 0 ["Keys","Kenter CV"]\n')
assert.equal(commands(), 'watch Kenter CV\n')
assert.equal(ui.ports.value, 2)
helper.stdout.write('ports 7 ["Keys","Kenter CV"]\n')
controller.bang()
assert.equal(commands(), 'arm 4 1 1 0 2 1 1 3 1 2 4 2 0 uid Kenter CV\n')
assert(ui.missingMidi.hidden && ui.missingAudio.hidden)
controller.choose(0)
assert.equal(commands(), 'stop\nwatch -\n')
helper.stdout.write('ports 0 ["Keys","Kenter CV"]\n')
assert.equal(commands(), null)
controller.selectAudio(0)
controller.selectAudio(1)
assert.equal(ui.on4.value, 1)
controller.selectAudio(0)
controller.selectAudio(2)
assert.equal(ui.on4.value, 0)
controller.choose(1)
assert.equal(commands(), 'watch Keys\n')
helper.stdout.write('ports 1 ["Keys","Kenter CV"]\n')
controller.selectAudio(1)
controller.bang()
assert.equal(commands(), null)
assert.deepEqual(ui.bank.items, ['1–8', '9–16', '17–24'])
ui.on1.value = 1
controller.bang()
const gate = 'arm 1 1 1 0 uid Keys\n'
assert.equal(commands(), gate)
controller.selectBank(1)
assert.equal(ui.on1.hidden, true)
assert.equal(ui.number9.hidden, false)
ui.on9.value = 1
ui.midi9.value = 15
controller.bang()
assert.equal(commands(), 'arm 2 1 1 0 9 16 2 uid Keys\n')
controller.selectBank(2)
assert.equal(ui.on17.value, 0)
assert.equal(ui.on18.value, 0)
assert.equal(ui.on24.hidden, false)
ui.on24.value = 1
controller.bang()
assert.equal(commands(), 'arm 3 1 1 0 9 16 2 24 8 2 uid Keys\n')
controller.selectBank(1)
assert.equal(ui.midi9.value, 15)
ui.on9.value = 0
controller.bang()
assert.equal(commands(), 'arm 2 1 1 0 24 8 2 uid Keys\n')
clickPause()
assert.equal(commands(), 'stop\n')
assert.equal(ui.pauseButton.text, 'Unpause')
assert.equal(ui.pauseButton.texton, 'Unpause')
assert.deepEqual(ui.pauseButton.activebgcolor, [1, .73, .09, 1])
controller.selectAudio(2)
assert.equal(ui.bank.hidden, true)
assert.equal(ui.on3.hidden, true)
assert.equal(ui.on24.value, 0)
controller.selectAudio(1)
ui.on1.value = 1
controller.bang()
assert.equal(commands(), null)
clickPause()
assert.equal(ui.pauseButton.text, 'Pause')
assert.equal(ui.pauseButton.texton, 'Pause')
assert.deepEqual(ui.pauseButton.activebgcolor, [.83, .83, .83, 1])
controller.bang()
assert.equal(commands(), gate)

helper.stdout.write('fault Audio callbacks stopped\n')
assert.equal(commands(), 'stop\n')
for (let i = 0; i < 20; i++) controller.bang()
assert.equal(commands(), 'watch Keys\n' + gate)
helper.stdout.write('audio []\n')
assert.equal(ui.bank.hidden, true)
assert.equal(commands(), 'stop\n')
controller.bang()
assert.equal(commands(), null)
helper.stdout.write('audio [["uid","Interface",16]]\n')
controller.bang()
assert.equal(commands(), gate)
clickPause()
assert.equal(commands(), 'stop\n')
clickPause()
controller.bang()
assert.equal(commands(), gate)
controller.notifydeleted()
assert.equal(commands(), 'stop\n')

// Recall outputs with the interfaces reordered.
controller = { ...context }
runInNewContext(script, controller)
controller.init()
helper.stdout.write('Ready 14\naudio [["new","Other",16],["uid","Interface",16]]\nports 1 ["Other","Keys"]\n')
controller.bang()
assert.equal(ui.on1.value, 1)
assert.equal(ui.ports.value, 2)
assert.equal(commands(), 'watch Keys\n' + gate)
assert.equal(ui.interfaces.value, 2)
assert.equal(ui.send1.hidden, false)
for (let i = 0; i < 120; i++) controller.bang()
assert.equal(commands(), 'watch Keys\n'.repeat(6))
assert.deepEqual(ui.send2.items, ['Gate', 'Pitch', 'Velocity', 'CC'])
assert.equal(ui.cc2.hidden, true)
ui.send2.value = 3
ui.on2.value = 1
controller.bang()
assert.equal(ui.cc2.hidden, false)
assert.equal(commands(), 'arm 2 1 1 0 2 1 3 74 uid Keys\n')
ui.cc2.value = 127
controller.selectBank(1)
assert.equal(ui.cc2.hidden, true)
controller.bang()
assert.equal(commands(), 'arm 2 1 1 0 2 1 3 127 uid Keys\n')
controller.selectBank(0)
assert.equal(ui.cc2.hidden, false)
ui.send2.value = 2
controller.bang()
assert.equal(ui.cc2.hidden, true)
assert.equal(commands(), 'arm 2 1 1 0 2 1 2 uid Keys\n')
controller.changed(['is_active', 0])
assert.equal(commands(), 'stop\n')
helper.emit('close')
assert.equal(ui.status.value, 'Reload CV Router')
