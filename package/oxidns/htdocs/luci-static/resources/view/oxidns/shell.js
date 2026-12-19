'require baseclass';
'require rpc';
'require view.oxidns.styles as styles';

/*
 * OxiDNS Console - unified application shell.
 *
 * Every top-level view is rendered inside one consistent frame: a brand bar,
 * a global status strip, a workspace navigation and a compact footer. This is
 * what turns four independent LuCI pages into a single, coherent product.
 *
 * The shell pulls runtime status on its own so a view only has to call
 * shell.wrap(activeKey, content). Status refresh is best-effort and never
 * blocks or breaks the underlying page.
 */

var callStatus = rpc.declare({
	object: 'luci.oxidns',
	method: 'status',
	expect: {}
});

/* Workspace labels used by the brand bar to show the current location.
 * Names mirror the LuCI side-menu entries exactly (Runtime / Metrics /
 * Diagnostics / Configuration) so the same feature has one name everywhere.
 * Navigation itself lives only in the LuCI side menu — no duplicate bar. */
var WORKSPACES = [
	{ key: 'overview', title: _('Runtime') },
	{ key: 'metrics',  title: _('Metrics') },
	{ key: 'logs',     title: _('Diagnostics') },
	{ key: 'config',   title: _('Configuration') }
];

function workspaceByKey(key) {
	for (var i = 0; i < WORKSPACES.length; i++) {
		if (WORKSPACES[i].key === key)
			return WORKSPACES[i];
	}
	return null;
}

function dash(value) {
	return (value === 0 || value) ? String(value) : '\u2014';
}

function serviceRunning(status) {
	return !!(status && status.service_status && status.service_status.running);
}

function coreInstalled(status) {
	return !!(status && status.core && status.core.installed);
}

function coreVersion(status) {
	return (status && status.core && status.core.version) || '';
}

function statusTone(status) {
	if (!status || status.ok === false)
		return 'bad';
	if (!coreInstalled(status))
		return 'warn';
	if (!serviceRunning(status))
		return 'warn';
	return 'good';
}

function statusText(status) {
	if (!status || status.ok === false)
		return _('Backend unavailable');
	if (!coreInstalled(status))
		return _('Core not installed');
	if (!serviceRunning(status))
		return _('Service stopped');
	return _('Running');
}

/* ---- brand bar -------------------------------------------------------- */

/* The current shell instance owns the status nodes. paintStatus() must update
 * the strip the user is actually looking at, not whichever element a global
 * document.getElementById('ox-shell-metric-*') happens to find first. LuCI can
 * keep a previous view's DOM around while a new one mounts, and both strips
 * carry the same ids; repainting the stale one makes the Refresh button look
 * dead. Keep per-instance node references instead. */
var activeShell = null;

function buildBrand(active) {
	var current = workspaceByKey(active);
	var title = current ? current.title : _('Console');
	var pill = E('span', {
		'id': 'ox-shell-status-pill',
		'class': 'ox-shell-status-pill tone-bad',
		'data-tone': 'bad'
	}, _('Checking...'));
	activeShell.pill = pill;

	return E('div', { 'class': 'ox-shell-brand' }, [
		E('a', {
			'class': 'ox-shell-logo',
			'href': L.url('admin/services/oxidns/overview'),
			'title': _('OxiDNS Console')
		}, [
			E('span', { 'class': 'ox-shell-logo-mark' }, 'O'),
			E('span', { 'class': 'ox-shell-logo-text' }, 'OxiDNS')
		]),
		E('div', { 'class': 'ox-shell-brand-sep' }),
		E('div', { 'class': 'ox-shell-brand-title' }, [
			E('span', { 'class': 'ox-shell-brand-eyebrow' }, _('Console')),
			E('span', { 'class': 'ox-shell-brand-current' }, title)
		]),
		E('div', { 'class': 'ox-shell-status' }, [
			E('span', { 'class': 'ox-shell-status-label' }, _('Fleet health')),
			pill
		])
	]);
}

/* ---- global status strip --------------------------------------------- */

function buildStatusStrip() {
	var nodes = activeShell;
	function cell(key, label) {
		var value = E('span', { 'id': 'ox-shell-metric-' + key, 'class': 'ox-shell-metric-value' }, '\u2014');
		nodes.cells[key] = value;
		return E('div', { 'class': 'ox-shell-metric' }, [
			E('span', { 'class': 'ox-shell-metric-label' }, label),
			value
		]);
	}

	/* Status is fetched once on mount; the user refreshes it explicitly. */
	var refreshBtn = E('button', {
		'type': 'button',
		'class': 'btn cbi-button cbi-button-neutral ox-shell-refresh',
		'title': _('Refresh status'),
		'click': function() { return refreshStatus(); }
	}, _('Refresh'));
	nodes.refresh = refreshBtn;

	return E('div', { 'class': 'ox-shell-strip' }, [
		cell('service', _('Service')),
		cell('core', _('Core')),
		cell('boot', _('Start on boot')),
		cell('webui', _('WebUI')),
		E('div', { 'class': 'ox-shell-metric ox-shell-metric-action' }, refreshBtn)
	]);
}

