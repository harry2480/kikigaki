// 画面の、DOMに触れない規則のテスト。pnpm test:web で動かす。
import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
	isSend,
	questionAbout,
	smartReplies,
	stoppable,
} from '../../Sources/Web/Public/lib/chat.js';
import {
	citations,
	segmentHash,
	tabHash,
	talkPath,
	withoutCitationIds,
	withoutOpenCitation,
} from '../../Sources/Web/Public/lib/cite.js';
import {
	divisionMessage,
	edgeText,
	gaps,
	joined,
	lengthOf,
	nearest,
	partsOf,
	secondsOf,
	seriesOf,
	withEnd,
	withGap,
	withStart,
} from '../../Sources/Web/Public/lib/division.js';
import {
	fixes,
	marks,
	nextPhrase,
	normalize,
	occurrences,
	phrases,
	placeFrom,
	places,
	replacePhrase,
	singleLine,
} from '../../Sources/Web/Public/lib/doubts.js';
import { fileKey, spots } from '../../Sources/Web/Public/lib/fingerprint.js';
import {
	audioFileName,
	clock,
	dateTime,
	dayWithWeekday,
	duration,
	meterValue,
	time,
} from '../../Sources/Web/Public/lib/format.js';
import { host } from '../../Sources/Web/Public/lib/host.js';
import {
	byName,
	fileSize,
	knownText,
	moved,
	resultText,
	talkName,
} from '../../Sources/Web/Public/lib/imports.js';
import { isJapanese, isMostlyForeign } from '../../Sources/Web/Public/lib/japanese.js';
import { draftLabel, isAtBottom, isDraftShown, Lines } from '../../Sources/Web/Public/lib/lines.js';
import { soundAt } from '../../Sources/Web/Public/lib/listen.js';
import { bolds, parse } from '../../Sources/Web/Public/lib/markdown.js';
import { continued, decorate } from '../../Sources/Web/Public/lib/marks.js';
import {
	isNone,
	items,
	leftDoubts,
	sections,
	starterQuestions,
} from '../../Sources/Web/Public/lib/note.js';
import {
	dividedWork,
	preparationProgress,
	remainingText,
	running,
	stepTimer,
	talkWorks,
	workText,
} from '../../Sources/Web/Public/lib/progress.js';
import { excerpt, matches, replaced, wrongs } from '../../Sources/Web/Public/lib/replace.js';
import { isPlain, rich } from '../../Sources/Web/Public/lib/rich.js';
import {
	noSoundMessage,
	sourceChoices,
	sourceHint,
	sourceLabel,
} from '../../Sources/Web/Public/lib/sources.js';
import {
	sameSpeaker,
	speakerChange,
	speakerMessage,
	speakerRun,
} from '../../Sources/Web/Public/lib/speakers.js';
import {
	halves,
	previousPart,
	savedOffset,
	splitPoint,
	within,
} from '../../Sources/Web/Public/lib/split.js';
import {
	byDay,
	deleteMessage,
	groupParts,
	noteStatus,
	searchTalks,
} from '../../Sources/Web/Public/lib/talks.js';
import { spokenLength, turns } from '../../Sources/Web/Public/lib/timeline.js';
import { behindText, infoText, toolText } from '../../Sources/Web/Public/lib/video.js';

test('止める質問は、答えている途中のものが先', () => {
	const question = (/** @type {number} */ id, /** @type {any} */ status) => ({ id, status });
	const waiting = [question(1, 'done'), question(2, 'pending'), question(3, 'pending')];
	assert.equal(stoppable(waiting)?.id, 2);
	assert.equal(stoppable([...waiting, question(4, 'processing')])?.id, 4);
	assert.equal(stoppable([question(1, 'done'), question(2, 'failed')]), undefined);
});

test('選んだ文字についての質問', () => {
	assert.equal(
		questionAbout(' 評価が\n  大事 ', '10:05'),
		'「評価が 大事」（10:05の発言）について教えてください',
	);
	assert.equal(questionAbout('評価'), '「評価」について教えてください');
	assert.equal(questionAbout(' \n '), '');
	// 長くても、質問の上限の1000文字に収める
	assert.ok(questionAbout('😀'.repeat(2000), '10:05').startsWith(`「${'😀'.repeat(500)}…」`));
});

test('続きの質問の候補は、最後の質問に答え終わってから出す', () => {
	const done = { status: /** @type {const} */ ('done'), isStopped: false, suggestions: ['次は?'] };
	assert.deepEqual(smartReplies([]), []);
	assert.deepEqual(smartReplies([done]), ['次は?']);
	assert.deepEqual(smartReplies([{ ...done, isStopped: true }]), []);
	assert.deepEqual(smartReplies([done, { ...done, status: 'pending' }]), []);
});

test('コピーする答えから、文の番号を除く', () => {
	assert.equal(
		withoutCitationIds('6月です [10:05 #123]。[10:05 #1, 10:06 #2] #3 [注 #4]'),
		'6月です [10:05]。[10:05, 10:06] #3 [注 #4]',
	);
});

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

