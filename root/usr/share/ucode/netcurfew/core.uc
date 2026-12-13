// SPDX-License-Identifier: Apache-2.0
//
// NetCurfew core: device discovery, schedule evaluation and nftables rules.
// Shared by the daemon/CLI (/usr/sbin/netcurfew) and the rpcd plugin (luci.netcurfew).
//
// Filtering happens in table `inet netcurfew`, hook prerouting, priority raw - 10:
// earlier than transparent proxies (tproxy in mangle), so traffic that would be
// redirected to a local proxy (podkop, sing-box, xray, ...) is cut as well.
//
// Wireless repeaters doing MAC address translation forward all their clients
// with the repeater's own MAC. Such "relay" MACs are never trusted on their own:
// IPv4 traffic behind them is matched as (source IP . relay MAC) pair built from
// DHCP leases and the neighbour table; IPv6 behind a relay cannot be attributed
// and is dropped for restricted devices.

'use strict';

import * as fs from 'fs';
import { cursor } from 'uci';

// Keep in sync with PKG_VERSION in Makefile and the top entry of releases.json
// (tools/release.py checks this).
export const VERSION = '1.1.2';

const RUN = '/tmp/netcurfew';
const STATE = '/etc/netcurfew';
const OUI_DB = STATE + '/oui.txt.gz';
const OUI_URL = 'https://www.wireshark.org/download/automated/data/manuf';
const DAYS = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'];
const MAC_RE = /^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/;

function sh(cmd) {
	let p = fs.popen(cmd, 'r');
	if (!p) return '';
	let o = p.read('all');
	p.close();
	return o ?? '';
}

function readjson(path, dflt) {
	let s = fs.readfile(path);
	if (!s) return dflt;
	try { return json(s); } catch (e) { return dflt; }
}

function writejson(path, v) {
	fs.writefile(path + '.tmp', sprintf('%J', v));
	fs.rename(path + '.tmp', path);
}

function ensure_dirs() {
	fs.mkdir(RUN);
	fs.mkdir(STATE);
}

// Simple cross-process lock (mkdir is atomic); stale after 20 s.
export function lock() {
	ensure_dirs();
	for (let i = 0; i < 100; i++) {
		if (fs.mkdir(RUN + '/lock'))
			return true;
		let st = fs.stat(RUN + '/lock');
		if (st && time() - st.mtime > 20)
			fs.rmdir(RUN + '/lock');
		sleep(50);
	}
	return false;
};

export function unlock() {
	fs.rmdir(RUN + '/lock');
};

export function normmac(m) {
	m = lc(trim('' + (m ?? '')));
	m = replace(m, /-/g, ':');
	return match(m, MAC_RE) ? m : null;
};

export function devsid(mac) {
	return 'd' + replace(mac, /:/g, '');
};

function is_random(mac) {
	return (hex(substr(mac, 0, 2)) & 2) != 0;
}

function list(v) {
	if (v == null) return [];
	return type(v) == 'array' ? v : split('' + v, /\s+/);
}

// ---------------------------------------------------------------- config

export function load_config() {
	let c = cursor();
	c.load('netcurfew');
	c.load('netcurfew_devices');

	let g = c.get_all('netcurfew', 'global') ?? {};
	let cfg = {
		enabled: g.enabled == '1',
		block_unassigned: (g.block_unassigned ?? '1') == '1',
		interfaces: length(list(g.interface)) ? list(g.interface) : ['lan'],
		vendor_lookup: (g.vendor_lookup ?? '1') == '1',
		groups: {},
		group_order: [],
		schedules: [],
		devices: {},
	};

	c.foreach('netcurfew', 'group', (s) => {
		cfg.groups[s['.name']] = { id: s['.name'], title: s.title ?? s['.name'], icon: s.icon ?? '' };
		push(cfg.group_order, s['.name']);
	});

	c.foreach('netcurfew', 'schedule', (s) => {
		push(cfg.schedules, {
			id: s['.name'],
			name: s.name ?? s['.name'],
			enabled: (s.enabled ?? '1') == '1',
			groups: list(s.group),
			action: s.action == 'allow' ? 'allow' : 'block',
			days: list(s.day),
			start: s.start ?? '00:00',
			end: s.end ?? '00:00',
			date_from: s.date_from ?? '',
			date_to: s.date_to ?? '',
			presence_device: normmac(s.presence_device) ?? '',
			presence_state: s.presence_state == 'away' ? 'away' : 'home',
		});
	});

	c.foreach('netcurfew_devices', 'device', (s) => {
		let mac = normmac(s.mac);
		if (!mac) return;
		cfg.devices[mac] = {
			sid: s['.name'], mac, label: s.label ?? '',
			group: s.group ?? '', added: +(s.added ?? 0),
			blocked: s.blocked == '1',
		};
	});

	return cfg;
};

