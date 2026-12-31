import { api } from '../api.js';
import {
	actionButton,
	actionForm,
	closeButton,
	confirmSheet,
	element,
	openSheet,
	selectField,
	sheetActions,
	showError,
	submitButton,
	textField,
} from '../dom.js';
import { LevelBars } from '../level-bars.js';
import { clock, time } from '../lib/format.js';
import { isAtBottom } from '../lib/lines.js';
import { LinesView } from '../lines-view.js';
import { openEdit } from './edit.js';

const SIZES = [
	{ id: 'medium', label: '中' },
	{ id: 'large', label: '大' },
	{ id: 'huge', label: '特大' },
];
const SIZE_KEY = 'kikigaki.textSize';

/** 録音中の画面。 @param {import("../api.js").State} state @returns {import("../main.js").View} */
export function recordingView(state) {
	const status = element('span');
	const timer = element('p', { className: 'timer' });
	const bars = new LevelBars(12);
	const title = element('h1');
	const facts = element('p', { className: 'rec-meta hint' });
	const last = element('p', { className: 'rec-last' });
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
		showLast();
	}

	/** 話している途中の文を出す。 */
	function showDraft() {
		const { draft } = state.live;
		view?.setDraft(draft?.talkId === talkId ? draft : undefined);
		showLast();
	}

	/** @param {number} id */
	async function load(id) {
		talkId = id;
		view = null;
		showLast();
		waiting = [];
		lines.replaceChildren(element('p', { className: 'empty' }, '読み込んでいます'));
		try {
			const detail = await api.talk(id);
			if (isClosed || talkId !== id) return;
			const loaded = new LinesView(detail.talk.language, { edit: openEdit });
			loaded.add(detail.segments, detail.talk);
			view = loaded;
			waiting.forEach(apply);
			showDraft();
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
	const sizeButtons = ['文字 ', '文字の大きさ：'].map((prefix) => {
		const button = element('button', { type: 'button', className: 'text' });
		button.addEventListener('click', () => {
			size = (size + 1) % SIZES.length;
			saveSize(SIZES[size].id);
			showSize();
			follow();
		});
		return { button, prefix };
	});
	function showSize() {
		lines.dataset.size = SIZES[size].id;
		for (const { button, prefix } of sizeButtons) button.textContent = prefix + SIZES[size].label;
	}
	showSize();

	const pause = actionButton('一時停止', async () => live(await api.pause()), 'round outline');
	const resume = actionButton('再開', async () => live(await api.resume()), 'round solid resume');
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
				{ className: 'narrow' },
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
				textField(
					element(
						'span',
						{},
						element('span', { className: 'wide-only' }, '次の'),
						'講演名（空欄でもよい）',
					),
					'name',
				),
				selectField('言語', 'language', state.languages, 'auto'),
				sheetActions(
					submitButton('ここで区切る', 'main'),
					closeButton('区切らずに戻る', 'text muted'),
				),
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
		const late = [
			['文字起こし待ち', current.unfinishedSegments],
			['翻訳待ち', current.unfinishedTranslations],
			['ノート待ち', current.unfinishedNotes],
		].filter(([, count]) => count !== 0);
		// 広い画面では、遅れている件数だけを出す
		facts.replaceChildren(
			element(
				'span',
				{ className: 'narrow' },
				[language, current.source ?? '録音元なし', '']
					.slice(0, late.length > 0 ? 3 : 2)
					.join(' ・ '),
			),
			late.map(([label, count]) => `${label} ${count}件`).join(' ・ '),
		);
		showText();
		pause.hidden = isPaused;
		resume.hidden = !isPaused;
		if (current.talkId !== undefined && current.talkId !== talkId) {
			load(current.talkId);
		} else {
			showDraft();
			follow();
		}
	}

	/** 日本語の講演は、広い画面では文章を出さず、時刻と音量を大きく出す。押せば全文を出す。 */
	let isTextShown = false;
	const textToggle = element('button', { type: 'button', className: 'round outline wide-only' });
	textToggle.addEventListener('click', () => {
		isTextShown = !isTextShown;
		isFollowing = true;
		showText();
		follow();
	});
	function showText() {
		const isJapanese = state.live.language === 'ja';
		textToggle.hidden = !isJapanese;
		textToggle.textContent = isTextShown ? '文章を隠す' : '全文を表示';
		node.dataset.quiet = String(isJapanese && !isTextShown);
	}
	function showLast() {
		last.textContent = view?.latest() ?? '';
	}

	const node = element(
		'div',
		{ className: 'rec' },
		element(
			'section',
			{ className: 'rec-top', 'aria-label': '録音の状態' },
			element(
				'div',
				{ className: 'rec-status' },
				element('p', { className: 'dot' }, status),
				element(
					'div',
					{ className: 'rec-tools' },
					sizeButtons[0].button,
					element('a', { href: '#/talks' }, '講演の一覧'),
				),
			),
			element('div', { className: 'rec-clock' }, timer, bars.node),
			element('div', { className: 'rec-title' }, title),
			facts,
		),
		notices,
		element(
			'div',
			{ className: 'rec-quiet wide-only' },
			element('p', { className: 'muted' }, '日本語の講演は翻訳せず、文字起こしを続けています'),
			last,
		),
		lines,
		element('div', { className: 'rec-float' }, toast, latest),
		element('div', { className: 'rec-buttons' }, textToggle, pause, resume, next, stop),
	);
	live(state.live);

	return {
		node,
		notices,
		tools: sizeButtons[1].button,
		live,
		opened: follow,
		updates: (updates) => {
			if (view) {
				apply(updates);
				follow();
			} else waiting.push(updates);
		},
		close: () => {
			isClosed = true;
			clearTimeout(toastTimer);
			resizing.disconnect();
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
