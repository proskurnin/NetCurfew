'use strict';
'require view';
'require rpc';
'require ui';
'require poll';
'require netcurfew.common as nc';

// NB: LuCI's E() sets innerHTML when given a single string child, so every
// piece of device-provided text (hostnames, labels, vendors) is passed as an
// array, which E() turns into text nodes.

const callStatus = rpc.declare({ object: 'luci.netcurfew', method: 'status', expect: { '': {} } });
const callRefresh = rpc.declare({ object: 'luci.netcurfew', method: 'refresh', expect: { '': {} } });
const callSetDevice = rpc.declare({ object: 'luci.netcurfew', method: 'set_device', params: ['mac', 'label', 'group', 'blocked'], expect: { '': {} } });
const callDelDevice = rpc.declare({ object: 'luci.netcurfew', method: 'del_device', params: ['mac'], expect: { '': {} } });
const callPause = rpc.declare({ object: 'luci.netcurfew', method: 'pause', params: ['minutes'], expect: { '': {} } });
const callOverride = rpc.declare({ object: 'luci.netcurfew', method: 'override', params: ['target', 'id', 'action', 'minutes'], expect: { '': {} } });
const callOffloadDisable = rpc.declare({ object: 'luci.netcurfew', method: 'offload_disable', expect: { '': {} } });

const MAC_RE = /^[0-9a-f]{2}([:-][0-9a-f]{2}){5}$/i;

let st = {};
let clockSkew = 0;
let sortKey = 'state', sortDir = 1;
let filt = { q: '', group: '*', state: '*' };
let countdownTimer = null;

function T(s) { return [ String(s ?? '') ]; }

function nowSrv() { return Date.now() / 1000 + clockSkew; }

function fmtTime(ts) { return nc.stamp(ts); }

function fmtLeft(sec) {
	sec = Math.max(0, Math.round(sec));
	const h = Math.floor(sec / 3600), m = Math.floor(sec % 3600 / 60), s = sec % 60;
	return (h ? h + ':' + String(m).padStart(2, '0') : String(m)) + ':' + String(s).padStart(2, '0');
}

function groupOf(id) { return (st.groups || []).find(g => g.id == id); }

function groupTitle(id) {
	const g = groupOf(id);
	return g ? g.title : (id || '');
}

function groupName(g) { return nc.groupName(g); }

function connection(d) {
	if (d.relay) return _('Repeater uplink');
	if (d.ssid) return _('Wi-Fi %s (%s GHz%s)').format(d.ssid, d.band || '?', d.signal != null ? ', ' + d.signal + ' dBm' : '');
	if (d.via) return _('Behind a repeater');
	return d.online ? _('Wired') : '—';
}

function stateRank(d) { return d.blocked ? 0 : (d.online ? 1 : 2); }

function ipNum(ip) {
	const p = (ip || '').split('.');
	return p.length == 4 ? ((+p[0] << 24) >>> 0) + (+p[1] << 16) + (+p[2] << 8) + +p[3] : 0;
}

// Sort keys. The table shows them in merged columns (see LAYOUT), each
// sub-title in a header is clickable on its own.
const COLUMNS = [
	{ key: 'state', title: _('Status'), val: d => d.manual || d.reason == 'manual' ? -1 : stateRank(d) },
	{ key: 'label', title: _('Owner / label'), val: d => (d.label || '').toLowerCase() || '￿' },
	{ key: 'group', title: _('Group'), val: d => d.group ? groupTitle(d.group).toLowerCase() : '' },
	{ key: 'hostname', title: _('Device name'), val: d => (d.hostname || '').toLowerCase() || '￿' },
	{ key: 'mac', title: _('MAC address'), val: d => d.mac },
	{ key: 'vendor', title: _('Vendor'), val: d => (d.random ? '￾' : (d.vendor || '￿')).toLowerCase() },
	{ key: 'ip', title: _('IP address'), val: d => ipNum(d.ip) || 0xffffffff },
	{ key: 'conn', title: _('Connection'), val: d => connection(d) },
	{ key: 'first', title: _('First seen'), val: d => d.first || 0 },
	{ key: 'last', title: _('Last seen'), val: d => d.online ? 4e9 : (d.last || 0) },
];

