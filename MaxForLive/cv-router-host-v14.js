// Node for Max only carries controls. Notes and audio never go through the JS queue.
const max = require('max-api')
const { spawn } = require('node:child_process')
const { join } = require('node:path')
const { createInterface } = require('node:readline')

const helper = spawn(join(__dirname, 'build', 'cv-router'))
let ready = false
let reported = false
function error(text) {
  reported = true
  max.outlet('offline', text)
}
helper.on('error', e => { max.post(e.message); error('Reinstall CV Router') })
helper.on('close', () => {
  if (!reported) error(ready ? 'Reload CV Router' : 'Check macOS security')
  ready = false
})
helper.stdin.on('error', error => max.post(error.message))
createInterface({ input: helper.stdout }).on('line', line => {
  if (line === 'Ready 14') {
    ready = true
    return max.outlet('online', 1)
  }
  if (line.startsWith('Ready')) return error('Reinstall CV Router')
  if (line.startsWith('audio ')) return max.outlet('audio', line.slice(6))
  if (line.startsWith('ports ')) {
    const end = line.indexOf(' ', 6)
    return max.outlet('sources', Number(line.slice(6, end)), ...JSON.parse(line.slice(end + 1)))
  }
  if (line.startsWith('fault ')) return max.outlet('fault', line.slice(6))
  error(line)
})
createInterface({ input: helper.stderr }).on('line', text => max.post(text))

function send(line) {
  if (!ready || !helper.stdin.writable) return error('Reload CV Router')
  if (/[\r\n\0]/.test(line)) return error('Choose a different MIDI input')
  helper.stdin.write(`${line}\n`)
}

max.addHandlers({
  arm(...args) { send(`arm ${args.join(' ')}`) },
  listen(...args) { send(`watch ${args.join(' ')}`) },
  disarm() { if (helper.stdin.writable) helper.stdin.write(`stop\n`) },
})
