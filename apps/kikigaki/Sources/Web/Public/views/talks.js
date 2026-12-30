import { api } from '../api.js';
import {
	actionButton,
	actionForm,
	closeButton,
	element,
	openSheet,
	showError,
	submitButton,
	wide,
} from '../dom.js';
import { dateTime, duration, time } from '../lib/format.js';
import { byDay, noteMessage, noteStatus } from '../lib/talks.js';
import { markdown } from '../markdown-view.js';
import { noteView } from '../note-view.js';
import { openImport } from './import.js';
import { openRename } from './rename.js';

/** @typedef {import("../api.js").Talk} Talk */

/** 講演の一覧と、まとめ。 @param {import("../api.js").State} state @returns {import("../main.js").View} */
export function talksView(state) {
	const list = element('div');
	const digests = element('section', { className: 'digests' });
	const side = element('aside', { className: 'page-side', 'aria-label': '選んだ講演' });
	/** @type {Talk[]} */
	let talks = [];
	/** 広い画面で、右に出している講演。 @type {number | undefined} */
	let selected;
	/** 右に出しているものの版。同じなら読み直さない。 */
	let shownSide = '';
	/** @type {Set<number>} */
	const opened = new Set();
	let isClosed = false;

	/** @param {Talk} talk */
	const rename = (talk) => async () => openRename(talk, state, load);
	/** @param {Talk} talk */
	const retry = (talk) => async () => {
		await api.retry(talk.id, false);
		await load();
	};

	/** @param {Talk} talk */
	function row(talk) {
		const status = noteStatus(talk);
		const link = element(
			'a',
			{ href: `#/talks/${talk.id}` },
			element('span', { className: 'time' }, time(talk.startedAt)),
			element('strong', {}, talk.displayName),
			element('span', { className: 'length' }, duration(talk.seconds)),
			element('span', { className: 'language' }, talk.languageLabel),
			element('span', { className: `status ${status.tone}` }, status.label),
			element(
				'span',
				{ className: 'meta' },
				`${time(talk.startedAt)} ・ ${duration(talk.seconds)} ・ ${talk.languageLabel}　開く ›`,
			),
		);
		if (talk.id === selected) link.setAttribute('aria-current', 'true');
		link.addEventListener('click', (event) => {
			// 広い画面では右に中身を出す。新しいタブで開く操作は、そのまま通す
			if (!wide.matches || event.metaKey || event.ctrlKey || event.shiftKey) return;
			event.preventDefault();
			select(talk.id);
		});
		return element(
			'li',
			{},
			link,
			element(
				'div',
				{ className: 'row-actions' },
				element('span', { className: `status ${status.tone}` }, status.label),
				element(
					'span',
					{},
					talk.noteStatus === 'failed' ? actionButton('やり直す', retry(talk)) : null,
					actionButton('名前と言語を変更', rename(talk)),
				),
			),
		);
	}

	function showList() {
		list.replaceChildren(
			...byDay(talks).map((group) =>
				element(
					'section',
					{ className: 'day' },
					element('h2', {}, group.day),
					element(
						'div',
						{ className: 'talk-heads', 'aria-hidden': 'true' },
						...['開始', '講演名', '長さ', '言語', 'ノート'].map((label) =>
							element('span', {}, label),
						),
					),
					element('ul', { className: 'talk-rows' }, ...group.talks.map(row)),
				),
			),
		);
		if (talks.length === 0) {
			list.append(element('p', { className: 'empty' }, 'まだ講演がありません'));
		}
	}

	/** @param {number} id */
	function select(id) {
		selected = id;
		for (const link of list.querySelectorAll('a')) {
			if (link.getAttribute('href') === `#/talks/${id}`) link.setAttribute('aria-current', 'true');
			else link.removeAttribute('aria-current');
		}
		showSide();
	}

	async function showSide() {
		if (!wide.matches) return;
		const talk = talks.find((item) => item.id === selected);
		const key = JSON.stringify(talk ?? null);
		if (key === shownSide) return;
		shownSide = key;
		if (!talk) {
			side.replaceChildren();
			return;
		}
		const body = element('div', { className: 'side-note' });
		side.replaceChildren(
			element('h2', {}, talk.displayName),
			element(
				'p',
				{ className: 'hint' },
				[time(talk.startedAt), duration(talk.seconds), talk.languageLabel].join(' ・ '),
			),
			element(
				'div',
				{ className: 'side-actions' },
				element('a', { href: `#/talks/${talk.id}` }, '全部を読む'),
				actionButton('名前と言語を変更', rename(talk)),
				talk.noteStatus === 'failed' ? actionButton('やり直す', retry(talk), 'text bad') : null,
			),
			body,
		);
		if (talk.noteStatus !== 'done') {
			body.append(element('p', { className: 'muted' }, noteMessage(talk)));
			return;
		}
		try {
			const { note } = await api.talk(talk.id);
			if (isClosed) return;
			body.append(
				note
					? noteView(note, { isSummary: true })
					: element('p', { className: 'muted' }, noteMessage(talk)),
			);
		} catch (error) {
			shownSide = '';
			if (!isClosed) showError(error instanceof Error ? error.message : '読み込めません');
		}
	}

	/** まとめる講演を選ぶ。 */
	async function openDigest() {
		const ready = talks.filter((talk) => talk.noteStatus === 'done');
		const submit = submitButton('選んだ講演をまとめる', 'main');
		submit.disabled = true;
		const boxes = ready.map((talk) => {
			const box = element('input', { type: 'checkbox', value: String(talk.id) });
			box.addEventListener('change', () => {
				submit.disabled = boxes.filter((item) => item.checked).length < 2;
			});
			return box;
		});
		const dialog = openSheet(
			'講演をまとめる',
			{},
			element('p', {}, 'ノートができている講演を2つ以上選びます。共通する話題と違いをまとめます。'),
			actionForm(
				async () => {
					await api.createDigest(
						boxes.filter((box) => box.checked).map((box) => Number(box.value)),
					);
					dialog.close();
					await load();
				},
				element(
					'div',
					{ className: 'choices' },
					...ready.map((talk, index) =>
						element(
							'label',
							{ className: 'choice' },
							boxes[index],
							element(
								'span',
								{},
								element('strong', {}, talk.displayName),
								element('span', { className: 'hint' }, dateTime(talk.startedAt)),
							),
						),
					),
				),
				submit,
				closeButton('戻る'),
			),
		);
	}

	/** @param {import("../api.js").Digest[]} made */
	function showDigests(made) {
		const canCreate = talks.filter((talk) => talk.noteStatus === 'done').length >= 2;
		digests.hidden = !canCreate && made.length === 0;
		const names = new Map(talks.map((talk) => [talk.id, talk.displayName]));
		digests.replaceChildren(
			element(
				'div',
				{ className: 'digests-head' },
				element('h2', {}, 'まとめ'),
				canCreate ? actionButton('講演をまとめる', openDigest) : null,
			),
			...made.map((digest) => {
				const details = element(
					'details',
					{ open: opened.has(digest.id) },
					element(
						'summary',
						{},
						digest.talkIds.map((id) => names.get(id) ?? '不明な講演').join('、'),
						element(
							'span',
							{ className: 'hint' },
							`${dateTime(digest.createdAt)} ・ ${digest.statusLabel}`,
						),
					),
					digest.body === undefined
						? element('p', { className: 'muted' }, 'まだできていません')
						: markdown(digest.body),
				);
				details.addEventListener('toggle', () => {
					if (details.open) opened.add(digest.id);
					else opened.delete(digest.id);
				});
				return details;
			}),
		);
	}

	async function load() {
		const [latest, made] = await Promise.all([api.talks(), api.digests()]);
		if (isClosed) return;
		talks = latest;
		if (!talks.some((talk) => talk.id === selected)) selected = talks[0]?.id;
		showList();
		showDigests(made);
		await showSide();
	}

	const reload = () =>
		load().catch((error) => {
			if (!isClosed) showError(error.message);
		});
	reload();
	wide.addEventListener('change', showSide);

	return {
		node: element(
			'div',
			{ className: 'page talks' },
			element(
				'div',
				{ className: 'page-main' },
				element('h1', { className: 'page-head' }, '講演の一覧'),
				element(
					'div',
					{ className: 'page-scroll' },
					actionButton(
						'音声ファイルを取り込む',
						async () => openImport(state, load),
						'text import-button',
					),
					list,
					digests,
				),
			),
			side,
		),
		updates: (updates) => {
			if (updates.talks.length > 0 || updates.hasDigests) reload();
		},
		close: () => {
			isClosed = true;
			wide.removeEventListener('change', showSide);
		},
	};
}
