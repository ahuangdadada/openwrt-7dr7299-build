#!/usr/bin/env node
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const [source, target = source] = process.argv.slice(2);
let text = fs.readFileSync(source, 'utf8').replace(/\r\n/g, '\n');

function change(pattern, replacement, alreadyFixed) {
	const matches = text.match(pattern);
	if (matches?.length === 1) text = text.replace(pattern, () => replacement);
	else if (!matches && alreadyFixed?.test(text)) return;
	else throw new Error(`Unexpected pattern ${pattern} in ${source}`);
}

switch (path.basename(source)) {
case 'mtwifi.js':
	change(/poll\.add\(this\.pollFn\);/g, 'poll.add(this.pollFn, 15);', /poll\.add\(this\.pollFn,\s*15\);[\s\S]*poll\.add\(this\.pollFn,\s*15\);/);
	change(/if\s*\(hwtype\s*==\s*'mtwifi'\s*&&\s*!replaced\)\s*\{[\s\S]+?\n?[\t ]*(?=if\s*\(!section_id\))/g,
		`if (hwtype == 'mtwifi' && !replaced) {
					var stations = wifi_sections.filter(function(section) {
						return section.device == radioDev.getName() && section.mode == 'sta';
					});
					var selected = stations.find(function(section) { return section.disabled != '1'; }) || stations[0];
					if (selected) {
						section_id = selected['.name'];
						uci.unset('wireless', section_id, 'disabled');
						stations.forEach(function(section) {
							if (section != selected && section.disabled != '1')
								uci.set('wireless', section['.name'], 'disabled', '1');
						});
					}
				}
				`, /var selected = stations\.find/);
	change(/if\s*\(bssidval\s*==\s*'1'\)\s*uci\.set\('wireless',\s*section_id,\s*'bssid',\s*bss\.bssid\);/g,
		`if (bssidval == '1')
						uci.set('wireless', section_id, 'bssid', bss.bssid);
					else
						uci.unset('wireless', section_id, 'bssid');`, /bssidval == '1'[\s\S]{1,160}uci\.unset\('wireless', section_id, 'bssid'\)/);
	break;
case 'mtwifi_channel_analysis.js':
	change(/if\s*\(!r\.loadedOnce\s*&&\s*!r\.scanning\)\s*this\.handleScanRefresh\(r\);\s*/g,
		'', /_\('Select Refresh Channels to scan'\)/);
	change(/cbi_update_table\(table,\s*\[\],\s*E\('em',\s*\{\s*class:\s*'spinning'\s*\},\s*_\('Starting wireless scan\.\.\.'\)\)\);/g,
		"cbi_update_table(table, [], E('em', _('Select Refresh Channels to scan')));", /_\('Select Refresh Channels to scan'\)/);
	break;
case 'mtk_index.js':
	change(/includes\[i\]\.load\(\)\.catch\(L\.bind\(function\(\)\s*\{\s*this\.failed\s*=\s*true;\s*\},\s*includes\[i\]\)\)/g,
		`includes[i].load().then(L.bind(function(data) {
				this.failed = false;
				return data;
			}, includes[i]), L.bind(function() {
				this.failed = true;
			}, includes[i]))`, /this\.failed = false/);
	break;
case 'mtk_online_hosts.js':
case '40_dhcp.js':
	change(/ip6arr\[6\]\s*\*\s*0xFFFF\s*\+\s*ip6arr\[7\]/gi,
		'ip6arr[6] * 0x10000 + ip6arr[7]', /ip6arr\[6\]\s*\*\s*(0x10000|65536)\s*\+\s*ip6arr\[7\]/i);
	break;
default:
	throw new Error(`Unexpected LuCI input ${source}`);
}

new vm.Script(`(function() {\n${text}\n})`, { filename: source });
fs.writeFileSync(target, text);