const LAYOUT = [
	[ 'state' ],
	[ 'label', 'hostname' ],
	[ 'group' ],
	[ 'mac', 'vendor' ],
	[ 'ip', 'conn' ],
	[ 'last', 'first' ],
];

// ------------------------------------------------------------------ banner

function untilText(ts) { return nc.until(ts, nowSrv()); }

function dur(min) { return nc.dur(min); }

function statusText(d) {
	const u = d.until_ts ? untilText(d.until_ts) : '';
	if (d.blocked) {
		switch (d.reason) {
		case 'manual': return u ? _('No internet until %s: turned off by hand').format(u) : _('No internet: turned off manually');
		case 'group': return u ? _('No internet until %s: the whole group is turned off').format(u) : _('No internet: the whole group is turned off');
		case 'unassigned': return _('No internet: not assigned to a group');
		case 'limit': return _('No internet until %s: the daily limit is used up').format(u);
		}
		const by = (d.schedules || []).join(', ');
		return u ? _('No internet until %s (%s)').format(u, by) : _('No internet (%s)').format(by);
	}
	const on = d.online ? _('Online') : _('Offline');
	if (d.reason == 'override') return on + '. ' + _('Internet given by hand until %s').format(u);
	if (d.reason == 'group_override') return on + '. ' + _('The group has internet until %s').format(u);
	if (d.reason == 'pause') return on + '. ' + _('Schedules are paused until %s').format(u);
	if (d.limit) return on + '. ' + _('Used today %s of %s.').format(dur(d.limit.used), dur(d.limit.minutes));
	return on;
}

function offloadWarning() {
	const off = st.offload || {};
	if (!st.enabled || !off.sw) return '';
	return E('div', { class: 'alert-message warning', style: 'margin:8px 0 4px' }, [
		E('strong', {}, T(off.hw ? _('Hardware flow offloading is on.') : _('Software flow offloading is on.'))), ' ',
		_('Accelerated connections bypass the firewall, NetCurfew included. Each time a device loses access NetCurfew reloads the firewall so its open connections are cut too. For exact results turn offloading off; on most home connections the difference in speed is not noticeable.'),
		' ' + _('Statistics and daily limits miss accelerated traffic too.'),
		' ',
		E('button', { class: 'cbi-button cbi-button-action', style: 'margin-left:6px', click: ev => {
			if (!confirm(_('Turn off flow offloading in the firewall settings? The firewall is reloaded, open connections stay.')))
				return;
			ev.currentTarget.disabled = true;
			callOffloadDisable().then(r => update(r, true));
		} }, T(_('Turn offloading off')))
	]);
}

