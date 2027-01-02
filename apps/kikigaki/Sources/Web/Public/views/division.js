import { api } from '../api.js';
import { actionButton, closeButton, element, openSheet, run, sheetActions } from '../dom.js';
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
} from '../lib/division.js';
import { clock, duration } from '../lib/format.js';

/** @typedef {import("../api.js").TalkDetail} TalkDetail */
/** @typedef {import("../api.js").Segment} Segment */
/** @typedef {import("../lib/division.js").Part} Part */

/** 終わりを聞かせるとき、終わりの何秒前から流すか。 */
const TAIL = 8;

/** 分ける前の録音の名前と何番目か、前後の講演。分けてできた講演でなければ、何も出さない。 */
export function seriesBar() {
	const node = element('section', {
		className: 'series',
		'aria-label': '同じ録音の講演',
		hidden: true,
	});
	let shown = '';

	/** @param {TalkDetail} detail */
	function show(detail) {
		const { origin } = detail;
		const series = seriesOf(detail);
		const key = JSON.stringify(
			[origin, series?.previous, series?.next].map((talk) => [talk?.id, talk?.displayName]),
		);
		if (`${series?.position} ${key}` === shown) return;
		shown = `${series?.position} ${key}`;
		node.hidden = !origin && !series;
		const step = (
			/** @type {string} */ label,
			/** @type {import("../api.js").Talk | undefined} */ talk,
		) =>
			talk
				? element('a', { href: `#/talks/${talk.id}`, title: talk.displayName }, label)
				: element('span', { className: 'hint' }, label);
		node.replaceChildren(
			...(origin
				? [
						element(
							'a',
							{ href: `#/talks/${origin.id}`, className: 'series-origin', title: '分ける前の録音' },
							origin.displayName,
						),
					]
				: []),
			...(series
				? [
						element(
							'span',
							{ className: 'series-steps' },
							step('‹ 前', series.previous),
							element('span', {}, series.position),
							step('次 ›', series.next),
						),
					]
				: []),
		);
	}
	return { node, show };
}

/**
 * 講演の区切りの様子と、次にできること。分ける作業をしていなければ、何も出さない。
 * @param {{open: () => void, reload: () => Promise<void>, undo: () => void}} actions
 */
export function divisionBar({ open, reload, undo }) {
	const text = element('strong');
	const hint = element('span', { className: 'hint' });
	const status = element('p', { role: 'status' }, text, hint);
	const links = element('ul', { 'aria-label': '分けた講演' });
	const buttons = element('div', { className: 'division-actions' });
	const node = element(
		'section',
		{ className: 'division', 'aria-label': '複数の講演を分ける', hidden: true },
		status,
		links,
		buttons,
	);
	let shown = '';

	/** @param {TalkDetail} detail */
	function show(detail) {
		const message = divisionMessage(detail);
		const { talk, divided, divisionParts } = detail;
		// 押しているボタンを消さないよう、変わったときだけ描き直す
		const key = JSON.stringify([
			message,
			talk.divisionStatus,
			divided.map(({ id, displayName }) => [id, displayName]),
		]);
		if (key === shown) return;
		shown = key;
		node.hidden = message === undefined;
		status.hidden = message === undefined;
		text.textContent = message?.text ?? '';
		hint.textContent = message?.hint ?? '';
		links.replaceChildren(
			...(message === undefined ? [] : divided).map(({ id, displayName }) =>
				element('li', {}, element('a', { href: `#/talks/${id}` }, displayName)),
			),
		);
		links.hidden = links.childElementCount === 0;
		const dismiss = (/** @type {string} */ label) =>
			actionButton(label, async () => {
				await api.dismissDivision(talk.id);
				await reload();
			});
		const find = actionButton('もう一度探す', async () => {
			await api.findDivision(talk.id);
			await reload();
		});
		/** @type {Record<string, (HTMLElement)[]>} */
		const choices = {
			pending: [dismiss('探すのをやめる')],
			processing: [dismiss('探すのをやめる')],
			done: [
				actionButton(
					divisionParts.length > 1 ? '区切りを確かめて分ける' : '自分で区切りを決める',
					async () => open(),
					'pill',
				),
				dismiss('分けずに使う'),
				find,
			],
			failed: [find, dismiss('分けずに使う')],
			applied: [actionButton('分ける前に戻す', async () => undo())],
		};
		buttons.replaceChildren(...(choices[talk.divisionStatus ?? ''] ?? []));
	}
	return { node, show };
}

