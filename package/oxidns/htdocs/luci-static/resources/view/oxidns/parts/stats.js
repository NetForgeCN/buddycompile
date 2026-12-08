'use strict';
'require baseclass';
'require rpc';
'require ui';
'require view.oxidns.tabs as tabs';
'require view.oxidns.modal as modal';
'require poll';

var callStats = rpc.declare({
	object: 'luci.oxidns',
	method: 'stats',
	expect: {}
});

var STYLE_ID = 'oxidns-stats-styles';
var STYLE_CSS = [
	'.oxidns-stats-cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:.75rem;margin:.5rem 0 1rem}',
	'.oxidns-stat-card{border:1px solid rgba(127,127,127,.25);border-radius:6px;padding:.75rem 1rem;background:rgba(127,127,127,.04);min-width:0}',
	'.oxidns-stat-card .label{font-size:.85em;opacity:.75;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}',
	'.oxidns-stat-card .value{font-size:1.5rem;font-weight:600;line-height:1.5;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}',
	'.oxidns-stats-grid{display:grid;grid-template-columns:1fr 1fr;gap:1rem;align-items:start}',
	'.oxidns-donut{display:flex;gap:1rem;align-items:center;flex-wrap:wrap}',
	'.oxidns-donut svg{flex:none}',
	'.oxidns-legend{list-style:none;margin:0;padding:0;min-width:140px;flex:1}',
	'.oxidns-legend li{display:flex;align-items:center;gap:.5rem;margin:.25rem 0;font-size:.9em}',
	'.oxidns-swatch{width:.75rem;height:.75rem;flex:none;border-radius:2px;display:inline-block}',
	'.oxidns-table-wrap{overflow-x:auto}',
	'.oxidns-table-wrap table{width:100%;border-collapse:collapse}',
	'.oxidns-table-wrap th,.oxidns-table-wrap td{padding:.35rem .55rem;border-bottom:1px solid rgba(127,127,127,.2);text-align:left;white-space:nowrap}',
	'.oxidns-table-wrap th{font-weight:600;opacity:.8}',
	'.oxidns-stats-trend{width:100%;height:auto;display:block}',
	'.oxidns-stats-note{font-size:.9em;opacity:.75;margin-top:.5rem}',
	'@media (max-width: 900px){.oxidns-stats-grid{grid-template-columns:1fr}}'
].join('\n');

var SERIES_COLORS = [
	'#4e79a7', '#f28e2b', '#59a14f', '#e15759',
	'#76b7b2', '#edc949', '#af7aa1', '#9c755f'
];

var UPSTREAM_FIELDS = {
	'forward_upstream_query_total': 'query',
	'forward_upstream_success_total': 'success',
	'forward_upstream_error_total': 'error',
	'forward_upstream_timeout_total': 'timeout',
	'forward_upstream_latency_count': 'latencyCount',
	'forward_upstream_latency_sum_ms': 'latencySum'
};

var pollFn = null;
var viewRoot = null;
var viewObserver = null;
var renderGeneration = 0;

function isAttached(node) {
	return !!(node && document.body && typeof document.body.contains === 'function' && document.body.contains(node));
}

function ensureStyles() {
	if (document.getElementById(STYLE_ID))
		return;

	var style = document.createElement('style');
	style.id = STYLE_ID;
	style.type = 'text/css';
	if (style.styleSheet)
		style.styleSheet.cssText = STYLE_CSS;
	else
		style.appendChild(document.createTextNode(STYLE_CSS));
	document.getElementsByTagName('head')[0].appendChild(style);
}

function svgEl(tag, attrs) {
	var node = document.createElementNS('http://www.w3.org/2000/svg', tag);
	Object.keys(attrs || {}).forEach(function(key) {
		node.setAttribute(key, String(attrs[key]));
	});
	return node;
}

function parseJson(raw, fallback) {
	try {
		var value = JSON.parse(raw || '');
		return value && typeof value === 'object' ? value : fallback;
	}
	catch (e) {
		return fallback;
	}
}

/* Prometheus exposition lines look like
 * query_total{plugin_tag="metrics_main",name="default"} 42
 * The rpcd proxy deliberately returns this text verbatim, so all label
 * handling lives here where a real JS parser is available. */
