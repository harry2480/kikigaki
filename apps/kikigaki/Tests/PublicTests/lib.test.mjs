// 画面の、DOMに触れない規則のテスト。pnpm test:web で動かす。
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { clock, duration, meterValue } from '../../Sources/Web/Public/lib/format.js';
import { Lines, isAtBottom } from '../../Sources/Web/Public/lib/lines.js';
import { parse } from '../../Sources/Web/Public/lib/markdown.js';

test('時間の表し方', () => {
	assert.equal(clock(3723.9), '1:02:03');
	assert.equal(clock(-1), '0:00:00');
	assert.equal(duration(3900), '1時間5分');
	assert.equal(duration(undefined), '録音中');
	assert.equal(meterValue(-90), 0);
	assert.equal(meterValue(-30), 50);
	assert.equal(meterValue(0), 100);
});

test('同じ番号を2回受け取っても増えず、位置の順に並ぶ', () => {
	const lines = new Lines();
	lines.put('segment', { id: 1, position: 0, text: undefined });
	lines.put('segment', { id: 3, position: 20 });
	// 遅れて届いた区間と、同じ位置の一時停止
	assert.deepEqual(
		[
			lines.put('segment', { id: 2, position: 10 }),
			lines.put('pause', { id: 1, position: 10 }),
		].map(({ index, isNew }) => ({ index, isNew })),
		[
			{ index: 1, isNew: true },
			{ index: 1, isNew: true },
		],
	);
	const again = lines.put('segment', { id: 1, position: 0, text: '原文' });
	assert.equal(again.isNew, false);
	assert.deepEqual(
		lines.items.map((line) => line.key),
		['segment-1', 'pause-1', 'segment-2', 'segment-3'],
	);
	assert.equal(lines.items[0].value.text, '原文');
});

test('一番下を読んでいるかの判定', () => {
	assert.equal(isAtBottom(1000, 500, 1500), true);
	assert.equal(isAtBottom(900, 500, 1500), false);
});

test('ノートの見出し、箇条書き、段落を読み、HTMLは文字のまま残す', () => {
	assert.deepEqual(parse('# 題\n日時\n\n## 要点\n- 一\n- 二\n  続き\n\n<b>x</b>\n二行目'), [
		{ type: 'heading', level: 1, text: '題' },
		{ type: 'paragraph', text: '日時' },
		{ type: 'heading', level: 2, text: '要点' },
		{ type: 'list', items: ['一', '二\n続き'] },
		{ type: 'paragraph', text: '<b>x</b>\n二行目' },
	]);
});