function renderBanner() {
	const box = document.getElementById('netcurfew-banner');
	if (!box) return;

	const lines = [];
	let color = '#2a2';
	const unassigned = (st.devices || []).filter(d => !d.group && !d.relay);

	if (!st.enabled) {
		color = '#888';
		lines.push(E('p', { style: 'font-weight:bold' }, T(_('NetCurfew is disabled: internet is not restricted.'))));
		lines.push(E('p', {}, [ _('Assign devices to groups below, then turn NetCurfew on in the settings.'), ' ',
			E('a', { href: L.url('admin/services/netcurfew/settings') }, T(_('Open settings'))) ]));
	} else {
		const blocked = (st.groups || []).filter(g => g.blocked);
		if (st.paused_until) {
			color = '#c80';
			lines.push(E('p', { style: 'font-weight:bold' }, [
				_('Schedules are paused, internet is open. Time left:'), ' ',
				E('span', { id: 'netcurfew-countdown' }, T(fmtLeft(st.paused_until - nowSrv())))
			]));
		} else if (blocked.length) {
			color = '#36c';
			lines.push(E('p', { style: 'font-weight:bold' }, T(_('No internet now: %s.').format(blocked.map(groupName).join(', ')))));
		} else {
			lines.push(E('p', { style: 'font-weight:bold' }, T(_('No schedule restricts internet right now.'))));
		}
		const manual = (st.devices || []).filter(d => d.manual || (d.override && d.override.want == 'block'));
		if (manual.length)
			lines.push(E('p', { style: 'color:#c00' }, T(_('Turned off manually: %s.').format(manual.map(d => d.label || d.hostname || d.mac.toUpperCase()).join(', ')))));
		if (st.block_unassigned && unassigned.length)
			lines.push(E('p', { style: 'color:#c00' }, T(_('%d unassigned devices have no internet. Assign them to a group in the table below.').format(unassigned.length))));
	}

	const minutes = E('input', { type: 'number', min: 1, max: 1440, placeholder: _('min'), style: 'width:6em;margin-right:4px' });
	const pause = (m) => callPause(m).then(r => update(r, true));

	const controls = st.enabled ? E('div', { style: 'margin-top:6px' }, [
		E('span', { style: 'margin-right:8px' }, T(_('Give internet to everyone for:'))),
		...[[30, _('30 min')], [60, _('1 hour')], [120, _('2 hours')]].map(([m, l]) =>
			E('button', { class: 'cbi-button cbi-button-action', style: 'margin-right:6px', click: () => pause(m) }, T(l))),
		minutes,
		E('button', { class: 'cbi-button cbi-button-action', style: 'margin-right:6px', click: () => {
			const m = parseInt(minutes.value, 10);
			if (m > 0 && m <= 1440) pause(m);
			else ui.addNotification(null, E('p', {}, T(_('Enter minutes from 1 to 1440.'))), 'warning');
		} }, T(_('Apply'))),
		st.paused_until ? E('button', { class: 'cbi-button cbi-button-negative', click: () => pause(0) }, T(_('Cancel pause'))) : '',
		E('div', { style: 'color:#888;font-size:90%;margin-top:4px' }, T(_('Unassigned and manually turned off devices stay without internet.'))),
	]) : '';

	const foot = E('p', { style: 'color:#888;margin-top:6px' }, T(
		_('Packets dropped: %d. Device list updated %s.').format(st.dropped || 0, fmtTime(st.scanned))));

	box.style.borderLeft = '4px solid ' + color;
	box.replaceChildren(...lines, offloadWarning(), controls, foot);
}

// ------------------------------------------------------------------ actions

function override(target, id, action, minutes, el) {
	return callOverride(target, id, action, minutes).then(r => {
		if (r.error) throw new Error(r.error);
		update(r, true);
	}).catch(e => {
		if (el) flash(el, false);
		ui.addNotification(null, E('p', {}, T(_('Could not save: %s').format(e.message))), 'error');
	});
}

// Menu entries for "give internet" / "turn off" of a group or a device.
function giveItems(target, id, endTs) {
	return [
		{ title: _('Give internet') },
		{ label: _('for 30 minutes'), click: () => override(target, id, 'allow', 30) },
		{ label: _('for 1 hour'), click: () => override(target, id, 'allow', 60) },
		{ label: _('for 3 hours'), click: () => override(target, id, 'allow', 180) },
		endTs ? { label: _('until %s (end of the schedule window)').format(untilText(endTs)), click: () => override(target, id, 'allow', -1) } : null,
	];
}

function offItems(target, id) {
	return [
		{ title: _('Turn off internet') },
		{ label: _('for 30 minutes'), click: () => override(target, id, 'block', 30) },
		{ label: _('for 1 hour'), click: () => override(target, id, 'block', 60) },
		{ label: _('for 2 hours'), click: () => override(target, id, 'block', 120) },
		{ label: _('until turned back on'), click: () => override(target, id, 'block', 0) },
	];
}