/**
 * 区切りの候補を確かめ、直してから、まとめて分ける。
 * @param {TalkDetail} detail
 * @param {{play?: (position: number) => void, player: HTMLAudioElement, done: (count: number) => Promise<void>}} options
 *   `play` は音を聞けるときだけ渡す
 */
export function openDivision(detail, { play, player, done }) {
	const { talk } = detail;
	// 消した文と、文字にできなかった所は、区切りに使わない
	const segments = detail.segments.filter(({ text }) => text);
	let parts = partsOf(detail.divisionParts, segments);
	let isListening = false;
	const list = element('ol', { className: 'division-parts', 'aria-label': '分ける講演' });
	const count = element('p', { role: 'status' });
	const submit = element('button', { type: 'submit', className: 'main' });
	const stop = element('button', { type: 'button', className: 'plain' }, '音を止める');
	stop.addEventListener('click', () => player.pause());

	/** 録音の始まりからの時刻。 @param {number} position */
	const at = (position) => clock(position - talk.start);
	const endOf = (/** @type {Segment} */ segment) => segment.position + segment.seconds;

	/** @param {number} position */
	function listen(position) {
		isListening = true;
		play?.(position);
	}

	/** @param {string} label @param {string} key 描き直した後に、同じ所へフォーカスを戻すための名前 @param {() => void} action */
	function small(label, key, action, className = 'plain') {
		const button = element('button', { type: 'button', className, dataset: { key } }, label);
		button.addEventListener('click', action);
		return button;
	}

	/** @param {Part[]} next */
	function change(next) {
		parts = next;
		draw();
	}

	/**
	 * 始まりか終わりの1行。
	 * @param {Part} part @param {number} index @param {"first" | "last"} side
	 */
	function edge(part, index, side) {
		const isStart = side === 'first';
		const segment = segments[part[side]];
		const word = isStart ? '始まり' : '終わり';
		const title = `${index + 1}番目の${word}`;
		const move = (/** @type {number} */ to) =>
			change(isStart ? withStart(parts, index, to) : withEnd(parts, index, to, segments.length));
		const input = element('input', {
			value: at(isStart ? segment.position : endOf(segment)),
			inputMode: 'numeric',
			autocomplete: 'off',
			'aria-label': `${title}の時刻`,
			dataset: { key: `${side}-${index}` },
		});
		input.addEventListener('change', () => {
			const seconds = secondsOf(input.value);
			if (seconds === undefined) draw();
			else move(nearest(segments, seconds + talk.start, side));
		});
		// 時刻を決めるEnterで、分けない
		input.addEventListener('keydown', (event) => {
			if (event.key !== 'Enter' || event.isComposing) return;
			event.preventDefault();
			input.dispatchEvent(new Event('change'));
		});
		const step = (
			/** @type {string} */ label,
			/** @type {number} */ by,
			/** @type {string} */ name,
		) => {
			const button = small(label, `${side}-${index}-${by}`, () => move(part[side] + by), 'icon');
			button.setAttribute('aria-label', `${title}を${name}の文へ`);
			button.title = `${name}の文へ`;
			return button;
		};
		const hear = small('聞く', `${side}-${index}-play`, () =>
			listen(
				isStart ? segment.position : Math.max(segments[part.first].position, endOf(segment) - TAIL),
			),
		);
		hear.setAttribute('aria-label', `${title}を聞く`);
		return element(
			'div',
			{ className: 'division-edge' },
			element('span', { className: 'hint' }, word),
			input,
			step('‹', -1, '前'),
			step('›', 1, '次'),
			play ? hear : null,
			element('q', {}, edgeText(segments, part, side)),
		);
	}

	/** @param {Part} part @param {number} index */
	function row(part, index) {
		const name = element('input', {
			value: part.name,
			maxLength: 200,
			autocomplete: 'off',
			placeholder: '講演名（空欄でもよい）',
			'aria-label': `${index + 1}番目の講演名`,
			dataset: { key: `name-${index}` },
		});
		name.addEventListener('input', () => {
			part.name = name.value;
		});
		name.addEventListener('keydown', (event) => {
			if (event.key === 'Enter') event.preventDefault();
		});
		const remove = small(
			'×',
			`remove-${index}`,
			() => change(parts.filter((other) => other !== part)),
			'icon',
		);
		remove.setAttribute('aria-label', `${index + 1}番目の講演を外す`);
		remove.title = '外す';
		const notes = [
			duration(lengthOf(segments, part)),
			part.isSure ? '' : '区切りを確かめてください',
			part.isRepeated ? '同じ講演がもう一度入っています' : '',
		].filter((text) => text !== '');
		return element(
			'li',
			{ className: part.isSure && !part.isRepeated ? '' : 'unsure' },
			element('div', { className: 'division-name' }, name, remove),
			element('p', { className: 'hint' }, notes.join(' ・ ')),
			edge(part, index, 'first'),
			edge(part, index, 'last'),
			index + 1 < parts.length
				? small('次の講演とつなげる', `join-${index}`, () => change(joined(parts, index)))
				: null,
		);
	}

	/** @param {ReturnType<typeof gaps>[number]} gap */
	function gapRow(gap) {
		const [first, last] = [segments[gap.first], segments[gap.last]];
		return element(
			'li',
			{ className: 'gap' },
			element(
				'span',
				{ className: 'hint' },
				`${at(first.position)}〜${at(endOf(last))} は、どの講演にも入れません`,
			),
			small('ここも講演にする', `gap-${gap.before}`, () => change(withGap(parts, gap))),
		);
	}

	function draw() {
		const focused = /** @type {HTMLElement | null} */ (document.activeElement)?.dataset.key;
		const empty = gaps(parts, segments.length);
		list.replaceChildren(
			...[...parts, null].flatMap((part, index) => [
				...empty.filter(({ before }) => before === index).map(gapRow),
				...(part ? [row(part, index)] : []),
			]),
		);
		if (focused) {
			/** @type {HTMLElement | null} */ (list.querySelector(`[data-key="${focused}"]`))?.focus();
		}
		count.textContent =
			parts.length === 0
				? '分ける講演がありません。「ここも講演にする」で足してください。'
				: 'どの講演にも入れない所も、元の録音に残ります。';
		showSubmit();
	}

	function showSubmit() {
		submit.disabled = parts.length === 0;
		submit.textContent = parts.length === 0 ? '分ける' : `この${parts.length}つに分ける`;
	}

	const form = element(
		'form',
		{},
		element(
			'p',
			{},
			'名前と、始まりと終わりを確かめてください。分けると、講演ごとにノートを作ります。元の録音は残り、後から元に戻せます。',
		),
		list,
		element('div', { className: 'matches-head' }, count, stop),
		sheetActions(submit, closeButton('戻る')),
	);
	form.addEventListener('submit', (event) => {
		event.preventDefault();
		run(submit, async () => {
			const created = await api.divide(
				talk.id,
				parts.map(({ first, last, name }) => ({
					first: segments[first].id,
					last: segments[last].id,
					name: name.trim(),
				})),
			);
			dialog.close();
			await done(created.length);
		}).then(showSubmit);
	});
	const showStop = () => {
		stop.hidden = player.paused;
	};
	player.addEventListener('play', showStop);
	player.addEventListener('pause', showStop);
	showStop();
	const dialog = openSheet(
		'複数の講演に分ける',
		{
			className: 'dividing',
			onClose: () => {
				player.removeEventListener('play', showStop);
				player.removeEventListener('pause', showStop);
				if (isListening) player.pause();
			},
		},
		form,
	);
	draw();
}
