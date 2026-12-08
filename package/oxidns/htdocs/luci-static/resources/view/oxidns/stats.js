'use strict';
'require view';
'require view.oxidns.parts.stats as panel';

/* Statistics is a read-only view of the running core's counters and the
 * query recorder history. The panel lives in parts/ so the same renderer can
 * be reused inside a tab container without duplicating the data layer. */
return view.extend({
	load: function() {
		return panel.load();
	},
	render: function(data) {
		return panel.render(data);
	},
	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