function extraItems(g) {
	if (!g.limit) return [];
	return [
		'-',
		{ title: _('Add to today\'s limit') },
		{ label: _('+15 minutes'), click: () => override('group', g.id, 'bonus', 15) },
		{ label: _('+30 minutes'), click: () => override('group', g.id, 'bonus', 30) },
		{ label: _('+1 hour'), click: () => override('group', g.id, 'bonus', 60) },
	];
}

function backItem(target, id) {
	return { label: '↺ ' + _('Back to the schedule'), click: () => override(target, id, 'clear', 0) };
}

// ------------------------------------------------------------------ groups

function groupState(g) {
	const u = g.until_ts ? untilText(g.until_ts) : '';
	const by = (g.by || []).join(', ');
	if (!st.enabled) return [ 'nc-g-idle', _('Filtering is off') ];
	if (g.blocked && g.reason == 'manual')
		return [ 'nc-g-off', u ? _('No internet until %s, turned off by hand').format(u) : _('No internet until turned back on') ];
	if (g.blocked && g.reason == 'limit')
		return [ 'nc-g-off', _('No internet until %s: the daily limit of %s is used up').format(u, dur(g.limit.minutes)) ];
	if (g.blocked)
		return [ 'nc-g-off', u ? _('No internet until %s (%s)').format(u, by) : _('No internet (%s)').format(by) ];
	if (g.reason == 'override')
		return [ 'nc-g-temp', g.scheduled ? _('Internet given until %s instead of "%s"').format(u, by) : _('Internet given until %s').format(u) ];
	if (g.reason == 'pause')
		return [ 'nc-g-temp', _('Pause until %s, then: %s').format(u, by) ];
	return [ 'nc-g-on', _('Internet is on') ];
}

function limitLine(g) {
	const l = g.limit;
	if (!l) return '';
	const extra = l.extra ? ' ' + _('(+%s today)').format(dur(l.extra)) : '';
	if (l.per == 'group') {
		const pct = Math.min(100, Math.round(l.used / l.minutes * 100));
		return E('div', { class: 'nc-g-limit', title: _('A minute counts when a device of the group really uses the internet.') }, [
			E('div', {}, T(_('Today %s of %s, %s left').format(dur(l.used), dur(l.minutes), dur(l.left)) + extra)),
			E('div', { class: 'nc-bar' }, [ E('div', { class: pct >= 100 ? 'nc-bar-full' : (pct >= 80 ? 'nc-bar-warn' : ''), style: 'width:' + pct + '%' }) ])
		]);
	}
	return E('div', { class: 'nc-g-limit' }, T(_('Daily limit %s per device').format(dur(l.minutes)) + extra));
}

function renderGroups() {
	const box = document.getElementById('netcurfew-groups');
	if (!box) return;
	box.replaceChildren(...(st.groups || []).map(g => {
		const [cls, text] = groupState(g);
		const actions = [];
		if (st.enabled) {
			const items = g.blocked
				? [ ...giveItems('group', g.id, g.reason == 'schedule' ? g.until_ts : null), ...extraItems(g) ]
				: [ ...offItems('group', g.id), ...extraItems(g) ];
			if (g.override) items.push('-', backItem('group', g.id));
			const btn = E('button', {
				class: 'cbi-button ' + (g.blocked ? 'cbi-button-positive' : 'cbi-button-negative'),
				'aria-haspopup': 'menu',
				click: ev => nc.menu(ev.currentTarget, items)
			}, T((g.blocked ? _('Give internet') : _('Turn off')) + ' ▾'));
			actions.push(btn);
			if (g.override)
				actions.push(E('button', { class: 'cbi-button', title: _('Back to the schedule'), click: () => override('group', g.id, 'clear', 0) }, T('↺')));
		}
		return E('div', { class: 'nc-g ' + cls }, [
			E('div', { class: 'nc-g-head' }, [
				E('span', { class: 'nc-g-name' }, T(groupName(g))),
				E('span', { class: 'nc-g-count', title: _('Devices') }, T(String(g.devices || 0)))
			]),
			E('div', { class: 'nc-g-state' }, T(text)),
			limitLine(g),
			E('div', { class: 'nc-g-act' }, actions)
		]);
	}));
}

