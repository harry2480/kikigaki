import { api } from '../api.js';
import {
	actionButton,
	actionForm,
	closeButton,
	confirmSheet,
	element,
	openSheet,
	selectField,
	showError,
	submitButton,
	textField,
	wide,
} from '../dom.js';
import { LevelBars } from '../level-bars.js';
import { clock, dayWithWeekday, duration, time } from '../lib/format.js';
import { isAtBottom } from '../lib/lines.js';
import { noteStatus } from '../lib/talks.js';
import { LinesView } from '../lines-view.js';
import { openEdit } from './edit.js';

const SIZES = [
	{ id: 'medium', label: '文字 中' },
	{ id: 'large', label: '文字 大' },
	{ id: 'huge', label: '文字 特大' },
];
const SIZE_KEY = 'kikigaki.textSize';

/** 録音中の画面。 @param {import("../api.js").State} state @returns {import("../main.js").View} */
export function recordingView(state) {
	const status = element('span');
	const timer = element('p', { className: 'timer' });
	const bars = new LevelBars(12);
	const title = element('h1');
	const facts = element('p', { className: 'rec-meta hint' });
	const table = element('dl', { className: 'rec-table' });
	const today = element('ul', { className: 'plain' });
	const originalHead = element('span', {}, '原文');
	const notices = element('div', { className: 'rec-notices' });
	const lines = element('div', { className: 'rec-lines', tabIndex: 0 });
	const toast = element('p', { className: 'toast', role: 'status', hidden: true });
	const latest = element('button', { type: 'button', className: 'round latest' }, '最新の文へ');

	/** @type {LinesView | null} */
	let view = null;
	/** @type {number | undefined} */
	let talkId;
	/** 読み込んでいる間に届いた変化。 @type {import("../api.js").Updates[]} */
	let waiting = [];
	let checks = state.checks;
	let isClosed = false;

	// 一番下を読んでいるときだけ、新しい文に合わせて送る
	let isFollowing = true;
	function follow() {
		if (isFollowing) lines.scrollTop = lines.scrollHeight;
		latest.hidden = isFollowing;
	}
	lines.addEventListener('scroll', () => {
		isFollowing = isAtBottom(lines.scrollTop, lines.clientHeight, lines.scrollHeight);
		latest.hidden = isFollowing;
	});
	latest.addEventListener('click', () => {
		isFollowing = true;
		follow();
		lines.focus({ preventScroll: true });
	});
	// 警告が出たり向きを変えたりして高さが変わっても、最新の文を見失わないようにする
	const resizing = new ResizeObserver(follow);
	resizing.observe(lines);

	/** @param {import("../api.js").Updates} updates */
	function apply(updates) {
		view?.add(
			updates.segments.filter((segment) => segment.talkId === talkId),
			updates.talks.find((talk) => talk.id === talkId),
		);
	}

	/** @param {number} id */
	async function load(id) {
		talkId = id;
		view = null;
		waiting = [];
		lines.replaceChildren(element('p', { className: 'empty' }, '読み込んでいます'));
		try {
			const detail = await api.talk(id);
			if (isClosed || talkId !== id) return;
			const loaded = new LinesView(detail.talk.language, { edit: openEdit });
			loaded.add(detail.segments, detail.talk);
			view = loaded;
			waiting.forEach(apply);
			waiting = [];
			lines.replaceChildren(loaded.node);
			isFollowing = true;
			follow();
		} catch (error) {
			if (isClosed || talkId !== id) return;
			showError(error instanceof Error ? error.message : '読み込めません');
			setTimeout(() => {
				if (!isClosed && talkId === id) load(id);
			}, 3000);
		}
	}

	// 文字の大きさ。表示の好みなので、この端末にだけ残す
	let size = Math.max(
		0,
		SIZES.findIndex((item) => item.id === readSize()),
	);
	const sizeButtons = [0, 1].map(() => {
		const button = element('button', { type: 'button', className: 'text' });
		button.addEventListener('click', () => {
			size = (size + 1) % SIZES.length;
			saveSize(SIZES[size].id);
			showSize();
			follow();
		});
		return button;
	});
	function showSize() {
		lines.dataset.size = SIZES[size].id;
		for (const button of sizeButtons) button.textContent = SIZES[size].label;
	}
	showSize();

	const pause = actionButton('一時停止', async () => live(await api.pause()), 'round outline');
	const resume = actionButton('再開', async () => live(await api.resume()), 'round solid');
	const next = actionButton('次の講演', openNext, 'round solid');
	const stop = actionButton(
		'停止',
		async () =>
			confirmSheet(
				'録音を停止しますか',
				'停止すると、この講演のノート作成が始まります。同じ録音の続きにはできません。',
				{ yes: '停止する', no: '録音を続ける', className: 'bad' },
				async () => {
					await api.stop();
					location.hash = '#/talks';
				},
			),
		'round stop',
	);

	/** 押した位置をすぐに覚え、名前を入れている間も録音を続ける。 */
	async function openNext() {
		const pressed = time(new Date());
		const { mark } = await api.mark();
		let isDone = false;
		const dialog = openSheet(
			`${pressed}で区切ります`,
			{
				onClose: () => {
					if (!isDone) api.unmark(mark).catch(() => {});
				},
			},
			element(
				'p',
				{},
				'区切る位置はボタンを押した時刻です。名前は後からでも付けられます。録音は止まりません。',
			),
			actionForm(
				async ({ name, language }) => {
					const current = await api.next({ name, language, mark });
					isDone = true;
					dialog.close();
					live(current);
					showToast(`${pressed}で区切りました`);
				},
				textField('講演名（空欄でもよい）', 'name'),
				selectField('言語', 'language', state.languages, 'auto'),
				submitButton('ここで区切る', 'main'),
				closeButton('区切らずに戻る', 'text muted'),
			),
		);
	}

	let toastTimer = 0;
	/** @param {string} message */
	function showToast(message) {
		toast.textContent = message;
		toast.hidden = false;
		clearTimeout(toastTimer);
		toastTimer = setTimeout(() => {
			toast.hidden = true;
		}, 4000);
	}

	/** @param {import("../api.js").Live} current */
	function live(current) {
		state.live = current;
		if (current.state === 'stopped' || isClosed) return;
		const isPaused = current.state === 'paused';
		status.textContent = current.label;
		timer.textContent = clock(current.seconds);
		timer.classList.toggle('muted', isPaused);
		bars.push(isPaused ? Number.NEGATIVE_INFINITY : current.level);
		title.textContent = current.talkName || '名前のない講演';
		const language = state.languages.find((item) => item.id === current.language)?.label ?? '';
		originalHead.textContent =
			language && current.language !== 'auto' ? `原文（${language}）` : '原文';
		const late = [
			['文字起こし待ち', current.unfinishedSegments],
			['翻訳待ち', current.unfinishedTranslations],
			['ノート待ち', current.unfinishedNotes],
		].filter(([, count]) => count !== 0);
		facts.textContent = [
			language,
			current.microphone ?? 'マイクなし',
			...late.map(([label, count]) => `${label} ${count}件`),
		].join(' ・ ');
		showTable([
			['マイク', current.microphone ?? 'なし'],
			...(late.length > 0 ? late : [['翻訳待ち', 0]]).map(([label, count]) => [
				String(label),
				`${count}件`,
			]),
			...checks
				.filter((item) => item.id === 'disk' || item.id === 'power')
				.map((item) => [item.label, item.message]),
			[
				'スマホから',
				checks.find((item) => item.id === 'tailscale')?.ok ? '見られます' : '見られません',
			],
		]);
		pause.hidden = isPaused;
		resume.hidden = !isPaused;
		if (current.talkId !== undefined && current.talkId !== talkId) {
			load(current.talkId);
			loadToday();
		}
	}

	let lastTable = '';
	/** @param {string[][]} rows */
	function showTable(rows) {
		if (JSON.stringify(rows) === lastTable) return;
		lastTable = JSON.stringify(rows);
		table.replaceChildren(
			...rows.map(([label, value]) =>
				element('div', {}, element('dt', {}, label), element('dd', {}, value)),
			),
		);
	}

	/** 広い画面でだけ出すものは、狭い画面では読み込まない。 */
	async function loadToday() {
		if (!wide.matches) return;
		const talks = await api.talks().catch(() => null);
		if (!talks || isClosed) return;
		const date = dayWithWeekday(new Date());
		today.replaceChildren(
			...talks
				.filter((talk) => dayWithWeekday(talk.startedAt) === date)
				.map((talk) =>
					element(
						'li',
						{},
						element('strong', {}, talk.displayName),
						element(
							'span',
							{ className: 'hint' },
							talk.seconds === undefined
								? `${time(talk.startedAt)}から ・ 録音中`
								: `${time(talk.startedAt)} ・ ${duration(talk.seconds)} ・ ${noteStatus(talk).label}`,
						),
					),
				),
		);
	}
	const watching = setInterval(async () => {
		if (!wide.matches || document.hidden) return;
		const current = await api.state().catch(() => null);
		if (current) checks = current.checks;
	}, 5000);
	wide.addEventListener('change', loadToday);

	const node = element(
		'div',
		{ className: 'rec' },
		element(
			'div',
			{ className: 'rec-main' },
			element('div', { className: 'rec-title' }, title, sizeButtons[0]),
			element(
				'div',
				{ className: 'heads', 'aria-hidden': 'true' },
				element('span', {}, '時刻'),
				originalHead,
				element('span', {}, '日本語訳'),
			),
			notices,
			lines,
			element('div', { className: 'rec-float' }, toast, latest),
		),
		element(
			'section',
			{ className: 'rec-side', 'aria-label': '録音の状態と操作' },
			element(
				'div',
				{ className: 'rec-status' },
				element('p', { className: 'dot' }, status),
				element(
					'div',
					{ className: 'rec-tools' },
					sizeButtons[1],
					element('a', { href: '#/talks' }, '講演の一覧'),
				),
			),
			element('div', { className: 'rec-clock' }, timer, bars.node),
			facts,
			element('div', { className: 'rec-buttons' }, pause, resume, next, stop),
			table,
			element(
				'div',
				{ className: 'rec-today' },
				element('h2', {}, '今日の講演'),
				today,
				element('a', { href: '#/talks' }, '一覧を開く'),
			),
		),
	);
	live(state.live);

	return {
		node,
		notices,
		live,
		opened: follow,
		updates: (updates) => {
			if (view) {
				apply(updates);
				follow();
			} else waiting.push(updates);
			if (updates.talks.length > 0) loadToday();
		},
		close: () => {
			isClosed = true;
			clearInterval(watching);
			clearTimeout(toastTimer);
			resizing.disconnect();
			wide.removeEventListener('change', loadToday);
		},
	};
}

function readSize() {
	try {
		return localStorage.getItem(SIZE_KEY);
	} catch {
		return null;
	}
}

/** @param {string} id */
function saveSize(id) {
	try {
		localStorage.setItem(SIZE_KEY, id);
	} catch {
		// 残せなくても、この画面では変えられる
	}
}
