autowatch = 0;
inlets = 1;
outlets = 1;
var panel = this.patcher;
var device, ready = false, paused = false, ticks = 0;
var source = '-', names = [], endpoint = -1, page = 0;
var routing = {}, shown = '', failure = '';
var ccRows = [];

function ui(name) { return panel.getnamed(name); }
function value(name) { return Math.round(Number(ui(name).getvalueof())); }

function saved(name) {
    var data = ui(name).getvalueof();
    return (data instanceof Array ? data.join(' ') : String(data || '')) || '-';
}

function init() {
    stop();
    source = saved('source');
    names = [];
    endpoint = -1;
    page = ticks = 0;
    routing = { uid: saved('outputUID'), devices: null, count: 0, armed: '', retry: 0, issue: '', prompt: [] };
    showPause();
    device = new LiveAPI(changed, 'this_device');
    if (Number(device.id) > 0) device.property = 'is_active';
    outputRows();
    interfaceMenu();
    shown = '';
    display();
    outlet(0, 'initialized');
}

function changed(args) {
    if (args[0] === 'is_active' && Number(args[1]) === 0) stop();
}

function interfaceMenu() {
    var menu = ui('interfaces'), index = 0;
    menu.message('clear');
    menu.message('append', 'Choose interface');
    for (var i = 0; routing.devices && i < routing.devices.length; i++) {
        var item = routing.devices[i];
        menu.message('append', item[1] + ' (' + item[2] + ')');
        if (item[0] === routing.uid) index = i + 1;
    }
    menu.message('set', index);
}

function online() {
    ready = true;
    failure = '';
    ticks = 0;
    routing.armed = routing.issue = '';
    routing.retry = 0;
}

function outputRows() {
    var count = routing.count || 8, menu = ui('bank');
    if (page * 8 >= count) page = 0;
    menu.hidden = ui('bankLabel').hidden = count <= 8;
    menu.message('clear');
    for (var first = 1; first <= count; first += 8) {
        menu.message('append', first + '–' + Math.min(first + 7, count));
    }
    menu.message('set', page);
    for (var i = 1; i <= 128; i++) {
        var hide = i <= page * 8 || i > (page + 1) * 8 || i > count;
        ui('number' + i).hidden = ui('on' + i).hidden = ui('midi' + i).hidden = ui('send' + i).hidden = hide;
        ui('cc' + i).hidden = true;
    }
    ccRows = [];
    showControllers();
}

function showControllers() {
    var end = Math.min(page * 8 + 8, routing.count || 8);
    for (var i = page * 8 + 1; i <= end; i++) {
        var cc = value('send' + i) === 3;
        if (ccRows[i] === cc) continue;
        ccRows[i] = cc;
        ui('send' + i).message('presentation_rect', 136, 20 + (i - 1) % 8 * 18, cc ? 42 : 84, 17);
        ui('cc' + i).hidden = !cc;
    }
}

function selectBank(index) {
    if (!device || index < 0 || index * 8 >= routing.count || index === page) return;
    page = index;
    outputRows();
}

function audio(json) {
    var list = JSON.parse(json);
    if (JSON.stringify(list) === JSON.stringify(routing.devices)) return;
    routing.devices = list;
    routing.count = 0;
    for (var i = 0; i < list.length; i++) if (list[i][0] === routing.uid) routing.count = list[i][2];
    if (!routing.count) stop();
    outputRows();
    interfaceMenu();
}

function selectAudio(index) {
    if (!device || !routing.devices) return;
    var item = index ? routing.devices[index - 1] : ['-', '', 0];
    if (!item || routing.uid === item[0]) return;
    stop();
    var previous = routing.uid;
    routing.uid = item[0];
    routing.count = item[2];
    // Clearing the menu must not let a different device inherit live CV routes.
    if (previous === '-') previous = saved('lastOutputUID');
    if (routing.uid === '-') ui('lastOutputUID').setvalueof(previous);
    else if (previous !== '-' && previous !== routing.uid) {
        for (var i = 1; i <= 128; i++) if (value('on' + i)) ui('on' + i).setvalueof(0);
    }
    page = 0;
    outputRows();
    ui('outputUID').setvalueof(routing.uid);
}

