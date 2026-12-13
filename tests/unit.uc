// SPDX-License-Identifier: Apache-2.0
// Unit tests for the NetCurfew core: schedule windows, decisions and the
// generated nftables ruleset. Pure functions only, no router state touched.
//   ucode tests/unit.uc [dir]   — with dir, the generated rulesets are also
//                                 written there for `nft -c -f` (see run.sh)
'use strict';

import * as fs from 'fs';
import * as core from 'netcurfew.core';

let total = 0, fails = 0;
let outdir = ARGV[0];

function eq(name, got, want) {
	total++;
	let g = sprintf('%J', got), w = sprintf('%J', want);
	if (g != w) {
		fails++;
		warn(`FAIL ${name}\n  got:  ${g}\n  want: ${w}\n`);
	}
}

function ok(name, cond) { eq(name, !!cond, true); }

// Local time; 2026-12-14 is a Monday.
function T(mday, hour, min) {
	return timelocal({ year: 2026, mon: 12, mday, hour, min: min ?? 0, sec: 0 });
}
const MON = 14, TUE = 15, FRI = 18, SAT = 19, SUN = 20;

function sched(o) {
	return {
		id: o.id ?? 's1', name: o.name ?? 'S', enabled: o.enabled ?? true, groups: o.groups ?? ['kids'],
		action: o.action ?? 'block', days: o.days ?? [], start: o.start ?? '22:00', end: o.end ?? '07:00',
		date_from: o.date_from ?? '', date_to: o.date_to ?? '',
		presence_device: o.presence_device ?? '', presence_state: o.presence_state ?? 'home',
	};
}

function win(s, ts) { return core.in_window(sched(s), core.now_parts(ts)); }

// ---------------------------------------------------------------- windows

eq('weekday name', core.now_parts(T(MON, 12)).today, 'mon');
eq('sunday name', core.now_parts(T(SUN, 12)).today, 'sun');
ok('weekend sat', core.now_parts(T(SAT, 12)).weekend);
ok('not weekend fri', !core.now_parts(T(FRI, 12)).weekend);

ok('overnight: inside late', win({}, T(MON, 23)));
ok('overnight: inside early', win({}, T(MON, 6, 59)));
ok('overnight: end is exclusive', !win({}, T(MON, 7)));
ok('overnight: start is inclusive', win({}, T(MON, 22)));
ok('overnight: before start', !win({}, T(MON, 21, 59)));

ok('days: friday night', win({ days: ['fri'] }, T(FRI, 22, 30)));
ok('days: spills into saturday', win({ days: ['fri'] }, T(SAT, 6)));
ok('days: thursday night not listed', !win({ days: ['fri'] }, T(FRI, 6)));

ok('whole day on listed day', win({ start: '00:00', end: '00:00', days: ['sat', 'sun'] }, T(SAT, 12)));
ok('whole day not on other days', !win({ start: '00:00', end: '00:00', days: ['sat', 'sun'] }, T(MON, 12)));

ok('daytime window inside', win({ start: '15:00', end: '18:00', days: ['mon', 'tue', 'wed', 'thu', 'fri'] }, T(MON, 15)));
ok('daytime window end', !win({ start: '15:00', end: '18:00' }, T(MON, 18)));
ok('daytime window weekend', !win({ start: '15:00', end: '18:00', days: ['mon', 'tue', 'wed', 'thu', 'fri'] }, T(SAT, 16)));
ok('bad time never matches', !win({ start: '25:00', end: '07:00' }, T(MON, 23)));

// ---------------------------------------------------------------- schedules

let live0 = { ts: 0, devices: {} };
function blocks(s, ts, live) { return core.schedule_blocks(sched(s), core.now_parts(ts), live ?? live0); }

eq('block: until next morning', blocks({}, T(MON, 23)), { until: T(TUE, 7) });
eq('block: after midnight until same morning', blocks({}, T(TUE, 1)), { until: T(TUE, 7) });
eq('block: outside', blocks({}, T(MON, 12)), null);
eq('allow: outside blocks until start', blocks({ action: 'allow', start: '08:00', end: '21:00' }, T(MON, 21, 30)), { until: T(TUE, 8) });
eq('allow: inside does not block', blocks({ action: 'allow', start: '08:00', end: '21:00' }, T(MON, 12)), null);
eq('whole day block until midnight', blocks({ start: '00:00', end: '00:00' }, T(MON, 12)), { until: T(TUE, 0) });
eq('disabled', blocks({ enabled: false }, T(MON, 23)), null);
eq('date_from in the future', blocks({ date_from: '2027-01-01' }, T(MON, 23)), null);
eq('date_to in the past', blocks({ date_to: '2026-12-01' }, T(MON, 23)), null);
eq('inside date range', blocks({ date_from: '2026-12-14', date_to: '2026-12-14' }, T(MON, 23)), { until: T(TUE, 7) });

