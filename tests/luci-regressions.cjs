const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = process.argv[2];
const files = name => fs.readFileSync(path.join(root, name), 'utf8');
const targets = [
  'network/mtwifi.js',
  'status/mtwifi_channel_analysis.js',
  'status/mtk_index.js',
  'status/mtk_online_hosts.js',
  'status/include/40_dhcp.js',
];

for (const name of targets)
  new Function(files(name));

const wireless = files(targets[0]);
let match = /s\.handleScanStartStop\s*=\s*(function[\s\S]*?);\s*s\.handleScanAbort/.exec(wireless);
let pollArguments;
const poll = { add(...args) { pollArguments = args; } };
const event = {
  currentTarget: {
    getAttribute: () => 'start',
    setAttribute() {},
    firstChild: {},
    classList: { add() {} },
  },
};
const resume = new Function('poll', '_', 'return ' + match[1])(poll, value => value);
const scan = () => {};
resume.call({ pollFn: scan }, event);
assert.deepEqual(pollArguments, [scan, 15], 'manual scan resume retains initial 15 s interval');

match = /s\.handleJoinConfirm\s*=\s*(function[\s\S]*?);\s*s\.handleJoin\s*=/.exec(wireless);
const join = new Function('L', 'uci', 'firewall', 'network', 'ui', 'E', '_', 'next_free_sid',
  'return ' + match[1]);

async function exerciseJoin({ locked = false, hidden = false, replacement = false } = {}) {
  let sections = [
    { '.name': 'ap', device: 'mt7992', mode: 'ap' },
    { '.name': 'first', device: 'mt7992', mode: 'sta', disabled: '1', bssid: '00:00:00:00:00:11' },
    { '.name': 'used', device: 'mt7992', mode: 'sta', bssid: '00:00:00:00:00:22' },
    { '.name': 'another', device: 'mt7992', mode: 'sta' },
    { '.name': 'foreign', device: 'other', mode: 'sta' },
  ];
  const byId = id => sections.find(section => section['.name'] === id);
  const uci = {
    sections: () => sections.slice(),
    get: (_, id, key) => byId(id)?.[key],
    set: (_, id, key, value) => { byId(id)[key] = value; },
    unset: (_, id, key) => { delete byId(id)[key]; },
    add: (_, type, id) => { sections.push({ '.name': id, '.type': type }); },
    remove: (_, id) => { sections = sections.filter(section => section['.name'] !== id); },
  };
  const L = {
    toArray: value => value == null ? [] : [].concat(value),
    isObject: value => value != null && typeof value === 'object',
    bind: (fn, that, ...args) => fn.bind(that, ...args),
  };
  const firewall = { deleteNetwork() {} };
  const network = { addNetwork: async () => ({ getName: () => 'uplink' }) };
  const action = join(L, uci, firewall, network, { showModal() {} }, () => {}, v => v, () => 'new');
  const radio = { getName: () => 'mt7992', get: field => field === 'type' ? 'mtwifi' : '5g' };
  const values = { name: 'uplink', replace: replacement ? '1' : '0' };
  if (locked) values.bssid = '1';
  if (hidden) values.ssid = 'Hidden Network';
  const form = { lookupOption: key => key in values ? { isValid: () => true, formvalue: () => values[key] } : null };
  const accessPoint = { ssid: hidden ? null : 'Network', bssid: '00:00:00:00:00:33' };
  let selected;
  await action.call({
    map: { save: fn => Promise.resolve().then(fn) },
    renderMoreOptionsModal: id => { selected = id; },
  }, radio, accessPoint, form);
  assert.equal(selected, replacement ? 'new' : 'used');
  assert.equal(byId(selected).bssid, locked || hidden ? accessPoint.bssid : undefined);
  assert.equal(byId(selected).ssid, hidden ? 'Hidden Network' : 'Network');
  assert.equal(sections.filter(s => s.mode === 'sta' && s.device === 'mt7992' && s.disabled !== '1').length, 1);
  assert.equal(byId('foreign').disabled, undefined);
  assert.equal(Boolean(byId('ap')), !replacement);
}

async function main() {
  const results = await Promise.allSettled([
    exerciseJoin(),
    exerciseJoin({ locked: true }),
    exerciseJoin({ hidden: true }),
    exerciseJoin({ replacement: true }),
  ]);
  for (const entry of results)
    if (entry.status === 'rejected') throw entry.reason;

  const analysis = files(targets[1]);
  const activeTab = /tab\.addEventListener\('cbi-tab-active'\s*,([\s\S]+?)\);\s*cbi_update_table/.exec(analysis);
  assert.ok(activeTab);
  assert.ok(!activeTab[1].includes('handleScanRefresh'), 'tab entry must not scan');
  assert.match(analysis, /createHandlerFn\(this,\s*'handleScanRefresh'\)/, 'explicit scan action remains');
  assert.match(analysis, /getScanList\(\)/, 'actual scan remains available');

  const overview = files(targets[2]);
  const loads = /function invokeIncludesLoad[\s\S]+?(?=function startPolling)/.exec(overview);
  const L = { bind: (fn, that) => fn.bind(that) };
  const invoke = new Function('L', loads[0] + 'return invokeIncludesLoad;')(L);
  let available = false;
  const status = { load() { return available ? Promise.resolve('ok') : Promise.reject(new Error('test')); } };
  await invoke([status]);
  assert.equal(status.failed, true);
  available = true;
  assert.deepEqual(await invoke([status]), ['ok']);
  assert.equal(status.failed, false, 'the next successful refresh clears the stale error state');

  for (const target of targets.slice(3)) {
    const math = /(ip6arr\[6\]\s*\*\s*0x[\da-f]+\s*\+\s*ip6arr\[7\])/i.exec(files(target));
    const hostid = new Function('ip6arr', 'return (' + math[1] + ').toString(16)');
    assert.equal(hostid([0, 0, 0, 0, 0, 0, 0x1abc, 0x12]), '1abc0012');
    assert.equal(hostid([0, 0, 0, 0, 0, 0, 0xffff, 0xffff]), 'ffffffff');
  }
  console.log('Passed LuCI syntax and offline regression checks.');
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