function parsePrometheus(text) {
	var samples = [];
	(text || '').split(/\r?\n/).forEach(function(line) {
		if (!line || line.charAt(0) === '#')
			return;

		var match = line.match(/^([a-zA-Z_:][a-zA-Z0-9_:]*)(?:\{([^}]*)\})?\s+(-?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?)$/);
		if (!match)
			return;

		var labels = {};
		(match[2] || '').split(',').forEach(function(pair) {
			var kv = pair.match(/^\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*=\s*"((?:\\.|[^"\\])*)"\s*$/);
			if (kv)
				labels[kv[1]] = kv[2].replace(/\\([\\"])/g, '$1');
		});

		samples.push({
			name: match[1],
			labels: labels,
			value: parseFloat(match[3]) || 0
		});
	});
	return samples;
}

function parseMetrics(text) {
	var result = {
		queryTotal: 0,
		latencyCount: 0,
		latencySum: 0,
		cacheLookup: 0,
		cacheHit: 0,
		errors: 0,
		upstream: {}
	};

	parsePrometheus(text).forEach(function(sample) {
		switch (sample.name) {
		case 'query_total':
			result.queryTotal += sample.value;
			break;
		case 'query_latency_count':
			result.latencyCount += sample.value;
			break;
		case 'query_latency_sum_ms':
			result.latencySum += sample.value;
			break;
		case 'cache_lookup_total':
			result.cacheLookup += sample.value;
			break;
		case 'cache_hit_total':
			result.cacheHit += sample.value;
			break;
		case 'query_error_total':
			result.errors += sample.value;
			break;
		}

		var field = UPSTREAM_FIELDS[sample.name];
		if (!field)
			return;

		var upstream = sample.labels.upstream || '-';
		var key = sample.labels.plugin_tag ? sample.labels.plugin_tag + '/' + upstream : upstream;
		if (!result.upstream[key]) {
			result.upstream[key] = {
				key: key,
				pluginTag: sample.labels.plugin_tag || '',
				upstream: upstream,
				query: 0,
				success: 0,
				error: 0,
				timeout: 0,
				latencyCount: 0,
				latencySum: 0
			};
		}
		result.upstream[key][field] += sample.value;
	});

	result.avgLatency = result.latencyCount ? result.latencySum / result.latencyCount : null;
	result.cacheRate = result.cacheLookup ? result.cacheHit / result.cacheLookup * 100 : null;
	result.errorRate = result.queryTotal ? result.errors / result.queryTotal * 100 : null;
	return result;
}

function parseRecorder(raw) {
	var recorder = raw || {};
	var plugins = parseJson(recorder.plugins, {});
	var clients = parseJson(recorder.clients, {});
	var qnames = parseJson(recorder.qnames, {});
	var timeseries = parseJson(recorder.timeseries, {});

	return {
		available: !!recorder.available,
		tag: recorder.tag || '',
		plugins: plugins,
		clients: Array.isArray(clients.rows) ? clients.rows : [],
		qnames: Array.isArray(qnames.rows) ? qnames.rows : [],
		timeseries: Array.isArray(timeseries.points) ? timeseries.points : [],
		sampleSize: timeseries.sample_size || plugins.query_total || 0,
		sampleTruncated: !!(timeseries.sample_truncated || plugins.sample_truncated)
	};
}

function buildModel(data) {
	var metrics = parseMetrics(data.metrics);
	var system = parseJson(data.system, {});
	var recorder = parseRecorder(data.recorder);

	return {
		metrics: metrics,
		system: system,
		recorder: recorder,
		upstreams: buildUpstreamRows(data.upstreams || [], metrics.upstream),
		splits: buildSplitRows(recorder.plugins),
		clients: recorder.clients,
		qnames: recorder.qnames,
		trend: recorder.timeseries
	};
}

