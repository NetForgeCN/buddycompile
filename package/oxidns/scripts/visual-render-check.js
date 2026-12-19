/*
 * Visual regression harness: renders the OxiDNS shell against the real LuCI
 * bootstrap theme in headless Chrome and asserts the status banner does not
 * overlap the navbar dropdown menu (the bug where the dark banner covered the
 * "System" menu on narrow screens).
 *
 * Requires a checkout of openwrt/luci at $LUCI_TREE and puppeteer available.
 */
const fs = require('fs');
const os = require('os');
const vm = require('vm');
const path = require('path');
const puppeteer = require('puppeteer');

const REPO = process.argv[2] || process.cwd();
const LUCI = process.env.LUCI_TREE;
if (!LUCI) {
	console.error('set LUCI_TREE to an openwrt/luci checkout');
	process.exit(2);
}

const cssBoot = fs.readFileSync(
	path.join(LUCI, 'themes/luci-theme-bootstrap/htdocs/luci-static/bootstrap/cascade.css'), 'utf8');

// Pull STYLES_CSS out of styles.js without a LuCI runtime. Extract only the
// array literal assignment (the file ends in a module-level return).
const src = fs.readFileSync(
	path.join(REPO, 'htdocs/luci-static/resources/view/oxidns/styles.js'), 'utf8');
const m = src.match(/var STYLES_CSS = (\[[\s\S]*?\]\.join\('\\n'\));/);
if (!m) throw new Error('failed to locate STYLES_CSS literal in styles.js');
const sandbox = {};
vm.createContext(sandbox);
const oxCss = vm.runInContext(m[1], sandbox);
if (!oxCss || oxCss.indexOf('.oxidns-ui') < 0)
	throw new Error('failed to extract OxiDNS CSS from styles.js');

const html = `<!doctype html><html><head><meta charset="utf-8">
<style>${cssBoot}</style><style>${oxCss}</style>
</head><body>
<header class="navbar"><div class="navbar-inner">
<a class="brand">OpenWrt</a>
<ul class="nav">
<li><a href="#">控制面板</a></li><li><a href="#">状态</a></li>
<li class="dropdown open"><a href="#">系统</a>
<ul class="dropdown-menu" style="left:0;right:auto;display:block">
<li><a href="#">系统</a></li><li><a href="#">管理权</a></li><li><a href="#">软件包</a></li>
<li><a href="#">LED 配置</a></li><li><a href="#">备份与更新</a></li><li><a href="#">重启</a></li>
</ul></li>
<li><a href="#">服务</a></li><li><a href="#">网络</a></li>
</ul></div></header>
<div id="maincontent"><div class="oxidns-ui"><div class="ox-shell">
<div class="ox-shell-top">
<div class="ox-shell-brand">
<a class="ox-shell-logo"><span class="ox-shell-logo-mark">O</span><span class="ox-shell-logo-text">OxiDNS</span></a>
<div class="ox-shell-brand-sep"></div>
<div class="ox-shell-brand-title"><span class="ox-shell-brand-eyebrow">Console</span><span class="ox-shell-brand-current">运行状态</span></div>
<div class="ox-shell-status"><span class="ox-shell-status-label">Fleet health</span><span class="ox-shell-status-pill tone-good">运行中</span></div>
</div>
<div class="ox-shell-strip">
<div class="ox-shell-metric"><span class="ox-shell-metric-label">Service</span><span class="ox-shell-metric-value">运行中</span></div>
<div class="ox-shell-metric"><span class="ox-shell-metric-label">Core</span><span class="ox-shell-metric-value">1.8.0</span></div>
<button class="btn cbi-button cbi-button-neutral ox-shell-refresh">Refresh</button>
</div></div>
<main class="ox-shell-main"><h1>OxiDNS</h1><p>在 LuCI 中管理 OxiDNS 运行时、服务</p></main>
</div></div></div>
</body></html>`;

(async () => {
	const browser = await puppeteer.launch({ args: ['--no-sandbox', '--disable-setuid-sandbox'] });
	const page = await browser.newPage();
	await page.setViewport({ width: 410, height: 360, deviceScaleFactor: 2 });
	await page.setContent(html, { waitUntil: 'load' });
	const r = await page.evaluate(() => {
		const menu = document.querySelector('.dropdown-menu').getBoundingClientRect();
		const banner = document.querySelector('.ox-shell-top').getBoundingClientRect();
		const ox = Math.min(menu.right, banner.right) - Math.max(menu.left, banner.left);
		const oy = Math.min(menu.bottom, banner.bottom) - Math.max(menu.top, banner.top);
		const overlap = ox > 1 && oy > 1;
		let topEl = null, menuOnTop = null;
		if (overlap) {
			const x = (Math.max(menu.left, banner.left) + Math.min(menu.right, banner.right)) / 2;
			const y = (Math.max(menu.top, banner.top) + Math.min(menu.bottom, banner.bottom)) / 2;
			topEl = document.elementFromPoint(x, y);
			menuOnTop = topEl ? !!topEl.closest('.dropdown-menu') : false;
		}
		const bs = getComputedStyle(document.querySelector('.ox-shell-top'));
		const us = getComputedStyle(document.querySelector('.oxidns-ui'));
		return {
			menu: { top: menu.top, left: menu.left, bottom: menu.bottom, right: menu.right },
			banner: { top: banner.top, left: banner.left, bottom: banner.bottom, right: banner.right },
			overlap, overlapX: ox, overlapY: oy, menuOnTop,
			topElAtOverlap: topEl ? topEl.tagName + '.' + topEl.className : null,
			bannerBg: bs.backgroundColor, bannerMarginTop: bs.marginTop,
			uiBg: us.backgroundColor, uiPosition: us.position
		};
	});
	await page.screenshot({ path: path.join(os.tmpdir(), 'oxidns-render.png'), fullPage: true });
	console.log(JSON.stringify(r, null, 2));
	await browser.close();
	// Fail only if the opaque banner is painted over an overlapping menu.
	if (r.overlap && r.menuOnTop === false) {
		console.error('FAIL: shell banner covers the navbar dropdown');
		process.exit(1);
	}
	console.log('PASS: navbar dropdown is not covered by the shell banner');
})().catch((e) => { console.error('ERR', e); process.exit(1); });
