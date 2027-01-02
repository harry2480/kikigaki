import { api } from '../api.js';
import {
	actionButton,
	actionForm,
	closeButton,
	element,
	openSheet,
	sheetActions,
	submitButton,
} from '../dom.js';
import { preciseTime } from '../lib/format.js';
import { halves, STEP, splitPoint, within } from '../lib/split.js';
import { speakerField } from './speaker.js';

/** @typedef {import("../api.js").Segment} Segment */
/**
 * @typedef {{play?: (position: number) => void, player: HTMLAudioElement,
 *   reload: () => Promise<void>, toast: import("../toast.js").Toast}} Options
 *   `play` は音を聞けるときだけ渡す
 */

/** 分け目の時刻。音を聞きながら、前後に動かせる。 @param {Segment} first @param {number} end @param {number} at @param {Options} options */
function boundary(first, end, at, { play, player }) {
	let isMoved = false;
	let isListening = false;
	const label = element('strong', { role: 'status' });
	function show() {
		const date = new Date(first.at).getTime() + (at - first.position) * 1000;
		label.textContent = preciseTime(date);
	}
	/** @param {string} text @param {() => void} action */
	const button = (text, action) => {
		const node = element('button', { type: 'button' }, text);
		node.addEventListener('click', action);
		return node;
	};
	const move = (/** @type {number} */ step) => {
		isMoved = true;
		at = within(at + step, first.position, end);
		show();
	};
	const listen = (/** @type {number} */ position) => {
		isListening = true;
		play?.(Math.max(first.position, position));
	};
	const stop = button('音を止める', () => player.pause());
	const showStop = () => {
		stop.hidden = player.paused;
	};
	player.addEventListener('play', showStop);
	player.addEventListener('pause', showStop);
	showStop();
	show();
	return {
		node: element(
			'div',
			{ className: 'split-point', role: 'group', 'aria-label': '分け目の時刻' },
			element('p', {}, '分け目 ', label),
			element(
				'div',
				{ className: 'review-choices' },
				button(`${STEP}秒前へ`, () => move(-STEP)),
				button(`${STEP}秒後ろへ`, () => move(STEP)),
				play ? button('分け目の前から聞く', () => listen(at - 2)) : null,
				play ? button('後ろの文を聞く', () => listen(at)) : null,
				stop,
			),
		),
		at: () => at,
		/** 手で動かす前なら、調べた位置に合わせる。 @param {number} position */
		suggest(position) {
			if (isMoved) return;
			at = position;
			show();
		},
		close() {
			player.removeEventListener('play', showStop);
			player.removeEventListener('pause', showStop);
			if (isListening) player.pause();
		},
	};
}

/**
 * 1つの文に2人の声が入ったとき、途中で2つに分ける。
 * @param {import("../api.js").Talk} talk @param {Segment} segment
 * @param {number} offset 文の何文字目で分けるか @param {Options} options
 */
export function openSplit(talk, segment, offset, options) {
	const text = segment.text ?? '';
	const parts = halves(text, offset);
	if (!parts) return;
	const { reload, toast } = options;
	const point = boundary(
		segment,
		segment.position + segment.seconds,
		splitPoint(segment, offset, text.length),
		options,
	);
	api
		.quietPoint(segment.id, point.at())
		.then(({ at }) => point.suggest(at))
		// 調べられなくても、見積もりの時刻から手で合わせられる
		.catch(() => {});
	const canAssign = talk.speakers.length > 0;
	const [first, second] = ['前の文の話者', '後ろの文の話者'].map((label) =>
		speakerField(label, talk.speakers, segment.speaker),
	);
	/** 分けた後に話者を替えられなかったとき、もう一度押しても重ねて分けない。 @type {number | null} */
	let made = null;
	const dialog = openSheet(
		'文を2つに分ける',
		{
			onClose: () => {
				point.close();
				if (made !== null) reload();
			},
		},
		actionForm(
			async () => {
				const choices = canAssign ? [first.choice(), second.choice()] : [];
				made ??= (
					await api.splitSegment(segment.id, { first: parts.first, base: text, at: point.at() })
				).id;
				const id = made;
				for (const [index, choice] of choices.entries()) {
					if (choice) await api.assignSpeaker(talk.id, [index === 0 ? segment.id : id], choice);
				}
				dialog.close();
				toast.show('文を2つに分けました', async () => {
					await api.joinSegment(id);
					if (choices[0] && segment.speaker !== undefined) {
						await api.assignSpeaker(talk.id, [segment.id], { number: segment.speaker });
					}
					await reload();
				});
			},
			element('blockquote', { className: 'split-text' }, parts.first.trim()),
			canAssign ? first.node : null,
			point.node,
			element('blockquote', { className: 'split-text' }, parts.second.trim()),
			canAssign ? second.node : null,
			element(
				'p',
				{},
				'時刻は、声の切れ目から見積もっています。音を聞いて、ずれていれば動かしてください。録音は変わりません。',
			),
			sheetActions(submitButton('ここで分ける', 'main'), closeButton('やめる')),
		),
	);
}

/**
 * 分けた文の、分け目の時刻を直すか、1つに戻す。
 * @param {Segment} first @param {Segment} second @param {Options} options
 */
export function openBoundary(first, second, options) {
	const { reload, toast } = options;
	const point = boundary(first, second.position + second.seconds, second.position, options);
	const join = actionButton('1つの文に戻す', async () => {
		await api.joinSegment(second.id);
		dialog.close();
		toast.show('1つの文に戻しました');
		await reload();
	});
	const dialog = openSheet(
		'分け目を直す',
		{ onClose: () => point.close() },
		actionForm(
			async () => {
				await api.moveSegmentStart(second.id, point.at());
				dialog.close();
				await reload();
			},
			element('blockquote', { className: 'split-text' }, first.text ?? ''),
			point.node,
			element('blockquote', { className: 'split-text' }, second.text ?? ''),
			element('p', {}, '1つに戻すと、話者は前の文の人になります。'),
			sheetActions(submitButton('この時刻にする', 'main'), join, closeButton('やめる')),
		),
	);
}