function buildUpstreamRows(configured, metrics) {
	var meta = {};
	configured.forEach(function(upstream) {
		meta[upstream.group + '/' + upstream.name] = upstream;
		if (!meta[upstream.name])
			meta[upstream.name] = upstream;
	});

	var rows = [];
	Object.keys(metrics).forEach(function(key) {
		var metric = metrics[key];
		var info = meta[key] || meta[metric.upstream] || meta[metric.pluginTag + '/' + metric.upstream] || {};
		rows.push({
			name: info.name || metric.upstream,
			group: info.group || metric.pluginTag,
			type: info.type || '',
			addr: info.addr || '',
			requests: metric.query,
			avgLatency: metric.latencyCount ? metric.latencySum / metric.latencyCount : null,
			errorRate: metric.query ? metric.error / metric.query * 100 : null,
			acceptance: metric.query ? metric.success / metric.query * 100 : null,
			timeouts: metric.timeout,
			hasMetrics: true
		});
	});

	configured.forEach(function(upstream) {
		var known = rows.some(function(row) {
			return row.group === upstream.group && row.name === upstream.name;
		});
		if (!known) {
			rows.push({
				name: upstream.name,
				group: upstream.group,
				type: upstream.type || '',
				addr: upstream.addr || '',
				requests: 0,
				avgLatency: null,
				errorRate: null,
				acceptance: null,
				timeouts: 0,
				hasMetrics: false
			});
		}
	});

	rows.sort(function(a, b) { return b.requests - a.requests; });
	return rows;
}

function buildSplitRows(plugins) {
	var stats = Array.isArray(plugins.stats) ? plugins.stats : [];
	var rows = stats.map(function(row) {
		return {
			label: row.tag || row.kind || _('Other'),
			count: Number(row.query_total) || 0,
			share: Number(row.query_share) || 0
		};
	}).filter(function(row) { return row.count > 0; });
	rows.sort(function(a, b) { return b.count - a.count; });

	if (rows.length <= 8)
		return rows;

	var rest = rows.slice(7);
	var total = rest.reduce(function(sum, row) { return sum + row.count; }, 0);
	var head = rows.slice(0, 7);
	head.push({ label: _('Other'), count: total, share: 0 });
	return head;
}

