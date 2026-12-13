'use strict';
'require baseclass';

// Shared helpers for the NetCurfew views: the On/Off header above the tab
// menu, group icons and 24-hour time formatting.

const CSS = [
	'#netcurfew-header { display: flex; align-items: center; gap: 12px; margin: 0 0 10px; }',
	'#netcurfew-header .nc-name { font-size: 1.6em; font-weight: bold; }',
	'#netcurfew-header .nc-state { display: inline-flex; align-items: center; gap: 7px; font-size: 1.15em; font-weight: bold; }',
	'#netcurfew-header .nc-dot { width: 12px; height: 12px; border-radius: 50%; display: inline-block; }',
	'#netcurfew-header .nc-on .nc-dot { background: #22b14c; animation: nc-pulse 1.6s ease-out infinite; }',
	'#netcurfew-header .nc-on { color: #1d8f3f; }',
	'#netcurfew-header .nc-off .nc-dot { background: #d9534f; }',
	'#netcurfew-header .nc-off { color: #b52b27; }',
	'@keyframes nc-pulse {',
	'  0% { box-shadow: 0 0 0 0 rgba(34,177,76,.65); }',
	'  70% { box-shadow: 0 0 0 9px rgba(34,177,76,0); }',
	'  100% { box-shadow: 0 0 0 0 rgba(34,177,76,0); }',
	'}',
].join('\n');

const UNASSIGNED_ICON = '❔';

function pad(n) { return String(n).padStart(2, '0'); }

return baseclass.extend({
	UNASSIGNED_ICON: UNASSIGNED_ICON,

	// Suggested icons for the group editor; any text may be entered.
	ICONS: [ '🧒', '👧', '👦', '🧑', '👪', '🎓', '🎮', '📺', '🏠', '💡', '📡', '🖨️', '💻', '📱', '🛡️', '👤' ],

	// Puts "NetCurfew ● On/Off" above the tab menu (or on top of the page
	// when the theme has no #tabmenu) and keeps it in sync on later calls.
	header(enabled) {
		let box = document.getElementById('netcurfew-header');
		if (!box) {
			box = E('div', { id: 'netcurfew-header' });
			document.head.appendChild(E('style', { id: 'netcurfew-header-css' }, [ CSS ]));
			const tabs = document.getElementById('tabmenu');
			const main = document.getElementById('view') || document.getElementById('maincontent');
			if (tabs && tabs.parentNode)
				tabs.parentNode.insertBefore(box, tabs);
			else if (main && main.parentNode)
				main.parentNode.insertBefore(box, main);
			else
				return;
		}
		const on = !!enabled;
		box.replaceChildren(
			E('span', { class: 'nc-name' }, [ 'NetCurfew' ]),
			E('span', { class: 'nc-state ' + (on ? 'nc-on' : 'nc-off'),
				title: on ? _('Filtering is enabled') : _('Filtering is disabled') }, [
				E('span', { class: 'nc-dot' }),
				on ? 'On' : 'Off'
			]));
	},

	groupName(g) {
		if (!g) return UNASSIGNED_ICON + ' ' + _('Not assigned');
		return (g.icon ? g.icon + ' ' : '') + (g.title || g.id);
	},

	time(ts) {
		const d = new Date(ts * 1000);
		return pad(d.getHours()) + ':' + pad(d.getMinutes());
	},

	date(ts) {
		const d = new Date(ts * 1000), now = new Date();
		const s = pad(d.getDate()) + '.' + pad(d.getMonth() + 1);
		return d.getFullYear() == now.getFullYear() ? s : s + '.' + d.getFullYear();
	},

	// "today 14:05" / "12.12 09:30" / "12.12.2025 09:30"
	stamp(ts) {
		if (!ts) return '—';
		const d = new Date(ts * 1000);
		if (d.toDateString() == new Date().toDateString())
			return _('today %s').format(this.time(ts));
		return this.date(ts) + ' ' + this.time(ts);
	}
});