// ---------------------------------------------------------------- vendor DB

function vendor_of(mac, cache, enabled) {
	if (is_random(mac)) return '';
	let k = uc(replace(substr(mac, 0, 8), /:/g, ''));
	if (exists(cache, k)) return cache[k];
	if (!enabled || !fs.access(OUI_DB)) return '';
	let v = trim(sh(`zcat ${OUI_DB} 2>/dev/null | grep -m1 '^${k}	' | cut -f2`));
	cache[k] = v;
	return v;
}

export function oui_info() {
	let st = fs.stat(OUI_DB);
	return st ? { present: true, mtime: st.mtime, size: st.size } : { present: false };
};

// Downloads the Wireshark "manuf" list and keeps 24-bit prefixes only (~450 KB gzipped).
export function oui_update() {
	ensure_dirs();
	let tmp = RUN + '/manuf';
	let rc = system(`uclient-fetch -q -T 60 -O ${tmp} '${OUI_URL}'`);
	if (rc != 0) { fs.unlink(tmp); return { ok: false, error: 'download failed' }; }
	// fields are tab-separated and space-padded; keep 24-bit prefixes only
	rc = system(`awk -F'\t' '!/^#/ { p=$1; gsub(/[ :]/,"",p); if (length(p)!=6) next; n=$3; gsub(/^ +| +$/,"",n); if (n=="") { n=$2; gsub(/^ +| +$/,"",n) } print toupper(p) "\t" substr(n,1,60) }' ${tmp} | sort | gzip -9 > ${OUI_DB}.new`);
	fs.unlink(tmp);
	let st = fs.stat(OUI_DB + '.new');
	if (rc != 0 || !st || st.size < 100000) { fs.unlink(OUI_DB + '.new'); return { ok: false, error: 'conversion failed' }; }
	fs.rename(OUI_DB + '.new', OUI_DB);
	fs.unlink(RUN + '/vendor.json');
	return { ok: true, size: st.size };
};

// ---------------------------------------------------------------- discovery

function resolve_ifaces(names) {
	let devs = [];
	for (let n in names) {
		let s = sh(`ubus call network.interface.${replace(n, /[^A-Za-z0-9_.-]/g, '')} status 2>/dev/null`);
		let d = null;
		try { let j = json(s); d = j.l3_device ?? j.device; } catch (e) {}
		if (d && index(devs, d) < 0) push(devs, d);
	}
	return devs;
}

function leases() {
	let c = cursor();
	let file = '/tmp/dhcp.leases';
	c.load('dhcp');
	c.foreach('dhcp', 'dnsmasq', (s) => { if (s.leasefile) file = s.leasefile; });
	let out = [];
	for (let line in split(fs.readfile(file) ?? '', '\n')) {
		let f = split(line, ' ');
		if (length(f) < 4) continue;
		let mac = normmac(f[1]);
		if (mac) push(out, { mac, ip: f[2], hostname: f[3] != '*' ? f[3] : '' });
	}
	return out;
}

function wireless() {
	let res = {};
	let ifs = {}, cur = null;
	for (let line in split(sh('iwinfo 2>/dev/null'), '\n')) {
		let m = match(line, /^(\S+)\s+ESSID: "(.*)"/);
		if (m) { cur = m[1]; ifs[cur] = { ssid: m[2], band: '' }; continue; }
		m = match(line, /Channel: \d+ \(([0-9.]+) GHz\)/);
		if (m && cur) ifs[cur].band = +m[1] >= 5.9 ? '6' : (+m[1] >= 4.9 ? '5' : '2.4');
	}
	for (let ifc in keys(ifs)) {
		if (!match(ifc, /^[A-Za-z0-9_.-]+$/)) continue;
		for (let line in split(sh(`iwinfo ${ifc} assoclist 2>/dev/null`), '\n')) {
			let m = match(line, /^([0-9A-Fa-f:]{17})\s+(-?\d+) dBm/);
			if (!m) continue;
			let mac = normmac(m[1]);
			if (mac) res[mac] = { ssid: ifs[ifc].ssid, band: ifs[ifc].band, signal: +m[2] };
		}
	}
	return res;
}

