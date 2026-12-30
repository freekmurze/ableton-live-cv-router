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
runInNewContext(readFileSync(`${__dirname}/cv-router-host-v12.js`, 'utf8'), {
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
      else this[key === 'set' ? 'value' : key] = value
    },
  }
}
const context = {
  patcher: { getnamed: name => ui[name] },
  LiveAPI: function () { this.get = key => { assert.equal(key, "is_active"); return 1 } },
  outlet(index, ...message) {
    const [name, ...args] = message.flat()
    if (name === 'initialized') return // consumed by route initialized
    assert(!reserved.has(name), `Reserved node.script selector: ${name}`)
    handlers[name](...args)
  },
}
const script = readFileSync(`${__dirname}/cv-router-control-v12.js`, 'utf8')
let controller = { ...context }
runInNewContext(script, controller)
controller.init()
helper.stdout.write('Ready 12\n')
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
controller.setPaused(1)
assert.equal(commands(), 'stop\n')
assert.equal(patch.boxes.find(({box}) => box.varname === "pauseButton").box.texton, "Unpause")
controller.selectAudio(2)
assert.equal(ui.bank.hidden, true)
assert.equal(ui.on3.hidden, true)
assert.equal(ui.on24.value, 0)
controller.selectAudio(1)
ui.on1.value = 1
controller.bang()
assert.equal(commands(), null)
controller.setPaused(0)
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
controller.setPaused(1)
assert.equal(commands(), 'stop\n')
controller.setPaused(0)
controller.bang()
assert.equal(commands(), gate)
controller.notifydeleted()
assert.equal(commands(), 'stop\n')

// Recall outputs with the interfaces reordered.
controller = { ...context }
runInNewContext(script, controller)
controller.init()
helper.stdout.write('Ready 12\naudio [["new","Other",16],["uid","Interface",16]]\nports 1 ["Other","Keys"]\n')
controller.bang()
assert.equal(ui.on1.value, 1)
assert.equal(ui.ports.value, 2)
assert.equal(commands(), 'watch Keys\n' + gate)
assert.equal(ui.interfaces.value, 2)
assert.equal(ui.send1.hidden, false)
for (let i = 0; i < 120; i++) controller.bang()
assert.equal(commands(), 'watch Keys\n'.repeat(6))
controller.changed(['is_active', 0])
assert.equal(commands(), 'stop\n')
helper.emit('exit')
assert.equal(ui.status.value, 'Helper closed. Reload device')
