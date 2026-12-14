'use strict';
'require view';
'require form';
'require rpc';
'require uci';
'require poll';
'require netcurfew.common as nc';

const callStatus = rpc.declare({ object: 'luci.netcurfew', method: 'status', expect: { '': {} } });

const DAYS = [['mon', _('Mon')], ['tue', _('Tue')], ['wed', _('Wed')], ['thu', _('Thu')],
	['fri', _('Fri')], ['sat', _('Sat')], ['sun', _('Sun')]];

function hhmm(sid, v) {
	return /^([01]?[0-9]|2[0-3]):[0-5][0-9]$/.test(v) || _('Use HH:MM, e.g. 21:30');
}

function minutesOrEmpty(sid, v) {
	return v == '' || (/^\d+$/.test(v) && +v >= 1 && +v <= 1440) || _('Minutes from 1 to 1440, or empty');
}

// ------------------------------------------------------------------ week grid
//
// What the schedules restrict, per group and day, drawn from the same rules
// as the service: a window belongs to the day it starts on, start == end is
// the whole day, "allow" schedules restrict outside their window. Schedules
// with a date range or a presence condition are drawn hatched.

const WEEK = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
const SLOT = 15;

function hm(v) {
	const m = /^(\d{1,2}):(\d{2})$/.exec(v || '');
	return m && +m[1] < 24 && +m[2] < 60 ? +m[1] * 60 + +m[2] : null;
}

function inWindow(s, day, prev, min) {
	const st = hm(s.start), en = hm(s.end);
	if (st == null || en == null) return false;
	const days = L.toArray(s.day);
	const on = d => !days.length || days.includes(d);
	if (st == en) return on(day);
	if (st < en) return on(day) && min >= st && min < en;
	return (on(day) && min >= st) || (on(prev) && min < en);
}

function restricts(s, day, prev, min) {
	const inside = inWindow(s, day, prev, min);
	return (s.action || 'block') == 'allow' ? !inside : inside;
}

function pad2(n) { return String(n).padStart(2, '0'); }
function clock(min) { return pad2(Math.floor(min / 60) % 24) + ':' + pad2(min % 60); }

