import { ApiError, api } from '../api.js';
import { closeButton, element, openSheet, run, sheetActions } from '../dom.js';
import { normalize, singleLine } from '../lib/doubts.js';
import { time } from '../lib/format.js';
import { isJapanese } from '../lib/japanese.js';
import { soundAt } from '../lib/listen.js';
import { excerpt, matches, replaced, wrongs } from '../lib/replace.js';
import { edited, textBefore } from '../line-editor.js';

/** @typedef {import("../api.js").Segment} Segment */

/** 1か所ずつ確かめられる数。これより多いときは、語句が短すぎるとみなす。 */
const LIMIT = 300;

/**
 * 語句の置き換え。初めはすべてを選んであり、本当にそう言っている所は外せる。
 * 語句が空のときは、聞き取りが怪しい語句を並べて選ばせる。
 * @param {number} talkId @param {{phrase: string, value?: string}} first 初めに入れておく語句
 * @param {{segments: () => Segment[], put: (segments: Segment[]) => void,
 *   reload: () => Promise<void>, toast: import("../toast.js").Toast,
 *   play?: (position: number) => void, player: HTMLAudioElement}} options
 *   `play` は音を聞けるときだけ渡す
 */
export function openReplace(
	talkId,
	{ phrase, value = '' },
	{ segments, put, reload, toast, play, player },
) {
	const from = element('input', { value: phrase, maxLength: 200, autocomplete: 'off' });
	const to = element('input', { value, maxLength: 200, autocomplete: 'off' });
	const choices = element('div', { className: 'review-choices', role: 'group' });
	const back = element('button', { type: 'button', className: 'plain' }, '怪しい語句の一覧へ');
	const suspects = element('ul', { className: 'suspects', 'aria-label': '聞き取りが怪しい語句' });
	const count = element('p', { role: 'status' });
	const toggle = element('button', { type: 'button', className: 'plain' });
	const list = element('ul', { className: 'matches', 'aria-label': '置き換える所' });
	const submit = element('button', { type: 'submit', className: 'main' });
	const stop = element('button', { type: 'button', className: 'plain' }, '音を止める');
	/** 直さない所。 @type {Set<string>} */
	const excluded = new Set();
	/** @type {import("../lib/replace.js").Match[]} */
	let found = [];
	/** 一覧の各行に出す、直した後の語句。 @type {HTMLElement[]} */
	let previews = [];
	let isListening = false;

	const chosen = () => found.filter(({ key }) => !excluded.has(key));

	/** 怪しい語句の一覧か、入れた語句の候補を出す。 */
	function suggest() {
		const phrase = from.value.trim();
		const list = wrongs(segments());
		suspects.hidden = phrase !== '' || list.length === 0;
		suspects.replaceChildren(...(phrase === '' ? list.map(suspect) : []));
		back.hidden = phrase === '' || list.length === 0;
		const known = list.find((item) => item.phrase === phrase);
		choices.hidden = !known?.candidates.length;
		choices.setAttribute('aria-label', `「${phrase}」を直す候補`);
		choices.replaceChildren(
			...(known?.candidates ?? []).map((candidate) => {
				const button = element('button', { type: 'button' }, candidate);
				button.addEventListener('click', () => {
					to.value = candidate;
					show();
				});
				return button;
			}),
		);
		return list.length;
	}

	/** @param {ReturnType<typeof wrongs>[number]} wrong */
	function suspect({ phrase, candidates, reason, count }) {
		const button = element(
			'button',
			{ type: 'button' },
			element(
				'span',
				{},
				element('mark', {}, phrase),
				candidates.length > 0 ? ` → ${candidates[0]}` : '',
				element('small', {}, reason),
			),
			element('span', { className: 'count' }, `${count}か所`),
		);
		button.addEventListener('click', () => open(phrase, candidates[0] ?? ''));
		return element('li', {}, button);
	}

	/** @param {string} phrase @param {string} value */
	function open(phrase, value) {
		from.value = phrase;
		to.value = value;
		excluded.clear();
		find();
		to.focus();
	}

	function find() {
		const suspected = suggest();
		const all = matches(segments(), from.value.trim());
		found = all.length > LIMIT ? [] : all;
		count.textContent =
			from.value.trim() === ''
				? suspected > 0
					? `聞き取りが怪しい語句が${suspected}種類あります。押すと、出てくる所が並びます。ほかの語句は、上に入れてください。`
					: '直す前の語句を入れると、出てくる所が並びます。'
				: all.length > LIMIT
					? `${all.length}か所あります。多すぎるので、語句を長くしてください。`
					: all.length === 0
						? '見つかりません。大文字と小文字は区別します。英数字は、語の全体が同じ所だけを探します。'
						: `${all.length}か所あります。本当にそう言っている所は、印を外してください。`;
		previews = [];
		list.replaceChildren(...found.map(row));
		list.hidden = found.length === 0;
		show();
	}

	/** @param {import("../lib/replace.js").Match} match */
	function row({ key, segment, at }) {
		const text = segment.text ?? '';
		const { length } = from.value.trim();
		const { before, after } = excerpt(text, at, length);
		const check = element('input', { type: 'checkbox', checked: !excluded.has(key) });
		check.addEventListener('change', () => {
			if (check.checked) excluded.delete(key);
			else excluded.add(key);
			show();
		});
		const preview = element('ins');
		previews.push(preview);
		const label = time(segment.at);
		const listen = element(
			'button',
			{ type: 'button', className: 'plain', 'aria-label': `${label}の音を聞く` },
			'音を聞く',
		);
		listen.addEventListener('click', () => {
			isListening = true;
			play?.(soundAt(segment, at, text.length));
		});
		return element(
			'li',
			{},
			element(
				'label',
				{},
				check,
				element(
					'span',
					{},
					element('time', { dateTime: segment.at }, label),
					before,
					element('mark', {}, text.slice(at, at + length)),
					preview,
					after,
				),
			),
			play ? listen : null,
		);
	}

	function show() {
		const { length } = chosen();
		const value = singleLine(to.value);
		for (const [index, preview] of previews.entries()) {
			// 直さない所には、直した後の語句を出さない
			preview.textContent = value === '' || excluded.has(found[index].key) ? '' : value;
		}
		toggle.hidden = found.length < 2;
		toggle.textContent = length === 0 ? 'すべて選ぶ' : 'すべて外す';
		submit.disabled = length === 0 || to.value.trim() === '';
		submit.textContent =
			found.length === 0
				? '直す'
				: length === 0
					? '直す所を選んでください'
					: length === found.length
						? length === 1
							? '1か所を直す'
							: `${length}か所すべてを直す`
						: `選んだ${length}か所だけを直す`;
	}

	from.addEventListener('input', () => {
		excluded.clear();
		find();
	});
	to.addEventListener('input', show);
	back.addEventListener('click', () => {
		open('', '');
		suspects.querySelector('button')?.focus();
	});
	toggle.addEventListener('click', () => {
		if (chosen().length === 0) excluded.clear();
		else for (const { key } of found) excluded.add(key);
		find();
	});
	stop.addEventListener('click', () => player.pause());
	const showStop = () => {
		stop.hidden = player.paused;
	};
	player.addEventListener('play', showStop);
	player.addEventListener('pause', showStop);
	showStop();

	const form = element(
		'form',
		{},
		element('label', {}, '直す前', from),
		element('label', {}, '直した後', to),
		choices,
		element('div', { className: 'matches-head' }, count, back, toggle, stop),
		suspects,
		list,
		sheetActions(submit, closeButton('やめる')),
	);
	form.addEventListener('submit', (event) => {
		event.preventDefault();
		run(submit, save).then(() => {
			if (dialog.open) show();
		});
	});
	const dialog = openSheet(
		'語句を置き換える',
		{
			className: 'replace',
			onClose: () => {
				player.removeEventListener('play', showStop);
				player.removeEventListener('pause', showStop);
				if (isListening) player.pause();
			},
		},
		form,
	);
	find();
	// スマホで、一覧がキーボードに隠れないようにする
	(phrase === '' ? (suspects.querySelector('button') ?? from) : to).focus();

	async function save() {
		const targets = chosen();
		const value = singleLine(to.value);
		if (targets.length === 0 || value === '') return;
		const changes = replaced(targets, from.value.trim(), value).map(({ before, text }) => {
			// 直した結果が機械の文と同じなら、直していない文に戻す
			const machine = before.original ?? before.text ?? '';
			return { before, text: text === normalize(machine) ? machine : text, machine };
		});
		try {
			await api.changeSegments(talkId, {
				edits: changes.map(({ before, text, machine }) => ({
					id: before.id,
					text: text === machine ? undefined : text,
					base: before.text ?? '',
				})),
				checked: [],
				reopened: [],
			});
		} catch (error) {
			if (error instanceof ApiError && error.status === 409) {
				await reload();
				find();
			}
			throw error;
		}
		put(changes.map(({ before, text }) => edited(before, text)));
		dialog.close();
		toast.show(`${targets.length}か所を「${value}」に直しました`, async () => {
			await api.changeSegments(talkId, {
				edits: changes.map(({ before, text }) => ({
					id: before.id,
					text: textBefore(before),
					base: text,
				})),
				checked: [],
				reopened: [],
			});
			put(
				changes.map(({ before }) => ({
					...before,
					translation: undefined,
					translationStatus: isJapanese(before.text ?? '') ? 'done' : 'pending',
				})),
			);
		});
	}
}