function paintStatus(status, nodes) {
	nodes = nodes || activeShell;
	if (!nodes)
		return;

	var tone = statusTone(status);
	var pill = nodes.pill;
	if (pill) {
		pill.className = 'ox-shell-status-pill tone-' + tone;
		pill.setAttribute('data-tone', tone);
		pill.textContent = statusText(status);
	}

	var boot = status && status.service_status && status.service_status.enabled;
	var webui = status && status.webui && status.webui.installed;
	var fields = {
		'service': serviceRunning(status) ? _('Running') : _('Stopped'),
		'core': coreInstalled(status) ? (coreVersion(status) || _('Installed')) : _('Not installed'),
		'boot': boot ? _('Yes') : _('No'),
		'webui': webui ? _('Installed') : _('Not installed')
	};

	Object.keys(fields).forEach(function(key) {
		var node = nodes.cells && nodes.cells[key];
		if (node)
			node.textContent = fields[key];
	});
}

function setRefreshBusy(busy, nodes) {
	nodes = nodes || activeShell;
	if (!nodes || !nodes.refresh)
		return;
	var btn = nodes.refresh;
	btn.disabled = !!busy;
	btn.classList.toggle('is-busy', !!busy);
	btn.textContent = busy ? _('Refreshing...') : _('Refresh');
	btn.title = busy ? _('Refreshing status...') : _('Refresh status');
}

function paintFailure(nodes) {
	nodes = nodes || activeShell;
	if (!nodes)
		return;
	paintStatus(null, nodes);
}

function refreshStatus() {
	var nodes = activeShell;
	if (!nodes)
		return Promise.resolve();
	/* One in-flight request per shell instance, so a stale view never blocks
	 * the freshly mounted one (and vice versa). */
	if (nodes.inFlight)
		return nodes.inFlight;
	setRefreshBusy(true, nodes);
	nodes.inFlight = Promise.resolve(callStatus()).then(function(status) {
		if (!status || status.ok === false)
			throw status || {};
		paintStatus(status, nodes);
	}).catch(function() {
		paintFailure(nodes);
	}).then(function() {
		setRefreshBusy(false, nodes);
		nodes.inFlight = null;
	});
	return nodes.inFlight;
}

/* ---- footer ----------------------------------------------------------- */

function buildFooter() {
	return E('div', { 'class': 'ox-shell-footer' }, [
		E('span', {}, _('Local-first DNS control for OpenWrt')),
		E('span', { 'class': 'ox-shell-footer-sep' }, '\u00B7'),
		E('span', {}, _('Use Refresh to update the status above'))
	]);
}

/* ---- public API ------------------------------------------------------- */

function wrap(active, content) {
	styles.inject();

	var nodes = Array.isArray(content) ? content : [ content ];
	/* Per-instance references to the status strip. paintStatus()/refreshStatus()
	 * must update exactly the DOM this shell owns; a global getElementById()
	 * can hit a previous view's stale strip when LuCI keeps both in the DOM. */
	var statusNodes = { refresh: null, pill: null, cells: {}, inFlight: null };
	/* Point the module-level fallback at this instance before building, so
	 * buildBrand()/buildStatusStrip() register their nodes on this shell and
	 * the public refreshStatus() API acts on the visible strip. */
	activeShell = statusNodes;
	/* Navigation lives in one place only: the LuCI side menu. The shell used
	 * to render a second four-item workspace bar that duplicated those exact
	 * routes; it is gone so there is a single, unambiguous navigation. */
	var shell = E('div', { 'class': 'ox-shell' }, [
		/* Use a div, not <header>: the LuCI theme styles every <header> as a
		 * sticky, z-indexed navbar. A <header> here becomes a second sticky
		 * bar that paints over the top navigation dropdown. */
		E('div', { 'class': 'ox-shell-top' }, [
			buildBrand(active),
			buildStatusStrip()
		]),
		E('main', { 'class': 'ox-shell-main' }, nodes),
		buildFooter()
	]);

	/* Status is decorative context: fetch after mount, never block the view. */
	window.setTimeout(refreshStatus, 0);

	return styles.scope(shell);
}

return baseclass.extend({
	wrap: wrap,
	workspaces: function() { return WORKSPACES.slice(); },
	refreshStatus: refreshStatus
});
