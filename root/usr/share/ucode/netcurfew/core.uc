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
export const VERSION = '1.4.2';

const RUN = '/tmp/netcurfew';
// Flash is written rarely: device history and statistics every 6 hours, on a
// new device and when the service stops; everything else lives in RAM.
const SAVE_EVERY = 6 * 3600;
const STATE = '/etc/netcurfew';
const OUI_DB = STATE + '/oui.txt.gz';
const OVR = STATE + '/overrides.json';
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

function clamp(v, lo, hi, dflt) {
	if (v != v || type(v) != 'int' && type(v) != 'double') return dflt;
	v = int(v);
	return v < lo ? lo : (v > hi ? hi : v);
}

function zeros(n) {
	let a = [];
	for (let i = 0; i < n; i++) push(a, 0);
	return a;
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
		// opt-in: counters cost a lookup per packet; off with the whole service
		stats: g.enabled == '1' && g.stats == '1',
		activity_kb: clamp(+(g.activity_kb ?? 100), 1, 100000, 100),
		groups: {},
		group_order: [],
		schedules: [],
		devices: {},
	};

	c.foreach('netcurfew', 'group', (s) => {
		cfg.groups[s['.name']] = {
			id: s['.name'], title: s.title ?? s['.name'], icon: s.icon ?? '',
			limit_weekday: clamp(+(s.limit_weekday ?? 0), 0, 1440, 0),
			limit_weekend: clamp(+(s.limit_weekend ?? 0), 0, 1440, 0),
			limit_per: s.limit_per == 'group' ? 'group' : 'device',
		};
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

// Global IPv6 addresses per MAC, for traffic statistics.
function neighbours6(devs) {
	let out = {};
	for (let line in split(sh('ip -6 neigh show 2>/dev/null'), '\n')) {
		let t = filter(split(trim(line), ' '), x => x != '');
		let di = index(t, 'dev'), li = index(t, 'lladdr');
		if (length(t) < 5 || di < 0 || li < 0 || index(devs, t[di + 1]) < 0) continue;
		if (match(t[0], /^fe80:/i) || t[length(t) - 1] == 'FAILED') continue;
		let mac = normmac(t[li + 1]);
		if (!mac) continue;
		out[mac] ??= [];
		if (length(out[mac]) < 8) push(out[mac], lc(t[0]));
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
		devs[l.mac] = { mac: l.mac, ip: l.ip, hostname: l.hostname, online: false, lease: true };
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

	if (length(added) || now - saved >= SAVE_EVERY) {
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
	let v6 = neighbours6(ifaces);
	for (let mac in keys(v6))
		if (devs[mac] && !devs[mac].relay) devs[mac].ip6 = v6[mac];
	writejson(RUN + '/live.json', { ts: now, ifaces, devices: devs });
	return devs;
};

// ---------------------------------------------------------------- time

function mins(s) {
	let m = match(s ?? '', /^([0-9]{1,2}):([0-9]{2})$/);
	if (!m || +m[1] > 23 || +m[2] > 59) return null;
	return +m[1] * 60 + +m[2];
}

function at_day(ts, add_days, minute) {
	let t = localtime(ts);
	return timelocal({ year: t.year, mon: t.mon, mday: t.mday + add_days, hour: int(minute / 60), min: minute % 60, sec: 0 });
}

// The next moment the clock shows HH:MM, strictly after ts.
export function next_at(ts, hhmm) {
	let m = mins(hhmm);
	if (m == null) return null;
	let at = at_day(ts, 0, m);
	return at > ts ? at : at_day(ts, 1, m);
};

function strtime(ts) {
	let t = localtime(ts);
	return sprintf('%02d:%02d', t.hour, t.min);
}

function next_midnight(ts) {
	return at_day(ts, 1, 0);
}

export function now_parts(ts) {
	let t = localtime(ts);
	let wd = t.wday % 7;  // ucode: Monday = 1 ... Sunday = 7
	return {
		ts, min: t.hour * 60 + t.min,
		today: DAYS[wd], yday: DAYS[(wd + 6) % 7], weekend: wd == 0 || wd == 6,
		date: sprintf('%04d-%02d-%02d', t.year, t.mon, t.mday),
	};
};

// ---------------------------------------------------------------- schedules

// A window belongs to the day it starts on; start == end means the whole day.
export function in_window(s, n) {
	let st = mins(s.start), en = mins(s.end);
	if (st == null || en == null) return false;
	let days = {};
	for (let d in (length(s.days) ? s.days : DAYS)) days[d] = true;
	if (st == en) return !!days[n.today];
	if (st < en) return !!days[n.today] && n.min >= st && n.min < en;
	return (!!days[n.today] && n.min >= st) || (!!days[n.yday] && n.min < en);
};

// null when the schedule does not restrict now, otherwise { until: ts } with
// the moment this window ends (null if unknown).
export function schedule_blocks(s, n, live) {
	if (!s.enabled) return null;
	if (s.date_from && n.date < s.date_from) return null;
	if (s.date_to && n.date > s.date_to) return null;
	if (s.presence_device) {
		let fresh = live.ts && n.ts - live.ts < 300;
		let online = fresh && !!live.devices[s.presence_device]?.online;
		if ((s.presence_state == 'home') != online) return null;
	}
	let inside = in_window(s, n);
	if (s.action == 'block')
		return inside ? { until: s.start == s.end ? next_midnight(n.ts) : next_at(n.ts, s.end) } : null;
	return inside ? null : { until: next_at(n.ts, s.start) };
};

// ---------------------------------------------------------------- pause and overrides

export function pause_until(ts) {
	ts ??= time();
	let p = +(trim(fs.readfile(RUN + '/pause_until') ?? '0'));
	return p > ts ? p : 0;
};

export function set_pause(minutes) {
	ensure_dirs();
	minutes = +minutes;
	if (minutes > 0)
		fs.writefile(RUN + '/pause_until', '' + (time() + minutes * 60));
	else
		fs.unlink(RUN + '/pause_until');
};

// Temporary decisions taken by hand, kept across reboots:
//   "g:<group>"  { want: allow|block, until: ts (0 = until cleared), set: ts }
//   "d:<mac>"    { want: allow|block, until: ts > 0, set: ts }
//   "b:<group>"  { date: YYYY-MM-DD, minutes: N }   extra time for today's limit
// A device blocked "until turned back on" is the `blocked` flag in
// netcurfew_devices instead (shown as the manual on/off button).
function read_overrides() {
	let o = readjson(OVR, {});
	return type(o) == 'object' ? o : {};
}

export function load_overrides(ts) {
	ts ??= time();
	let out = {};
	let o = read_overrides();
	let today = now_parts(ts).date;
	for (let k in keys(o)) {
		let v = o[k];
		if (substr(k, 0, 2) == 'b:') {
			if (type(v) == 'object' && v.date == today && +v.minutes > 0)
				out[k] = { date: v.date, minutes: +v.minutes };
			continue;
		}
		if (type(v) != 'object' || (v.want != 'allow' && v.want != 'block')) continue;
		let until = +(v.until ?? 0);
		if (until && until <= ts) continue;
		if (v.want == 'allow' && !until) continue;
		out[k] = { want: v.want, until, set: +(v.set ?? 0) };
	}
	return out;
};

function save_overrides(ov) {
	ensure_dirs();
	writejson(OVR, ov);
}

function drop_override(key) {
	let o = read_overrides();
	if (!exists(o, key)) return;
	delete o[key];
	save_overrides(o);
}

function target_name(cfg, key) {
	let id = substr(key, 2);
	if (substr(key, 0, 2) == 'g:') return 'group ' + (cfg.groups[id]?.title ?? id);
	let d = cfg.devices[id];
	return 'device ' + (d?.label ? d.label + ' (' + id + ')' : id);
}

// Removes overrides that have run out and logs it. Returns true if any did.
export function expire_overrides(cfg, ts) {
	let raw = read_overrides();
	let live = load_overrides(ts);
	let gone = filter(keys(raw), k => !live[k] ||
		(substr(k, 0, 2) != 'd:' && !cfg.groups[substr(k, 2)]));
	if (!length(gone)) return false;
	for (let k in gone) {
		if (live[k])
			delete live[k];
		else if (substr(k, 0, 2) != 'b:')
			system(['logger', '-t', 'netcurfew', `${target_name(cfg, k)}: ${raw[k]?.want ?? 'override'} ended, back to schedule`]);
	}
	save_overrides(live);
	return true;
};

// ---------------------------------------------------------------- flow offloading

// Offloaded connections skip the netfilter hooks, NetCurfew included, so a
// device that is cut off could keep its already open connections. fw4 deletes
// and re-creates its flowtable on reload; that moves every connection back to
// the normal path where the rules see it (nothing is dropped for allowed
// devices, NAT and conntrack state stay).
export function offload_info() {
	let c = cursor();
	c.load('firewall');
	let sw = false, hw = false;
	c.foreach('firewall', 'defaults', (s) => {
		if (s.flow_offloading == '1') sw = true;
		if (s.flow_offloading_hw == '1') hw = true;
	});
	let f = +(trim(fs.readfile(RUN + '/offload_flushed') ?? '0'));
	return { sw, hw: sw && hw, flushed: f };
};

function flush_offload(why) {
	system('fw4 -q reload >/dev/null 2>&1');
	fs.writefile(RUN + '/offload_flushed', '' + time());
	system(['logger', '-t', 'netcurfew', `flow offloading is on: firewall reloaded to cut accelerated connections (${why})`]);
}

export function offload_disable() {
	let c = cursor();
	c.load('firewall');
	c.foreach('firewall', 'defaults', (s) => {
		c.delete('firewall', s['.name'], 'flow_offloading');
		c.delete('firewall', s['.name'], 'flow_offloading_hw');
	});
	c.commit('firewall');
	system('fw4 -q reload >/dev/null 2>&1');
	system(['logger', '-t', 'netcurfew', 'flow offloading turned off from NetCurfew']);
	return { ok: true };
};

// ---------------------------------------------------------------- decisions

// ---------------------------------------------------------------- usage
//
// Each device is counted by its own nftables set elements (bytes up by MAC,
// bytes down by IPv4/IPv6 address). Once a minute the bytes since the last
// reading are turned into "active minutes": a device is active in a minute
// when it moved at least activity_kb. A group is active when any of its
// devices is. /tmp/netcurfew/usage.json is copied to /etc/netcurfew every 6
// hours and when the service stops. All of this is off unless `stats` is set:
// the counters cost a set lookup per packet.

const USAGE_DAYS = 14;

export function load_usage() {
	let u = readjson(RUN + '/usage.json', null) ?? readjson(STATE + '/usage.json', null);
	if (type(u) != 'object' || type(u.days) != 'object') u = { days: {} };
	return u;
};

function save_usage(u, persist) {
	ensure_dirs();
	writejson(RUN + '/usage.json', u);
	if (persist) {
		writejson(STATE + '/usage.json', u);
		fs.writefile(RUN + '/usage.saved', '' + time());
	}
}

export function persist_seen() {
	let seen = readjson(RUN + '/seen.json', null);
	if (seen) {
		writejson(STATE + '/seen.json', seen);
		fs.writefile(RUN + '/seen.saved', '' + time());
	}
};

export function persist_usage() {
	let u = readjson(RUN + '/usage.json', null);
	if (u) save_usage(u, true);
};

// Byte counters of the live table: { "<set>|<element>": bytes }.
function read_counters() {
	let out = {};
	let j;
	try { j = json(sh('nft -j list table inet netcurfew 2>/dev/null')); } catch (e) { return out; }
	for (let o in j?.nftables ?? []) {
		let s = o.set;
		if (!s || substr(s.name, 0, 4) != 'cnt_') continue;
		for (let e in s.elem ?? []) {
			let el = e?.elem;
			if (type(el) != 'object') continue;
			let v = el.val;
			if (type(v) == 'object' && v.concat) v = join(' . ', v.concat);
			out[s.name + '|' + v] = +(el.counter?.bytes ?? 0);
		}
	}
	return out;
}

// Adds the bytes moved since the last reading to /tmp/netcurfew/acc.json
// { ts, last: { key: bytes }, acc: { mac: [up, down] } }. With reset the next
// reading starts from zero (the table is about to be replaced).
function harvest(reset) {
	let st = readjson(RUN + '/acc.json', null) ?? { ts: 0, last: {}, acc: {} };
	let map = readjson(RUN + '/cntmap.json', {});
	let cur = read_counters();
	for (let k in keys(cur)) {
		let mac = map[k];
		if (!mac) continue;
		let prev = st.last[k] ?? 0;
		let d = cur[k] >= prev ? cur[k] - prev : cur[k];
		if (!d) continue;
		st.acc[mac] ??= [0, 0];
		st.acc[mac][substr(k, 0, 6) == 'cnt_up' ? 0 : 1] += d;
	}
	st.last = reset ? {} : cur;
	writejson(RUN + '/acc.json', st);
	return st;
}

// Called by the daemon about once a minute: turns the collected bytes into
// active minutes for today.
export function account(cfg, ts) {
	ts ??= time();
	if (!cfg.stats) return;
	let st = harvest(false);
	if (ts - (st.ts ?? 0) < 50) return;   // DHCP events trigger extra ticks
	let n = now_parts(ts - 30);            // the minute that just ended
	let hour = int(n.min / 60);
	let u = load_usage();
	let day = (u.days[n.date] ??= { d: {}, g: {} });
	let thr = cfg.activity_kb * 1024;
	let active = {};
	for (let mac in keys(st.acc)) {
		let up = st.acc[mac][0], dn = st.acc[mac][1];
		let r = (day.d[mac] ??= { m: 0, u: 0, n: 0, h: zeros(24) });
		r.u += up;
		r.n += dn;
		if (up + dn >= thr && st.ts) {
			r.m++;
			r.h[hour]++;
			let gid = cfg.devices[mac]?.group;
			if (gid && cfg.groups[gid]) active[gid] = true;
		}
	}
	for (let gid in keys(active)) {
		let r = (day.g[gid] ??= { m: 0, h: zeros(24) });
		r.m++;
		r.h[hour]++;
	}
	let days = sort(keys(u.days));
	while (length(days) > USAGE_DAYS) delete u.days[shift(days)];
	st.acc = {};
	st.ts = ts;
	writejson(RUN + '/acc.json', st);
	let saved = +(trim(fs.readfile(RUN + '/usage.saved') ?? '0'));
	save_usage(u, ts - saved >= SAVE_EVERY);
};

export function context(ts) {
	ts ??= time();
	let u = load_usage();
	return { ts, paused: pause_until(ts), overrides: load_overrides(ts), offload: offload_info(),
		usage: u.days[now_parts(ts).date] ?? { d: {}, g: {} } };
};

// Decides per group and per device: allowed / blocked, why and until when.
//
// Device, first match wins:
//   own "allow" override      allowed  (reason override)
//   own "block" override      blocked  (manual, timed)
//   manual off button         blocked  (manual)
//   no group                  blocked if block_unassigned (unassigned)
//   group "block" override    blocked  (group)
//   group "allow" override    allowed  (group_override)
//   pause                     allowed  (pause)
//   schedule                  blocked  (schedule)
//   daily limit used up       blocked  (limit), for the group or the device
export function evaluate(cfg, live, ctx) {
	ctx ??= context();
	let n = now_parts(ctx.ts);
	let ov = ctx.overrides ?? {};
	let usage = ctx.usage ?? { d: {}, g: {} };
	let midnight = next_midnight(ctx.ts);
	let groups = {};

	for (let gid in cfg.group_order) {
		let gc = cfg.groups[gid];
		let o = ov['g:' + gid];
		let base = cfg.stats ? (n.weekend ? gc.limit_weekend : gc.limit_weekday) : 0;
		let limit = null;
		if (base > 0) {
			let extra = ov['b:' + gid]?.minutes ?? 0;
			limit = { minutes: base + extra, extra, per: gc.limit_per };
			if (gc.limit_per == 'group') {
				limit.used = usage.g?.[gid]?.m ?? 0;
				limit.left = max(0, limit.minutes - limit.used);
			}
		}
		groups[gid] = {
			id: gid, title: gc.title, icon: gc.icon,
			blocked: false, reason: null, until_ts: null, by: [], devices: 0,
			sched: false, sched_until: null, override: o ? { want: o.want, until: o.until } : null,
			limit, limit_hit: limit?.per == 'group' && limit.left == 0,
		};
	}

	for (let s in cfg.schedules) {
		let b = schedule_blocks(s, n, live);
		s.active = !!b;
		if (!b) continue;
		for (let gid in s.groups) {
			let g = groups[gid];
			if (!g) continue;
			g.sched = true;
			push(g.by, s.name);
			if (b.until && (!g.sched_until || b.until > g.sched_until)) g.sched_until = b.until;
		}
	}

	for (let gid in cfg.group_order) {
		let g = groups[gid];
		if (g.override?.want == 'block') {
			g.blocked = true; g.reason = 'manual'; g.until_ts = g.override.until || null;
		} else if (g.override?.want == 'allow') {
			g.reason = 'override'; g.until_ts = g.override.until;
		} else if ((g.sched || g.limit_hit) && ctx.paused) {
			g.reason = 'pause'; g.until_ts = ctx.paused;
		} else if (g.sched) {
			g.blocked = true; g.reason = 'schedule'; g.until_ts = g.sched_until;
		} else if (g.limit_hit) {
			g.blocked = true; g.reason = 'limit'; g.until_ts = midnight;
		}
	}

	let devices = {};
	let macs = {};
	for (let mac in keys(cfg.devices)) macs[mac] = true;
	for (let mac in keys(live.devices)) macs[mac] = true;

	for (let mac in keys(macs)) {
		let d = cfg.devices[mac] ?? { mac, label: '', group: '' };
		let g = groups[d.group];
		let o = ov['d:' + mac];
		if (g) g.devices++;
		let r = { state: 'allowed', reason: null, group: g ? d.group : '', until_ts: null,
			override: o ? { want: o.want, until: o.until } : null, limit: null };
		if (g?.limit) {
			let used = g.limit.per == 'group' ? g.limit.used : (usage.d?.[mac]?.m ?? 0);
			r.limit = { minutes: g.limit.minutes, used, left: max(0, g.limit.minutes - used), per: g.limit.per };
		}
		if (o?.want == 'allow') {
			r.reason = 'override'; r.until_ts = o.until;
		} else if (o?.want == 'block') {
			r.state = 'blocked'; r.reason = 'manual'; r.until_ts = o.until;
		} else if (d.blocked) {
			r.state = 'blocked'; r.reason = 'manual';
		} else if (!g) {
			if (cfg.block_unassigned) { r.state = 'blocked'; r.reason = 'unassigned'; }
		} else if (g.blocked) {
			r.state = 'blocked'; r.reason = g.reason == 'manual' ? 'group' : g.reason; r.until_ts = g.until_ts;
		} else if (g.reason) {
			r.reason = g.reason == 'override' ? 'group_override' : g.reason; r.until_ts = g.until_ts;
		} else if (r.limit?.per == 'device' && r.limit.left == 0) {
			if (ctx.paused) { r.reason = 'pause'; r.until_ts = ctx.paused; }
			else { r.state = 'blocked'; r.reason = 'limit'; r.until_ts = midnight; }
		}
		devices[mac] = r;
	}

	return { now: n, paused: ctx.paused, groups, devices };
};

// ---------------------------------------------------------------- rules

function elems(l) {
	return length(l) ? sprintf(' elements = { %s };', join(', ', l)) : '';
}

// Builds the whole `inet netcurfew` table. Pure: no files, no commands.
//
// Kept as light as possible, because every rule runs for every packet:
//  - no table at all when there is nothing to do (filtering off, statistics off);
//  - only traffic entering from the LAN jumps into the rules (one interface
//    compare for everything else, downloads included);
//  - an allowed device costs one set lookup (`@block`, a miss) plus cheap
//    compares; rules for repeaters, IPv6 and new devices exist only when needed;
//  - new, still unknown devices are caught on their first packet (`ct state
//    new`), so established traffic is never checked against the known list;
//  - byte counters only when statistics / daily limits are switched on.
// The hook runs after conntrack and before the mangle/tproxy hooks of
// transparent proxies (priority mangle - 10).
export function build_nft(cfg, ev, live, ifaces) {
	let relay = {};
	for (let mac in keys(live.devices))
		if (live.devices[mac].relay) relay[mac] = true;

	let active = cfg.enabled && length(ifaces);
	let block = {}, block4 = {}, known = {}, known4 = {}, blocked = {};
	let relay_blocked = false;
	// A dual-band repeater forwards a client with either of its relay MACs and may
	// switch between them at any moment (backhaul band change). Pair the IP with
	// every relay MAC, otherwise the client loses new connections (known4) or
	// escapes its block (block4) until the next scan.
	// An offline device keeps its last IP for rule building, but DHCP may have
	// given that IP to someone else meanwhile: the current holder (online, else
	// holding the lease) owns the IP . relay pairs, a stale record never does.
	let holder = {};
	for (let pass in [ 'lease', 'online' ])
		for (let mac in keys(live.devices)) {
			let d = live.devices[mac];
			if (d.ip && !d.relay && d[pass]) holder[d.ip] = mac;
		}
	let pairs = (l, mac) => {
		if (!l.via || !l.ip) return [];
		if (holder[l.ip] && holder[l.ip] != mac) return [];
		let vias = { [l.via]: true };
		for (let r in keys(relay)) vias[r] = true;
		return map(keys(vias), v => l.ip + ' . ' + v);
	};
	if (active) {
		for (let mac in keys(relay)) known[mac] = true;
		for (let mac in keys(ev.devices)) {
			let l = live.devices[mac] ?? {};
			if (!relay[mac]) known[mac] = true;
			for (let k in pairs(l, mac)) known4[k] = true;
			if (ev.devices[mac].state != 'blocked') continue;
			blocked[mac] = true;
			if (!relay[mac]) block[mac] = true;
			for (let k in pairs(l, mac)) block4[k] = true;
			if (l.via) relay_blocked = true;
		}
	}

	// traffic counters for statistics and daily limits (opt-in)
	let stats = cfg.enabled && cfg.stats && length(ifaces);
	let up = {}, up4 = {}, dn4 = {}, dn6 = {}, cntmap = {};
	let by_addr = (set, key, mac, online) => {
		let k = set + '|' + key;
		if (cntmap[k] && !online) return false;   // an IP reused by an online device wins
		cntmap[k] = mac;
		return true;
	};
	if (stats) {
		for (let mac in sort(keys(ev.devices))) {
			let l = live.devices[mac];
			if (!l || relay[mac]) continue;
			if (l.via) {
				if (l.ip && by_addr('cnt_up4', l.ip + ' . ' + l.via, mac, l.online)) up4[l.ip + ' . ' + l.via] = true;
			} else {
				up[mac] = true;
				cntmap['cnt_up|' + mac] = mac;
			}
			if (l.ip && by_addr('cnt_dn4', l.ip, mac, l.online)) dn4[l.ip] = true;
			for (let a in l.ip6 ?? [])
				if (by_addr('cnt_dn6', a, mac, l.online)) dn6[a] = true;
		}
	}

	let lan = '';
	if (length(block)) lan += '\t\tether saddr @block fib daddr type unicast counter drop\n';
	if (length(block4)) lan += '\t\tip saddr . ether saddr @block4 fib daddr type unicast counter drop\n';
	if (relay_blocked) lan += '\t\tmeta nfproto ipv6 ether saddr @relay fib daddr type unicast counter drop\n';
	if (active && cfg.block_unassigned) {
		lan += '\t\tct state new ether saddr != @known fib daddr type unicast counter drop\n';
		if (length(relay))
			lan += '\t\tct state new ether saddr @relay ip saddr . ether saddr != @known4 fib daddr type unicast counter drop\n';
	}
	if (stats && length(up)) lan += '\t\tether saddr @cnt_up\n';
	if (stats && length(up4)) lan += '\t\tip saddr . ether saddr @cnt_up4\n';
	let down = '';
	if (stats && length(dn4)) down += '\t\tip daddr @cnt_dn4\n';
	if (stats && length(dn6)) down += '\t\tip6 daddr @cnt_dn6\n';

	if (!length(lan) && !length(down))
		return { text: '', blocked, cntmap };

	let iif = length(ifaces) == 1 ? '"' + ifaces[0] + '"' : '{ ' + join(', ', map(ifaces, i => '"' + i + '"')) + ' }';
	let set = (name, type, l, extra) => length(l) ? `\tset ${name} { type ${type};${extra ?? ''}${elems(sort(l))} }\n` : '';
	let text = 'table inet netcurfew\ndelete table inet netcurfew\n' +
		'table inet netcurfew {\n' +
		set('block', 'ether_addr', keys(block)) +
		set('block4', 'ipv4_addr . ether_addr', keys(block4)) +
		(relay_blocked || (active && cfg.block_unassigned && length(relay)) ? set('relay', 'ether_addr', keys(relay)) : '') +
		(active && cfg.block_unassigned ? '\tset known { type ether_addr;' + elems(sort(keys(known))) + ' }\n' : '') +
		(active && cfg.block_unassigned && length(relay) ? '\tset known4 { type ipv4_addr . ether_addr;' + elems(sort(keys(known4))) + ' }\n' : '') +
		(stats ? set('cnt_up', 'ether_addr', keys(up), ' counter;') + set('cnt_up4', 'ipv4_addr . ether_addr', keys(up4), ' counter;') +
			set('cnt_dn4', 'ipv4_addr', keys(dn4), ' counter;') + set('cnt_dn6', 'ipv6_addr', keys(dn6), ' counter;') : '') +
		(length(lan) ? '\tchain prerouting {\n\t\ttype filter hook prerouting priority mangle - 10; policy accept;\n' +
			`\t\tiifname ${iif} jump lan\n\t}\n` +
			'\tchain lan {\n' + lan + '\t}\n' : '') +
		(length(down) ? '\tchain postrouting {\n\t\ttype filter hook postrouting priority 300; policy accept;\n' +
			`\t\toifname ${iif} jump lan_down\n\t}\n` +
			'\tchain lan_down {\n' + down + '\t}\n' : '') +
		'}\n';

	return { text, blocked: active ? blocked : {}, cntmap };
};

// Applies the rules. Cheap when nothing changed: the new text is compared with
// the last applied one and `nft` runs only on a difference. With `verify` the
// presence of the table is checked too (someone may have flushed the ruleset).
export function sync(cfg, ctx, verify) {
	ensure_dirs();
	ctx ??= context();
	let live = readjson(RUN + '/live.json', { ts: 0, ifaces: [], devices: {} });
	let ev = evaluate(cfg, live, ctx);
	let ifaces = length(live.ifaces) ? live.ifaces : resolve_ifaces(cfg.interfaces);
	let b = build_nft(cfg, ev, live, ifaces);

	let prev = fs.readfile(RUN + '/rules.nft') ?? '';
	let counting = index(prev, ' counter;') >= 0;
	let ok = true;
	if (b.text == '') {
		if (prev != '' || verify) {
			if (counting) harvest(true);
			system('nft delete table inet netcurfew >/dev/null 2>&1');
			fs.unlink(RUN + '/rules.nft');
			fs.unlink(RUN + '/cntmap.json');
		}
	} else if (prev != b.text || (verify && system('nft list table inet netcurfew >/dev/null 2>&1') != 0)) {
		if (counting) harvest(true);   // keep the bytes counted by the table being replaced
		fs.writefile(RUN + '/rules.nft.new', b.text);
		if (system(`nft -f ${RUN}/rules.nft.new 2>${RUN}/nft.err`) == 0) {
			fs.rename(RUN + '/rules.nft.new', RUN + '/rules.nft');
			writejson(RUN + '/cntmap.json', b.cntmap);
		} else {
			ok = false;
			fs.unlink(RUN + '/rules.nft');
			system(`logger -t netcurfew "nft apply failed: $(head -c 300 ${RUN}/nft.err)"`);
		}
	}

	// Devices that just lost access may have offloaded connections: send them
	// back through the rules.
	let was = readjson(RUN + '/blocked.json', {});
	let fresh = filter(keys(b.blocked), m => !was[m]);
	if (ok && length(fresh) && ctx.offload?.sw)
		flush_offload(join(', ', slice(fresh, 0, 5)) + (length(fresh) > 5 ? ', ...' : ''));
	if (length(fresh) || length(keys(was)) != length(keys(b.blocked)))
		writejson(RUN + '/blocked.json', b.blocked);

	return { ok, ev, live, ctx };
};

// How often the daemon looks for devices, in seconds.
export function scan_every(cfg) {
	if (cfg.stats) return 60;
	for (let s in cfg.schedules)
		if (s.enabled && s.presence_device) return 60;
	return 600;
};

// Decisions for the status page without touching the rules.
export function peek(cfg, ctx) {
	ctx ??= context();
	let live = readjson(RUN + '/live.json', { ts: 0, ifaces: [], devices: {} });
	return { ok: true, ev: evaluate(cfg, live, ctx), live, ctx };
};

export function remove_rules() {
	if (index(fs.readfile(RUN + '/rules.nft') ?? '', ' counter;') >= 0) harvest(true);
	persist_usage();
	persist_seen();
	system('nft delete table inet netcurfew >/dev/null 2>&1');
	fs.unlink(RUN + '/rules.nft');
	fs.unlink(RUN + '/blocked.json');
};

function dropped() {
	let n = 0;
	if (!fs.access(RUN + '/rules.nft')) return 0;
	for (let m in match(sh('nft list chain inet netcurfew lan 2>/dev/null'), /packets ([0-9]+)/g) ?? [])
		n += +m[1];
	return n;
}

// ---------------------------------------------------------------- status

function group_out(g, enabled) {
	return {
		id: g.id, title: g.title, icon: g.icon, devices: g.devices,
		blocked: enabled && g.blocked, reason: g.reason, until_ts: g.until_ts, by: g.by,
		scheduled: g.sched, schedule_until: g.sched_until, override: g.override, limit: g.limit,
	};
}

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
		let g = ev.groups[e.group];
		push(devices, {
			mac, label: d.label ?? '', group: e.group ?? '',
			hostname: l.hostname ?? '', ip: l.ip ?? '', vendor: l.vendor ?? '', random: !!l.random,
			online: !!l.online, ssid: l.wifi?.ssid ?? '', band: l.wifi?.band ?? '', signal: l.wifi?.signal,
			via: l.via ?? '', relay: !!l.relay,
			first: l.first ?? d.added ?? 0, last: l.last ?? 0,
			blocked: cfg.enabled && e.state == 'blocked', reason: cfg.enabled ? e.reason : null,
			manual: !!d.blocked, override: e.override, until_ts: e.until_ts, limit: e.limit,
			today: r.ctx.usage?.d?.[mac] ? { minutes: r.ctx.usage.d[mac].m, up: r.ctx.usage.d[mac].u, down: r.ctx.usage.d[mac].n } : null,
			schedules: (g && g.sched) ? g.by : [],
		});
	}

	return {
		version: VERSION, now: r.ctx.ts, enabled: cfg.enabled, block_unassigned: cfg.block_unassigned,
		paused_until: ev.paused, scanned: live.ts, dropped: dropped(), ok: r.ok,
		offload: r.ctx.offload, stats: cfg.stats, activity_kb: cfg.activity_kb,
		groups: map(cfg.group_order, gid => group_out(ev.groups[gid], cfg.enabled)),
		schedules: map(cfg.schedules, s => ({ id: s.id, name: s.name, enabled: s.enabled, active: s.active })),
		devices, oui: oui_info(),
	};
};

// Usage for the last `days` days (today included), with names for the views.
export function stats(days) {
	days = clamp(days, 1, USAGE_DAYS, 7);
	let cfg = load_config();
	let u = load_usage();
	let live = readjson(RUN + '/live.json', { ts: 0, devices: {} });
	let ts = time();
	let out = {}, list = [];
	for (let i = days - 1; i >= 0; i--) {
		let d = now_parts(at_day(ts, -i, 12 * 60)).date;
		push(list, d);
		out[d] = u.days[d] ?? { d: {}, g: {} };
	}
	let macs = {};
	for (let d in list) for (let mac in keys(out[d].d)) macs[mac] = true;
	let devices = map(sort(keys(macs)), mac => ({
		mac, label: cfg.devices[mac]?.label ?? '', group: cfg.devices[mac]?.group ?? '',
		hostname: live.devices[mac]?.hostname ?? '',
	}));
	let n = now_parts(ts);
	let groups = map(cfg.group_order, gid => {
		let g = cfg.groups[gid];
		return { id: gid, title: g.title, icon: g.icon, limit_per: g.limit_per,
			limit_weekday: g.limit_weekday, limit_weekend: g.limit_weekend };
	});
	return { version: VERSION, now: ts, today: n.date, enabled: cfg.stats, activity_kb: cfg.activity_kb,
		days: list, usage: out, devices, groups };
};

// ---------------------------------------------------------------- edits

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
		// the on/off button replaces any temporary decision for the device
		drop_override('d:' + mac);
		system(['logger', '-t', 'netcurfew', `${fields.blocked ? 'blocked' : 'unblocked'} ${mac} manually`]);
	}
	c.commit('netcurfew_devices');
	return { ok: true };
};