function neighbours(devs) {
	let out = [];
	// "192.168.1.10 dev br-lan lladdr aa:bb:cc:dd:ee:ff [router] REACHABLE"
	for (let line in split(sh('ip -4 neigh show 2>/dev/null'), '\n')) {
		let t = filter(split(trim(line), ' '), x => x != '');
		let di = index(t, 'dev'), li = index(t, 'lladdr');
		if (length(t) < 5 || di < 0 || li < 0 || index(devs, t[di + 1]) < 0) continue;
		let mac = normmac(t[li + 1]);
		if (!mac) continue;
		push(out, { ip: t[0], mac, alive: index(['REACHABLE', 'DELAY', 'PROBE'], t[length(t) - 1]) >= 0 });
	}
	return out;
}

// Collects devices, stores /tmp/netcurfew/live.json, registers new devices as unassigned.
export function scan(cfg) {
	ensure_dirs();
	let now = time();
	let ifaces = resolve_ifaces(cfg.interfaces);
	let seen = readjson(RUN + '/seen.json', null) ?? readjson(STATE + '/seen.json', {});
	let devs = {}, byip = {};

	for (let l in leases()) {
		devs[l.mac] = { mac: l.mac, ip: l.ip, hostname: l.hostname, online: false };
		byip[l.ip] = l.mac;
	}

	let wl = wireless();
	for (let mac in keys(wl)) {
		devs[mac] ??= { mac, ip: '', hostname: '' };
		devs[mac].online = true;
		devs[mac].wifi = wl[mac];
	}

	for (let n in neighbours(ifaces)) {
		let owner = byip[n.ip];
		if (owner && owner != n.mac) {
			devs[owner].via = n.mac;                  // behind a MAC-translating repeater
			if (n.alive) devs[owner].online = true;
			seen[n.mac] ??= { first: now, last: now };
			seen[n.mac].relay = true;                  // sticky: never trust this MAC alone
			devs[n.mac] ??= { mac: n.mac, ip: '', hostname: '', online: !!wl[n.mac] };
		} else {
			let mac = owner ?? n.mac;
			devs[mac] ??= { mac, ip: n.ip, hostname: '', online: false };
			if (!devs[mac].ip) devs[mac].ip = n.ip;
			if (n.alive) devs[mac].online = true;
		}
	}

	// Known devices that are offline now keep their last IP/via for rule building.
	for (let mac in keys(cfg.devices))
		if (!devs[mac]) {
			seen[mac] ??= { first: cfg.devices[mac].added || now, last: 0 };
			devs[mac] = { mac, ip: seen[mac].ip ?? '', hostname: seen[mac].hostname ?? '', online: false, via: seen[mac].via };
		}

	// Repeaters use per-band MACs that differ only in the first octet
	// (locally administered variants): treat siblings of a relay as relays too.
	let relay_tail = {};
	for (let mac in keys(seen))
		if (seen[mac].relay) relay_tail[substr(mac, 3)] = true;
	for (let mac in keys(devs))
		if (relay_tail[substr(mac, 3)] && is_random(mac)) {
			seen[mac] ??= { first: now, last: 0 };
			seen[mac].relay = true;
		}

	for (let mac in keys(devs)) {
		seen[mac] ??= { first: now, last: 0 };
		if (devs[mac].online) seen[mac].last = now;
		if (devs[mac].via) seen[mac].via = devs[mac].via;
	}

	for (let mac in keys(devs)) {
		if (devs[mac].ip) seen[mac].ip = devs[mac].ip;
		if (devs[mac].hostname) seen[mac].hostname = devs[mac].hostname;
	}
	writejson(RUN + '/seen.json', seen);

	let saved = +(trim(fs.readfile(RUN + '/seen.saved') ?? '0'));
	let added = [];
	for (let mac in keys(devs))
		if (!cfg.devices[mac]) push(added, mac);

	if (length(added)) {
		let c = cursor();
		c.load('netcurfew_devices');
		for (let mac in added) {
			let sid = devsid(mac);
			c.set('netcurfew_devices', sid, 'device');
			c.set('netcurfew_devices', sid, 'mac', mac);
			c.set('netcurfew_devices', sid, 'added', '' + now);
			cfg.devices[mac] = { sid, mac, label: '', group: '', added: now };
		}
		c.commit('netcurfew_devices');
	}

	if (length(added) || now - saved > 3600) {
		writejson(STATE + '/seen.json', seen);
		fs.writefile(RUN + '/seen.saved', '' + now);
	}

	let vc = readjson(RUN + '/vendor.json', {});
	for (let mac in keys(devs)) {
		devs[mac].random = is_random(mac);
		devs[mac].vendor = vendor_of(mac, vc, cfg.vendor_lookup);
		devs[mac].relay = !!seen[mac]?.relay;
		devs[mac].first = seen[mac]?.first ?? now;
		devs[mac].last = seen[mac]?.last ?? 0;
	}
	writejson(RUN + '/vendor.json', vc);
	writejson(RUN + '/live.json', { ts: now, ifaces, devices: devs });
	return devs;
};

