'use strict';
'require view';
'require rpc';
'require poll';
'require netcurfew.common as nc';

// Internet use per group and per device: active minutes and traffic for
// today and the last days, plus today's activity by hour. Device-provided
// text is always passed to E() inside an array (text nodes, never HTML).

const callStats = rpc.declare({ object: 'luci.netcurfew', method: 'stats', params: ['days'], expect: { '': {} } });
const callStatus = rpc.declare({ object: 'luci.netcurfew', method: 'status', expect: { '': {} } });

let days = 7;
let data = null, status = null;

function T(s) { return [ String(s ?? '') ]; }

function dayLabel(d) {
	const [y, m, dd] = d.split('-').map(Number);
	const dt = new Date(y, m - 1, dd);
	const wd = [ _('Sun'), _('Mon'), _('Tue'), _('Wed'), _('Thu'), _('Fri'), _('Sat') ][dt.getDay()];
	return wd + ' ' + String(dd).padStart(2, '0') + '.' + String(m).padStart(2, '0');
}

function isWeekend(d) {
	const [y, m, dd] = d.split('-').map(Number);
	const wd = new Date(y, m - 1, dd).getDay();
	return wd == 0 || wd == 6;
}

// Small bar chart: one bar per day, height by minutes, red line at the limit.
function bars(values, limits, labels) {
	const max = Math.max(60, ...values, ...limits.filter(x => x)) * 1.15;
	return E('div', { class: 'nc-bars' }, values.map((v, i) => {
		const over = limits[i] && v >= limits[i];
		return E('div', { class: 'nc-bars-col', title: labels[i] + ': ' + nc.dur(v) + (limits[i] ? ' / ' + nc.dur(limits[i]) : '') }, [
			limits[i] ? E('div', { class: 'nc-bars-limit', style: 'bottom:' + (limits[i] / max * 100) + '%' }) : '',
			E('div', { class: 'nc-bars-bar' + (over ? ' nc-over' : '') + (i == values.length - 1 ? ' nc-today' : ''), style: 'height:' + Math.max(v ? 2 : 0, v / max * 100) + '%' })
		]);
	}));
}

// 24 cells for today, shade by active minutes in the hour.
function hours(h) {
	h = h || [];
	const now = new Date().getHours();
	return E('div', { class: 'nc-hours' }, Array.from({ length: 24 }, (_x, i) => {
		const v = +h[i] || 0;
		return E('div', {
			class: 'nc-hour' + (i > now ? ' nc-future' : ''),
			style: v ? 'background:rgba(54,102,204,' + (0.15 + 0.85 * Math.min(60, v) / 60).toFixed(2) + ')' : '',
			title: String(i).padStart(2, '0') + ':00 — ' + nc.dur(v)
		});
	}));
}

function groupOf(id) { return (data.groups || []).find(g => g.id == id); }

function limitFor(g, d) {
	if (!g) return 0;
	return isWeekend(d) ? (g.limit_weekend || 0) : (g.limit_weekday || 0);
}

function renderGroups() {
	const today = data.days[data.days.length - 1];
	const rows = (data.groups || []).map(g => {
		const vals = data.days.map(d => (data.usage[d].g[g.id] || {}).m || 0);
		const lims = data.days.map(d => g.limit_per == 'group' ? limitFor(g, d) : 0);
		const st = (status && status.groups || []).find(x => x.id == g.id);
		const lim = st && st.limit;
		return E('tr', { class: 'tr' }, [
			E('td', { class: 'td nc-name' }, T(nc.groupName(g))),
			E('td', { class: 'td nc-num' }, [ E('strong', {}, T(nc.dur(vals[vals.length - 1]))),
				lim ? E('div', { class: 'nc-sub' }, T(lim.per == 'group' ? _('of %s').format(nc.dur(lim.minutes)) : _('limit %s per device').format(nc.dur(lim.minutes)))) : '' ]),
			E('td', { class: 'td nc-num' }, T(nc.dur(vals.reduce((a, b) => a + b, 0) / vals.length))),
			E('td', { class: 'td' }, [ bars(vals, lims, data.days.map(dayLabel)) ]),
			E('td', { class: 'td' }, [ hours((data.usage[today].g[g.id] || {}).h) ]),
		]);
	});
	return E('table', { class: 'table nc-stats' }, [
		E('tr', { class: 'tr table-titles' }, [
			E('th', { class: 'th' }, T(_('Group'))),
			E('th', { class: 'th' }, T(_('Today'))),
			E('th', { class: 'th' }, T(_('Per day'))),
			E('th', { class: 'th' }, T(_('Last %d days').format(data.days.length))),
			E('th', { class: 'th' }, T(_('Today by hour'))),
		]),
		...rows
	]);
}

