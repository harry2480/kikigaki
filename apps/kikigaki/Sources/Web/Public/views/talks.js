import { api } from '../api.js';
import {
	actionButton,
	actionForm,
	closeButton,
	element,
	openSheet,
	sheetActions,
	showError,
	submitButton,
	wide,
} from '../dom.js';
import { dateTime, duration, time } from '../lib/format.js';
import { byDay, noteProgress, noteStatus } from '../lib/talks.js';
import { markdown } from '../markdown-view.js';
import { openDelete } from './delete.js';
import { openImport } from './import.js';
import { openRename } from './rename.js';
import { talkView } from './talk.js';

/** @typedef {import("../api.js").Talk} Talk */

/**
 * 講演の一覧と、まとめと、選んだ講演。広い画面では並べ、狭い画面ではどちらかだけを出す。
 * @param {import("../api.js").State} state @param {number} [picked] URLで選んでいる講演
 * @returns {import("../main.js").View}
 */
export function talksView(state, picked) {
	const list = element('div');
	const digests = element('section', { className: 'digests' });
	const side = element('section', { className: 'talk-pane', 'aria-label': '選んだ講演' });
	/** @type {Talk[]} */
	let talks = [];
	/** 最後に選んだ講演。 @type {number | undefined} */
	let selected;
	/** 中身を出している講演。 @type {{id: number, view: import("../main.js").View} | null} */
	let detail = null;
	/** 一覧が今の中身か。狭い画面で講演を読んでいる間は、一覧を読み込まない。 */
	let isListLoaded = false;
	/** @type {Set<number>} */
	const opened = new Set();
	let isClosed = false;

	/** 一覧に出すノートの状態。作っている間は、進み具合も添える。 @param {Talk} talk */
	function statusText(talk) {
		const { label } = noteStatus(talk);
		if (talk.noteStatus === undefined || label.startsWith('ノート')) return label;
		const made = noteProgress(talk, state.live);
		return `ノート${label}${made ? ` ${made.done}/${made.total}` : ''}`;
	}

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
			element('strong', {}, talk.displayName),
			element(
				'span',
				{ className: 'meta' },
				`${time(talk.startedAt)} ・ ${duration(talk.seconds)} ・ ${talk.languageLabel}`,
				element('span', { className: 'narrow' }, '　開く ›'),
			),
			element('span', { className: `status wide-only ${status.tone}` }, statusText(talk)),
		);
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
		remove.hidden = !talks.some((talk) => talk.seconds !== undefined);
		list.replaceChildren(
			...byDay(talks).map((group) =>
				element(
					'section',
					{ className: 'day' },
					element('h2', {}, group.day),
					element('ul', { className: 'talk-rows' }, ...group.talks.map(row)),
				),
			),
		);
		if (talks.length === 0) {
			list.append(element('p', { className: 'empty' }, 'まだ講演がありません'));
		}
	}

	/** 選んだ講演に印を付け、その中身を出す。 */
	function showDetail() {
		if (picked !== undefined) selected = picked;
		// 広い画面では、選んでいなくても一番上の講演を出す。新しい講演が増えても、読んでいるものは替えない
		const target = wide.matches ? (selected ?? detail?.id ?? talks[0]?.id) : picked;
		node.dataset.open = picked === undefined ? 'list' : 'talk';
		for (const link of list.querySelectorAll('a')) {
			if (link.getAttribute('href') === `#/talks/${target}`)
				link.setAttribute('aria-current', 'true');
			else link.removeAttribute('aria-current');
		}
		if (target === detail?.id) return;
		detail?.view.close?.();
		detail = target === undefined ? null : { id: target, view: talkView(state, target, forget) };
		side.replaceChildren(...(detail ? [detail.view.node] : []));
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
				sheetActions(submit, closeButton('戻る')),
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
						digest.talkIds.map((id) => names.get(id) ?? '削除した講演').join('、'),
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

	/** 消えた講演を、この画面からも消す。 @param {number[]} ids */
	function forget(ids) {
		if (!ids.some((id) => id === detail?.id || talks.some((talk) => talk.id === id))) return;
		talks = talks.filter((talk) => !ids.includes(talk.id));
		if (selected !== undefined && ids.includes(selected)) selected = undefined;
		if (detail && ids.includes(detail.id)) {
			detail.view.close?.();
			detail = null;
			side.replaceChildren();
		}
		showList();
		if (picked !== undefined && ids.includes(picked)) {
			// 戻るボタンで、消えた講演を開かせない
			location.replace('#/talks');
		} else if (wide.matches) {
			showDetail();
		}
	}

	async function load() {
		const [latest, made] = await Promise.all([api.talks(), api.digests()]);
		if (isClosed) return;
		talks = latest;
		isListLoaded = true;
		showList();
		showDigests(made);
		if (wide.matches) showDetail();
	}

	const reload = () =>
		load().catch((error) => {
			if (!isClosed) showError(error.message);
		});
	/** 出ている一覧だけを、要るときに読み込む。 */
	function loadList() {
		if (!isListLoaded && (wide.matches || picked === undefined)) reload();
	}
	const remove = actionButton(
		'講演を選んで削除',
		async () => openDelete(talks, forget),
		'text bad',
	);
	remove.hidden = true;
	const node = element(
		'div',
		{ className: 'page talks' },
		element(
			'section',
			{ className: 'page-main', 'aria-label': '講演の一覧' },
			element('h1', { className: 'page-head' }, '講演の一覧'),
			element(
				'div',
				{ className: 'page-scroll' },
				element(
					'div',
					{ className: 'list-tools' },
					actionButton('音声ファイルを取り込む', async () => openImport(state, load)),
					remove,
				),
				list,
				digests,
			),
		),
		side,
	);
	// 幅が狭くなっただけなら、質問の書きかけを消さないよう中身を残す
	const onWidth = () => {
		if (!wide.matches) return;
		loadList();
		showDetail();
	};
	wide.addEventListener('change', onWidth);
	showDetail();
	loadList();

	return {
		node,
		live: (live) => {
			detail?.view.live?.(live);
			for (const talk of talks) {
				const status = list.querySelector(`a[href="#/talks/${talk.id}"] .status`);
				const text = statusText(talk);
				if (status && status.textContent !== text) status.textContent = text;
			}
		},
		select: (id) => {
			picked = id;
			showDetail();
			loadList();
		},
		updates: (updates) => {
			forget(updates.removedTalks);
			detail?.view.updates?.(updates);
			if (updates.talks.length + updates.removedTalks.length === 0 && !updates.hasDigests) return;
			isListLoaded = false;
			loadList();
		},
		close: () => {
			isClosed = true;
			detail?.view.close?.();
			wide.removeEventListener('change', onWidth);
		},
	};
}