function sources(id) {
    if (!device) return;
    endpoint = id;
    var list = ['-'], matches = 0;
    for (var i = 1; i < arguments.length; i++) {
        var name = String(arguments[i]);
        if (name === 'Kenter CV') matches++;
        if (list.indexOf(name) < 0) list.push(name);
    }
    if (list.indexOf(source) < 0) list.push(source);
    if (names.join('\n') !== list.join('\n')) {
        names = list;
        ui('ports').message('clear');
        for (var j = 0; j < names.length; j++) ui('ports').message('append', j ? names[j] : 'Choose MIDI input');
        ui('ports').message('set', names.indexOf(source));
    }
    if (source === '-' && matches === 1 && !value('sourceCleared')) {
        var index = names.indexOf('Kenter CV');
        ui('ports').message('set', index);
        choose(index);
    }
}

function choose(index) {
    if (!names[index]) return;
    if (index === 0) ui('sourceCleared').setvalueof(1);
    if (names[index] === source) return;
    stop();
    source = names[index];
    ui('source').setvalueof(source);
    endpoint = -1;
    if (ready) outlet(0, 'listen', source);
}

function showPause() {
    var button = ui('pauseButton'), label = paused ? 'Unpause' : 'Pause';
    button.message('text', label);
    button.message('texton', label);
    button.message('activebgcolor', paused ? 1 : .83, paused ? .73 : .83, paused ? .09 : .83, 1);
    button.message('activebgoncolor', paused ? 1 : .83, paused ? .73 : .83, paused ? .09 : .83, 1);
}

function togglePause() {
    paused = !paused;
    if (paused) stop();
    showPause();
}

function stop() {
    if (routing.armed) outlet(0, 'disarm');
    routing.armed = routing.issue = '';
    routing.retry = 0;
}

function notifydeleted() { stop(); }

function fault(text) {
    // A newer edit may already have started while this error was in transit.
    stop();
    routing.issue = text;
    routing.retry = ticks + 20;
}

function offline(text) {
    ready = false;
    failure = text;
    stop();
    if (device) display();
}

function settings() {
    var n = routing.count, values = [], count = 0;
    routing.prompt = [];
    if (!n && routing.devices && routing.uid !== '-') routing.prompt = ['Interface disconnected', 'interfaces'];
    else if (source !== '-' && endpoint === 0) routing.prompt = ['MIDI disconnected', 'ports'];
    for (var jack = 1; jack <= (n || 128); jack++) {
        if (!value('on' + jack)) continue;
        var mode = value('send' + jack);
        values.push(jack, value('midi' + jack) + 1, mode);
        if (mode === 3) values.push(value('cc' + jack));
        count++;
    }
    routing.enabled = values.length > 0;
    if (!routing.enabled || !n || source === '-' || endpoint <= 0) return null;
    values.unshift(count);
    values.push(routing.uid, source);
    return values;
}

function display() {
    var step = !ready ? [failure] : routing.issue ? [routing.issue, /MIDI|Bridge/.test(routing.issue) ? 'ports' : 'interfaces'] : routing.prompt;
    var missingAudio = routing.enabled && !routing.count;
    var missingMidi = routing.enabled && (source === '-' || endpoint <= 0);
    var target = step[1] || '', key = [step[0], target, missingAudio, missingMidi].join('|');
    if (shown === key) return;
    shown = key;
    ui('missingAudio').hidden = !missingAudio;
    ui('missingMidi').hidden = !missingMidi;
    ui('audioLabel').message('set', (target === 'interfaces' ? '› ' : '') + 'Audio output');
    ui('midiLabel').message('set', target === 'ports' ? '› MIDI input' : 'MIDI input');
    ui('status').message('set', step[0] || '');
}

function bang() {
    if (!device) return;
    showControllers();
    if (!(Number(device.id) > 0)) {
        stop();
        device.path = 'this_device';
        if (!(Number(device.id) > 0)) return;
        device.property = 'is_active';
    }
    if (ready && ticks % 20 === 0) outlet(0, 'listen', source);
    ticks++;
    var active = Number(device.get('is_active'));
    if (ready) {
        var values = settings();
        if (!active || paused || !values) stop();
        else if (ticks >= routing.retry && values.join('|') !== routing.armed) {
            routing.issue = '';
            routing.armed = values.join('|');
            outlet(0, ['arm'].concat(values));
        }
    }
    display();
}