test('書き出す音声のファイル名', () => {
	const date = new Date(2027, 0, 5, 9, 5);
	assert.equal(audioFileName(date, '基調講演'), '2027-01-05 0905 基調講演.wav');
	assert.equal(audioFileName(date, 'A/B: "C"\n?'), '2027-01-05 0905 A-B- -C---.wav');
	const long = audioFileName(date, '😀'.repeat(200));
	assert.equal(long, `2027-01-05 0905 ${'😀'.repeat(45)}.wav`);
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

test('太字とほかの文字を分け、閉じていない印は文字のまま残す', () => {
	assert.deepEqual(bolds('前**太**後'), [
		{ text: '前', isBold: false },
		{ text: '太', isBold: true },
		{ text: '後', isBold: false },
	]);
	assert.deepEqual(bolds('2**3'), [{ text: '2**3', isBold: false }]);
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

test('ノートの怪しい所から、直した語句だけを除く', () => {
	const segments = [
		{ id: 1, text: '再起動します', original: '最起動します', doubts: [] },
		{ id: 2, text: '紀藤さん', doubts: [] },
		{ id: 3, text: '木藤さんと標準', original: '紀藤さんとスタンダード', doubts: [] },
	];
	const texts = [
		'[10:00] 最起動: 文脈に合わない',
		// ほかの文にまだ残っている
		'[10:01] 紀藤: 名前の誤り',
		'[10:02] 「スタンダード」: 製品名の誤り',
		// 文字起こしに無い語句と、形の違う項目は残す
		'[10:03] 見当たらない語句: 理由',
		'自由な書き方の項目',
	];
	assert.deepEqual(leftDoubts(texts, segments), [texts[1], texts[3], texts[4]]);
	assert.deepEqual(leftDoubts(['なし'], segments), ['なし']);
});

test('自動で直した所を、語句ごとに多い順で並べる', () => {
	const doubt = (id, phrase, value, isAutomatic = true) => ({
		id,
		phrase,
		candidates: [value],
		reason: '',
		isAutomatic,
	});
	const segments = [
		{ text: '再帰とZod', doubts: [doubt(1, '再起', '再帰'), doubt(2, 'ゾッド', 'Zod')] },
		// 本人が直した所と、もう文に無い所は出さない
		{ text: 'Zodと型', doubts: [doubt(3, 'ゾッド', 'Zod'), doubt(4, '方', '型', false)] },
		{ text: '消した', doubts: [doubt(5, '再起', '再帰')] },
	];
	assert.deepEqual(
		fixes(segments).map(({ phrase, value, places }) => [phrase, value, places.map(({ id }) => id)]),
		[
			['ゾッド', 'Zod', [2, 3]],
			['再起', '再帰', [1]],
		],
	);
});

test('分けた講演を、元の録音の下に始まりの順でまとめる', () => {
	const talk = (id, originId, start = 0) => ({ id, originId, start });
	// 元の録音(9)が消えている講演は、ほかと同じに並べる
	const talks = [talk(5), talk(4, 1, 20), talk(3, 1, 10), talk(2, 9), talk(1), talk(6, 4)];
	const { tops, parts } = groupParts(talks);
	assert.deepEqual(
		tops.map(({ id }) => id),
		[5, 2, 1],
	);
	assert.deepEqual(
		[...parts].map(([id, group]) => [id, group.map((item) => item.id)]),
		[
			[1, [3, 4]],
			[4, [6]],
		],
	);
});

test('分けた講演の、何番目かと前後が分かる', () => {
	const siblings = [{ id: 3 }, { id: 4 }, { id: 7 }];
	const at = (id) => seriesOf({ talk: { id }, siblings });
	assert.deepEqual(at(3), { position: '1/3', previous: undefined, next: { id: 4 } });
	assert.deepEqual(at(7), { position: '3/3', previous: { id: 4 }, next: undefined });
	assert.equal(at(9), undefined);
	assert.equal(seriesOf({ talk: { id: 3 }, siblings: [{ id: 3 }] }), undefined);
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

test('講演を、名前と日時と言語で探す', () => {
	const talk = (id, displayName, day, languageLabel) => ({
		id,
		displayName,
		startedAt: new Date(2027, 0, day, 10, 5),
		languageLabel,
	});
	const talks = [talk(1, 'AIの評価', 15, '日本語'), talk(2, 'Ｒｅａｃｔの設計', 16, '英語')];
	const ids = (query) => searchTalks(talks, query).map(({ id }) => id);
	assert.deepEqual(ids(' 　'), [1, 2]);
	assert.deepEqual(ids('react'), [2]);
	assert.deepEqual(ids('ａｉ　評価'), [1]);
	assert.deepEqual(ids('1月16日'), [2]);
	assert.deepEqual(ids('評価 英語'), []);
});

test('かなを含む文だけを日本語とみなす', () => {
	assert.equal(isJapanese('質問です'), true);
	assert.equal(isJapanese('人工知能'), false);
	assert.equal(isJapanese('Hello'), false);
});

test('講演の始まりと終わりの言葉を、文の切れ目で出す', () => {
	const edge = (side, ...texts) =>
		edgeText(
			texts.map((text) => ({ text })),
			{ first: 0, last: texts.length - 1 },
			side,
		);
	const long = `${'あ'.repeat(90)}。`;
	// 長ければ、始まりは出だしから、終わりは締めの言葉まで
	assert.equal(edge('first', `始めます。${long}${long}`), `始めます。${long}`);
	assert.equal(edge('last', `${long}${long}以上です。`), `${long}以上です。`);
	// 文の途中で区間が変わっていれば、隣の区間とつなぐ
	assert.equal(edge('first', 'それでは', '始めます。', long, long), `それでは始めます。${long}`);
	assert.equal(edge('last', long, long, 'Thank you', 'all. Bye.'), 'Thank you all. Bye.');
	assert.equal(edge('first', 'v1.2の話です。'), 'v1.2の話です。');
	// 1つの文が目安より長くても、文末まで出す
	const sentence = `${'い'.repeat(150)}。`;
	assert.equal(edge('first', sentence + long), sentence);
	assert.equal(edge('last', long + sentence), sentence);
	// 文末が無いまま続けば、読点で切る
	const endless = `${'う'.repeat(119)}、`.repeat(4);
	assert.equal(edge('first', endless), `${'う'.repeat(119)}、…`);
	assert.equal(edge('last', endless), `…${'う'.repeat(119)}、`);
	// 範囲の外の文は入れない
	const three = [{ text: '前。' }, { text: '中。' }, { text: '後。' }];
	assert.equal(edgeText(three, { first: 1, last: 1 }, 'first'), '中。');
});

test('発言の流れは、話した人が替わる所で区切り、次の人までを長さにする', () => {
	const at = (id, position, speaker, text = '話') => ({ id, position, speaker, text, seconds: 5 });
	const segments = [at(1, 103, 1), at(2, 110, 1), at(3, 130, 2), at(4, 140, 1, ''), at(5, 150, 2)];
	assert.deepEqual(turns({ start: 100, seconds: 80 }, segments), [
		{ speaker: 1, segmentId: 1, start: 0, length: 30 },
		{ speaker: 2, segmentId: 3, start: 30, length: 50 },
	]);
	// 分からない話者も1人分として区切り、講演の長さが無ければ最後の文まで
	const unknown = turns({ start: 0, seconds: undefined }, [at(1, 0, 1), at(2, 10, undefined)]);
	assert.deepEqual(unknown[1], { speaker: undefined, segmentId: 2, start: 10, length: 5 });
	assert.deepEqual(turns({ start: 0, seconds: 10 }, []), []);
	assert.deepEqual([4, 59.7, 90, 600].map(spokenLength), ['4秒', '1分', '2分', '10分']);
});

test('ファイルの見分けは、中身が同じなら同じで、名前には関わらない', async () => {
	const body = new Uint8Array(3_000_000).map((_, at) => at % 251);
	const changed = body.slice();
	changed[changed.length - 1] ^= 1;
	const key = await fileKey(new File([body], 'a.mp4'));
	assert.match(key ?? '', /^[0-9a-f]{64}$/);
	assert.equal(await fileKey(new File([body], 'b.mp4')), key);
	assert.notEqual(await fileKey(new File([changed], 'a.mp4')), key);
	assert.notEqual(await fileKey(new File([body, '0'], 'a.mp4')), key);
	assert.deepEqual(spots(10), [0]);
	assert.equal(spots(1e10).length, 16);
});

test('取り込み済みの音を、日付と、講演が残っているかを添えて知らせる', () => {
	const addedAt = new Date(2027, 0, 2).toISOString();
	assert.equal(
		knownText({ name: '型の話', addedAt, talkId: 1 }),
		'「型の話」と同じ音声です（2027年1月2日に取り込み済み）',
	);
	assert.equal(knownText({ name: '型の話', talkId: 1 }), '「型の話」と同じ音声です');
	assert.equal(
		knownText({ name: '型の話', addedAt }),
		'「型の話」と同じ音声です（2027年1月2日に取り込み済み、講演は削除済み）',
	);
});

test('裏で進める取り込みの、結果か続きであることを伝える', () => {
	assert.equal(resultText({ title: '型の話' }), '前に終わらなかったので、続きから進めています');
	assert.equal(resultText({ title: '型の話', talkId: 3 }), '「型の話」を取り込みました');
	assert.equal(
		resultText({ title: '型の話', problem: '音を読み取れませんでした' }),
		'「型の話」を取り込めませんでした。音を読み取れませんでした',
	);
});

test('選んだ所に記号を付け、もう一度押すと外す', () => {
	const apply = (value, start, end, mark) => {
		const change = decorate(value, start, end, mark);
		const text = value.slice(0, change.from) + change.text + value.slice(change.to);
		return [text, text.slice(change.start, change.end)];
	};
	assert.deepEqual(apply('前の語 後', 0, 4, 'bold'), ['**前の語** 後', '前の語']);
	assert.deepEqual(apply('**前の語** 後', 2, 5, 'bold'), ['前の語 後', '前の語']);
	assert.deepEqual(apply('**語**', 2, 3, 'italic'), ['***語***', '語']);
	assert.deepEqual(apply('***語***', 3, 4, 'italic'), ['**語**', '語']);
	assert.deepEqual(apply('語', 1, 1, 'code'), ['語``', '']);
	assert.deepEqual(apply('公式を見る', 0, 2, 'link'), ['[公式](https://)を見る', 'https://']);
	assert.deepEqual(apply('一\n二\n三', 0, 3, 'numbers'), ['1. 一\n2. 二\n三', '1. 一\n2. 二']);
	assert.deepEqual(apply('- 一\n- 二', 0, 7, 'bullets'), ['一\n二', '一\n二']);
	assert.deepEqual(apply('- 一', 3, 3, 'heading'), ['## 一', '']);
	assert.deepEqual(apply('- 一\n二', 0, 5, 'tasks'), ['- [ ] 一\n- [ ] 二', '- [ ] 一\n- [ ] 二']);
	assert.deepEqual(apply('- [x] 一', 7, 7, 'tasks'), ['一', '']);
	assert.deepEqual(apply('- [ ] 一', 7, 7, 'bullets'), ['- 一', '']);
	assert.deepEqual(apply('\n一', 0, 0, 'quote'), ['> \n一', '']);
});

test('箇条書きの中で改行すると、次の行に記号を続ける', () => {
	const after = (value) => {
		const change = continued(value, value.length);
		return change && value.slice(0, change.from) + change.text + value.slice(change.to);
	};
	assert.equal(after('- 一\n'), '- 一\n- ');
	assert.equal(after('前\n  9. 一\n'), '前\n  9. 一\n  10. ');
	assert.equal(after('- 一\n- \n'), '- 一\n');
	assert.equal(after('- [x] 一\n'), '- [x] 一\n- [ ] ');
	assert.equal(after('- [ ] \n'), '');
	assert.equal(after('ただの文\n'), null);
	assert.equal(after('\n'), null);
});

test('質問の例は、ノートの「よくある質問」から3つまで出す', () => {
	const note = (list) => `# 題\n\n## 要約\n\n話\n\n## よくある質問\n\n${list}\n\n## 原文\n\n文\n`;
	assert.deepEqual(starterQuestions(note('- 一\n- 二\n- 三\n- 四')), ['一', '二', '三']);
	assert.deepEqual(starterQuestions(note(`- ${'長'.repeat(61)}\n- 二`)), ['二']);
	assert.deepEqual(starterQuestions(note('なし')), []);
	assert.deepEqual(starterQuestions('# 題\n\n## 要約\n\n話\n'), []);
});

test('話者は、変わる所にだけ出す', () => {
	const speakers = [
		{ number: 1, name: '', displayName: '話者1' },
		{ number: 2, name: '司会', displayName: '司会' },
	];
	const said = (speaker, text = 'a') => ({ speaker, text });
	assert.equal(speakerChange(speakers, undefined, said(1)).label, '話者1');
	assert.equal(speakerChange(speakers, said(1), said(1)), null);
	assert.deepEqual(speakerChange(speakers, said(1), said(2)), {
		label: '司会',
		speaker: speakers[1],
	});
	assert.deepEqual(speakerChange(speakers, said(1), said(undefined)), {
		label: '不明',
		speaker: undefined,
	});
	assert.equal(speakerChange(speakers, said(1), said(undefined, '')), null);
	// 話者を付けていない講演
	assert.equal(speakerChange([], undefined, said(undefined)), null);
});

test('名前を変えると1人にまとまる話者を見つける', () => {
	const speakers = [
		{ number: 1, name: '', displayName: '話者1' },
		{ number: 2, name: '山田 花子', displayName: '山田 花子' },
		{ number: 3, name: '司会', displayName: '司会' },
	];
	assert.equal(sameSpeaker(speakers, speakers[2], ' 山田  花子 ').number, 2);
	assert.equal(sameSpeaker(speakers, speakers[2], '話者1').number, 1);
	for (const name of ['司会', '', '別の人']) {
		assert.equal(sameSpeaker(speakers, speakers[2], name), undefined);
	}
});

test('続く同じ話者の文は、別の人の文の前までにする', () => {
	const segments = [1, 2, 2, 3, 2].map((speaker, index) => ({
		id: index + 1,
		speaker,
		// 隠している文は数えない
		text: index === 3 ? '' : 'a',
	}));
	const ids = (id) => speakerRun(segments, id).map((segment) => segment.id);
	assert.deepEqual(ids(1), [1]);
	assert.deepEqual(ids(2), [2, 3, 5]);
	assert.deepEqual(ids(5), [5]);
});

test('文を分ける所', () => {
	assert.deepEqual(halves('お願いします。はい。', 7), {
		first: 'お願いします。',
		second: 'はい。',
	});
	assert.equal(halves('はい。', 0), null);
	assert.equal(halves(' はい。', 1), null);
	assert.equal(halves('はい。 ', 3), null);
	const segment = { position: 100, seconds: 20 };
	assert.equal(splitPoint(segment, 5, 20), 105);
	assert.equal(splitPoint(segment, 20, 20), 119.8);
	assert.equal(within(90, 100, 120), 100.2);
});

test('直している途中で分ける所を、保存した文の位置に直す', () => {
	assert.equal(savedOffset('前です。後です。', '前です。'), 4);
	// 行の終わりの空白は、保存すると消える
	assert.equal(savedOffset('前です。\n後です。', '前です。  \n'), 4);
	assert.equal(savedOffset('前', '前です。'), 1);
});

test('1つに戻せるのは、同じ文から分けた、続きの文だけ', () => {
	const segments = [
		{ id: 1 },
		{ id: 2, whole: 10 },
		{ id: 3, whole: 10 },
		{ id: 4, whole: 20 },
		{ id: 5 },
	];
	assert.equal(previousPart(segments, 3).id, 2);
	for (const id of [1, 2, 4, 5, 9]) assert.equal(previousPart(segments, id), undefined);
});

test('話者の判定の様子', () => {
	assert.equal(speakerMessage({}), '');
	assert.equal(speakerMessage({ speakerStatus: 'done' }), '');
	assert.match(speakerMessage({ speakerStatus: 'pending' }), /見分けています/);
	assert.match(speakerMessage({ speakerStatus: 'failed' }), /話者を付ける/);
});

test('録音元の名前と案内', () => {
	const builtIn = { id: 'b', name: 'MacBook Proのマイク', kind: 'builtInMicrophone' };
	const app = { id: 'app:z', name: 'zoom.us', kind: 'app' };
	const system = { id: 'system', name: 'Macの音すべて', kind: 'system' };
	assert.equal(sourceLabel(builtIn), 'MacBook Proのマイク（内蔵）');
	assert.equal(sourceLabel(app), 'zoom.usの音だけ');
	assert.equal(sourceLabel(system), 'Macの音すべて');
	assert.equal(sourceHint(builtIn), '');
	for (const source of [app, system]) {
		assert.match(sourceHint(source), /話し声は入りません/);
		assert.match(noSoundMessage(source), /許可/);
	}
	assert.equal(noSoundMessage(builtIn), '音が入っていません');
});

test('Windowsでは「PC」と呼び、Macだけの案内を出さない', () => {
	const system = { id: 'system', name: 'PCの音すべて', kind: 'system' };
	host.name = 'PC';
	try {
		assert.match(sourceHint(system), /^PCの中で/);
		for (const text of [sourceHint(system), noSoundMessage(system)]) {
			assert.doesNotMatch(text, /Mac|許可/);
		}
		assert.match(deleteMessage([{ displayName: 'a' }]).message, /PCのゴミ箱/);
		assert.match(
			sourceHint({ id: 'app:zoom.exe', name: 'Zoom', kind: 'app' }),
			/^Zoomが鳴らす音だけ/,
		);
	} finally {
		host.name = 'Mac';
	}
});

test('選んだアプリが無くなっても、マイクには変えずに残す', () => {
	const mic = { id: 'b', name: '内蔵マイク', kind: 'builtInMicrophone' };
	const app = { id: 'app:z', name: 'zoom.us', kind: 'app' };
	assert.deepEqual(sourceChoices([mic], app), [
		{ id: 'b', label: '内蔵マイク' },
		{ id: 'app:z', label: 'zoom.usの音だけ（見つかりません）' },
	]);
	assert.equal(sourceChoices([mic, app], app).length, 2);
	assert.equal(sourceChoices([mic], undefined).length, 1);
});

test('書きかけの文は、同じ所の正式な文が届くまで出す', () => {
	const draft = { talkId: 1, position: 10, at: '', text: 'Hello' };
	const segment = (position, text, status = 'done') => ({
		kind: 'segment',
		position,
		value: { text, status },
	});
	assert.equal(isDraftShown([], undefined), false);
	assert.equal(isDraftShown([], draft), true);
	assert.equal(isDraftShown([segment(2, 'before')], draft), true);
	assert.equal(isDraftShown([segment(10, undefined, 'processing')], draft), true);
	assert.equal(isDraftShown([segment(10, 'Hello there.')], draft), false);
	assert.equal(isDraftShown([segment(10, '')], draft), false);
	assert.equal(isDraftShown([segment(10, undefined, 'failed')], draft), false);
	assert.equal(isDraftShown([segment(20, 'after')], draft), false);
});

test('書きかけの文の終わりは、句点を外して「…」にする', () => {
	assert.equal(draftLabel('better or.'), 'better or…');
	assert.equal(draftLabel('これから。'), 'これから…');
	assert.equal(draftLabel('終わり？'), '終わり？…');
});

test('削除の確認には、1件なら名前、複数なら件数を出す', () => {
	const talk = { displayName: '基調講演' };
	assert.equal(deleteMessage([talk]).title, '「基調講演」を削除しますか');
	assert.equal(deleteMessage([talk, talk]).title, '2件の講演を削除しますか');
	assert.doesNotMatch(deleteMessage([{ ...talk, noteStatus: 'done' }]).message, /途中でやめます/);
	const working = { ...talk, noteStatus: 'done', doubtStatus: 'processing' };
	assert.match(
		deleteMessage([talk, working]).message,
		/^終わっていないノート作成などの処理は、途中でやめます/,
	);
});

test('怪しい語句の探し方と置き換え', () => {
	assert.deepEqual(occurrences('standard, Zstandard, standards, standard', 'standard'), [0, 32]);
	assert.deepEqual(occurrences('最起動と最起動', '最起動'), [0, 4]);
	assert.deepEqual(occurrences('文', ''), []);
	assert.equal(replacePhrase('gzipからstandardへ', 'standard', 'Zstandard'), 'gzipからZstandardへ');
	assert.equal(replacePhrase('最起動と最起動', '最起動', '再起動'), '再起動と再起動');
	assert.equal(replacePhrase('a $1 b', 'a', '$&'), '$& $1 b');
	assert.equal(singleLine('  1行目 \n\n 2行目 '), '1行目 2行目');
	assert.equal(normalize(' # 題\r\n\n\n\n- 一 \n  - 二\n'), '# 題\n\n- 一\n  - 二');
});

test('答えから根拠の印を読む', () => {
	assert.deepEqual(citations('短い答え [10:05 #12]。次は[9:07]'), [
		'短い答え ',
		{ time: '10:05', id: 12 },
		'。次は',
		{ time: '9:07' },
	]);
	assert.deepEqual(citations('[10:05 #12、10:07 #15][10:08 #16〜10:09 #17]'), [
		{ time: '10:05', id: 12 },
		{ time: '10:07', id: 15 },
		{ time: '10:08', id: 16 },
		{ time: '10:09', id: 17 },
	]);
	assert.deepEqual(citations('配列[0]と[メモ]、12:30'), ['配列[0]と[メモ]、12:30']);
	assert.equal(withoutOpenCitation('答え [10:05 #1'), '答え ');
	assert.equal(withoutOpenCitation('答え [10:05 #1]'), '答え [10:05 #1]');
	assert.equal(withoutOpenCitation('配列[a'), '配列[a');
});

test('発言とタブへのURL', () => {
	const none = { talkId: undefined, segmentId: undefined, tab: undefined };
	assert.deepEqual(talkPath(segmentHash(3, 12).slice(2)), { ...none, talkId: 3, segmentId: 12 });
	assert.deepEqual(talkPath('talks/3'), { ...none, talkId: 3 });
	assert.deepEqual(talkPath('talks'), none);
	for (const tab of /** @type {const} */ (['note', 'translation', 'original', 'question'])) {
		assert.deepEqual(talkPath(tabHash(3, tab).slice(2)), { ...none, talkId: 3, tab });
	}
	assert.equal(tabHash(3, 'original'), '#/talks/3/transcript');
	assert.equal(talkPath('talks/3/other'), null);
	assert.equal(talkPath('talks/note'), null);
	assert.equal(talkPath('talks/3/segments/'), null);
	assert.equal(talkPath('terms'), null);
});

test('質問は、変換を決めるEnterでは送らない', () => {
	const enter = { key: 'Enter', keyCode: 13 };
	assert.equal(isSend(enter, false), true);
	assert.equal(isSend({ ...enter, isComposing: true }, false), false);
	assert.equal(isSend({ ...enter, keyCode: 229 }, false), false);
	assert.equal(isSend({ ...enter, metaKey: true, isComposing: true }, false), false);
	assert.equal(isSend({ ...enter, shiftKey: true }, false), false);
	assert.equal(isSend({ key: 'a', keyCode: 65 }, false), false);
	// スマホでは、Enterは改行
	assert.equal(isSend(enter, true), false);
	assert.equal(isSend({ ...enter, metaKey: true }, true), true);
	assert.equal(isSend({ ...enter, ctrlKey: true }, true), true);
});

test('選んだ所だけの置き換え', () => {
	const segment = (id, text) => ({ id, position: id * 10, seconds: 10, text, doubts: [] });
	const segments = [
		segment(1, '紀藤さんと紀藤市の話'),
		segment(2, '関係の無い文'),
		segment(3, undefined),
		segment(4, 'また紀藤さん'),
	];
	const found = matches(segments, '紀藤');
	assert.deepEqual(
		found.map(({ key }) => key),
		['1:0', '1:5', '4:2'],
	);
	const texts = (chosen, value) =>
		replaced(chosen, '紀藤', value).map(({ before, text }) => [before.id, text]);
	assert.deepEqual(texts(found, '木藤'), [
		[1, '木藤さんと木藤市の話'],
		[4, 'また木藤さん'],
	]);
	assert.deepEqual(texts([found[1]], '木藤'), [[1, '紀藤さんと木藤市の話']]);
	assert.deepEqual(texts([], '木藤'), []);
	assert.deepEqual(matches(segments, ''), []);
	assert.deepEqual(excerpt('紀藤さん', 0, 2), { before: '', after: 'さん' });
	const long = excerpt(`${'あ'.repeat(30)}紀藤${'い'.repeat(30)}`, 30, 2);
	assert.deepEqual(long, { before: `…${'あ'.repeat(24)}`, after: `${'い'.repeat(24)}…` });
});

test('怪しい語句を、出てくる数と一緒に並べる', () => {
	const doubt = (id, phrase, isChecked = false) => ({
		id,
		phrase,
		candidates: ['正'],
		reason: '理由',
		isChecked,
	});
	const segments = [
		{
			id: 1,
			position: 0,
			seconds: 10,
			text: '最起動と紀藤',
			doubts: [doubt(1, '最起動'), doubt(2, '紀藤', true)],
		},
		// 印の無い文に出てくる所も数える
		{ id: 2, position: 10, seconds: 10, text: '最起動した', doubts: [] },
		// もう直した語句は出さない
		{ id: 3, position: 20, seconds: 10, text: '直した文', doubts: [doubt(3, '治した')] },
	];
	assert.deepEqual(wrongs(segments), [
		{ phrase: '最起動', candidates: ['正'], reason: '理由', count: 2 },
	]);
});

test('選んだ文字を話している位置の見積もり', () => {
	const segment = { position: 100, seconds: 20 };
	assert.equal(soundAt(segment, 0, 50), 100);
	assert.equal(soundAt(segment, 25, 50), 107);
	assert.equal(soundAt(segment, 50, 50), 117);
	assert.equal(soundAt(segment, 60, 50), 117);
	assert.equal(soundAt(segment, 0, 0), 100);
});

test('確かめていない所の並びと、次の所', () => {
	let id = 0;
	const doubt = (phrase, isChecked = false) => {
		id += 1;
		return { id, phrase, candidates: [], reason: '', isChecked };
	};
	const segment = (number, text, ...doubts) => ({
		id: number,
		position: number * 10,
		text,
		doubts,
	});
	const segments = [
		segment(1, '最起動とクーバネキス', doubt('クーバネキス'), doubt('最起動')),
		segment(2, 'もう直した文', doubt('クーバネキス')),
		segment(3, 'クーバネキスと紀藤', doubt('クーバネキス'), doubt('紀藤', true)),
	];
	const list = places(segments);
	assert.deepEqual(
		list.map((place) => [place.segment.id, place.doubt.phrase]),
		[
			[1, '最起動'],
			[1, 'クーバネキス'],
			[3, 'クーバネキス'],
		],
	);
	assert.equal(phrases(list).length, 2);
	assert.equal(nextPhrase(list, '最起動').doubt.phrase, 'クーバネキス');
	assert.equal(nextPhrase(list, 'クーバネキス').doubt.phrase, '最起動');
	assert.equal(placeFrom(list, 20).segment.id, 3);
	assert.equal(placeFrom(list, 40).segment.id, 1);
	assert.equal(placeFrom([], 0), undefined);

	assert.deepEqual(
		marks(segments[2]).map((part) => [part.text, part.doubt?.phrase]),
		[
			['クーバネキス', 'クーバネキス'],
			['と紀藤', undefined],
		],
	);
	// 重なる語句は、先に始まる長い方だけ
	assert.deepEqual(
		marks(segment(4, '<b>の分散処理', doubt('分散'), doubt('分散処理'), doubt('処理'))).map(
			(part) => part.text,
		),
		['<b>の', '分散処理'],
	);
	assert.deepEqual(marks(segment(5, undefined)), []);
});

test('文の8割以上が日本語以外の講演だけを、日本語以外の講演とみなす', () => {
	const talk = (/** @type {number} */ foreign, /** @type {number} */ japanese) => [
		...Array(foreign).fill({ text: 'GitHub Cloudflare' }),
		...Array(japanese).fill({ text: 'GitHubを使います' }),
	];
	assert.equal(isMostlyForeign(talk(8, 2)), true);
	assert.equal(isMostlyForeign(talk(79, 21)), false);
	assert.equal(isMostlyForeign(talk(1, 9)), false);
	// 声ではなかった区間と、まだ文字になっていない区間は数えない
	assert.equal(isMostlyForeign([...talk(4, 1), { text: '' }, {}]), true);
	assert.equal(isMostlyForeign([{}]), false);
	assert.equal(isMostlyForeign([]), false);
});

test('取り込むファイルの名前から講演名を決める', () => {
	assert.equal(talkName('基調講演.M4A'), '基調講演');
	assert.equal(talkName('v1.2 の話.mp3'), 'v1.2 の話');
	assert.equal(talkName('Dr. Smith'), 'Dr. Smith');
	assert.equal(talkName('.mp3'), '.mp3');
	assert.equal(talkName('録音'), '録音');
	assert.equal(talkName(`${'あ'.repeat(300)}.wav`).length, 200);
});

test('取り込む順番は、初めは名前の順にし、1つずつ動かせる', () => {
	const files = ['10 午後.mp3', '2 午前.m4a', '1 開会.wav'].map((name) => ({ name }));
	assert.deepEqual(
		byName(files).map(({ name }) => name),
		['1 開会.wav', '2 午前.m4a', '10 午後.mp3'],
	);
	const items = ['a', 'b', 'c'];
	assert.deepEqual(moved(items, 0, 2), ['b', 'c', 'a']);
	assert.deepEqual(moved(items, 2, 1), ['a', 'c', 'b']);
	assert.deepEqual(items, ['a', 'b', 'c']);
	assert.deepEqual([10, 12_345_678, 3_210_000_000].map(fileSize), ['1KB', '12MB', '3.2GB']);
});

test('講演の終わっていない処理を、数えられるものは数で出す', () => {
	const talk = {
		id: 1,
		seconds: 60,
		speakerStatus: 'processing',
		doubtStatus: undefined,
		noteStatus: 'pending',
	};
	const live = {
		works: [
			{ talkId: 1, kind: 'transcription', done: 2, total: 7 },
			{ talkId: 2, kind: 'translation', done: 1, total: 3 },
		],
		remaining: [],
	};
	const works = talkWorks(talk, live);
	assert.deepEqual(
		works.map((work) => `${work.label} ${workText(work)}`),
		['文字起こし 7件中2件', '話者の見分け 処理中', 'ノート作成 順番待ち'],
	);
	assert.equal(running(works), works[0]);
	assert.equal(
		running(talkWorks({ ...talk, speakerStatus: 'done' }, { works: [], remaining: [] })),
		undefined,
	);
	const making = { ...talk, speakerStatus: 'done', noteStatus: 'processing' };
	const note = { talkId: 1, kind: 'note', done: 1, total: 4 };
	assert.equal(workText(running(talkWorks(making, { works: [note], remaining: [] }))), '4件中1件');
	// 録音中は、録音の画面に待ちの数が出る
	assert.deepEqual(talkWorks({ ...talk, seconds: undefined }, live), []);
	assert.deepEqual(
		talkWorks({ ...talk, speakerStatus: 'done', noteStatus: 'done' }, { works: [], remaining: [] }),
		[],
	);
});

test('残り時間は、長いほど大まかに伝える', () => {
	const texts = [undefined, 1, 2, 10, 11, 58, 61, 90, 120].map(remainingText);
	assert.deepEqual(texts, [
		'',
		'残り1分以内',
		'残り約2分',
		'残り約10分',
		'残り約15分',
		'残り約1時間',
		'残り約1時間10分',
		'残り約1時間30分',
		'残り約2時間',
	]);
	assert.equal(workText({ isWaiting: true, minutes: 3 }), '順番待ち・残り約3分');
	assert.equal(
		workText({ isWaiting: false, done: 1, total: 4, minutes: 1 }),
		'4件中1件・残り1分以内',
	);
	assert.match(preparationProgress('sending', 45, 2).text, /45%・残り約2分$/);
});

test('分けた講演の処理を、1つの進み具合にまとめる', () => {
	const done = { seconds: 60, doubtStatus: 'done', noteStatus: 'done' };
	const talks = [
		{ ...done, id: 1 },
		{ ...done, id: 2, noteStatus: 'processing' },
		{ ...done, id: 3, noteStatus: 'pending', doubtStatus: 'pending' },
	];
	const remaining = [
		{ talkId: 2, kind: 'note', minutes: 2 },
		{ talkId: 3, kind: 'doubts', minutes: 1 },
		{ talkId: 3, kind: 'note', minutes: 6 },
	];
	const work = dividedWork(talks, { works: [], remaining });
	assert.equal(`${work.label} ${workText(work)}`, '分けた講演の処理 3件中1件・残り約6分');
	// 1つでも見積もれなければ、全体の時間は言わない
	const unknown = dividedWork(talks, { works: [], remaining: remaining.slice(0, 2) });
	assert.equal(workText(unknown), '3件中1件');
	assert.equal(dividedWork([{ ...done, id: 1 }], { works: [], remaining: [] }), undefined);
});

test('割合の増え方から、段階の残り時間を見積もる', () => {
	const timer = stepTimer();
	assert.equal(timer('sending', 0, 0), undefined);
	assert.equal(timer('sending', 1, 3000), undefined);
	assert.equal(timer('sending', 10, 30_000), 5);
	assert.equal(timer('sending', 100, 60_000), undefined);
	// 段階が変わると測り直す。割合が分からない形式では言わない
	assert.equal(timer('cutting', 50, 61_000), undefined);
	assert.equal(timer('cutting', 75, 91_000), 1);
	assert.equal(timer('converting', undefined, 92_000), undefined);
});

test('音声の準備の割合は、3つの段階を通して増える', () => {
	assert.deepEqual(preparationProgress('sending', 45), {
		text: '音声を送っています 45%',
		done: 45,
		total: 300,
	});
	assert.deepEqual(preparationProgress('converting'), {
		text: '音声の形式を変えています',
		done: 100,
		total: 300,
	});
	assert.equal(preparationProgress('downloading', 45).done, 45);
	assert.equal(preparationProgress('received').done, 100);
	assert.equal(preparationProgress('cutting', 100).done, 300);
});

test('配信に追いつくまでの残りを伝える', () => {
	assert.equal(behindText(undefined), '');
	assert.match(behindText(2400), /約40分/);
});

test('YouTubeの題名に、長さか配信の様子を添える', () => {
	assert.equal(
		infoText({ title: '題', state: 'finished', seconds: 3900 }),
		`題（${duration(3900)}）`,
	);
	assert.equal(infoText({ title: '題', state: 'finished' }), '題');
	assert.equal(infoText({ title: '題', state: 'live' }), '題（配信中）');
	assert.equal(infoText({ title: '題', state: 'upcoming' }), '題（まだ始まっていない配信です）');
});

test('yt-dlpの版と、更新の結果を伝える', () => {
	assert.match(toolText({ version: '1' }), /^yt-dlp 1。/);
	assert.match(toolText({ version: '1' }, '1'), /すでに最新/);
	assert.match(toolText({ version: '2' }, '1'), /2に更新しました/);
	assert.equal(toolText({ version: '1', problem: '失敗' }, '1'), '失敗');
	assert.match(toolText({}), /入っていません/);
});

/** 講演の範囲だけを持つ部品。 */
const part = (first, last, name = '') => ({ name, first, last, isRepeated: false, isSure: true });
const ranges = (parts) => parts.map(({ first, last }) => [first, last]);

test('届いた区切りの候補を、文の並びの番号にする', () => {
	const segments = [{ id: 10 }, { id: 20 }, { id: 30 }];
	const found = [
		{ ...part(10, 20, 'a') },
		{ ...part(99, 30, '文が無い') },
		{ ...part(30, 20, '逆') },
	];
	assert.deepEqual(partsOf(found, segments), [part(0, 1, 'a')]);
});

test('区切りを動かすと、隣の講演と重ならないように縮める', () => {
	const parts = [part(0, 4), part(5, 9)];
	assert.deepEqual(ranges(withStart(parts, 1, 3)), [
		[0, 2],
		[3, 9],
	]);
	// 隣の講演は、必ず1文を残す
	assert.deepEqual(ranges(withStart(parts, 1, -5)), [
		[0, 0],
		[1, 9],
	]);
	assert.deepEqual(ranges(withEnd(parts, 0, 100, 10)), [
		[0, 8],
		[9, 9],
	]);
	assert.deepEqual(ranges(withEnd(parts, 1, 100, 10)), [
		[0, 4],
		[5, 9],
	]);
	// 始まりと終わりは、入れ替わらない
	assert.deepEqual(ranges(withEnd(parts, 1, 2, 10)), [
		[0, 4],
		[5, 5],
	]);
	// 離せば、間はどの講演にも入らない
	assert.deepEqual(ranges(withStart(parts, 1, 7)), [
		[0, 4],
		[7, 9],
	]);
});

test('隣の講演とつなげると、間の文も入る', () => {
	const parts = [part(0, 2, ''), part(5, 9, 'b'), part(10, 11, 'c')];
	assert.deepEqual(joined(parts, 0), [part(0, 9, 'b'), part(10, 11, 'c')]);
	assert.equal(joined(parts, 2), parts);
});

test('どの講演にも入らない所を見つけ、講演にできる', () => {
	const parts = [part(2, 4), part(5, 6), part(8, 9)];
	const empty = gaps(parts, 12);
	assert.deepEqual(empty, [
		{ before: 0, first: 0, last: 1 },
		{ before: 2, first: 7, last: 7 },
		{ before: 3, first: 10, last: 11 },
	]);
	assert.deepEqual(ranges(withGap(parts, empty[1])), [
		[2, 4],
		[5, 6],
		[7, 7],
		[8, 9],
	]);
	assert.deepEqual(gaps([], 3), [{ before: 0, first: 0, last: 2 }]);
	assert.deepEqual(gaps([part(0, 2)], 3), []);
});

test('入れた時刻から、一番近い文を選ぶ', () => {
	assert.equal(secondsOf('1:02:03'), 3723);
	assert.equal(secondsOf(' ６２：０３ '), 3723);
	assert.equal(secondsOf('3'), 180);
	assert.equal(secondsOf('3分'), undefined);
	assert.equal(secondsOf(''), undefined);
	const segments = [0, 10, 30].map((position) => ({ position, seconds: 8 }));
	assert.equal(nearest(segments, 12, 'first'), 1);
	assert.equal(nearest(segments, 12, 'last'), 0);
	assert.equal(nearest(segments, 9999, 'last'), 2);
	assert.equal(lengthOf(segments, part(1, 2)), 28);
});

test('複数の講演を分ける間の言葉と処理', () => {
	const talk = { id: 1, seconds: 60, noteStatus: 'pending', doubtStatus: 'pending' };
	const message = (divisionStatus, count = 0) =>
		divisionMessage({
			talk: { ...talk, divisionStatus },
			divisionParts: Array(count).fill(part(0, 0)),
			divided: Array(count).fill(talk),
		})?.text;
	assert.equal(message(undefined), undefined);
	assert.match(message('done', 5), /5つの講演が見つかりました/);
	assert.match(message('done', 1), /見つかりませんでした/);
	assert.match(message('applied', 3), /3つの講演に分けました/);
	const labels = (divisionStatus) =>
		talkWorks({ ...talk, divisionStatus }, { works: [], remaining: [] }).map(({ label }) => label);
	assert.deepEqual(labels(undefined), ['怪しい所の確認', 'ノート作成']);
	// 分け方が決まるまで、ノートの順番は来ない
	assert.deepEqual(labels('pending'), ['講演の区切り探し']);
	assert.deepEqual(labels('done'), []);
	assert.deepEqual(labels('applied'), []);
	assert.equal(noteStatus({ ...talk, divisionStatus: 'done' }).label, '分け方の確認待ち');
});

test('直した文のMarkdownを読み、どの文字も生の文の位置を持つ', () => {
	const source =
		'## 見出し\n**太字**と`code`と[リンク](https://example.com/a)\n次の行\n\n- 一\n  - *二*\n3. 三\n> 引用\n```\n**x**\n```';
	const blocks = rich(source);
	assert.deepEqual(
		blocks.map(({ type, rows }) => [type, rows.length]),
		[
			['heading', 1],
			['paragraph', 2],
			['bullets', 2],
			['numbers', 1],
			['quote', 1],
			['code', 1],
		],
	);
	const pieces = blocks.flatMap(({ rows }) => rows.flatMap((row) => row.pieces));
	for (const { text, at } of pieces) assert.equal(source.slice(at, at + text.length), text);
	assert.deepEqual(
		pieces.map(({ text, styles }) => text + styles.join()),
		[
			'見出し',
			'太字bold',
			'と',
			'codecode',
			'と',
			'リンク',
			'次の行',
			'一',
			'二italic',
			'三',
			'引用',
			'**x**',
		],
	);
	assert.equal(pieces[5].href, 'https://example.com/a');
	assert.deepEqual([blocks[2].rows[1].depth, blocks[3].rows[0].number], [1, 3]);
});

test('チェックリストの印を読み、ほかの箇条書きには付けない', () => {
	const source = '- [ ] 一\n- [x] 二\n- 三\n- [x]';
	const [{ rows }] = rich(source);
	assert.deepEqual(
		rows.map(({ isDone }) => isDone),
		[false, true, undefined, undefined],
	);
	const [{ text, at }] = rows[1].pieces;
	assert.equal(text, '二');
	assert.equal(source.slice(at, at + 1), '二');
});

test('記号に見えるだけの文字と、HTMLや安全でないリンクは、文字のまま残す', () => {
	for (const text of [
		'2*3*4',
		'SELECT *, COUNT(*)',
		'閉じない**太字',
		'#タグ',
		'-5度',
		'<b>x</b>',
		'[x](javascript:alert)',
	]) {
		const blocks = rich(text);
		assert.ok(isPlain(blocks), text);
		assert.equal(blocks[0].rows[0].pieces[0].text, text);
	}
	assert.equal(isPlain(rich('1行目\n2行目')), false);
});