// ---------------------------------------------------------------- schedules

function mins(s) {
	let m = match(s ?? '', /^([0-9]{1,2}):([0-9]{2})$/);
	if (!m || +m[1] > 23 || +m[2] > 59) return null;
	return +m[1] * 60 + +m[2];
}

function now_parts() {
	let t = localtime();
	let wd = t.wday % 7;  // ucode: 1..7 with Sunday = 7
	return {
		min: t.hour * 60 + t.min,
		today: DAYS[wd], yday: DAYS[(wd + 6) % 7],
		date: sprintf('%04d-%02d-%02d', t.year, t.mon, t.mday),
	};
}

// A window belongs to the day it starts on; start == end means the whole day.
function in_window(s, n) {
	let st = mins(s.start), en = mins(s.end);
	if (st == null || en == null) return false;
	let days = {};
	for (let d in (length(s.days) ? s.days : DAYS)) days[d] = true;
	if (st == en) return !!days[n.today];
	if (st < en) return !!days[n.today] && n.min >= st && n.min < en;
	return (!!days[n.today] && n.min >= st) || (!!days[n.yday] && n.min < en);
}

// Returns null when the schedule does not restrict now, otherwise { until: 'HH:MM' }.
function schedule_blocks(s, n, live) {
	if (!s.enabled) return null;
	if (s.date_from && n.date < s.date_from) return null;
	if (s.date_to && n.date > s.date_to) return null;
	if (s.presence_device) {
		let fresh = live.ts && time() - live.ts < 300;
		let online = fresh && !!live.devices[s.presence_device]?.online;
		if ((s.presence_state == 'home') != online) return null;
	}
	let inside = in_window(s, n);
	if (s.action == 'block')
		return inside ? { until: s.start == s.end ? null : s.end } : null;
	return inside ? null : { until: s.start };
}

export function pause_until() {
	let p = +(trim(fs.readfile(RUN + '/pause_until') ?? '0'));
	return p > time() ? p : 0;
};

export function set_pause(minutes) {
	ensure_dirs();
	minutes = +minutes;
	if (minutes > 0)
		fs.writefile(RUN + '/pause_until', '' + (time() + minutes * 60));
	else
		fs.unlink(RUN + '/pause_until');
};

// Decides per device: allowed / blocked and why.
export function evaluate(cfg, live) {
	let n = now_parts();
	let paused = pause_until();
	let groups = {};

	for (let gid in cfg.group_order)
		groups[gid] = { id: gid, title: cfg.groups[gid].title, icon: cfg.groups[gid].icon, blocked: false, by: [], until: null, devices: 0 };

	for (let s in cfg.schedules) {
		let b = schedule_blocks(s, n, live);
		s.active = !!b;
		if (!b || paused) continue;
		for (let gid in s.groups) {
			if (!groups[gid]) continue;
			groups[gid].blocked = true;
			push(groups[gid].by, s.name);
			if (b.until && (!groups[gid].until || b.until > groups[gid].until)) groups[gid].until = b.until;
		}
	}

	let devices = {};
	let macs = {};
	for (let mac in keys(cfg.devices)) macs[mac] = true;
	for (let mac in keys(live.devices)) macs[mac] = true;

	for (let mac in keys(macs)) {
		let d = cfg.devices[mac] ?? { mac, label: '', group: '' };
		let g = groups[d.group];
		let state = 'allowed', reason = null;
		if (g) g.devices++;
		// Manual block wins over everything and is not lifted by a pause.
		if (d.blocked) { state = 'blocked'; reason = 'manual'; }
		else if (!g) {
			if (cfg.block_unassigned) { state = 'blocked'; reason = 'unassigned'; }
		} else if (g.blocked) { state = 'blocked'; reason = 'schedule'; }
		devices[mac] = { state, reason, group: g ? d.group : '' };
	}

	return { now: n, paused, groups, devices };
};

