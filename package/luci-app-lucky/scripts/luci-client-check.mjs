#!/usr/bin/env node
// Render the Lucky view against the *real* LuCI client of the target release.
// Only the ubus transport is faked. Covers every state-changing path the page
// exposes: first-login credentials, admin port, safe URL, WAN toggle and the
// status poll, plus the weak-credential flag that gates WAN exposure.
//
// Usage:
//   LUCI_RES=/path/to/openwrt/feeds/luci/modules/luci-base/htdocs/luci-static/resources \
//     NODE_PATH=/tmp/luci-check/node_modules node scripts/luci-client-check.mjs [--sabotage]
//
// Without jsdom or LUCI_RES the script exits 2 (skipped, not failed).

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const VIEW_SRC = path.join(HERE, '..', 'htdocs', 'luci-static', 'resources', 'view', 'lucky', 'config.js');
const RES = '/luci-static/resources';
const CONFDIR = '/etc/config/lucky.daji';

function skip(msg) { console.error(`SKIP ${msg}`); process.exit(2); }

let JSDOM, VirtualConsole;
try { ({ JSDOM, VirtualConsole } = await import('jsdom')); }
catch (e) { skip('jsdom is not installed (npm install --prefix /tmp/luci-check jsdom)'); }

const LUCI_RES = process.env.LUCI_RES;
if (!LUCI_RES || !fs.existsSync(path.join(LUCI_RES, 'luci.js')))
	skip('set LUCI_RES to .../feeds/luci/modules/luci-base/htdocs/luci-static/resources');

const WEB = fs.mkdtempSync(path.join(os.tmpdir(), 'luci-lucky-'));
const resDir = path.join(WEB, RES);
fs.mkdirSync(path.join(resDir, 'view', 'lucky'), { recursive: true });
for (const f of fs.readdirSync(LUCI_RES)) {
	if (f.endsWith('.js'))
		fs.copyFileSync(path.join(LUCI_RES, f), path.join(resDir, f));
}

// ------------------------------------------------------------- fake ubus
let running = true;
const calls = [];
const uciValues = {
	cfg: { '.type': 'lucky', '.name': 'cfg', enabled: '1', logger: '1', configdir: CONFDIR }
};
const baseConf = {
	WeakCredential: false,
	FirstLoginRequired: true,
	AdminWebListenPort: 16601,
	SafeURL: '',
	AllowInternetaccess: false
};

function ubusReply(obj, method, params) {
	switch (`${obj}.${method}`) {
	case 'session.access': return { access: true };
	case 'session.login': {
		const vals = Array.isArray(params) ? params : Object.values(params || {});
		return vals.indexOf('wrong') !== -1
			? {} : { ubus_rpc_session: 'x', timeout: 300, expires: 9999999999 };
	}
	case 'luci.getFeatures': return {};
	case 'uci.get': return { values: uciValues, changes: {} };
	case 'uci.set': case 'uci.add': case 'uci.delete': case 'uci.commit':
	case 'uci.rename': case 'uci.order': case 'uci.revert':
	case 'uci.apply': return 0;
	case 'service.list':
		return { lucky: { instances: running ? { cfg: { running: true, pid: 1000 } } : {} } };
	case 'file.stat': return { mode: 33261, size: 1000, mtime: 1 };
	case 'file.exec': {
		const command = params && params.command;
		const args = params && params.params || [];
		calls.push([command].concat(args));

		if (command === '/usr/bin/luckyarch')
			return { code: 0, stdout: 'x86_64\n', stderr: '' };
		if (command === '/usr/bin/lucky' && args[0] === '-info')
			return { code: 0, stdout: JSON.stringify({ Version: '3.8.1', Date: '2026-11-15' }), stderr: '' };
		if (command === '/usr/libexec/lucky-gate' && args[0] === 'info')
			return { code: 0, stdout: JSON.stringify({ BaseConfigure: baseConf }), stderr: '' };
		// Test fixture only: placeholder credentials for rendering/validation checks, not real credentials.
		if (command === '/usr/libexec/lucky-gate' && args[0] === 'reveal')
			return { code: 0, stdout: JSON.stringify({ account: 'admTest1234', password: 'Str0ng!Ab7' }), stderr: '' };
		if (command === '/usr/libexec/lucky-gate' && args[0] === 'wait-idle')
			return running
				? { code: 1, stdout: '', stderr: 'Lucky core still running' }
				: { code: 0, stdout: '', stderr: '' };
		if (command === '/usr/libexec/lucky-gate' && args[0] === 'set') {
			const key = args[1], value = args[2];
			switch (key) {
			case 'AdminAccount': case 'AdminPassword': baseConf.WeakCredential = false; break;
			case 'AdminWebListenPort': baseConf.AdminWebListenPort = Number(value); break;
			case 'SetSafeURL': baseConf.SafeURL = value; break;
			case 'AllowInternetaccess': baseConf.AllowInternetaccess = value === 'true'; break;
			}
			return { code: 0, stdout: '', stderr: '' };
		}
		if (command === '/usr/libexec/lucky-gate' && args[0] === 'ack-first-login') {
			baseConf.FirstLoginRequired = false;
			return { code: 0, stdout: '', stderr: '' };
		}
		if (command === '/etc/init.d/lucky') {
			if (args[0] === 'stop') running = false;
			if (args[0] === 'start') running = true;
			return { code: 0, stdout: '', stderr: '' };
		}
		return { code: 0, stdout: '', stderr: '' };
	}
	default: return 0;
	}
}

