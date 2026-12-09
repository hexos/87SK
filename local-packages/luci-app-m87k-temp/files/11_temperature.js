'use strict';
'require baseclass';
'require rpc';

var callTempInfo = rpc.declare({ object: 'm87k', method: 'tempinfo' });

return baseclass.extend({
	// 状态页章节标题：显示中文（本固件默认中文界面）
	title: '温度',

	load: function() {
		return L.resolveDefault(callTempInfo(), {});
	},

	render: function(data) {
		var tempinfo = (data && data.tempinfo) ? data.tempinfo : '-';

		return E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td', 'width': '33%' }, 'CPU'),
				E('td', { 'class': 'td' }, tempinfo)
			])
		]);
	}
});