function weekGrid(openModal) {
	const groups = uci.sections('netcurfew', 'group');
	const scheds = uci.sections('netcurfew', 'schedule').filter(s => (s.enabled || '1') == '1');
	const now = new Date(), today = (now.getDay() + 6) % 7, nowMin = now.getHours() * 60 + now.getMinutes();
	const rows = [];

	groups.forEach(g => {
		const gid = g['.name'];
		const mine = scheds.filter(s => L.toArray(s.group).includes(gid));
		const stats = uci.get('netcurfew', 'global', 'stats') == '1';
		const lw = stats ? +g.limit_weekday || 0 : 0, le = stats ? +g.limit_weekend || 0 : 0;
		if (!mine.length && !lw && !le) return;

		const limits = [];
		if (lw) limits.push(_('Mon–Fri %s').format(dur(lw)));
		if (le) limits.push(_('Sat–Sun %s').format(dur(le)));

		rows.push(E('div', { class: 'nc-wk-group' }, [
			(g.icon ? g.icon + ' ' : '') + (g.title || gid),
			limits.length ? E('span', { class: 'nc-wk-limit' }, [ _('daily limit: %s').format(limits.join(', ')) ]) : ''
		]));

		WEEK.forEach((day, di) => {
			const prev = WEEK[(di + 6) % 7];
			const segs = [];
			for (let k = 0; k < 1440 / SLOT; k++) {
				const min = k * SLOT + SLOT / 2;
				const hit = mine.filter(s => restricts(s, day, prev, min));
				const key = hit.map(s => s['.name']).join(',');
				const last = segs[segs.length - 1];
				if (last && last.key == key) last.to = k + 1;
				else segs.push({ key, from: k, to: k + 1, hit });
			}
			const track = E('div', { class: 'nc-wk-track' });
			segs.filter(sg => sg.hit.length).forEach(sg => {
				const cond = sg.hit.every(s => s.date_from || s.date_to || s.presence_device);
				const tip = sg.hit.map(s => '%s: %s–%s%s'.format(s.name || _('Schedule'), clock(sg.from * SLOT), clock(sg.to * SLOT),
					s.date_from || s.date_to || s.presence_device ? ' (' + _('with a condition') + ')' : '')).join('\n');
				track.appendChild(E('div', {
					class: 'nc-wk-seg' + (cond ? ' nc-wk-cond' : ''),
					style: 'left:%.4f%%;width:%.4f%%'.format(sg.from / 96 * 100, (sg.to - sg.from) / 96 * 100),
					title: tip,
					click: () => openModal(sg.hit[0]['.name'])
				}));
			});
			if (di == today)
				track.appendChild(E('div', { class: 'nc-wk-now', style: 'left:%.4f%%'.format(nowMin / 1440 * 100), title: _('now') }));
			rows.push(E('div', { class: 'nc-wk-row' + (di == today ? ' nc-wk-today' : '') }, [
				E('div', { class: 'nc-wk-day' }, [ DAYS[di][1] ]), track ]));
		});
	});

	const hours = E('div', { class: 'nc-wk-row nc-wk-hours' }, [ E('div', { class: 'nc-wk-day' }),
		E('div', { class: 'nc-wk-scale' }, [0, 3, 6, 9, 12, 15, 18, 21, 24].map(h =>
			E('span', { style: 'left:%.4f%%'.format(h / 24 * 100) }, [ pad2(h % 24 == 0 && h ? 24 : h) + ':00' ]))) ]);

	return E('div', { class: 'cbi-section', id: 'nc-week' }, [
		E('h3', {}, [ _('Week at a glance') ]),
		E('div', { class: 'cbi-section-descr' }, [ _('Red: no internet by schedule. Hatched: the schedule has a date range or a presence condition. Click a bar to edit its schedule.') ]),
		rows.length ? E('div', { class: 'nc-wk' }, [ hours, ...rows ]) : E('p', { class: 'nc-wk-empty' }, [ _('No enabled schedules yet.') ])
	]);
}

const WEEK_CSS = [
	'.nc-wk { max-width: 980px; }',
	'.nc-wk-group { font-weight: bold; margin: 12px 0 4px; display: flex; gap: 12px; align-items: baseline; flex-wrap: wrap; }',
	'.nc-wk-limit { font-weight: normal; color: #a86b00; font-size: 90%; }',
	'.nc-wk-row { display: flex; align-items: center; gap: 8px; margin: 2px 0; }',
	'.nc-wk-day { width: 3em; flex: none; font-size: 90%; color: #666; }',
	'.nc-wk-today .nc-wk-day { color: #222; font-weight: bold; }',
	'.nc-wk-track { position: relative; flex: 1; height: 18px; border-radius: 4px; background: #e9f6ec; overflow: hidden; }',
	'.nc-wk-seg { position: absolute; top: 0; bottom: 0; background: #d9534f; cursor: pointer; }',
	'.nc-wk-seg:hover { background: #b52b27; }',
	'.nc-wk-cond { background: repeating-linear-gradient(135deg, #d9534f 0 5px, #f2b8b6 5px 10px); }',
	'.nc-wk-now { position: absolute; top: -2px; bottom: -2px; width: 2px; background: #1d1a2b; pointer-events: none; }',
	'.nc-wk-hours .nc-wk-scale { position: relative; flex: 1; height: 1.2em; font-size: 11px; color: #888; }',
	'.nc-wk-scale span { position: absolute; transform: translateX(-50%); white-space: nowrap; }',
	'.nc-wk-scale span:first-child { transform: none; }',
	'.nc-wk-scale span:last-child { transform: translateX(-100%); }',
].join('\n');

function dur(min) { return nc.dur(min); }

function ymd(sid, v) {
	return v == '' || /^\d{4}-\d{2}-\d{2}$/.test(v) || _('Use YYYY-MM-DD, e.g. 2027-06-01');
}

