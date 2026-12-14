'use strict';
'require view';
'require form';
'require rpc';
'require ui';
'require tools.widgets as widgets';
'require poll';
'require netcurfew.common as nc';

const callStatus = rpc.declare({ object: 'luci.netcurfew', method: 'status', expect: { '': {} } });
const callOuiUpdate = rpc.declare({ object: 'luci.netcurfew', method: 'oui_update', expect: { '': {} } });
const callOffloadDisable = rpc.declare({ object: 'luci.netcurfew', method: 'offload_disable', expect: { '': {} } });

return view.extend({
	load() { return callStatus(); },

	render(st) {
		nc.header(st.enabled, st.version);
		poll.add(() => callStatus().then(r => nc.header(r.enabled, r.version)), 10);

		const m = new form.Map('netcurfew', '');

		const s = m.section(form.NamedSection, 'global', 'global');

		let o = s.option(form.Flag, 'enabled', _('Enable'),
			_('Off: internet is not restricted, devices are still discovered.'));
		o.rmempty = false;

		o = s.option(form.Flag, 'block_unassigned', _('Unassigned devices have no internet'),
			_('Recommended. A new device, or a phone that changed its private MAC address, gets internet only after it is assigned to a group. Pausing schedules does not lift this.'));
		o.rmempty = false;
		o.default = '1';

		o = s.option(widgets.NetworkSelect, 'interface', _('Networks'),
			_('Local networks whose devices are controlled.'));
		o.multiple = true;
		o.nocreate = true;
		o.default = 'lan';
		o.rmempty = false;

		o = s.option(form.Flag, 'stats', _('Statistics and daily limits'),
			_('Counts how long and how much each device uses the internet. Needed for daily limits. Kept for 14 days, saved to flash once an hour.'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'activity_kb', _('Activity threshold, KB per minute'),
			_('A minute counts as internet use when the device sent and received at least this much. Background traffic of an idle phone stays below 100 KB; video, games and browsing are far above.'));
		o.placeholder = '100';
		o.datatype = 'range(1,100000)';
		o.depends('stats', '1');

		o = s.option(form.Flag, 'vendor_lookup', _('Show device vendor'),
			_('Looks up the vendor by MAC address in a local database.'));
		o.default = '1';

		o = s.option(form.Button, '_oui', _('Vendor database'));
		o.inputtitle = st.oui && st.oui.present ? _('Update') : _('Download');
		o.inputstyle = 'action';
		o.description = st.oui && st.oui.present
			? _('Installed: %s, %d KB.').format(nc.date(st.oui.mtime), Math.round(st.oui.size / 1024))
			: _('Not installed. About 450 KB of flash, downloaded from wireshark.org.');
		o.onclick = () => callOuiUpdate().then(() =>
			ui.addNotification(null, E('p', {}, [ _('Download started. Vendors appear within a minute.') ]), 'info'));

		const off = st.offload || {};
		if (off.sw) {
			o = s.option(form.Button, '_offload', _('Flow offloading'));
			o.inputtitle = _('Turn offloading off');
			o.inputstyle = 'negative';
			o.description = (off.hw ? _('Hardware flow offloading is on.') : _('Software flow offloading is on.')) + ' ' +
				_('Accelerated connections bypass the firewall, NetCurfew included. NetCurfew reloads the firewall each time a device loses access, so its open connections are cut too.') +
				' ' + _('Statistics and daily limits miss accelerated traffic too.') +
				(off.flushed ? ' ' + _('Last reload: %s.').format(nc.stamp(off.flushed)) : '');
			o.onclick = () => {
				if (!confirm(_('Turn off flow offloading in the firewall settings? The firewall is reloaded, open connections stay.')))
					return;
				return callOffloadDisable().then(() => window.location.reload());
			};
		} else {
			o = s.option(form.DummyValue, '_offload', _('Flow offloading'));
			o.cfgvalue = () => _('Off: NetCurfew sees every connection.');
		}

		return m.render();
	}
});
