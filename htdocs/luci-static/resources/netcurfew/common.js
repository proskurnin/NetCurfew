'use strict';
'require baseclass';
'require ui';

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
	'#netcurfew-header .nc-ver { font: 600 13px monospace; color: #666; background: #eef0f4; border: 1px solid #d6dae3; border-radius: 99px; padding: 2px 10px; text-decoration: none; cursor: pointer; }',
	'#netcurfew-header .nc-ver:hover { background: #e2e6f0; color: #222; }',
	'.nc-notes h4 { margin: 14px 0 6px; font-size: 1.05em; }',
	'.nc-notes h4 small { color: #888; font-weight: normal; margin-left: 8px; }',
	'.nc-notes ul { margin: 0 0 6px 1.2em; padding: 0; }',
	'.nc-notes li { margin: 3px 0; }',
	'.nc-notes .nc-cur { color: #1d8f3f; font-size: .8em; margin-left: 8px; }',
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
	header(enabled, version) {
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
			]),
			version ? E('a', { class: 'nc-ver', href: '#', title: _('Release notes'),
				click: ev => { ev.preventDefault(); this.releaseNotes(version); } }, [ 'v' + version ]) : '');
	},

	// Release notes from releases.json shipped with the UI, in the page language.
	releaseNotes(version) {
		const lang = (document.documentElement.getAttribute('lang') || 'en').toLowerCase().startsWith('ru') ? 'ru' : 'en';
		const close = E('div', { class: 'right' }, [ E('button', { class: 'cbi-button', click: () => ui.hideModal() }, [ _('Close') ]) ]);
		ui.showModal(_('NetCurfew release notes'), [ E('p', { class: 'spinning' }, [ _('Loading…') ]) ]);
		return fetch(L.resource('netcurfew/releases.json') + '?v=' + encodeURIComponent(version), { cache: 'no-cache' })
			.then(r => r.json())
			.then(data => {
				const rel = (data && data.releases) || [];
				const body = E('div', { class: 'nc-notes' });
				if (rel.length && rel[0].version != version)
					body.appendChild(E('p', { class: 'alert-message warning' }, [
						_('The page is version %s, the service is version %s. Reload the page or reinstall.').format(rel[0].version, version) ]));
				rel.forEach(r => {
					const notes = (r.notes && (r.notes[lang] || r.notes.en)) || [];
					body.appendChild(E('h4', {}, [ 'v' + r.version,
						E('small', {}, [ r.date || '' ]),
						r.version == version ? E('span', { class: 'nc-cur' }, [ _('installed') ]) : '' ]));
					body.appendChild(E('ul', {}, notes.map(n => E('li', {}, [ n ]))));
				});
				body.appendChild(E('p', {}, [ E('a', { href: 'https://github.com/proskurnin/NetCurfew', target: '_blank', rel: 'noopener' }, [ 'github.com/proskurnin/NetCurfew' ]) ]));
				ui.showModal(_('NetCurfew release notes'), [ body, close ]);
			})
			.catch(() => ui.showModal(_('NetCurfew release notes'), [ E('p', {}, [ _('Could not load release notes.') ]), close ]));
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