export function del_device(mac) {
	mac = normmac(mac);
	if (!mac) return { error: 'invalid MAC address' };
	let cfg = load_config();
	drop_override('d:' + mac);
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

const MAX_MINUTES = 10080;  // a week

// Temporary decision for a group or a device.
//   action allow  minutes > 0: for that long; -1: until the current schedule window ends
//   action block  minutes > 0: for that long; 0: until cleared
//   action clear  back to the schedule (also undoes the manual off button)
//   action bonus  (group) minutes > 0 added to today's limit
export function set_override(target, id, action, minutes) {
	let cfg = load_config();
	let ts = time();
	let key;
	if (target == 'group') {
		if (!cfg.groups[id]) return { error: 'unknown group' };
		key = 'g:' + id;
	} else if (target == 'device') {
		id = normmac(id);
		if (!id) return { error: 'invalid MAC address' };
		key = 'd:' + id;
	} else {
		return { error: 'target must be group or device' };
	}
	minutes = +(minutes ?? 0);
	if (minutes != minutes || minutes != int(minutes) || minutes < -1 || minutes > MAX_MINUTES)
		return { error: 'minutes must be -1..' + MAX_MINUTES };

	let ov = load_overrides(ts);
	let what;
	if (action == 'clear') {
		delete ov[key];
		if (target == 'device' && cfg.devices[id]?.blocked)
			set_device(id, { blocked: false });
		what = 'back to schedule';
	} else if (action == 'allow') {
		let until;
		if (minutes > 0) {
			until = ts + minutes * 60;
		} else if (minutes == -1) {
			let live = readjson(RUN + '/live.json', { ts: 0, ifaces: [], devices: {} });
			let ev = evaluate(cfg, live, { ts, paused: 0, overrides: {}, offload: {} });
			let t = target == 'group' ? ev.groups[id] : ev.devices[id];
			if (!t || t.reason != 'schedule' || !t.until_ts)
				return { error: 'not restricted by a schedule now' };
			until = t.until_ts;
		} else {
			return { error: 'allow needs a duration' };
		}
		ov[key] = { want: 'allow', until, set: ts };
		what = 'internet allowed until ' + strtime(until);
	} else if (action == 'bonus') {
		if (target != 'group') return { error: 'extra time is given to a group' };
		if (minutes <= 0 || minutes > 1440) return { error: 'minutes must be 1..1440' };
		let today = now_parts(ts).date;
		let b = ov['b:' + id];
		ov['b:' + id] = { date: today, minutes: (b?.date == today ? b.minutes : 0) + minutes };
		what = `+${minutes} min to today's limit`;
		key = 'g:' + id;
	} else if (action == 'block') {
		if (minutes == -1) return { error: 'block needs a duration or 0' };
		if (target == 'device' && minutes == 0) {
			delete ov[key];
			save_overrides(ov);
			return set_device(id, { blocked: true });
		}
		ov[key] = { want: 'block', until: minutes > 0 ? ts + minutes * 60 : 0, set: ts };
		what = minutes > 0 ? 'no internet until ' + strtime(ts + minutes * 60) : 'no internet until turned back on';
	} else {
		return { error: 'action must be allow, block or clear' };
	}
	save_overrides(ov);
	system(['logger', '-t', 'netcurfew', `${target_name(cfg, key)}: ${what}`]);
	return { ok: true };
};
