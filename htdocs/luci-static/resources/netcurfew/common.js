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
	'.nc-menu { position: absolute; z-index: 2000; min-width: 13em; background: #fff; color: #222; border: 1px solid #ccd; border-radius: 6px; box-shadow: 0 6px 24px rgba(0,0,0,.18); padding: 4px 0; font-size: 13px; }',
	'.nc-menu .nc-mh { padding: 6px 12px 4px; color: #888; font-size: 12px; font-weight: 600; text-transform: uppercase; letter-spacing: .03em; }',
	'.nc-menu .nc-mi { display: block; width: 100%; text-align: left; background: none; border: 0; padding: 7px 14px; cursor: pointer; color: inherit; font: inherit; }',
	'.nc-menu .nc-mi:hover, .nc-menu .nc-mi:focus { background: #eef3ff; outline: none; }',
	'.nc-menu .nc-sep { height: 1px; background: #e5e7eb; margin: 4px 0; }',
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

	// A small drop-down menu next to `anchor`. items: { title } for a heading,
	// '-' for a separator, { label, click } for an action.
	menu(anchor, items) {
		const prev = document.querySelector('.nc-menu');
		if (prev) { prev._close(); if (prev._anchor === anchor) return; }
		const box = E('div', { class: 'nc-menu', role: 'menu' });
		const close = () => {
			box.remove();
			document.removeEventListener('mousedown', outside, true);
			document.removeEventListener('keydown', esc, true);
			window.removeEventListener('resize', close);
		};
		const outside = ev => { if (!box.contains(ev.target) && ev.target !== anchor && !anchor.contains(ev.target)) close(); };
		const esc = ev => { if (ev.key == 'Escape') { close(); anchor.focus(); } };
		items.filter(i => i).forEach(i => {
			if (i === '-') box.appendChild(E('div', { class: 'nc-sep' }));
			else if (i.title) box.appendChild(E('div', { class: 'nc-mh' }, [ i.title ]));
			else box.appendChild(E('button', { class: 'nc-mi', role: 'menuitem', click: ev => { ev.preventDefault(); close(); i.click(); } }, [ i.label ]));
		});
		box._close = close;
		box._anchor = anchor;
		document.body.appendChild(box);
		const r = anchor.getBoundingClientRect();
		const w = box.offsetWidth, h = box.offsetHeight;
		let left = r.right + window.scrollX - w, top = r.bottom + window.scrollY + 4;
		if (left < 4) left = Math.max(4, r.left + window.scrollX);
		if (r.bottom + h + 8 > window.innerHeight && r.top > h + 8) top = r.top + window.scrollY - h - 4;
		box.style.left = left + 'px';
		box.style.top = top + 'px';
		document.addEventListener('mousedown', outside, true);
		document.addEventListener('keydown', esc, true);
		window.addEventListener('resize', close);
		const first = box.querySelector('.nc-mi');
		if (first) first.focus();
	},

	// "07:00" when it is within the next 20 hours, otherwise "14.12 07:00".
	until(ts, now) {
		if (!ts) return '';
		now = now || Date.now() / 1000;
		return ts - now < 20 * 3600 ? this.time(ts) : this.date(ts) + ' ' + this.time(ts);
	},

	// 45 -> "45 min", 80 -> "1 h 20 min", 120 -> "2 h"
	dur(min) {
		min = Math.max(0, Math.round(min || 0));
		const h = Math.floor(min / 60), m = min % 60;
		if (!h) return _('%d min').format(m);
		return m ? _('%d h %d min').format(h, m) : _('%d h').format(h);
	},

	// 1536 -> "1.5 KB" ... in the page language
	bytes(n) {
		const u = [ _('B'), _('KB'), _('MB'), _('GB'), _('TB') ];
		let i = 0;
		n = +n || 0;
		while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
		return (i && n < 10 ? n.toFixed(1) : Math.round(n)) + ' ' + u[i];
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