// ---------------------------------------------------------------- rules

function elems(l) {
	return length(l) ? sprintf(' elements = { %s };', join(', ', l)) : '';
}

export function sync(cfg) {
	ensure_dirs();
	let live = readjson(RUN + '/live.json', { ts: 0, ifaces: [], devices: {} });
	let ev = evaluate(cfg, live);
	let ifaces = length(live.ifaces) ? live.ifaces : resolve_ifaces(cfg.interfaces);

	let relay = {};
	for (let mac in keys(live.devices))
		if (live.devices[mac].relay) relay[mac] = true;

	let allowmac = {}, allow4 = {}, blockmac = {}, block4 = {};
	let relay_blocked = false;
	for (let mac in keys(ev.devices)) {
		let l = live.devices[mac] ?? {};
		let l2 = l.via || mac;
		let allowed = ev.devices[mac].state == 'allowed';
		if (allowed) {
			if (!relay[mac]) allowmac[mac] = true;
			if (l.ip) allow4[l.ip + ' . ' + l2] = true;
		} else {
			if (!relay[mac]) blockmac[mac] = true;
			if (l.ip) block4[l.ip + ' . ' + l2] = true;
			if (l.via) relay_blocked = true;
		}
	}

	let rules = '';
	let active = cfg.enabled && length(ifaces);
	if (active) {
		if (cfg.block_unassigned)
			rules = '\t\tether saddr @allowmac return\n\t\tip saddr . ether saddr @allow4 return\n\t\tcounter drop\n';
		else
			rules = '\t\tether saddr @blockmac counter drop\n\t\tip saddr . ether saddr @block4 counter drop\n' +
				(relay_blocked ? '\t\tmeta nfproto ipv6 ether saddr @relay counter drop\n' : '');
	}

	let iif = length(ifaces) ? '{ ' + join(', ', map(ifaces, i => '"' + i + '"')) + ' }' : '{ "lo" }';
	let nft = 'table inet netcurfew\ndelete table inet netcurfew\n' +
		'table inet netcurfew {\n' +
		'\tset allowmac { type ether_addr;' + elems(sort(keys(allowmac))) + ' }\n' +
		'\tset allow4 { type ipv4_addr . ether_addr;' + elems(sort(keys(allow4))) + ' }\n' +
		'\tset blockmac { type ether_addr;' + elems(sort(keys(blockmac))) + ' }\n' +
		'\tset block4 { type ipv4_addr . ether_addr;' + elems(sort(keys(block4))) + ' }\n' +
		'\tset relay { type ether_addr;' + elems(sort(keys(relay))) + ' }\n' +
		'\tchain prerouting {\n\t\ttype filter hook prerouting priority raw - 10; policy accept;\n' +
		(active ? `\t\tiifname ${iif} fib daddr type unicast jump check\n` : '') +
		'\t}\n' +
		'\tchain check {\n' + rules + '\t}\n' +
		'}\n';

	let prev = fs.readfile(RUN + '/rules.nft');
	let present = system('nft list table inet netcurfew >/dev/null 2>&1') == 0;
	let ok = true;
	if (prev != nft || !present) {
		fs.writefile(RUN + '/rules.nft.new', nft);
		if (system(`nft -f ${RUN}/rules.nft.new 2>${RUN}/nft.err`) == 0) {
			fs.rename(RUN + '/rules.nft.new', RUN + '/rules.nft');
		} else {
			ok = false;
			fs.unlink(RUN + '/rules.nft');
			system(`logger -t netcurfew "nft apply failed: $(head -c 300 ${RUN}/nft.err)"`);
		}
	}
	return { ok, ev, live };
};

export function remove_rules() {
	system('nft delete table inet netcurfew >/dev/null 2>&1');
	fs.unlink(RUN + '/rules.nft');
};

