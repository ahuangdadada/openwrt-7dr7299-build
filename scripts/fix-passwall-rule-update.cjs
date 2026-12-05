#!/usr/bin/env node
const fs = require('node:fs');
const [source, target = source] = process.argv.slice(2);

const replacement = `function update_rules()
	local update = http.formvalue("update")
	local allowed = { gfwlist = true, chnroute = true, chnroute6 = true, chnlist = true, geoip = true, geosite = true }
	if type(update) ~= "string" then
		http.status(400, "Bad Request")
		return http_write_json()
	end
	if update == "" then
		return http_write_json()
	end
	for rule in (update .. ","):gmatch("([^,]*),") do
		if not allowed[rule] then
			http.status(400, "Bad Request")
			return http_write_json()
		end
	end
	local child = luci.sys.process.exec({ "/usr/bin/lua", "/usr/share/passwall/rule_update.lua", "log", update }, false, false, true)
	if not child or not child.pid or child.pid <= 0 then
		http.status(500, "Could not start rule update")
	end
	http_write_json()
end`;

const text = fs.readFileSync(source, 'utf8').replace(/\r\n/g, '\n');
if (text.includes(replacement)) {
	if (target !== source) fs.writeFileSync(target, text);
	process.exit(0);
}

const original = /^function update_rules\(\)\n\s*local update = http\.formvalue\("update"\)\n\s*luci\.sys\.call\([^\n]*passwall\/rule_update\.lua[^\n]*\n\s*http_write_json\(\)\nend$/gm;
if ((text.match(original) || []).length !== 1)
	throw new Error(`Unexpected PassWall rule updater in ${source}`);
fs.writeFileSync(target, text.replace(original, () => replacement));