const PARENT = '02:00:00:00:00:99';
let home = { ts: T(MON, 23) - 60, devices: { [PARENT]: { online: true } } };
let stale = { ts: T(MON, 23) - 400, devices: { [PARENT]: { online: true } } };
ok('presence home: parent online', blocks({ presence_device: PARENT, presence_state: 'home' }, T(MON, 23), home));
eq('presence away: parent online', blocks({ presence_device: PARENT, presence_state: 'away' }, T(MON, 23), home), null);
ok('presence away: stale scan counts as away', blocks({ presence_device: PARENT, presence_state: 'away' }, T(MON, 23), stale));

eq('next_at later today', core.next_at(T(MON, 10), '22:00'), T(MON, 22));
eq('next_at tomorrow', core.next_at(T(MON, 22), '22:00'), T(TUE, 22));
eq('next_at across month end', core.next_at(timelocal({ year: 2026, mon: 12, mday: 31, hour: 23, min: 0, sec: 0 }), '07:00'),
	timelocal({ year: 2027, mon: 1, mday: 1, hour: 7, min: 0, sec: 0 }));

// ---------------------------------------------------------------- decisions

const KID = '3c:7c:3f:1a:22:51', KID2 = 'e8:6e:3a:5b:10:c4', ADULT = 'a4:83:e7:41:0b:9f', NEW = '5e:c1:08:94:aa:27';
const RELAY = '98:25:4a:6c:e0:31', BEHIND = '7a:2e:91:c0:4d:13';

function config(o) {
	o ??= {};
	return {
		enabled: o.enabled ?? true, block_unassigned: o.block_unassigned ?? true, interfaces: ['lan'],
		groups: { kids: { id: 'kids', title: 'Kids', icon: '' }, adults: { id: 'adults', title: 'Adults', icon: '' } },
		group_order: ['kids', 'adults'],
		schedules: o.schedules ?? [ sched({ name: 'Bedtime' }) ],
		devices: {
			[KID]: { mac: KID, label: 'Son', group: 'kids', blocked: false },
			[KID2]: { mac: KID2, label: 'Console', group: 'kids', blocked: true },
			[ADULT]: { mac: ADULT, label: 'Dad', group: 'adults', blocked: false },
			[BEHIND]: { mac: BEHIND, label: 'Tablet', group: 'kids', blocked: false },
		},
	};
}

let live = { ts: T(MON, 23), devices: {
	[NEW]: { mac: NEW, ip: '192.168.1.188', online: true },
	[KID]: { mac: KID, ip: '192.168.1.143', online: true },
	[ADULT]: { mac: ADULT, ip: '192.168.1.121', online: true },
	[RELAY]: { mac: RELAY, ip: '', online: true, relay: true },
	[BEHIND]: { mac: BEHIND, ip: '192.168.1.161', online: true, via: RELAY },
} };

function ev(o, ctx) {
	let cfg = config(o);
	return core.evaluate(cfg, live, { ts: T(MON, 23), paused: 0, overrides: {}, offload: {}, ...(ctx ?? {}) });
}
function dev(e, mac) { let d = e.devices[mac]; return [d.state, d.reason, d.until_ts]; }

let e = ev();
eq('schedule blocks kid', dev(e, KID), ['blocked', 'schedule', T(TUE, 7)]);
eq('manual off wins', dev(e, KID2), ['blocked', 'manual', null]);
eq('adult free', dev(e, ADULT), ['allowed', null, null]);
eq('unassigned blocked', dev(e, NEW), ['blocked', 'unassigned', null]);
eq('relay itself is unassigned too', dev(e, RELAY), ['blocked', 'unassigned', null]);
eq('group state', [e.groups.kids.blocked, e.groups.kids.reason, e.groups.kids.until_ts, e.groups.kids.by], [true, 'schedule', T(TUE, 7), ['Bedtime']]);
eq('group device count', e.groups.kids.devices, 3);

e = ev(null, { paused: T(MON, 23, 30) });
eq('pause lifts schedule', dev(e, KID), ['allowed', 'pause', T(MON, 23, 30)]);
eq('pause keeps manual', dev(e, KID2), ['blocked', 'manual', null]);
eq('pause keeps unassigned', dev(e, NEW), ['blocked', 'unassigned', null]);

e = ev(null, { overrides: { 'g:kids': { want: 'allow', until: T(MON, 23, 45) } } });
eq('group allow', dev(e, KID), ['allowed', 'group_override', T(MON, 23, 45)]);
eq('group allow keeps manual', dev(e, KID2), ['blocked', 'manual', null]);
eq('group allow state', [e.groups.kids.blocked, e.groups.kids.reason], [false, 'override']);