function renderDevices() {
	const today = data.days[data.days.length - 1];
	const list = (data.devices || []).map(d => {
		const per = data.days.map(day => data.usage[day].d[d.mac] || null);
		return { d, per, t: per[per.length - 1] || { m: 0, u: 0, n: 0 } };
	}).sort((a, b) => (b.t.m - a.t.m) || (b.t.n + b.t.u - a.t.n - a.t.u));

	const rows = list.map(({ d, per, t }) => {
		const g = groupOf(d.group);
		const vals = per.map(x => x ? x.m : 0);
		const lims = data.days.map(day => g && g.limit_per != 'group' ? limitFor(g, day) : 0);
		const total = per.reduce((a, x) => a + (x ? x.n + x.u : 0), 0);
		return E('tr', { class: 'tr' }, [
			E('td', { class: 'td nc-name' }, [ E('div', {}, T(d.label || d.hostname || d.mac.toUpperCase())),
				E('div', { class: 'nc-sub' }, T((g ? nc.groupName(g) : nc.groupName(null)) + (d.label && d.hostname ? ' · ' + d.hostname : ''))) ]),
			E('td', { class: 'td nc-num' }, [ E('strong', {}, T(nc.dur(t.m))) ]),
			E('td', { class: 'td nc-num' }, [ E('div', {}, T('↓ ' + nc.bytes(t.n))), E('div', { class: 'nc-sub' }, T('↑ ' + nc.bytes(t.u))) ]),
			E('td', { class: 'td nc-num' }, T(nc.bytes(total))),
			E('td', { class: 'td' }, [ bars(vals, lims, data.days.map(dayLabel)) ]),
			E('td', { class: 'td' }, [ hours((data.usage[today].d[d.mac] || {}).h) ]),
		]);
	});
	return E('table', { class: 'table nc-stats' }, [
		E('tr', { class: 'tr table-titles' }, [
			E('th', { class: 'th' }, T(_('Device'))),
			E('th', { class: 'th' }, T(_('Today'))),
			E('th', { class: 'th' }, T(_('Traffic today'))),
			E('th', { class: 'th' }, T(_('Traffic, %d days').format(data.days.length))),
			E('th', { class: 'th' }, T(_('Last %d days').format(data.days.length))),
			E('th', { class: 'th' }, T(_('Today by hour'))),
		]),
		...(rows.length ? rows : [ E('tr', { class: 'tr placeholder' }, [ E('td', { class: 'td', colspan: 6 }, T(_('No data yet: statistics appear a few minutes after the devices use the internet.'))) ]) ])
	]);
}

function render() {
	const box = document.getElementById('nc-stats-body');
	if (!box || !data) return;
	if (!data.enabled) {
		box.replaceChildren(E('p', {}, [ _('Statistics are off. They are optional: counting traffic costs some router speed. Turn them on if you need usage history or daily limits.'), ' ',
			E('a', { href: L.url('admin/services/netcurfew/settings') }, T(_('Open settings'))) ]));
		return;
	}
	box.replaceChildren(
		E('h3', {}, T(_('Groups'))),
		E('div', { style: 'overflow-x:auto' }, [ renderGroups() ]),
		E('h3', {}, T(_('Devices'))),
		E('div', { style: 'overflow-x:auto' }, [ renderDevices() ]),
		E('p', { class: 'nc-note' }, T(_('A minute counts as internet use when a device sent and received at least %d KB in it; a group is active when any of its devices is. Traffic is counted on the router: up by device MAC, down by its IPv4 and IPv6 addresses.').format(data.activity_kb)))
	);
}

const CSS = [
	'.nc-stats { font-size: 92%; }',
	'.nc-stats .td, .nc-stats .th { padding: 6px 8px; vertical-align: middle; }',
	'.nc-stats .nc-num { white-space: nowrap; }',
	'.nc-stats .nc-name { min-width: 10em; }',
	'.nc-stats .nc-sub { font-size: 85%; color: #888; }',
	'.nc-bars { display: flex; align-items: flex-end; gap: 3px; height: 36px; min-width: 120px; }',
	'.nc-bars-col { position: relative; flex: 1; height: 100%; display: flex; align-items: flex-end; min-width: 8px; }',
	'.nc-bars-bar { width: 100%; background: #9fb6e6; border-radius: 2px 2px 0 0; }',
	'.nc-bars-bar.nc-today { background: #3666cc; }',
	'.nc-bars-bar.nc-over { background: #d9534f; }',
	'.nc-bars-limit { position: absolute; left: -1px; right: -1px; border-top: 2px dashed #d9534f; }',
	'.nc-hours { display: grid; grid-template-columns: repeat(24, 1fr); gap: 1px; min-width: 168px; }',
	'.nc-hour { height: 14px; background: #eef0f4; border-radius: 2px; }',
	'.nc-hour.nc-future { background: #f7f8fa; }',
	'.nc-note { color: #888; font-size: 90%; margin-top: 10px; }',
].join('\n');

function load() {
	return Promise.all([ callStats(days), callStatus() ]).then(([s, st]) => {
		data = s;
		status = st;
		nc.header(st.enabled, st.version);
		render();
	});
}

return view.extend({
	load() { return Promise.all([ callStats(days), callStatus() ]); },

	render([s, st]) {
		data = s;
		status = st;
		const sel = E('select', { class: 'cbi-input-select', change: ev => { days = +ev.target.value; load(); } }, [
			E('option', { value: 7 }, T(_('7 days'))),
			E('option', { value: 14 }, T(_('14 days')))
		]);
		sel.value = String(days);
		const view = E([], [
			E('style', {}, [ CSS ]),
			E('div', { class: 'cbi-map-descr' }, [ _('How long each group and device used the internet. Daily limits are set per group on the Schedules page.'), ' ', sel ]),
			E('div', { id: 'nc-stats-body', class: 'cbi-section' })
		]);
		requestAnimationFrame(() => { nc.header(st.enabled, st.version); render(); });
		if (s.enabled) poll.add(load, 60);
		return view;
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
