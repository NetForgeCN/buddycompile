'require baseclass';
'require view.oxidns.styles as styles';

/*
 * OxiDNS Console - lightweight view shell.
 *
 * The old shell carried a brand bar + global status strip (service/core/boot/
 * WebUI) that polled luci.oxidns.status. That row was removed: status belongs
 * to the Runtime/Overview page, where it is rendered by the view itself with
 * richer information. Every view keeps its native LuCI page heading; wrap()
 * only injects the data-visualisation stylesheet, scopes the content under
 * .oxidns-ui so the CSS cannot leak into the surrounding theme, and renders a
 * single top-level navigation strip.
 *
 * Navigation model (two distinct layers, do not conflate):
 *   1. Framework layer - the LuCI theme's top menu + the side menu built from
 *      menu.d. Owned by the theme; views cannot and must not replace it.
 *   2. Plugin layer - the top horizontal tab strip injected here. It is the
 *      primary in-page entry to the six OxiDNS modules and links to the
 *      existing views (with a #hash to land on the right in-page tab).
 *
 * The strip deliberately does NOT add a second left sidebar: that would
 * duplicate the framework's own side menu and eat the narrow content width of
 * router management UIs. It follows the same cbi-tabmenu idiom as tabs.js.
 *
 * Every existing view, tab, RPC, UCI key, ACL and warm-keeper behaviour is
 * left untouched; this module only adds presentation-level navigation.
 */

/* Plugin-layer top navigation. Each href targets a real view; the optional
 * #fragment lands on the existing in-page tab that owns that function. Cache
 * entries live in metrics' Domains tab; fixed/dynamic prewarm lives in the
 * config view's Prewarm tab. No new pages or RPCs are introduced. */
var TOPNAV = [
	{ key: 'overview',    label: '总览',        href: 'overview' },
	{ key: 'analytics',   label: '查询与统计',  href: 'metrics' },
	{ key: 'cache',       label: '缓存管理',    href: 'metrics#domains' },
	{ key: 'warming',     label: '域名预热',    href: 'config#prewarm' },
	{ key: 'diagnostics', label: '诊断与日志',  href: 'logs' },
	{ key: 'system',      label: '系统与配置',  href: 'config' }
];

/* Map the current view (+ in-page hash) to one of the six modules so exactly
 * one top tab is highlighted. The active key passed to wrap() is the view id
 * ('overview' | 'metrics' | 'logs' | 'config'); the hash is the tab id that
 * tabs.js maintains. */
function moduleFor(active) {
	var hash = (window.location.hash || '').replace(/^#/, '');
	switch (active) {
	case 'overview':
		return 'overview';
	case 'metrics':
		return (hash === 'domains' || hash === 'records') ? 'cache' : 'analytics';
	case 'logs':
		return 'diagnostics';
	case 'config':
		return (hash === 'prewarm') ? 'warming' : 'system';
	default:
		return 'overview';
	}
}

/* In-page tab switches update the hash without reloading the view, so refresh
 * the top-tab highlight on hashchange. Bind once per document. */
var hashBound = false;
function bindHashHighlight() {
	if (hashBound)
		return;
	hashBound = true;
	window.addEventListener('hashchange', function() {
		var main = document.querySelector('.ox-shell-main[data-active]');
		var nav = document.querySelector('.ox-topnav');
		if (!main || !nav)
			return;
		var cur = moduleFor(main.getAttribute('data-active'));
		Array.prototype.forEach.call(nav.querySelectorAll('.ox-topnav-link'), function(a) {
			a.classList.toggle('active', a.getAttribute('data-key') === cur);
		});
	});
}

function buildTopNav(active) {
	var cur = moduleFor(active);
	var links = TOPNAV.map(function(n) {
		return E('a', {
			'href': L.url('admin/services/oxidns/' + n.href),
			'class': 'ox-topnav-link' + (n.key === cur ? ' active' : ''),
			'data-key': n.key
		}, n.label);
	});
	bindHashHighlight();
	return E('nav', {
		'class': 'ox-topnav',
		'role': 'navigation',
		'aria-label': 'OxiDNS'
	}, links);
}

function wrap(active, content) {
	styles.inject();
	var nodes = Array.isArray(content) ? content : [ content ];
	/* LuCI's E()/DOM.create() only consumes arguments[2] as the child node(s):
	 * any fourth argument is silently dropped. Group nav + main into a single
	 * array so both survive, otherwise the main content (and every metric
	 * card) disappears from the rendered view. */
	var shell = E('div', { 'class': 'ox-shell' }, [
		buildTopNav(active),
		E('main', { 'class': 'ox-shell-main', 'data-active': active }, nodes)
	]);
	return styles.scope(shell);
}

return baseclass.extend({
	wrap: wrap
});
