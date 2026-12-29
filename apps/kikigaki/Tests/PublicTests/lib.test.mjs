// 画面の、DOMに触れない規則のテスト。pnpm test:web で動かす。
import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
	clock,
	dateTime,
	dayWithWeekday,
	duration,
	meterValue,
	time,
} from '../../Sources/Web/Public/lib/format.js';
import { isJapanese } from '../../Sources/Web/Public/lib/japanese.js';
import { isAtBottom, Lines } from '../../Sources/Web/Public/lib/lines.js';
import { parse } from '../../Sources/Web/Public/lib/markdown.js';
import { isNone, items, sections } from '../../Sources/Web/Public/lib/note.js';
import { byDay, noteStatus } from '../../Sources/Web/Public/lib/talks.js';

test('時間の表し方', () => {
	assert.equal(clock(3723.9), '01:02:03');
	assert.equal(clock(-1), '00:00:00');
	assert.equal(duration(3900), '1時間5分');
	assert.equal(duration(undefined), '録音中');
	const date = new Date(2027, 0, 15, 9, 5);
	assert.equal(time(date), '09:05');
	assert.equal(dateTime(date), '2027年1月15日 09:05');
	assert.equal(dayWithWeekday(date), '2027年1月15日（金）');
	assert.equal(meterValue(-90), 0);
	assert.equal(meterValue(Number.NEGATIVE_INFINITY), 0);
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
	assert.equal(isAtBottom(960, 500, 1500), false);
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

test('ノートを見出しごとに分け、題と日時の行は除く', () => {
	const note = '# 題\n\n日時\n\n## 要点\n\n- 一\n- 二\n\n## 聞き取りが怪しい所\n\nなし\n';
	const [points, doubt] = sections(note);
	assert.equal(points.title, '要点');
	assert.deepEqual(items(points.blocks), ['一', '二']);
	assert.equal(isNone(points.blocks), false);
	assert.equal(isNone(doubt.blocks), true);
	assert.deepEqual(sections('# 題\n\n本文'), []);
});

test('講演を日付ごとに分け、ノートの状態を言葉にする', () => {
	const talk = (day, noteStatus) => ({ startedAt: new Date(2027, 0, day, 10), noteStatus });
	const groups = byDay([talk(16), talk(15), talk(15)]);
	assert.deepEqual(
		groups.map((group) => [group.day, group.talks.length]),
		[
			['2027年1月16日（土）', 1],
			['2027年1月15日（金）', 2],
		],
	);
	assert.equal(noteStatus(talk(15)).label, '録音中');
	assert.deepEqual(noteStatus(talk(15, 'failed')), { label: '失敗', tone: 'bad' });
});

test('かなを含む文だけを日本語とみなす', () => {
	assert.equal(isJapanese('質問です'), true);
	assert.equal(isJapanese('人工知能'), false);
	assert.equal(isJapanese('Hello'), false);
});