function tickCountdown() {
	const el = document.getElementById('netcurfew-countdown');
	if (!el || !st.paused_until) return;
	const left = st.paused_until - nowSrv();
	if (left <= 0) { callStatus().then(update); return; }
	el.textContent = fmtLeft(left);
}

// ------------------------------------------------------------------ table

function flash(el, ok) {
	el.style.outline = ok ? '2px solid #2a2' : '2px solid #c00';
	setTimeout(() => el.style.outline = '', 1500);
}

function save(el, mac, label, group, blocked) {
	return callSetDevice(mac, label, group, blocked).then(r => {
		if (r.error) throw new Error(r.error);
		flash(el, true);
		update(r, true);
	}).catch(e => {
		flash(el, false);
		ui.addNotification(null, E('p', {}, T(_('Could not save: %s').format(e.message))), 'error');
	});
}

function groupSelect(value, onchange, extra) {
	const sel = E('select', { class: 'cbi-input-select', change: onchange }, [
		...(extra || []),
		E('option', { value: '' }, T(nc.UNASSIGNED_ICON + ' ' + _('— not assigned —'))),
		...(st.groups || []).map(g => E('option', { value: g.id }, T(groupName(g))))
	]);
	sel.value = value;
	return sel;
}

function sub(text, title) {
	return E('div', { class: 'nc-sub', title: title || '' }, T(text));
}

function renderRow(d) {
	const label = E('input', { type: 'text', class: 'cbi-input-text', value: d.label, maxlength: 64,
		placeholder: _('label') });
	label.addEventListener('change', () => save(label, d.mac, label.value, undefined));
	label.addEventListener('keydown', ev => { if (ev.key == 'Enter') label.blur(); });

	const group = groupSelect(d.group, ev => save(ev.target, d.mac, undefined, ev.target.value));

	const stColor = d.blocked ? '#c00' : (d.online ? '#2a2' : '#999');
	const stIcon = d.blocked ? '⛔ ' : (d.online ? '● ' : '○ ');

	// Give internet / turn off. Not offered for repeater uplinks: blocking one
	// would cut off every client behind it.
	let toggle = '';
	if (!d.relay) {
		const items = d.blocked
			? giveItems('device', d.mac, d.reason == 'schedule' ? d.until_ts : null)
			: offItems('device', d.mac);
		if (d.manual || d.override) items.push('-', backItem('device', d.mac));
		const tip = d.blocked ? _('Give internet') : _('Turn off');
		toggle = E('button', {
			class: 'cbi-button ' + (d.blocked ? 'cbi-button-positive' : 'cbi-button-negative'),
			style: 'margin-right:4px',
			title: tip, 'aria-label': tip, 'aria-haspopup': 'menu',
			click: ev => nc.menu(ev.currentTarget, items)
		}, T(d.blocked ? '▶' : '⏻'));
	}

	let stLabel = d.blocked ? (d.reason == 'manual' ? _('Turned off') : _('No internet')) : (d.online ? _('Online') : _('Offline'));
	let stSub = '';
	if (d.until_ts && (d.blocked || d.reason))
		stSub = sub(d.blocked ? _('until %s').format(untilText(d.until_ts)) : _('given until %s').format(untilText(d.until_ts)));
	else if (d.blocked && d.reason == 'unassigned')
		stSub = sub(_('no group'));
	else if (d.blocked && d.reason == 'group')
		stSub = sub(_('group turned off'));
	if (d.blocked && d.reason == 'limit')
		stSub = sub(_('limit used up'));
	else if (!stSub && d.limit && !d.blocked)
		stSub = E('div', { class: 'nc-sub' + (d.limit.left <= 15 ? ' nc-low' : '') }, T(_('%s left today').format(dur(d.limit.left))));

	const del = E('button', { class: 'cbi-button cbi-button-remove', title: _('Forget this device'), click: () => {
		if (!confirm(_('Forget device %s? If it connects again it will appear as unassigned.').format(d.mac.toUpperCase())))
			return;
		callDelDevice(d.mac).then(r => update(r, true));
	} }, T('✕'));

	const vendor = d.random
		? sub(_('Private MAC'), _('The device hides its real MAC address (private/random address), so the vendor is unknown.'))
		: sub(d.vendor || _('unknown vendor'), d.vendor || '');

	return E('tr', { class: 'tr' }, [
		E('td', { class: 'td nc-state' + (!d.blocked && d.reason ? ' nc-given' : ''), style: 'color:' + stColor, 'data-title': _('Status'), title: statusText(d) },
			[ stIcon + stLabel, stSub ]),
		E('td', { class: 'td', 'data-title': _('Owner / label') }, [ label,
			sub(d.hostname || _('name not reported'), _('Device name')) ]),
		E('td', { class: 'td', 'data-title': _('Group') }, [ group ]),
		E('td', { class: 'td', 'data-title': _('MAC address') }, [
			E('code', { class: 'nc-mac' }, T(d.mac.toUpperCase())), vendor ]),
		E('td', { class: 'td', 'data-title': _('IP address') }, [
			E('div', {}, T(d.ip || '—')), sub(connection(d)) ]),
		E('td', { class: 'td nc-seen', 'data-title': _('Last seen') }, [
			E('div', {}, T(d.online ? _('now') : fmtTime(d.last))),
			sub(_('first %s').format(fmtTime(d.first)), _('First seen')) ]),
		E('td', { class: 'td', style: 'white-space:nowrap;text-align:right' }, [ toggle, del ]),
	]);
}