function route(url, body) {
	const u = new URL(url, 'http://127.0.0.1');
	if (u.pathname.startsWith(RES)) {
		const file = path.join(resDir, u.pathname.slice(RES.length).replace(/^\//, ''));
		return fs.existsSync(file) ? { status: 200, text: fs.readFileSync(file, 'utf8') } : { status: 404, text: '' };
	}
	if (u.pathname.indexOf('/ubus') !== -1) {
		const req = JSON.parse(body);
		const one = r => {
			const p = r.params || [];
			return { jsonrpc: '2.0', id: r.id, result: [0, ubusReply(p[1], p[2], p[3])] };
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
			this.readyState = 4;
			this.status = r.status;
			this.statusText = r.status === 200 ? 'OK' : 'Error';
			this.responseText = r.text;
			this.response = (this.responseType === 'json') ? JSON.parse(r.text || 'null') : r.text;
			const ev = { target: this, type: 'readystatechange' };
			if (typeof this.onreadystatechange === 'function') this.onreadystatechange(ev);
			for (const fn of (this._listeners.readystatechange || [])) fn(ev);
			if (typeof this.onload === 'function') this.onload({ target: this, type: 'load' });
			for (const fn of (this._listeners.load || [])) fn({ target: this, type: 'load' });
		}, 0);
	}
}

// --------------------------------------------------------------- helpers
const results = [];
const check = (name, ok, detail) => {
	results.push({ name, ok, detail });
	console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}${detail ? ` :: ${detail}` : ''}`);
};
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function waitFor(pred, timeout = 6000) {
	const end = Date.now() + timeout;
	while (Date.now() < end) {
		if (pred()) return true;
		await sleep(50);
	}
	return false;
}
function lastModal() {
	const ms = Array.from(document.querySelectorAll('#modal_overlay .modal'))
		.filter(m => m.textContent.trim());
	return ms.length ? ms[ms.length - 1] : null;
}
async function openModal() { return waitFor(() => !!lastModal()) ? lastModal() : null; }
function rowButton(label) {
	const row = Array.from(document.querySelectorAll('label.cbi-value-title'))
		.find(l => l.textContent.trim() === label);
	return row ? row.parentNode.querySelector('button') : null;
}
const names = () => calls.map(c => `${c[0]} ${c[1] || ''}`).join(' | ');

const virtualConsole = new VirtualConsole();
virtualConsole.on('jsdomError', e => {
	if (!/Not implemented/.test(e.message))
		console.error('jsdomError:', e.message);
});

const dom = new JSDOM(`<!DOCTYPE html><html><head>
<script src="${RES}/luci.js?v=test"></script>
</head><body><div id="maincontent"><div id="view"></div></div>
<div id="mainmenu"></div><div id="tabmenu"></div></body></html>`, {
	url: 'http://127.0.0.1/cgi-bin/luci/admin/services/lucky',
	runScripts: 'dangerously', pretendToBeVisual: true, virtualConsole,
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
	pathinfo: '/admin/services/lucky', documentroot: '/www',
	requestpath: 'admin/services/lucky', dispatchpath: 'admin/services/lucky',
	pollinterval: 5, sessionid: '0123456789abcdef0123456789abcdef', token: 'tok',
	ubuspath: '/ubus/', nodespec: { path: 'admin/services/lucky', module: 'lucky', type: 'view' },
	apply_rollback: 90, apply_holdoff: 4, apply_timeout: 5, apply_display: 1.5
});
window.L = L;
if (typeof window.E !== 'function') window.E = (...a) => L.dom.create(...a);
if (typeof window._ !== 'function') window._ = s => s;

for (let i = 0; i < 200 && !L.loaded; i++) await sleep(25);
check('LuCI client booted', L.loaded === true);

const [ form, fsMod, poll, rpc, uci, ui, view ] = await Promise.all(
	[ 'form', 'fs', 'poll', 'rpc', 'uci', 'ui', 'view' ].map(n => L.require(n))
);
check('form.Map available', typeof form.Map === 'function');

let src = fs.readFileSync(VIEW_SRC, 'utf8');
if (process.argv.includes('--sabotage')) {
	// Restore the old bug: no stop / wait-idle before writing configuration.
	const sabotaged = src.replace(
		/\t\t\treturn serviceAction\('stop'\)\n\t\t\t\t\.then\(function\(\) \{/,
		'\t\t\treturn Promise.resolve()\n\t\t\t\t.then(function() {'
	);
	if (sabotaged === src) { console.error('sabotage patch did not apply'); process.exit(2); }
	src = sabotaged;
}
fs.writeFileSync(path.join(resDir, 'view', 'lucky', 'config.js'), src);

const factory = new window.Function('window', 'document', 'L', 'form', 'fs', 'poll', 'rpc', 'uci', 'ui', 'view', 'dom', src);
const ViewClass = factory(window, document, L, form, fsMod, poll, rpc, uci, ui, view, L.dom);
check('view module returns a class', typeof ViewClass === 'function');

const inst = Object.create(ViewClass.prototype);
await inst.__init__();
await sleep(150);

check('dashboard rendered', document.body.textContent.indexOf('Admin Panel Login Info') !== -1);
check('first-login row warning rendered', document.body.textContent.indexOf('First login: set credentials now') !== -1);
check('status poll survived first synchronous tick', inst._statusPollFn != null);

// ---------------------------------------------------------- first-login dialog
let modal = await openModal();
check('first-login dialog opened automatically', !!modal);

if (modal) {
	check('dialog title marks first login', modal.textContent.indexOf('First login: set credentials') !== -1);
	check('aligned credential grid present', !!modal.querySelector('.lucky-cred-grid'));

	const inputs = modal.querySelectorAll('.lucky-cred-control input');
	check('three credential inputs rendered', inputs.length === 3, String(inputs.length));
	const [ accountInput, pwInput, confirmInput ] = inputs;
	check('password inputs start hidden', pwInput.type === 'password' && confirmInput.type === 'password');

	const btns = modal.querySelectorAll('.lucky-cred-control button');
	check('random + eye buttons rendered', btns.length === 4, String(btns.length));
	/* DOM order follows the rows: account, then the password row whose eye
	 * toggle is the sibling right after the input, then the confirm row. */
	const genAccount = btns[0], eye = btns[1], genPw = btns[2], confirmEye = btns[3];

	check('eye toggle sits right after the password input', pwInput.nextElementSibling === eye,
		pwInput.nextElementSibling && pwInput.nextElementSibling.tagName);
	check('confirm eye sits right after its input', confirmInput.nextElementSibling === confirmEye,
		confirmInput.nextElementSibling && confirmInput.nextElementSibling.tagName);

	// The row has to be the stock LuCI password shape, not a lookalike: the
	// theme styles .control-group and its `input + :not(input)` sibling, so a
	// hand-rolled wrapper drifts (different border, different spacing) even
	// when the button happens to sit in the right place.
	const pwGroup = pwInput.closest('.control-group');
	check('password row uses the LuCI control-group',
		!!pwGroup && !!pwGroup.parentElement.classList.contains('lucky-cred-control'),
		pwGroup && pwGroup.parentElement.className);
	check('password input carries the stock cbi-input-password class',
		/\bcbi-input-password\b/.test(pwInput.className), pwInput.className);
	check('reveal button uses the stock cbi-button classes',
		/\bcbi-button\b/.test(eye.className) && /\bcbi-button-neutral\b/.test(eye.className), eye.className);
	check('reveal button is labelled for assistive tech',
		eye.getAttribute('aria-label') === 'Reveal/hide password', eye.getAttribute('aria-label'));

	genAccount.click();
	check('random account is generated', /^adm[a-z0-9]{10}$/.test(accountInput.value), accountInput.value);
	genPw.click();
	check('random password is generated', pwInput.value.length === 20, pwInput.value);
	check('random password is strong', /[A-Z]/.test(pwInput.value) && /[a-z]/.test(pwInput.value) &&
		/[0-9]/.test(pwInput.value) && /[!@#_-]/.test(pwInput.value), pwInput.value);
	check('confirm field follows generated password', confirmInput.value === pwInput.value);

	eye.click();
	check('eye reveals password', pwInput.type === 'text' && eye.getAttribute('aria-pressed') === 'true');
	// A label that also flips ("Show password" -> "Hide password") fights the
	// pressed state for screen readers; keep the label fixed and let
	// aria-pressed carry the state, like the stock reveal button does.
	check('reveal label stays fixed while revealed',
		eye.getAttribute('aria-label') === 'Reveal/hide password', eye.getAttribute('aria-label'));
	eye.click();
	check('eye hides password again', pwInput.type === 'password' && eye.getAttribute('aria-pressed') === 'false');
	confirmEye.click();
	check('confirm field has its own eye', confirmInput.type === 'text');
	confirmEye.click();

	calls.length = 0;
	const saveBtn = Array.from(modal.querySelectorAll('button')).find(b => b.textContent.trim() === 'Save');
	check('save button rendered', !!saveBtn);
	if (saveBtn) {
		saveBtn.click();
		await waitFor(() => calls.some(c => c[0] === '/etc/init.d/lucky' && c[1] === 'start'));
		const stopAt = calls.findIndex(c => c[0] === '/etc/init.d/lucky' && c[1] === 'stop');
		const idleAt = calls.findIndex(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'wait-idle');
		const setAt = calls.findIndex(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'set');
		const startAt = calls.findIndex(c => c[0] === '/etc/init.d/lucky' && c[1] === 'start');
		check('stop happens before writing', stopAt !== -1 && setAt > stopAt, names());
		check('wait-idle runs between stop and write', idleAt > stopAt && setAt > idleAt,
			`stop=${stopAt} idle=${idleAt} set=${setAt}`);
		check('both credential keys written',
			calls.filter(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'set').length === 2, names());
		check('daemon restarted with start (not restart)', startAt > setAt &&
			!calls.some(c => c[0] === '/etc/init.d/lucky' && c[1] === 'restart'), names());
		check('first-login marker acknowledged',
			calls.some(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'ack-first-login'), names());
	}
}

async function closeAndRefresh() {
	const open = lastModal();
	if (open) ui.hideModal();
	await sleep(200);
	await inst._refreshLuckyDashboard();
	await sleep(150);
}

// ------------------------------------------------------------- admin port path
await closeAndRefresh();
calls.length = 0;
const portBtn = rowButton('Admin Web Port');
check('admin port Change button rendered', !!portBtn);
if (portBtn) {
	portBtn.click();
	modal = await openModal();
	const portInput = modal && modal.querySelector('input[type=number]');
	check('port modal has numeric input', !!portInput);
	if (portInput) {
		portInput.value = '16680';
		const save = Array.from(modal.querySelectorAll('button')).find(b => b.textContent.trim() === 'Save');
		save.click();
		await waitFor(() => calls.some(c => c[0] === '/etc/init.d/lucky' && c[1] === 'start'));
		const idleAt = calls.findIndex(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'wait-idle');
		const setAt = calls.findIndex(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'set');
		check('port write is preceded by stop + wait-idle', idleAt !== -1 && setAt > idleAt, names());
		check('port write targets the right key',
			calls.some(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'set' && c[2] === 'AdminWebListenPort'), names());
		check('port write restarts the daemon',
			calls.some(c => c[0] === '/etc/init.d/lucky' && c[1] === 'start'), names());
		check('dashboard shows the new port',
			await waitFor(() => document.body.textContent.indexOf('16680') !== -1));
	}
}

// --------------------------------------------------------------- safe URL path
// Put a value in first; clearing an already-empty value is a no-op by design.
baseConf.SafeURL = '/lucky';
await closeAndRefresh();
calls.length = 0;
const urlBtn = rowButton('Safe URL');
check('safe URL Change button rendered', !!urlBtn);
if (urlBtn) {
	urlBtn.click();
	modal = await openModal();
	const urlInput = modal && modal.querySelector('input[type=text]');
	check('safe URL modal has text input', !!urlInput);
	if (urlInput) {
		urlInput.value = '';
		const save = Array.from(modal.querySelectorAll('button')).find(b => b.textContent.trim() === 'Save');
		save.click();
		await waitFor(() => calls.some(c => c[2] === 'SetSafeURL'));
		check('clearing safe URL writes an empty value',
			calls.some(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'set' &&
				c[2] === 'SetSafeURL' && c[3] === ''), names());
	}
}

// --------------------------------------------------------- strong-credential WAN
await closeAndRefresh();
check('strong credential badge after setup',
	document.body.textContent.indexOf('Strong credential configured') !== -1);

calls.length = 0;
const wanBtn = rowButton('Allow Internet Access');
check('WAN toggle button rendered', !!wanBtn);
if (wanBtn) {
	wanBtn.click();
	modal = await openModal();
	const confirm = modal && Array.from(modal.querySelectorAll('button'))
		.find(b => b.textContent.trim() === 'Confirm');
	check('WAN confirmation dialog rendered', !!confirm);
	if (confirm) {
		confirm.click();
		await waitFor(() => calls.some(c => c[2] === 'AllowInternetaccess'));
		check('WAN enable writes after stop + wait-idle',
			calls.some(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'wait-idle') &&
			calls.some(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'set' &&
				c[2] === 'AllowInternetaccess' && c[3] === 'true'), names());
	}
}

// ------------------------------------------------------------- weak-credential WAN
baseConf.WeakCredential = true;
baseConf.AllowInternetaccess = false;
await closeAndRefresh();
check('weak credential badge reflects the server flag',
	document.body.textContent.indexOf('Weak credential (built-in default or too simple)') !== -1);
calls.length = 0;
const weakWanBtn = rowButton('Allow Internet Access');
if (weakWanBtn && weakWanBtn.textContent.trim() === 'Enable') {
	weakWanBtn.click();
	await sleep(250);
	check('WAN enable refused for a weak credential',
		!calls.some(c => c[2] === 'AllowInternetaccess'), names());
}
baseConf.WeakCredential = false;
await inst._refreshLuckyDashboard();

// ------------------------------------------------------- on-demand reveal
// The View button is explicit and must go through lucky-gate reveal; the
// returned password starts masked and the eye button toggles it, reusing the
// stock LuCI password control shape.
await closeAndRefresh();
calls.length = 0;
const loginRow = Array.from(document.querySelectorAll('label.cbi-value-title'))
	.find(l => l.textContent.trim() === 'Admin Panel Login Info');
const viewBtn = loginRow && Array.from(loginRow.parentNode.querySelectorAll('button'))
	.find(b => b.textContent.trim() === 'View credential');
check('View credential button rendered next to Set credentials', !!viewBtn);
if (viewBtn) {
	viewBtn.click();
	await waitFor(() => {
		const m = lastModal();
		return !!m && m.textContent.indexOf('Confirm LuCI password') !== -1;
	});
	check('reveal requires a second-factor confirm dialog',
		!!lastModal() && lastModal().textContent.indexOf('Confirm LuCI password') !== -1);
	check('reveal is not called before authentication',
		!calls.some(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'reveal'), names());
	const confirmPw = lastModal().querySelector('input[type="password"]');
	const confirmBtn = Array.from(lastModal().querySelectorAll('button'))
		.find(b => b.textContent.trim() === 'Confirm');
	confirmPw.value = 'wrong';
	confirmBtn.click();
	await waitFor(() => {
		const m = lastModal();
		return !!m && m.textContent.indexOf('Confirm LuCI password') !== -1 &&
			m.textContent.indexOf('Invalid LuCI') !== -1;
	});
	check('wrong LuCI password is rejected',
		!calls.some(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'reveal'), names());
	const retryPw = lastModal().querySelector('input[type="password"]');
	const retryBtn = Array.from(lastModal().querySelectorAll('button'))
		.find(b => b.textContent.trim() === 'Confirm');
	retryPw.value = 'correct-horse';
	retryBtn.click();
	// The reveal modal first renders a loading state, then swaps in the fields
	// when the gate promise resolves. Wait for the real content before asserting.
	await waitFor(() => {
		const m = lastModal();
		return !!m && !!Array.from(m.querySelectorAll('input')).find(i => i.readOnly);
	});
	modal = lastModal();
	check('reveal dialog opened', !!modal && modal.textContent.indexOf('View Login Credentials') !== -1);
	check('reveal invoked the gate reveal command',
		calls.some(c => c[0] === '/usr/libexec/lucky-gate' && c[1] === 'reveal'), names());
	const acct = modal && Array.from(modal.querySelectorAll('input'))
		.find(i => i.readOnly && i.type === 'text');
	const pass = modal && Array.from(modal.querySelectorAll('input'))
		.find(i => i.readOnly && i.type === 'password');
	check('reveal shows the account', !!acct && acct.value === 'admTest1234', acct && acct.value);
	check('reveal password starts masked', !!pass && pass.value === 'Str0ng!Ab7', pass && pass.type);
	check('reveal password uses the stock control-group',
		!!pass && !!pass.parentNode && pass.parentNode.classList.contains('control-group'));
	const eye = pass && pass.nextElementSibling;
	check('reveal has the stock eye toggle',
		!!eye && eye.getAttribute('aria-label') === 'Reveal/hide password');
	if (eye) {
		eye.click();
		check('eye reveals the saved password', pass.type === 'text' && eye.getAttribute('aria-pressed') === 'true');
		eye.click();
		check('eye masks it again', pass.type === 'password' && eye.getAttribute('aria-pressed') === 'false');
	}
}

// In the sabotage run the missing stop makes wait-idle fail; the catch branch
// must still bring the daemon back instead of leaving it down.
if (process.argv.includes('--sabotage'))
	check('failed write restores running service', running === true);

const failed = results.filter(r => !r.ok);
console.log(`\n${results.length - failed.length}/${results.length} checks passed`);
if (failed.length) for (const f of failed) console.log(' -', f.name, f.detail || '');
window.close();
process.exit(failed.length ? 1 : 0);
