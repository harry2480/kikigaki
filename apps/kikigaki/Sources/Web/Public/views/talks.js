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
import { setIcon } from '../icons.js';
import { tabHash } from '../lib/cite.js';
import { dateTime, duration, time } from '../lib/format.js';
import { dividedWork, running, talkWorks, withRemaining, workText } from '../lib/progress.js';
import { byDay, groupParts, noteStatus } from '../lib/talks.js';
import { markdown } from '../markdown-view.js';
import { loadFailed, loading, preparationBar } from '../progress-view.js';
import { openDelete } from './delete.js';
import { isPreparingInSheet, openImport } from './import.js';
import { openRename } from './rename.js';
import { talkView } from './talk.js';
import { openVideo } from './video.js';

/** @typedef {import("../api.js").Talk} Talk */

/**
 * 講演の一覧と、まとめと、選んだ講演。広い画面では並べ、狭い画面ではどちらかだけを出す。
 * @param {import("../api.js").State} state @param {import("../lib/cite.js").TalkPath} path
 * @returns {import("../main.js").View}
 */
export function talksView(state, path) {
	/** URLで選んでいる講演。 */
	let picked = path.talkId;
	const list = element('div', {}, loading('講演の一覧を読み込んでいます'));
	const preparation = preparationBar();
	/** 行ごとの、状態を今に合わせる関数。 @type {(() => void)[]} */
	let refreshRows = [];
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
	/** 分けた講演を開いている録音。 @type {Set<number>} */
	const openedParts = new Set();
	let isPastOpen = false;
	let isClosed = false;

	/** ノートの状態。動いている処理があれば、代わりにその進み具合を出す。 @param {Talk} talk */
	function rowStatus(talk) {
		const works = talkWorks(talk, state.live);
		const divided = talks.filter(({ originId }) => originId === talk.id);
		const work =
			talk.divisionStatus === 'applied' ? dividedWork(divided, state.live) : running(works);
		const { label, tone } = noteStatus(talk);
		if (work) return { text: `${work.label} ${workText(work)}`, tone: 'warn', work };
		const isWhole =
			talk.noteStatus === undefined ||
			talk.divisionStatus !== undefined ||
			label.startsWith('ノート');
		// 順番待ちなら、最後のノートができるまでの時間を添える
		return { text: withRemaining(isWhole ? label : `ノート${label}`, works.at(-1)?.minutes), tone };
	}

	/** ほかの画面や端末で始めた、取り込みの準備。シートに出ている間は、重ねて出さない。 */
	function showPreparation() {
		const current = state.live.preparation;
		preparation.node.hidden = !current || isPreparingInSheet();
		if (!current) return;
		preparation.show(current.step, current.percent);
	}

	const video = element('p', { className: 'status', role: 'status', hidden: true });
	const cancel = actionButton('受け取りをやめる', () => api.cancelVideo());
	let shownVideo = '';
	/** 裏で進める取り込みの結果と、やめるボタン。 */
	function showVideo() {
		const { video: latest, preparation: current } = state.live;
		cancel.hidden = current?.step !== 'downloading' && current?.step !== 'waiting';
		const { title, talkId, problem, isResuming } = latest ?? {};
		const hasResult = isResuming || problem !== undefined || talks.some(({ id }) => id === talkId);
		// 読み上げを繰り返さないよう、変わったときだけ描き直す
		const key = JSON.stringify([hasResult, latest]);
		if (key === shownVideo) return;
		shownVideo = key;
		video.hidden = !hasResult;
		video.classList.toggle('bad', problem !== undefined);
		video.replaceChildren(
			isResuming
				? `前に終わらなかった「${title}」の取り込みを、続きから進めています`
				: problem === undefined
					? element('a', { href: `#/talks/${talkId}` }, `「${title}」を取り込みました`)
					: `「${title}」を取り込めませんでした。${problem}`,
		);
	}

	/** @param {Talk} talk */
	const rename = (talk) => async () => openRename(talk, state, load);
	/** @param {Talk} talk */
	const retry = (talk) => async () => {
		await api.retry(talk.id, false);
		await load();
	};

	/** @param {Talk} talk @param {Map<number, Talk[]>} parts 分けた講演 @returns {HTMLElement} */
	function row(talk, parts) {
		const statuses = ['wide-only', ''].map((name) => ({ name, node: element('span') }));
		const bar = element('progress', { 'aria-label': '処理の進み具合' });
		const refresh = () => {
			const { text, tone, work } = rowStatus(talk);
			for (const { name, node } of statuses) {
				node.className = `status ${name} ${tone}`;
				if (node.textContent !== text) node.textContent = text;
			}
			bar.hidden = !work;
			if (work?.total === undefined) bar.removeAttribute('value');
			else {
				bar.max = work.total;
				bar.value = work.done ?? 0;
			}
		};
		refresh();
		refreshRows.push(refresh);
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
			statuses[0].node,
			bar,
		);
		const inside = parts.get(talk.id) ?? [];
		return element(
			'li',
			{},
			link,
			element(
				'div',
				{ className: 'row-actions' },
				statuses[1].node,
				element(
					'span',
					{},
					talk.noteStatus === 'failed' ? actionButton('やり直す', retry(talk)) : null,
					setIcon(actionButton('', rename(talk)), 'edit', '名前と言語を変更'),
				),
			),
			inside.length > 0 ? partRows(talk, inside, parts) : null,
		);
	}

	/**
	 * 1つの録音を分けた講演。初めは畳んでおく。
	 * @param {Talk} origin @param {Talk[]} inside @param {Map<number, Talk[]>} parts @returns {HTMLElement}
	 */
	function partRows(origin, inside, parts) {
		const details = element(
			'details',
			{ className: 'talk-parts', open: openedParts.has(origin.id) },
			element('summary', {}, `分けた講演（${inside.length}件）`),
			element('ul', { className: 'talk-rows' }, ...inside.map((talk) => row(talk, parts))),
		);
		details.addEventListener('toggle', () => {
			if (details.open) openedParts.add(origin.id);
			else openedParts.delete(origin.id);
		});
		return details;
	}

	function showList() {
		remove.hidden = !talks.some((talk) => talk.seconds !== undefined);
		refreshRows = [];
		const { tops, parts } = groupParts(talks);
		list.replaceChildren(
			...byDay(tops).map((group) =>
				element(
					'section',
					{ className: 'day' },
					element('h2', {}, group.day),
					element('ul', { className: 'talk-rows' }, ...group.talks.map((talk) => row(talk, parts))),
				),
			),
		);
		if (talks.length === 0) {
			list.append(element('p', { className: 'empty' }, 'まだ講演がありません'));
		}
	}

	/** 読む講演が畳んだ中にあれば、開いておく。 @param {number | undefined} id */
	function revealPart(id) {
		const link = list.querySelector(`a[href="#/talks/${id}"]`);
		for (
			let box = link?.closest('details');
			box;
			box = box.parentElement?.closest('details') ?? null
		)
			box.open = true;
	}

	/** 選んだ講演に印を付け、その中身を出す。 */
	function showDetail() {
		if (picked !== undefined) selected = picked;
		// 広い画面では、選んでいなくても一番上の講演を出す。新しい講演が増えても、読んでいるものは替えない
		const target = wide.matches
			? (selected ?? detail?.id ?? groupParts(talks).tops[0]?.id)
			: picked;
		node.dataset.open = picked === undefined ? 'list' : 'talk';
		for (const link of list.querySelectorAll('a')) {
			if (link.getAttribute('href') === `#/talks/${target}`)
				link.setAttribute('aria-current', 'true');
			else link.removeAttribute('aria-current');
		}
		if (target === detail?.id) return;
		revealPart(target);
		detail?.view.close?.();
		detail =
			target === undefined
				? null
				: {
						id: target,
						view: talkView(state, target, forget, (tab, isReplacing) =>
							showTabURL(target, tab, isReplacing),
						),
					};
		side.replaceChildren(...(detail ? [detail.view.node] : []));
	}

	/**
	 * 講演のタブを替えたとき、画面を作り直さずにURLを合わせる。
	 * @param {number} id @param {import("../lib/cite.js").Tab} tab @param {boolean} [isReplacing] 戻るボタンで、前のURLに戻らせない
	 */
	function showTabURL(id, tab, isReplacing) {
		const hash = tabHash(id, tab);
		if (location.hash === hash) return;
		if (isReplacing) history.replaceState(null, '', hash);
		else history.pushState(null, '', hash);
		picked = id;
		selected = id;
		node.dataset.open = 'talk';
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
					const created = await api.createDigest(
						boxes.filter((box) => box.checked).map((box) => Number(box.value)),
					);
					opened.add(created.id);
					dialog.close();
					await load();
					digests.scrollIntoView({ block: 'nearest' });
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
		summarize.hidden = talks.filter((talk) => talk.noteStatus === 'done').length < 2;
		digests.hidden = made.length === 0;
		const names = new Map(talks.map((talk) => [talk.id, talk.displayName]));
		/** @param {import("../api.js").Digest} digest */
		const row = (digest) => {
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
					? digest.status === 'failed'
						? element('p', { className: 'muted' }, 'まとめを作れませんでした')
						: loading('まとめを作っています。できるとここに出ます')
					: markdown(digest.body),
			);
			details.addEventListener('toggle', () => {
				if (details.open) opened.add(digest.id);
				else opened.delete(digest.id);
			});
			return details;
		};
		// 一番新しいものだけを出し、前のものは畳む
		const [latest, ...older] = made.toSorted((a, b) => b.id - a.id);
		const past = element(
			'details',
			{ className: 'past-digests', open: isPastOpen },
			element('summary', {}, `前のまとめ（${older.length}件）`),
			...older.map(row),
		);
		past.addEventListener('toggle', () => {
			isPastOpen = past.open;
		});
		digests.replaceChildren(
			element('h2', {}, 'まとめ'),
			...(latest ? [row(latest)] : []),
			...(older.length > 0 ? [past] : []),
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
		const isFirst = !isListLoaded;
		isListLoaded = true;
		showList();
		showVideo();
		showDigests(made);
		if (wide.matches) showDetail();
		if (isFirst) revealPart(detail?.id);
	}

	const reload = () =>
		load().catch((error) => {
			if (isClosed) return;
			showError(error.message);
			// 前の一覧があれば、そのまま残す
			if (!list.querySelector('.loading')) return;
			list.replaceChildren(
				loadFailed(async () => {
					showError('');
					list.replaceChildren(loading('講演の一覧を読み込んでいます'));
					await reload();
				}),
			);
		});
	/** 出ている一覧だけを、要るときに読み込む。 */
	function loadList() {
		if (!isListLoaded && (wide.matches || picked === undefined)) reload();
	}
	const summarize = actionButton('講演をまとめる', openDigest);
	summarize.hidden = true;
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
					actionButton('音声や動画を取り込む', async () => openImport(state)),
					actionButton('YouTubeから文字起こし', async () => openVideo(state)),
					summarize,
					remove,
				),
				element('div', { className: 'list-status' }, preparation.node, cancel, video),
				digests,
				list,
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
	detail?.view.select?.(path);
	loadList();
	showPreparation();
	showVideo();

	return {
		node,
		live: (live) => {
			detail?.view.live?.(live);
			for (const refresh of refreshRows) refresh();
			showPreparation();
			showVideo();
		},
		select: (next) => {
			picked = next.talkId;
			showDetail();
			detail?.view.select?.(next);
			loadList();
		},
		answer: (answer) => detail?.view.answer?.(answer),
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
