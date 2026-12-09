'use strict';
// rpcd ucode 对象 m87k：提供 tempinfo 方法给 LuCI 状态页使用。
// 不修改上游 luci-mod-status，避免随 luci 升级失效。

import { popen } from 'fs';

function read_tempinfo() {
	let fd = popen('/sbin/tempinfo');

	if (!fd)
		return { tempinfo: '?' };

	let out = fd.read('all');
	fd.close();

	if (length(out) == 0)
		out = '?';

	return { tempinfo: trim(out) };
}

return {
	m87k: {
		tempinfo: { call: read_tempinfo }
	}
};