e = ev(null, { overrides: { 'g:adults': { want: 'block', until: 0 } } });
eq('group block until cleared', dev(e, ADULT), ['blocked', 'group', null]);
e = ev(null, { overrides: { 'g:adults': { want: 'block', until: T(TUE, 0) } }, paused: T(TUE, 1) });
eq('pause does not lift group block', dev(e, ADULT), ['blocked', 'group', T(TUE, 0)]);

e = ev(null, { overrides: { ['d:' + KID2]: { want: 'allow', until: T(MON, 23, 30) } } });
eq('device allow beats manual off', dev(e, KID2), ['allowed', 'override', T(MON, 23, 30)]);
e = ev(null, { overrides: { ['d:' + NEW]: { want: 'allow', until: T(MON, 23, 30) } } });
eq('device allow for unassigned', dev(e, NEW), ['allowed', 'override', T(MON, 23, 30)]);
e = ev(null, { overrides: { ['d:' + ADULT]: { want: 'block', until: T(MON, 23, 30) } } });
eq('device timed block', dev(e, ADULT), ['blocked', 'manual', T(MON, 23, 30)]);
e = ev(null, { overrides: { ['d:' + KID]: { want: 'block', until: T(MON, 23, 30) }, 'g:kids': { want: 'allow', until: T(TUE, 1) } } });
eq('device block beats group allow', dev(e, KID), ['blocked', 'manual', T(MON, 23, 30)]);

e = ev({ block_unassigned: false });
eq('unassigned allowed when not restricted', dev(e, NEW), ['allowed', null, null]);

e = ev({ schedules: [ sched({ name: 'A', start: '21:00', end: '23:30' }), sched({ id: 's2', name: 'B', start: '22:00', end: '07:00' }) ] });
eq('overlapping schedules: latest end', dev(e, KID), ['blocked', 'schedule', T(TUE, 7)]);
eq('overlapping schedules: both named', e.groups.kids.by, ['A', 'B']);

e = core.evaluate(config(), live, { ts: T(MON, 12), paused: 0, overrides: {}, offload: {} });
eq('daytime: kid free', dev(e, KID), ['allowed', null, null]);

// ---------------------------------------------------------------- rules

function rules(o, ctx, ifaces) {
	let cfg = config(o);
	let x = core.evaluate(cfg, live, { ts: T(MON, 23), paused: 0, overrides: {}, offload: {}, ...(ctx ?? {}) });
	return core.build_nft(cfg, x, live, ifaces ?? ['br-lan']);
}

function save(name, r) {
	if (outdir) fs.writefile(outdir + '/' + name + '.nft', r.text);
}

let r = rules();
save('whitelist', r);
ok('whitelist: hook', index(r.text, 'iifname { "br-lan" } fib daddr type unicast jump check') >= 0);
ok('whitelist: verdicts', index(r.text, 'ether saddr @allowmac return\n\t\tip saddr . ether saddr @allow4 return\n\t\tcounter drop') >= 0);
ok('whitelist: adult allowed by MAC', match(r.text, /set allowmac \{[^}]*a4:83:e7:41:0b:9f/));
ok('whitelist: kid not allowed', !match(r.text, /set allowmac \{[^}]*3c:7c:3f:1a:22:51/));
ok('relay MAC never allowed alone', !match(r.text, /set allowmac \{[^}]*98:25:4a:6c:e0:31/));
eq('blocked map', sort(keys(r.blocked)), sort([KID, KID2, NEW, RELAY, BEHIND]));

r = rules(null, { overrides: { 'g:kids': { want: 'allow', until: T(TUE, 1) } } });
save('relay-allowed', r);
ok('device behind relay allowed by IP . relay MAC', index(r.text, '192.168.1.161 . 98:25:4a:6c:e0:31') >= 0);
ok('device behind relay also by own MAC (direct connection)', match(r.text, /set allowmac \{[^}]*7a:2e:91:c0:4d:13/));

r = rules({ block_unassigned: false });
save('blacklist', r);
ok('blacklist: verdicts', index(r.text, 'ether saddr @blockmac counter drop\n\t\tip saddr . ether saddr @block4 counter drop') >= 0);
ok('blacklist: IPv6 behind blocked relay dropped', index(r.text, 'meta nfproto ipv6 ether saddr @relay counter drop') >= 0);
ok('blacklist: unassigned not blocked', !match(r.text, /set blockmac \{[^}]*5e:c1:08:94:aa:27/));

r = rules({ enabled: false });
save('disabled', r);
ok('disabled: no hook', index(r.text, 'jump check') < 0);
eq('disabled: nothing blocked', r.blocked, {});

r = rules(null, null, ['br-lan', 'br-guest']);
save('two-networks', r);
ok('two networks', index(r.text, 'iifname { "br-lan", "br-guest" }') >= 0);

r = rules({ schedules: [] }, null, []);
save('no-interfaces', r);
ok('no interfaces: no hook', index(r.text, 'jump check') < 0);

printf('%d tests, %d failed\n', total, fails);
exit(fails ? 1 : 0);
