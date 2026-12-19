#!/usr/bin/env node
// Runtime regression for the console shell's Refresh button.
//
// The old shell painted status via document.getElementById('ox-shell-metric-*').
// LuCI keeps a previous view's DOM around while a new one mounts, and both
// strips carry the same ids, so a click could repaint the stale (hidden) strip
// and look completely dead. This harness mounts two shells, clicks Refresh on
// the visible one, and asserts that only the visible strip re-fetches status
// and repaints — with busy feedback in between.
//
// Usage:
//   LUCI_RES=/path/to/luci-base/htdocs/luci-static/resources \
//     node scripts/shell-refresh-check.mjs
//
// Exits 2 when jsdom/LUCI_RES are missing so CI machines without the harness
// skip rather than fake a pass.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const RES = '/luci-static/resources';
const VIEWS = path.join(HERE, '..', 'htdocs', 'luci-static', 'resources', 'view', 'oxidns');

function skip(msg) { console.error(`SKIP ${msg}`); process.exit(2); }

let JSDOM, VirtualConsole;
try { ({ JSDOM, VirtualConsole } = await import('jsdom')); }
catch (e) { skip('jsdom is not installed'); }

const LUCI_RES = process.env.LUCI_RES;
if (!LUCI_RES || !fs.existsSync(path.join(LUCI_RES, 'luci.js')))
	skip('set LUCI_RES to luci-base/htdocs/luci-static/resources');

// Mutable status: the visible shell must repaint from the *current* value.
let statusState = {
	ok: true,
	core: { installed: true, version: '1.7.1' },
	service_status: { running: false, enabled: true },
	webui: { installed: true }
};
let statusCalls = 0;
const calls = [];

function ubusReply(obj, method) {
	switch (`${obj}.${method}`) {
	case 'session.access': return { access: true };
	case 'session.login': return { ubus_rpc_session: 'x', timeout: 300, expires: 9999999999 };
	case 'luci.getFeatures': return {};
	case 'luci.oxidns.status':
		statusCalls++;
		return JSON.parse(JSON.stringify(statusState));
	default: return {};
	}
}

// ---- stage a webroot with the real LuCI client + our views ----
const WEB = fs.mkdtempSync(path.join(os.tmpdir(), 'luci-oxidns-shell-'));
const resDir = path.join(WEB, RES);
fs.mkdirSync(path.join(resDir, 'view'), { recursive: true });
for (const f of fs.readdirSync(LUCI_RES)) {
	if (f.endsWith('.js'))
		fs.copyFileSync(path.join(LUCI_RES, f), path.join(resDir, f));
	else if (f === 'tools')
		fs.cpSync(path.join(LUCI_RES, f), path.join(resDir, f), { recursive: true });
}
fs.cpSync(VIEWS, path.join(resDir, 'view', 'oxidns'), { recursive: true });