function dropped() {
	let n = 0;
	for (let m in match(sh('nft list chain inet netcurfew check 2>/dev/null'), /packets ([0-9]+)/g) ?? [])
		n += +m[1];
	return n;
}

// ---------------------------------------------------------------- status

export function status(cfg, r) {
	let ev = r.ev, live = r.live;
	let devices = [];
	let macs = {};
	for (let mac in keys(cfg.devices)) macs[mac] = true;
	for (let mac in keys(live.devices)) macs[mac] = true;

	for (let mac in keys(macs)) {
		let d = cfg.devices[mac] ?? {};
		let l = live.devices[mac] ?? {};
		let e = ev.devices[mac] ?? {};
		let g = e.reason == 'schedule' ? ev.groups[e.group] : null;
		push(devices, {
			mac, label: d.label ?? '', group: e.group ?? '',
			hostname: l.hostname ?? '', ip: l.ip ?? '', vendor: l.vendor ?? '', random: !!l.random,
			online: !!l.online, ssid: l.wifi?.ssid ?? '', band: l.wifi?.band ?? '', signal: l.wifi?.signal,
			via: l.via ?? '', relay: !!l.relay,
			first: l.first ?? d.added ?? 0, last: l.last ?? 0,
			blocked: cfg.enabled && e.state == 'blocked', reason: e.reason, manual: !!d.blocked,
			schedules: g?.by ?? [], until: g?.until,
		});
	}

	return {
		version: VERSION, now: time(), enabled: cfg.enabled, block_unassigned: cfg.block_unassigned,
		paused_until: ev.paused, scanned: live.ts, dropped: dropped(), ok: r.ok,
		groups: map(cfg.group_order, gid => ev.groups[gid]),
		schedules: map(cfg.schedules, s => ({ id: s.id, name: s.name, enabled: s.enabled, active: s.active })),
		devices, oui: oui_info(),
	};
};

// ---------------------------------------------------------------- device edits

function clean_label(s) {
	s = join('', filter(split('' + (s ?? ''), ''), ch => ord(ch) >= 32 && ord(ch) != 127));
	return substr(trim(s), 0, 64);
}

export function set_device(mac, fields) {
	mac = normmac(mac);
	if (!mac) return { error: 'invalid MAC address' };
	let cfg = load_config();
	if (exists(fields, 'group') && fields.group != '' && !cfg.groups[fields.group])
		return { error: 'unknown group' };

	let c = cursor();
	c.load('netcurfew_devices');
	let sid = cfg.devices[mac]?.sid ?? devsid(mac);
	if (!cfg.devices[mac]) {
		c.set('netcurfew_devices', sid, 'device');
		c.set('netcurfew_devices', sid, 'mac', mac);
		c.set('netcurfew_devices', sid, 'added', '' + time());
	}
	if (exists(fields, 'label')) {
		let l = clean_label(fields.label);
		if (l != '') c.set('netcurfew_devices', sid, 'label', l);
		else c.delete('netcurfew_devices', sid, 'label');
	}
	if (exists(fields, 'group')) {
		if (fields.group != '') c.set('netcurfew_devices', sid, 'group', fields.group);
		else c.delete('netcurfew_devices', sid, 'group');
	}
	if (exists(fields, 'blocked')) {
		if (fields.blocked) c.set('netcurfew_devices', sid, 'blocked', '1');
		else c.delete('netcurfew_devices', sid, 'blocked');
		system(['logger', '-t', 'netcurfew', `${fields.blocked ? 'blocked' : 'unblocked'} ${mac} manually`]);
	}
	c.commit('netcurfew_devices');
	return { ok: true };
};

export function del_device(mac) {
	mac = normmac(mac);
	if (!mac) return { error: 'invalid MAC address' };
	let cfg = load_config();
	if (!cfg.devices[mac]) return { ok: true };
	let c = cursor();
	c.load('netcurfew_devices');
	c.delete('netcurfew_devices', cfg.devices[mac].sid);
	c.commit('netcurfew_devices');
	// forget history so a device that comes back is shown as new
	for (let f in [RUN + '/seen.json', STATE + '/seen.json']) {
		let s = readjson(f, null);
		if (s && s[mac] && !s[mac].relay) { delete s[mac]; writejson(f, s); }
	}
	return { ok: true };
};