function formatNumber(value) {
	if (value === null || value === undefined || !isFinite(value))
		return '-';
	return String(Math.round(value)).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

function formatMs(value) {
	if (value === null || value === undefined || !isFinite(value))
		return '-';
	return value.toFixed(1) + ' ms';
}

function formatPercent(value) {
	if (value === null || value === undefined || !isFinite(value))
		return '-';
	return value.toFixed(1) + '%';
}

function formatDuration(ms) {
	if (!ms || !isFinite(ms))
		return '-';

	var seconds = Math.floor(ms / 1000);
	var days = Math.floor(seconds / 86400);
	seconds -= days * 86400;
	var hours = Math.floor(seconds / 3600);
	seconds -= hours * 3600;
	var minutes = Math.floor(seconds / 60);
	seconds -= minutes * 60;

	if (days)
		return days + 'd ' + hours + 'h';
	if (hours)
		return hours + 'h ' + minutes + 'm';
	if (minutes)
		return minutes + 'm ' + seconds + 's';
	return seconds + 's';
}

function card(label, value) {
	return E('div', { 'class': 'oxidns-stat-card' }, [
		E('div', { 'class': 'label' }, label),
		E('div', { 'class': 'value' }, value)
	]);
}

function buildCards(model) {
	var system = model.system;
	var memory = formatNumber(system.process_memory_mb) + ' MB';
	if (system.system_memory_total_mb)
		memory = formatNumber(system.process_memory_mb) + ' / ' + formatNumber(system.system_memory_total_mb) + ' MB';

	return [
		card(_('Queries'), formatNumber(model.metrics.queryTotal)),
		card(_('Avg response'), formatMs(model.metrics.avgLatency)),
		card(_('Cache hit rate'), formatPercent(model.metrics.cacheRate)),
		card(_('Error rate'), formatPercent(model.metrics.errorRate)),
		card(_('Clients'), formatNumber(model.recorder.clients.length)),
		card(_('Uptime'), formatDuration(system.uptime_ms)),
		card(_('CPU'), formatPercent(system.process_cpu_percent)),
		card(_('Memory'), memory)
	];
}

function section(title, content) {
	return E('div', { 'class': 'cbi-section' }, [
		E('h3', {}, title),
		E('div', { 'class': 'cbi-section-node' }, content)
	]);
}

function note(message) {
	return E('div', { 'class': 'oxidns-stats-note' }, message);
}

function table(headers, rows) {
	var head = E('tr', {}, headers.map(function(label) { return E('th', {}, label); }));
	var body = rows.map(function(cells) {
		return E('tr', {}, cells.map(function(cell, index) {
			return E('td', index === 0 ? { 'title': cell.title || '' } : {}, cell.text !== undefined ? cell.text : cell);
		}));
	});
	return E('div', { 'class': 'oxidns-table-wrap' }, E('table', {}, [E('thead', {}, head), E('tbody', {}, body)]));
}

function buildUpstreamTable(rows) {
	if (!rows.length)
		return note(_('No upstream metrics yet'));

	var body = rows.map(function(row) {
		return [
			{ text: row.group ? row.group + '/' + row.name : row.name, title: row.addr },
			row.type || '-',
			formatMs(row.avgLatency),
			formatNumber(row.requests),
			formatPercent(row.errorRate),
			formatPercent(row.acceptance)
		];
	});
	return table([
		_('Upstream'), _('Type'), _('Avg latency'), _('Requests'), _('Error rate'), _('Acceptance (approx.)')
	], body);
}

function buildTopTable(rows, label, total) {
	if (!rows.length)
		return note(label === _('Client') ? _('No recorded clients yet') : _('No recorded domains yet'));

	var body = rows.map(function(row) {
		return [
			{ text: row.key, title: row.key },
			formatNumber(row.count),
			formatPercent(row.share ? row.share * 100 : (total ? row.count / total * 100 : null))
		];
	});
	return table([label, _('Requests'), _('Share')], body);
}

function buildDonut(rows) {
	if (!rows.length)
		return note(_('No traffic samples yet'));

	var total = rows.reduce(function(sum, row) { return sum + row.count; }, 0);
	if (!total)
		return note(_('No traffic samples yet'));

	var radius = 60;
	var circumference = 2 * Math.PI * radius;
	var offset = 0;
	var svg = svgEl('svg', {
		'viewBox': '0 0 180 180',
		'width': '180',
		'height': '180',
		'role': 'img',
		'aria-label': _('Traffic split')
	});
	svg.appendChild(svgEl('circle', {
		'cx': '90', 'cy': '90', 'r': radius,
		'fill': 'none', 'stroke': 'rgba(127,127,127,.18)', 'stroke-width': '20'
	}));

	rows.forEach(function(row, index) {
		var length = row.count / total * circumference;
		var circle = svgEl('circle', {
			'cx': '90', 'cy': '90', 'r': radius,
			'fill': 'none',
			'stroke': SERIES_COLORS[index % SERIES_COLORS.length],
			'stroke-width': '20',
			'stroke-dasharray': length + ' ' + (circumference - length),
			'stroke-dashoffset': -offset,
			'transform': 'rotate(-90 90 90)'
		});
		circle.appendChild(svgEl('title', {}, row.label + ': ' + formatNumber(row.count)));
		svg.appendChild(circle);
		offset += length;
	});

	var center = svgEl('text', {
		'x': '90', 'y': '86', 'text-anchor': 'middle',
		'font-size': '19', 'font-weight': '600', 'fill': 'currentColor'
	});
	center.textContent = formatNumber(total);
	svg.appendChild(center);
	var centerLabel = svgEl('text', {
		'x': '90', 'y': '105', 'text-anchor': 'middle',
		'font-size': '10', 'fill': 'currentColor'
	});
	centerLabel.textContent = _('Queries');
	svg.appendChild(centerLabel);

	var legend = E('ul', { 'class': 'oxidns-legend' });
	rows.forEach(function(row, index) {
		legend.appendChild(E('li', {}, [
			E('span', {
				'class': 'oxidns-swatch',
				'style': 'background:' + SERIES_COLORS[index % SERIES_COLORS.length]
			}),
			E('span', {}, row.label + '  ' + formatPercent(row.count / total * 100))
		]));
	});

	return E('div', { 'class': 'oxidns-donut' }, [svg, legend]);
}

function buildTrend(points, truncated) {
	if (!points.length)
		return note(_('No traffic samples yet'));

	var width = 640;
	var height = 180;
	var pad = 28;
	var max = 1;
	points.forEach(function(point) {
		max = Math.max(max, Number(point.total) || 0, Number(point.error_count) || 0);
	});

	function polyline(field) {
		return points.map(function(point, index) {
			var x = pad + index * (width - 2 * pad) / Math.max(1, points.length - 1);
			var y = height - pad - (Number(point[field]) || 0) / max * (height - 2 * pad);
			return x.toFixed(1) + ',' + y.toFixed(1);
		}).join(' ');
	}

	var svg = svgEl('svg', {
		'viewBox': '0 0 ' + width + ' ' + height,
		'class': 'oxidns-stats-trend',
		'role': 'img',
		'aria-label': _('Query trend')
	});
	svg.appendChild(svgEl('line', {
		'x1': pad, 'y1': height - pad, 'x2': width - pad, 'y2': height - pad,
		'stroke': 'rgba(127,127,127,.35)', 'stroke-width': '1'
	}));
	svg.appendChild(svgEl('polyline', {
		'points': polyline('total'), 'fill': 'none',
		'stroke': SERIES_COLORS[0], 'stroke-width': '2'
	}));
	svg.appendChild(svgEl('polyline', {
		'points': polyline('error_count'), 'fill': 'none',
		'stroke': SERIES_COLORS[3], 'stroke-width': '2', 'stroke-dasharray': '4 3'
	}));

	var legend = E('div', { 'class': 'oxidns-legend' }, [
		E('span', {}, [
			E('span', { 'class': 'oxidns-swatch', 'style': 'background:' + SERIES_COLORS[0] }),
			' ' + _('Total')
		]),
		E('span', { 'style': 'margin-left:1rem' }, [
			E('span', { 'class': 'oxidns-swatch', 'style': 'background:' + SERIES_COLORS[3] }),
			' ' + _('Errors')
		])
	]);

	var result = [svg, legend];
	if (truncated)
		result.push(note(_('Sample is truncated; showing the newest records.')));
	return result;
}

function backendMessage(err, fallback) {
	var code = err && err.code;
	if (code === 'core_api_unavailable')
		return _('The core API is unreachable. Start OxiDNS or check the API credentials.');
	return fallback || _('Refresh failed');
}

function setError(root, message) {
	var node = root.querySelector('#oxidns-stats-error');
	if (!node)
		return;
	node.textContent = message || '';
	node.style.display = message ? 'block' : 'none';
}

function applyData(root, data) {
	if (!data || data.ok === false) {
		setError(root, backendMessage(data, _('The core API is unreachable. Start OxiDNS or check the API credentials.')));
		return;
	}

	setError(root, '');
	var model = buildModel(data);

	DOM.content(root.querySelector('#oxidns-stats-cards'), buildCards(model));
	DOM.content(root.querySelector('#oxidns-stats-upstreams'), buildUpstreamTable(model.upstreams));
	DOM.content(root.querySelector('#oxidns-stats-splits'), model.recorder.available
		? buildDonut(model.splits)
		: note(_('Query recorder is unavailable or has no history.')));
	DOM.content(root.querySelector('#oxidns-stats-clients'), model.recorder.available
		? buildTopTable(model.recorder.clients, _('Client'), model.recorder.sampleSize)
		: note(_('Query recorder is unavailable or has no history.')));
	DOM.content(root.querySelector('#oxidns-stats-qnames'), model.recorder.available
		? buildTopTable(model.recorder.qnames, _('Domain'), model.recorder.sampleSize)
		: note(_('Query recorder is unavailable or has no history.')));
	DOM.content(root.querySelector('#oxidns-stats-trend'), model.recorder.available
		? buildTrend(model.trend, model.recorder.sampleTruncated)
		: note(_('Query recorder is unavailable or has no history.')));
}

function refresh(root) {
	return Promise.resolve(callStats()).then(function(data) {
		if (isAttached(root))
			applyData(root, data);
	}).catch(function(err) {
		if (isAttached(root))
			setError(root, backendMessage(err, _('Refresh failed')));
	});
}

function showNotes() {
	modal.show(_('Data notes'), [
		E('p', {}, _('Counters come from the core /api/metrics and /api/system endpoints.')),
		E('p', {}, _('Client and domain rankings come from the query recorder over the last 24 hours.')),
		E('p', {}, _('Acceptance is approximated by successful responses divided by attempts; OxiDNS does not expose a consensus-winner counter.')),
		E('p', {}, _('Traffic split uses recorder plugin samples; a plugin may handle more than one query, so shares are indicative.')),
		E('div', { 'class': 'cbi-button-row' }, [
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-neutral',
				'click': function(ev) { ev.preventDefault(); modal.hide(); }
			}, _('Close'))
		])
	]);
}