function route(url, body) {
	const u = new URL(url, 'http://127.0.0.1');
	if (u.pathname.startsWith(RES)) {
		const rel = u.pathname.slice(RES.length).replace(/^\//, '');
		const file = path.join(resDir, rel);
		return fs.existsSync(file)
			? { status: 200, text: fs.readFileSync(file, 'utf8') }
			: { status: 404, text: '' };
	}
	if (u.pathname.indexOf('/ubus') !== -1) {
		const req = JSON.parse(body);
		const one = r => {
			const p = r.params || [];
			calls.push([p[1], p[2]]);
			return { jsonrpc: '2.0', id: r.id, result: [0, ubusReply(p[1], p[2], p[3] || {})] };
		};
		return { status: 200, text: JSON.stringify(Array.isArray(req) ? req.map(one) : one(req)) };
	}
	return { status: 404, text: '' };
}

class FakeXHR {
	constructor() {
		this.readyState = 0; this.status = 0; this.statusText = '';
		this.responseText = ''; this.response = null; this.responseType = '';
		this.timeout = 0; this._listeners = {};
	}
	addEventListener(t, fn) { (this._listeners[t] ||= []).push(fn); }
	removeEventListener(t, fn) { this._listeners[t] = (this._listeners[t] || []).filter(f => f !== fn); }
	open(m, url) { this._method = m; this._url = url; this.readyState = 1; }
	setRequestHeader() {}
	getAllResponseHeaders() { return 'content-type: application/json\r\n'; }
	getResponseHeader() { return null; }
	overrideMimeType() {}
	abort() {}
	send(body) {
		let r;
		try { r = route(this._url, body || ''); }
		catch (e) { r = { status: 500, text: String(e) }; }
		setTimeout(() => {
			this.readyState = 4; this.status = r.status;
			this.statusText = r.status === 200 ? 'OK' : 'Error';
			this.responseText = r.text;
			this.response = this.responseType === 'json' ? JSON.parse(r.text || 'null') : r.text;
			const ev = { target: this, type: 'readystatechange' };
			if (typeof this.onreadystatechange === 'function') this.onreadystatechange(ev);
			for (const fn of (this._listeners.readystatechange || [])) fn(ev);
			if (typeof this.onload === 'function') this.onload({ target: this, type: 'load' });
			for (const fn of (this._listeners.load || [])) fn({ target: this, type: 'load' });
		}, 0);
	}
}

// ---- harness ----
const results = [];
const check = (name, ok, detail) => {
	results.push({ name, ok, detail });
	console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}${detail ? ` :: ${detail}` : ''}`);
};
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function waitFor(pred, timeout = 3000) {
	const end = Date.now() + timeout;
	while (Date.now() < end) { if (pred()) return true; await sleep(25); }
	return false;
}

const virtualConsole = new VirtualConsole();
virtualConsole.on('jsdomError', e => {
	if (!/Not implemented/.test(e.message)) console.error('jsdomError:', e.message);
});

const dom = new JSDOM(`<!DOCTYPE html><html><head>
<script src="${RES}/luci.js?v=test"></script>
</head><body><div id="maincontent"><div id="view"></div></div>
<div id="mainmenu"></div><div id="tabmenu"></div></body></html>`, {
	url: 'http://127.0.0.1/cgi-bin/luci/admin/services/oxidns/overview',
	runScripts: 'dangerously',
	pretendToBeVisual: true,
	virtualConsole,
	beforeParse(window) {
		window.XMLHttpRequest = FakeXHR;
		window.matchMedia = window.matchMedia || (() => ({
			matches: false, addListener() {}, removeListener() {},
			addEventListener() {}, removeEventListener() {}
		}));
	}
});

const { window } = dom;
const { document } = window;
window.eval(fs.readFileSync(path.join(resDir, 'luci.js'), 'utf8'));
window.eval(fs.readFileSync(path.join(resDir, 'cbi.js'), 'utf8'));

const L = new window.LuCI({
	resource: RES, scriptname: '/cgi-bin/luci',
	pathinfo: '/admin/services/oxidns/overview', documentroot: '/www',
	requestpath: 'admin/services/oxidns/overview',
	dispatchpath: 'admin/services/oxidns/overview',
	pollinterval: 5, sessionid: '0123456789abcdef0123456789abcdef', token: 'tok',
	ubuspath: '/ubus/', nodespec: { path: 'admin/services/oxidns/overview', module: 'oxidns', type: 'view' },
	apply_rollback: 90, apply_holdoff: 4, apply_timeout: 5, apply_display: 1.5
});
window.L = L;
if (typeof window.E !== 'function') window.E = (...a) => L.dom.create(...a);
if (typeof window._ !== 'function') window._ = s => s;

for (let i = 0; i < 400 && !L.loaded; i++) await sleep(25);
check('LuCI client booted', L.loaded === true);

const shell = await L.require('view.oxidns.shell');
check('shell module loaded', !!(shell && typeof shell.wrap === 'function'),
	shell && typeof shell.wrap);

const view = document.getElementById('view');

// Mount a stale shell first, then the visible one — this is the condition that
// broke the old document.getElementById()-based painter.
const stale = shell.wrap('overview', document.createTextNode('stale'));
view.appendChild(stale);
const visible = shell.wrap('overview', document.createTextNode('visible'));
view.appendChild(visible);

const strips = () => Array.from(view.querySelectorAll('.ox-shell-strip'));
check('two shells mounted (stale + visible)', strips().length === 2, String(strips().length));

const visibleStrip = () => strips()[1];
const pill = () => visible.querySelector('.ox-shell-status-pill');
const serviceCell = () => visibleStrip().querySelectorAll('.ox-shell-metric-value')[0];
const refreshBtn = () => visibleStrip().querySelector('.ox-shell-refresh');

// Initial mount paints status on the visible strip.
check('initial paint reached visible strip',
	await waitFor(() => pill() && /Service stopped/.test(pill().textContent)) &&
	serviceCell().textContent.trim() === 'Stopped',
	`pill=${pill()?.textContent} service=${serviceCell()?.textContent}`);

// Change the backend status, then click Refresh on the visible strip.
statusState = {
	ok: true,
	core: { installed: true, version: '1.8.0' },
	service_status: { running: true, enabled: true },
	webui: { installed: true }
};
const callsBefore = statusCalls;
refreshBtn().click();

// Busy feedback is visible while the request is in flight.
check('refresh shows busy feedback',
	/busy|Refreshing/.test(refreshBtn().className + ' ' + refreshBtn().textContent) ||
	refreshBtn().disabled,
	`cls=${refreshBtn().className} text=${refreshBtn().textContent} disabled=${refreshBtn().disabled}`);

check('refresh repainted visible strip to new status',
	await waitFor(() => /Running/.test(pill().textContent) && serviceCell().textContent.trim() === 'Running'),
	`pill=${pill()?.textContent} service=${serviceCell()?.textContent}`);
check('status RPC re-fetched on refresh', statusCalls > callsBefore,
	`before=${callsBefore} after=${statusCalls}`);
check('busy feedback cleared after refresh',
	!refreshBtn().disabled && /Refresh$/.test(refreshBtn().textContent.trim()),
	`text=${refreshBtn().textContent} disabled=${refreshBtn().disabled}`);
check('core version repainted from fresh data',
	visibleStrip().querySelectorAll('.ox-shell-metric-value')[1].textContent.trim() === '1.8.0',
	visibleStrip().querySelectorAll('.ox-shell-metric-value')[1].textContent.trim());

const failed = results.filter(r => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} checks passed`);
if (failed.length)
	for (const f of failed) console.log(' -', f.name, f.detail || '');

window.close();
process.exit(failed.length ? 1 : 0);