function visibleDevices() {
	const q = filt.q.trim().toLowerCase();
	let list = (st.devices || []).filter(d => {
		if (filt.group == '' && d.group) return false;
		if (filt.group != '*' && filt.group != '' && d.group != filt.group) return false;
		if (filt.state == 'online' && !d.online) return false;
		if (filt.state == 'blocked' && !d.blocked) return false;
		if (filt.state == 'manual' && !d.manual && !(d.override && d.override.want == 'block')) return false;
		if (filt.state == 'offline' && d.online) return false;
		if (q) {
			const hay = [d.label, d.hostname, d.mac, d.vendor, d.ip, groupTitle(d.group), connection(d)].join(' ').toLowerCase();
			if (!hay.includes(q)) return false;
		}
		return true;
	});
	const col = COLUMNS.find(c => c.key == sortKey) || COLUMNS[0];
	list.sort((a, b) => {
		const x = col.val(a), y = col.val(b);
		return (x < y ? -1 : x > y ? 1 : a.mac < b.mac ? -1 : 1) * sortDir;
	});
	return list;
}

function renderTable() {
	const table = document.getElementById('netcurfew-devices');
	if (!table) return;

	const sorter = (key, small) => {
		const c = COLUMNS.find(c => c.key == key);
		return E('span', { class: 'nc-sort' + (small ? ' nc-sub' : ''), title: _('Sort'), click: () => {
			if (sortKey == c.key) sortDir = -sortDir; else { sortKey = c.key; sortDir = 1; }
			renderTable();
		} }, T(c.title + (sortKey == c.key ? (sortDir > 0 ? ' ▲' : ' ▼') : '')));
	};
	const head = E('tr', { class: 'tr table-titles' }, [
		...LAYOUT.map(keys => E('th', { class: 'th' }, keys.map((k, i) => i ? E('div', {}, [ sorter(k, true) ]) : sorter(k)))),
		E('th', { class: 'th' }, T(''))
	]);

	const rows = visibleDevices();
	table.replaceChildren(head, ...rows.map(renderRow));
	if (!rows.length)
		table.appendChild(E('tr', { class: 'tr placeholder' }, [ E('td', { class: 'td', colspan: LAYOUT.length + 1 }, T(_('No devices match the filter.'))) ]));

	const cnt = document.getElementById('netcurfew-count');
	if (cnt) cnt.textContent = _('Shown %d of %d').format(rows.length, (st.devices || []).length);
}