function cleanupPoll() {
	if (pollFn) {
		if (typeof poll.remove === 'function')
			poll.remove(pollFn);
		pollFn = null;
	}
	if (viewObserver) {
		try { viewObserver.disconnect(); } catch (e) {}
		viewObserver = null;
	}
}

function beginRender() {
	if (viewRoot && !isAttached(viewRoot))
		cleanupPoll();
	renderGeneration++;
}

function watchView(root, generation) {
	viewRoot = root || null;
	var viewport = document.getElementById('view');
	if (!viewport || typeof MutationObserver !== 'function')
		return;

	viewObserver = new MutationObserver(function() {
		if (!isAttached(root)) {
			cleanupPoll();
			if (generation === renderGeneration)
				viewRoot = null;
		}
	});
	viewObserver.observe(viewport, { childList: true, subtree: false });
}

function bind(root, data, generation) {
	window.setTimeout(function() {
		if (generation !== renderGeneration || !isAttached(root))
			return;

		watchView(root, generation);
		root.querySelector('[data-action="refresh"]').addEventListener('click', function(ev) {
			ev.preventDefault();
			return refresh(root);
		});
		root.querySelector('[data-action="notes"]').addEventListener('click', function(ev) {
			ev.preventDefault();
			showNotes();
		});
		pollFn = function() {
			if (tabs.isActive(root))
				refresh(root);
		};
		poll.add(pollFn, 15);
	}, 0);
}