return view.extend({
	load() {
		return Promise.all([ callStatus(), uci.load('netcurfew') ]);
	},

	render([st]) {
		const active = {};
		(st.schedules || []).forEach(s => active[s.id] = s);
		const devices = (st.devices || []).filter(d => !d.relay)
			.sort((a, b) => (a.label || a.hostname || a.mac).localeCompare(b.label || b.hostname || b.mac));

		nc.header(st.enabled, st.version);
		poll.add(() => callStatus().then(r => nc.header(r.enabled, r.version)), 30);

		const icon = id => uci.get('netcurfew', id, 'icon');
		const gname = id => (icon(id) ? icon(id) + ' ' : '') + (uci.get('netcurfew', id, 'title') || id);

		let sched;
		const WeekMap = form.Map.extend({
			renderContents() {
				return this.super('renderContents', []).then(el => {
					const old = el.querySelector('#nc-week');
					if (old) old.remove();
					const grid = weekGrid(sid => sched.renderMoreOptionsModal(sid));
					const first = el.querySelector('.cbi-section');
					if (first) first.parentNode.insertBefore(grid, first); else el.appendChild(grid);
					return el;
				});
			}
		});
		document.head.appendChild(E('style', {}, [ WEEK_CSS ]));

		const m = new WeekMap('netcurfew', '',
			_('A schedule restricts the selected groups. "No internet during this time" blocks inside the time window, "Internet only during this time" blocks outside it. Several schedules may apply to one group; the group has no internet if any of them restricts it. Optional conditions: date range and presence of a device (e.g. restrict kids only while parents are away).'));

		let s = sched = m.section(form.GridSection, 'schedule', _('Schedules'));
		s.anonymous = true;
		s.addremove = true;
		s.sortable = true;
		s.addbtntitle = _('Add schedule');
		s.modaltitle = _('Schedule');
		s.nodescriptions = true;

		let o = s.option(form.Flag, 'enabled', _('On'));
		o.editable = true;
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'name', _('Name'));
		o.placeholder = _('e.g. Bedtime');
		o.rmempty = false;

		o = s.option(form.DummyValue, '_now', _('Now'));
		o.modalonly = false;
		o.textvalue = sid => {
			const a = active[sid];
			if (!a) return [ '—' ];
			if (!a.enabled) return [ E('span', { style: 'color:#999' }, [ _('off') ]) ];
			return a.active ? [ E('span', { style: 'color:#c00;font-weight:bold' }, [ _('restricting') ]) ]
			                : [ E('span', { style: 'color:#2a2' }, [ _('waiting') ]) ];
		};

		o = s.option(form.MultiValue, 'group', _('Groups'));
		uci.sections('netcurfew', 'group').forEach(g => o.value(g['.name'], gname(g['.name'])));
		o.rmempty = false;
		o.textvalue = sid => [ (uci.get('netcurfew', sid, 'group') || []).map(gname).join(', ') || '—' ];

		o = s.option(form.ListValue, 'action', _('Rule'));
		o.value('block', _('No internet during this time'));
		o.value('allow', _('Internet only during this time'));
		o.default = 'block';
		o.textvalue = sid => [ uci.get('netcurfew', sid, 'action') == 'allow' ? _('Internet only during this time') : _('No internet during this time') ];

		o = s.option(form.Value, 'start', _('From'));
		o.placeholder = '22:00';
		o.rmempty = false;
		o.validate = hhmm;

		o = s.option(form.Value, 'end', _('To'));
		o.placeholder = '07:00';
		o.rmempty = false;
		o.validate = hhmm;
		o.description = _('If "To" is earlier than "From" the window ends the next day. Equal times mean the whole day.');

		o = s.option(form.MultiValue, 'day', _('Days'), _('The day the window starts on. Empty means every day.'));
		DAYS.forEach(d => o.value(d[0], d[1]));
		o.textvalue = sid => {
			const v = uci.get('netcurfew', sid, 'day') || [];
			return [ v.length == 0 || v.length == 7 ? _('every day') : DAYS.filter(d => v.includes(d[0])).map(d => d[1]).join(', ') ];
		};

		o = s.option(form.Value, 'date_from', _('Valid from'), _('Optional, YYYY-MM-DD.'));
		o.modalonly = true;
		o.validate = ymd;
		o.placeholder = '2027-06-01';

		o = s.option(form.Value, 'date_to', _('Valid until'), _('Optional, YYYY-MM-DD, inclusive.'));
		o.modalonly = true;
		o.validate = ymd;
		o.placeholder = '2027-08-31';

		o = s.option(form.ListValue, 'presence_device', _('Only when device'),
			_('Optional: the schedule applies only while this device is at home (connected) or away.'));
		o.modalonly = true;
		o.value('', _('— any time —'));
		devices.forEach(d => o.value(d.mac, '%s (%s)'.format(d.label || d.hostname || _('no name'), d.mac.toUpperCase())));

		o = s.option(form.ListValue, 'presence_state', _('is'));
		o.modalonly = true;
		o.value('home', _('at home (connected)'));
		o.value('away', _('away (not connected)'));
		o.depends({ presence_device: '', '!reverse': true });

		s = m.section(form.GridSection, 'group', _('Device groups'),
			_('Devices are assigned to groups on the Devices page. Deleting a group leaves its devices unassigned.'));
		s.anonymous = false;
		s.addremove = true;
		s.addbtntitle = _('Add group');
		s.nodescriptions = true;
		s.sectiontitle = sid => gname(sid);
		s.modaltitle = sid => _('Group') + ': ' + gname(sid);

		o = s.option(form.Value, 'title', _('Name'));
		o.modalonly = true;

		o = s.option(form.Value, 'icon', _('Icon'), _('An emoji shown next to the group name. Pick one or type your own.'));
		o.modalonly = true;
		o.value('', _('— none —'));
		nc.ICONS.forEach(i => o.value(i, i));
		o.validate = (sid, v) => v.length <= 16 || _('Too long');

		o = s.option(form.DummyValue, '_id', _('ID'), _('Latin letters, digits and _; used in schedules.'));
		o.modalonly = false;
		o.textvalue = sid => [ E('code', {}, [ sid ]) ];
		o.rmempty = false;

		// Daily limits need the optional statistics (Settings): hidden without them.
		if (uci.get('netcurfew', 'global', 'stats') == '1') {
			o = s.option(form.DummyValue, '_limit', _('Daily limit'));
			o.modalonly = false;
			o.textvalue = sid => {
				const w = +uci.get('netcurfew', sid, 'limit_weekday') || 0, e = +uci.get('netcurfew', sid, 'limit_weekend') || 0;
				if (!w && !e) return [ '—' ];
				return [ '%s / %s'.format(w ? dur(w) : '∞', e ? dur(e) : '∞') ];
			};

			o = s.option(form.Value, 'limit_weekday', _('Daily limit Mon–Fri, minutes'),
				_('How long the internet may be used per day. A minute counts when a device really uses the internet (see the activity threshold in Settings). Empty: no limit.'));
			o.modalonly = true;
			o.placeholder = _('no limit');
			o.validate = minutesOrEmpty;

			o = s.option(form.Value, 'limit_weekend', _('Daily limit Sat–Sun, minutes'));
			o.modalonly = true;
			o.placeholder = _('no limit');
			o.validate = minutesOrEmpty;

			o = s.option(form.ListValue, 'limit_per', _('The limit applies to'),
				_('"Each device": every device of the group has its own daily time. "The whole group": all devices share it — make a group per child for one budget per child.'));
			o.modalonly = true;
			o.value('device', _('each device'));
			o.value('group', _('the whole group'));
			o.default = 'device';
		}

		o = s.option(form.DummyValue, '_count', _('Devices'));
		o.modalonly = false;
		o.textvalue = sid => {
			const g = (st.groups || []).find(g => g.id == sid);
			return [ String(g ? g.devices : 0) ];
		};

		return m.render();
	}
});
