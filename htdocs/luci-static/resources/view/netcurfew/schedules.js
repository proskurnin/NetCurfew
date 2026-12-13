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

		const m = new form.Map('netcurfew', '',
			_('A schedule restricts the selected groups. "No internet during this time" blocks inside the time window, "Internet only during this time" blocks outside it. Several schedules may apply to one group; the group has no internet if any of them restricts it. Optional conditions: date range and presence of a device (e.g. restrict kids only while parents are away).'));

		let s = m.section(form.GridSection, 'schedule', _('Schedules'));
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

		o = s.option(form.DummyValue, '_count', _('Devices'));
		o.modalonly = false;
		o.textvalue = sid => {
			const g = (st.groups || []).find(g => g.id == sid);
			return [ String(g ? g.devices : 0) ];
		};

		return m.render();
	}
});