function renderGroupFilter() {
	const sel = document.getElementById('netcurfew-filter-group');
	if (!sel) return;
	const cur = filt.group;
	sel.replaceChildren(
		E('option', { value: '*' }, T(_('All groups'))),
		E('option', { value: '' }, T(groupName(null))),
		...(st.groups || []).map(g => E('option', { value: g.id }, T(groupName(g)))));
	sel.value = cur;
}

function editing() {
	const a = document.activeElement;
	return a && a.closest && a.closest('#netcurfew-devices') && (a.tagName == 'INPUT' || a.tagName == 'SELECT');
}

function update(s, force) {
	if (!s || s.error) return;
	st = s;
	clockSkew = (s.now || Date.now() / 1000) - Date.now() / 1000;
	nc.header(s.enabled, s.version);
	renderBanner();
	renderGroups();
	renderGroupFilter();
	if (force || !editing()) renderTable();
}

// ------------------------------------------------------------------ view

return view.extend({
	load() { return callRefresh(); },

	render(s) {
		const search = E('input', { type: 'search', class: 'cbi-input-text', placeholder: _('Search: label, name, MAC, vendor, IP'),
			style: 'width:22em;margin-right:8px', input: ev => { filt.q = ev.target.value; renderTable(); } });
		const gsel = E('select', { id: 'netcurfew-filter-group', class: 'cbi-input-select', style: 'margin-right:8px',
			change: ev => { filt.group = ev.target.value; renderTable(); } });
		const ssel = E('select', { class: 'cbi-input-select', style: 'margin-right:8px',
			change: ev => { filt.state = ev.target.value; renderTable(); } }, [
			E('option', { value: '*' }, T(_('Any status'))),
			E('option', { value: 'online' }, T(_('Online'))),
			E('option', { value: 'offline' }, T(_('Offline'))),
			E('option', { value: 'blocked' }, T(_('No internet'))),
			E('option', { value: 'manual' }, T(_('Turned off manually'))),
		]);

		const addMac = E('input', { type: 'text', class: 'cbi-input-text', placeholder: 'AA:BB:CC:DD:EE:FF', style: 'width:12em;margin-right:6px' });
		const addLabel = E('input', { type: 'text', class: 'cbi-input-text', placeholder: _('label'), maxlength: 64, style: 'width:12em;margin-right:6px' });
		const addGroupBox = E('span', { id: 'netcurfew-add-group' });
		const addBtn = E('button', { class: 'cbi-button cbi-button-add', click: () => {
			const mac = addMac.value.trim();
			if (!MAC_RE.test(mac)) { flash(addMac, false); return; }
			const g = addGroupBox.querySelector('select');
			save(addBtn, mac, addLabel.value, g ? g.value : '').then(() => { addMac.value = ''; addLabel.value = ''; });
		} }, T(_('Add device')));

		const css = E('style', {}, [ [
			'#netcurfew-devices { font-size: 92%; width: 100%; table-layout: auto; }',
			'#netcurfew-devices .td, #netcurfew-devices .th { padding: 5px 6px; vertical-align: middle; }',
			'#netcurfew-devices .th { white-space: nowrap; }',
			'#netcurfew-devices .nc-sort { cursor: pointer; user-select: none; }',
			'#netcurfew-devices .nc-sub { font-size: 85%; color: #888; font-weight: normal; line-height: 1.3; }',
			'#netcurfew-devices td .nc-sub { max-width: 15em; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }',
			'#netcurfew-devices .nc-state, #netcurfew-devices .nc-seen, #netcurfew-devices .nc-mac { white-space: nowrap; }',
			'#netcurfew-devices input.cbi-input-text { width: 100%; min-width: 7em; max-width: 13em; box-sizing: border-box; }',
			'#netcurfew-devices select { width: 100%; min-width: 8em; max-width: 15em; }',
			'#netcurfew-devices td.nc-given .nc-sub { color: #c80; }',
			'#netcurfew-devices .nc-sub.nc-low { color: #c80; font-weight: 600; }',
			'.nc-g-limit { font-size: 90%; color: #555; }',
			'.nc-bar { height: 6px; background: #e8eaef; border-radius: 3px; margin-top: 4px; overflow: hidden; }',
			'.nc-bar > div { height: 100%; background: #2a2; }',
			'.nc-bar > .nc-bar-warn { background: #e69500; }',
			'.nc-bar > .nc-bar-full { background: #c00; }',
			'#netcurfew-groups { display: flex; flex-wrap: wrap; gap: 10px; margin: 4px 0 6px; }',
			'.nc-g { flex: 1 1 15em; max-width: 24em; border: 1px solid #dde1e8; border-left-width: 4px; border-radius: 6px; padding: 8px 12px; display: flex; flex-direction: column; gap: 6px; }',
			'.nc-g-head { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; }',
			'.nc-g-name { font-weight: bold; font-size: 1.05em; }',
			'.nc-g-count { color: #888; font-size: 90%; }',
			'.nc-g-count::before { content: "📱 "; }',
			'.nc-g-state { min-height: 2.4em; font-size: 92%; }',
			'.nc-g-act { display: flex; gap: 6px; flex-wrap: wrap; margin-top: auto; }',
			'.nc-g-on { border-left-color: #2a2; } .nc-g-on .nc-g-state { color: #1d8f3f; }',
			'.nc-g-off { border-left-color: #c00; } .nc-g-off .nc-g-state { color: #b52b27; font-weight: 600; }',
			'.nc-g-temp { border-left-color: #e69500; } .nc-g-temp .nc-g-state { color: #a86b00; font-weight: 600; }',
			'.nc-g-idle { border-left-color: #aaa; } .nc-g-idle .nc-g-state { color: #888; }',
		].join('\n') ]);

		const view = E([], [ css,
			E('div', { class: 'cbi-map-descr' }, T(_('Internet access schedules for devices on the local network. Devices are found automatically; assign each one to a group, groups are restricted by schedules. Changes in the table are saved immediately.'))),
			E('div', { id: 'netcurfew-banner', class: 'cbi-section', style: 'padding:10px 14px' }),
			E('div', { class: 'cbi-section' }, [
				E('h3', {}, T(_('Groups'))),
				E('div', { id: 'netcurfew-groups' })
			]),
			E('div', { class: 'cbi-section' }, [
				E('h3', {}, T(_('Devices'))),
				E('div', { class: 'cbi-section-descr' }, T(_('How to find a device: on iPhone open Settings → Wi-Fi → (i) next to the network → "Wi-Fi Address"; on Android Settings → Wi-Fi → network → "MAC address". Or turn Wi-Fi off and on and watch which row changes. "Private MAC" means the device hides its vendor.'))),
				E('div', { style: 'margin:8px 0' }, [ search, gsel, ssel,
					E('button', { class: 'cbi-button', click: () => callRefresh().then(r => update(r, true)) }, T(_('Refresh'))),
					E('span', { id: 'netcurfew-count', style: 'margin-left:12px;color:#888' }) ]),
				E('div', { style: 'overflow-x:auto' }, [ E('table', { id: 'netcurfew-devices', class: 'table' }) ]),
				E('div', { style: 'margin-top:10px' }, [
					E('strong', { style: 'margin-right:8px' }, T(_('Add device manually:'))), addMac, addLabel, addGroupBox, ' ', addBtn ])
			])
		]);

		requestAnimationFrame(() => {
			nc.header(s.enabled, s.version);
			update(s, true);
			const g = groupSelect('', null);
			g.style.marginRight = '6px';
			addGroupBox.replaceChildren(g);
		});

		poll.add(() => callStatus().then(r => update(r)), 30);
		if (countdownTimer) clearInterval(countdownTimer);
		countdownTimer = setInterval(tickCountdown, 1000);
		return view;
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