return baseclass.extend({
	load: function() {
		return Promise.resolve(callStats()).catch(function(err) {
			return {
				ok: false,
				code: err && err.code,
				message: err && err.message
			};
		});
	},

	render: function(data) {
		ensureStyles();
		beginRender();
		var generation = renderGeneration;

		var root = E('div', { 'id': 'oxidns-stats', 'class': 'oxidns-stats' }, [
			E('div', { 'class': 'cbi-section' }, [
				E('div', { 'class': 'cbi-section-node' }, [
					E('div', { 'class': 'cbi-button-row' }, [
						E('button', {
							'type': 'button',
							'data-action': 'refresh',
							'class': 'btn cbi-button cbi-button-neutral'
						}, _('Refresh')),
						E('button', {
							'type': 'button',
							'data-action': 'notes',
							'class': 'btn cbi-button cbi-button-neutral'
						}, _('Data notes'))
					]),
					E('div', {
						'id': 'oxidns-stats-error',
						'class': 'alert-message',
						'style': 'display:none',
						'aria-live': 'polite'
					})
				])
			]),
			E('div', { 'id': 'oxidns-stats-cards', 'class': 'oxidns-stats-cards' }),
			section(_('Query trend'), E('div', { 'id': 'oxidns-stats-trend' })),
			E('div', { 'class': 'oxidns-stats-grid' }, [
				section(_('Traffic split'), E('div', { 'id': 'oxidns-stats-splits' })),
				section(_('Upstream DNS statistics'), E('div', { 'id': 'oxidns-stats-upstreams' }))
			]),
			E('div', { 'class': 'oxidns-stats-grid' }, [
				section(_('Top clients'), E('div', { 'id': 'oxidns-stats-clients' })),
				section(_('Top queried domains'), E('div', { 'id': 'oxidns-stats-qnames' }))
			])
		]);

		applyData(root, data);
		bind(root, data, generation);
		return root;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
