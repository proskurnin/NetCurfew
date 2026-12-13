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
	{ key: 'state', title: _('Status'), val: d => d.manual ? -1 : stateRank(d) },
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

function statusText(d) {
	if (d.blocked) {
		if (d.reason == 'manual') return _('No internet: turned off manually');
		if (d.reason == 'unassigned') return _('No internet: not assigned to a group');
		const by = (d.schedules || []).join(', ');
		return d.until ? _('No internet until %s (%s)').format(d.until, by) : _('No internet (%s)').format(by);
	}
	return d.online ? _('Online') : _('Offline');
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
			blocked.forEach(g => lines.push(E('p', { style: 'font-weight:bold' }, T(
				g.until ? _('%s: no internet until %s (%s)').format(groupName(g), g.until, g.by.join(', '))
				        : _('%s: no internet (%s)').format(groupName(g), g.by.join(', '))))));
		} else {
			lines.push(E('p', { style: 'font-weight:bold' }, T(_('No schedule restricts internet right now.'))));
		}
		const manual = (st.devices || []).filter(d => d.manual);
		if (manual.length)
			lines.push(E('p', { style: 'color:#c00' }, T(_('Turned off manually: %s.').format(manual.map(d => d.label || d.hostname || d.mac.toUpperCase()).join(', ')))));
		if (st.block_unassigned && unassigned.length)
			lines.push(E('p', { style: 'color:#c00' }, T(_('%d unassigned devices have no internet. Assign them to a group in the table below.').format(unassigned.length))));
	}

	const minutes = E('input', { type: 'number', min: 1, max: 1440, placeholder: _('min'), style: 'width:6em;margin-right:4px' });
	const pause = (m) => callPause(m).then(update);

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
	box.replaceChildren(...lines, controls, foot);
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

	// Manual on/off. Not offered for repeater uplinks: blocking one would cut
	// off every client behind it.
	const toggle = d.relay ? '' : E('button', {
		class: 'cbi-button ' + (d.manual ? 'cbi-button-positive' : 'cbi-button-negative'),
		style: 'margin-right:4px;white-space:nowrap',
		title: d.manual ? _('Give internet back to this device') : _('Cut this device off until you turn it back on. A pause does not lift this.'),
		click: ev => save(ev.target, d.mac, undefined, undefined, !d.manual)
	}, T(d.manual ? '▶ ' + _('Turn on') : '⏻ ' + _('Turn off')));

	const del = E('button', { class: 'cbi-button cbi-button-remove', title: _('Forget this device'), click: () => {
		if (!confirm(_('Forget device %s? If it connects again it will appear as unassigned.').format(d.mac.toUpperCase())))
			return;
		callDelDevice(d.mac).then(r => update(r, true));
	} }, T('✕'));

	const vendor = d.random
		? sub(_('Private MAC'), _('The device hides its real MAC address (private/random address), so the vendor is unknown.'))
		: sub(d.vendor || _('unknown vendor'), d.vendor || '');

	return E('tr', { class: 'tr' }, [
		E('td', { class: 'td nc-state', style: 'color:' + stColor, 'data-title': _('Status'), title: statusText(d) },
			[ stIcon + (d.manual ? _('Turned off') : d.blocked ? _('No internet') : (d.online ? _('Online') : _('Offline'))),
			  d.blocked && d.until ? sub(_('until %s').format(d.until)) : '' ]),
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
		if (filt.state == 'manual' && !d.manual) return false;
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
		].join('\n') ]);

		const view = E([], [ css,
			E('div', { class: 'cbi-map-descr' }, T(_('Internet access schedules for devices on the local network. Devices are found automatically; assign each one to a group, groups are restricted by schedules. Changes in the table are saved immediately.'))),
			E('div', { id: 'netcurfew-banner', class: 'cbi-section', style: 'padding:10px 14px' }),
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
