import { api } from '../api.js';
import { actionButton, confirmSheet, copyText, element, run, showError } from '../dom.js';
import { setIcon } from '../icons.js';
import { isSend, isUnfinished, smartReplies, stoppable } from '../lib/chat.js';
import { segmentHash, withoutCitationIds, withoutOpenCitation } from '../lib/cite.js';
import { isAtBottom } from '../lib/lines.js';
import { markdown } from '../markdown-view.js';
import { loadFailed, loading } from '../progress-view.js';

/** @typedef {import("../api.js").Question} Question */
/** @typedef {import("../lib/cite.js").Citation} Citation */

/** 画面のキーボードを使う端末か。 */
const touch = matchMedia('(pointer: coarse)');

/**
 * 講演への質問と答え。やり取りの形で並べ、答えはできた所から出す。
 * @param {number} talkId @param {(citation: Citation) => void} jump 根拠の発言へ移る
 */
export function questionsView(talkId, jump) {
	const list = element(
		'div',
		{ className: 'chat', role: 'log' },
		loading('質問を読み込んでいます'),
	);
	const input = element('textarea', {
		rows: 1,
		maxLength: 1000,
		placeholder: 'この講演について質問する',
		'aria-label': '質問',
		enterKeyHint: touch.matches ? 'enter' : 'send',
	});
	const send = element(
		'button',
		{ type: 'submit', className: 'send', 'aria-label': '質問を送る', disabled: true },
		'↑',
	);
	const stop = element('button', {
		type: 'button',
		className: 'send stop',
		'aria-label': '答えを止める',
		title: '答えを止める',
		hidden: true,
	});
	/** 続けて聞けそうな質問。押すと、そのまま送る。 */
	const replies = element('div', {
		className: 'replies',
		role: 'group',
		'aria-label': '続きの質問の候補',
		hidden: true,
	});
	/** 今出している候補。 */
	let shownReplies = '';
	const clear = actionButton('履歴をクリア', async () =>
		confirmSheet(
			'質問の履歴をクリアしますか',
			'この講演の質問と答えをすべて消します。元に戻せません。文字起こしとノートは変わりません。',
			{ yes: 'クリアする', no: '残す', className: 'bad' },
			async () => {
				await api.clearQuestions(talkId);
				if (isClosed) return;
				questions = [];
				show();
			},
		),
	);
	clear.hidden = true;
	const form = element(
		'form',
		{ className: 'composer' },
		element('div', { className: 'composer-box' }, input, send, stop),
		element(
			'p',
			{ className: 'hint' },
			'この講演の文章だけをもとに、前のやり取りも踏まえて答えます。',
		),
		clear,
	);
	/**
	 * 質問ごとの行と、今出している中身。
	 * @type {Map<number, {node: HTMLElement, asked: string, answer: string}>}
	 */
	const rows = new Map();
	/** @type {Question[]} */
	let questions = [];
	/** 作っている途中の答え。 @type {import("../api.js").Answer | null} */
	let draft = null;
	let isClosed = false;
	/** まだ質問が無いときに出す例。 @type {string[]} */
	let starters = [];
	let isLoaded = false;
	/** 一番下を読んでいる間は、答えが伸びても下を見せ続ける。 */
	let isFollowing = true;

	const scroller = () => /** @type {HTMLElement | null} */ (view.node.closest('.talk-scroll'));
	function follow() {
		const box = scroller();
		if (isFollowing && box && view.node.offsetParent) box.scrollTop = box.scrollHeight;
	}

	/** @param {Citation} citation */
	function cite(citation) {
		const { time, id } = citation;
		const label = `${time}の発言へ移る`;
		if (id === undefined) {
			const button = element('button', { type: 'button', className: 'cite', title: label }, time);
			button.addEventListener('click', () => jump(citation));
			return button;
		}
		const link = element(
			'a',
			{ className: 'cite', href: segmentHash(talkId, id), title: label },
			time,
		);
		link.addEventListener('click', () => {
			// 同じ所をもう一度押したときは、URLが変わらないので、自分で移る
			if (location.hash === link.hash) jump(citation);
		});
		return link;
	}

	/** @param {Question} question */
	function answerNode(question) {
		if (!isUnfinished(question)) return finishedNode(question);
		if (draft?.questionId !== question.id || draft.text === '') return loading('考えています');
		const node = markdown(withoutOpenCitation(draft.text), cite);
		node.classList.add('writing');
		return node;
	}

	/** 答え終わったか、止めたか、失敗した質問。 @param {Question} question */
	function finishedNode(question) {
		const { id, answer, status, isStopped } = question;
		const isFailed = status === 'failed';
		const text = isStopped ? withoutOpenCitation(answer ?? '') : (answer ?? '');
		const state = isFailed ? '答えを作れませんでした' : isStopped ? '途中で止めました' : '';
		const copy = actionButton('', async () => {
			await copyText(withoutCitationIds(text));
			setIcon(copy, 'done', 'コピーしました');
			setTimeout(() => setIcon(copy, 'copy', 'コピー'), 3000);
		});
		setIcon(copy, 'copy', 'コピー');
		const redo = actionButton('もう一度試す', async () => replace(await api.redoQuestion(id)));
		// 失敗したときは、次にすることが分かるよう文字のままにする
		if (!isFailed) setIcon(redo, 'redo', '答え直す');
		return element(
			'div',
			{},
			text === '' ? null : markdown(text, cite),
			state === '' ? null : element('p', { className: isFailed ? 'status bad' : 'status' }, state),
			element('div', { className: 'answer-actions' }, text === '' ? null : copy, redo),
		);
	}

	/** 質問の吹き出し。最後の質問は、答え終わっていれば書き直せる。 @param {Question} question @param {boolean} canEdit */
	function askedNode(question, canEdit) {
		const bubble = element('p', { className: 'asked', 'aria-label': '質問' }, question.text);
		if (!canEdit) return element('div', {}, bubble);
		const edit = setIcon(element('button', { type: 'button' }), 'edit', '編集');
		const node = element('div', {}, bubble, element('div', { className: 'asked-actions' }, edit));
		edit.addEventListener('click', () => {
			const form = editForm(question, () => {
				form.replaceWith(node);
				edit.focus();
			});
			node.replaceWith(form);
			const field = /** @type {HTMLTextAreaElement} */ (form.querySelector('textarea'));
			grow(field);
			field.focus();
			field.setSelectionRange(field.value.length, field.value.length);
		});
		return node;
	}

	/** @param {Question} question @param {() => void} cancel */
	function editForm(question, cancel) {
		const field = element('textarea', {
			rows: 1,
			maxLength: 1000,
			value: question.text,
			'aria-label': '質問を書き直す',
			enterKeyHint: touch.matches ? 'enter' : 'send',
		});
		const submit = element('button', { type: 'submit', className: 'main' }, '送る');
		const quit = element('button', { type: 'button', className: 'text' }, 'やめる');
		const form = element(
			'form',
			{ className: 'asked-edit' },
			field,
			element('p', { className: 'hint' }, '送ると、今の答えは消えて、新しい答えに替わります'),
			element('div', { className: 'asked-actions' }, quit, submit),
		);
		quit.addEventListener('click', cancel);
		field.addEventListener('input', () => {
			grow(field);
			submit.disabled = field.value.trim() === '';
		});
		field.addEventListener('keydown', (event) => {
			// 変換をやめるEscでは閉じない
			if (event.key === 'Escape' && !event.isComposing && event.keyCode !== 229) {
				event.preventDefault();
				cancel();
			} else if (isSend(event, touch.matches)) {
				event.preventDefault();
				form.requestSubmit();
			}
		});
		form.addEventListener('submit', (event) => {
			event.preventDefault();
			const text = field.value.trim();
			if (text === '') return;
			run(submit, async () => {
				isFollowing = true;
				replace(await api.rewriteQuestion(question.id, text));
			});
		});
		return form;
	}

	/** 変えた質問を、知らせが届くのを待たずに出す。 @param {Question} changed */
	function replace(changed) {
		if (isClosed) return;
		if (draft?.questionId === changed.id) draft = null;
		questions = questions.map((question) => (question.id === changed.id ? changed : question));
		show();
	}

	function show() {
		// 終わった答えの書きかけを、答え直したときに出さない
		if (questions.some((item) => item.id === draft?.questionId && !isUnfinished(item))) {
			draft = null;
		}
		for (const [id, { node }] of rows) {
			if (questions.some((question) => question.id === id)) continue;
			node.remove();
			rows.delete(id);
		}
		clear.hidden = questions.length === 0;
		for (const question of questions) {
			const canEdit = question === questions.at(-1) && !isUnfinished(question);
			const isWriting = isUnfinished(question) && draft?.questionId === question.id;
			const { status, isStopped } = question;
			const shown = {
				asked: JSON.stringify([question.text, canEdit]),
				answer: JSON.stringify([status, isStopped, question.answer, isWriting && draft?.text]),
			};
			let row = rows.get(question.id);
			if (!row) {
				row = { node: element('article', {}, '', ''), asked: '', answer: '' };
				rows.set(question.id, row);
				list.append(row.node);
			}
			// 変わっていない所は作り直さず、選んだ文字や書きかけの質問を残す
			if (row.asked !== shown.asked) {
				row.node.firstChild?.replaceWith(askedNode(question, canEdit));
			}
			if (row.answer !== shown.answer) {
				row.node.lastChild?.replaceWith(
					element('div', { className: 'answer' }, answerNode(question)),
				);
			}
			Object.assign(row, shown);
		}
		if (questions.length > 0) list.querySelector(':scope > :not(article)')?.remove();
		else {
			list.replaceChildren(
				element('p', { className: 'empty' }, '講演の内容を、文章で質問できます'),
			);
		}
		showButtons();
		showReplies();
		follow();
	}

	function showReplies() {
		// 読み込む前は、質問があるかまだ分からない
		const first = isLoaded ? starters : [];
		const texts = questions.length === 0 ? first : smartReplies(questions);
		const shown = JSON.stringify(texts);
		if (shown === shownReplies) return;
		shownReplies = shown;
		// 押したボタンが消えても、続けて打てるようにする
		const hadFocus = replies.contains(document.activeElement);
		replies.hidden = texts.length === 0;
		replies.replaceChildren(...texts.map((text) => actionButton(text, () => add(text), 'reply')));
		if (hadFocus && !touch.matches) input.focus();
	}

	async function load() {
		const latest = await api.questions(talkId);
		if (isClosed) return;
		questions = latest;
		isLoaded = true;
		show();
		view.hasFailed = questions.some((question) => question.status === 'failed');
	}

	/** @returns {Promise<void>} */
	const reload = () =>
		load().catch((error) => {
			if (isClosed) return;
			showError(error.message);
			if (rows.size > 0) return;
			list.replaceChildren(loadFailed(reload));
		});

	/** 中身に合わせて、欄の高さを変える。 @param {HTMLTextAreaElement} field */
	function grow(field) {
		field.style.height = 'auto';
		field.style.height = `${field.scrollHeight}px`;
	}

	function fit() {
		grow(input);
		showButtons();
	}

	/** 答えている間は、送るボタンを止めるボタンに替える。書けば、次の質問を送れる。 */
	function showButtons() {
		const isEmpty = input.value.trim() === '';
		send.disabled = isEmpty;
		const canStop = isEmpty && stoppable(questions) !== undefined;
		// 隠すボタンにフォーカスがあると、キーボードの位置が失われる
		const hadFocus = document.activeElement === stop || document.activeElement === send;
		send.hidden = canStop;
		stop.hidden = !canStop;
		if (hadFocus && !touch.matches) input.focus();
	}

	/** 質問を送って、一番下に加える。 @param {string} text */
	async function add(text) {
		isFollowing = true;
		const created = await api.ask(talkId, text);
		if (isClosed) return;
		if (!questions.some(({ id }) => id === created.id)) questions = [...questions, created];
		show();
	}

	async function ask() {
		const text = input.value.trim();
		if (text === '') return;
		input.value = '';
		fit();
		try {
			await add(text);
		} catch (error) {
			// 送れなかった質問は、打ち直さなくてよいように戻す
			if (input.value === '') input.value = text;
			throw error;
		}
	}

	input.addEventListener('input', fit);
	input.addEventListener('keydown', (event) => {
		if (!isSend(event, touch.matches)) return;
		event.preventDefault();
		form.requestSubmit();
	});
	form.addEventListener('submit', (event) => {
		event.preventDefault();
		run(send, ask).then(fit);
	});

	stop.addEventListener('click', () => {
		const question = stoppable(questions);
		if (question) run(stop, async () => replace(await api.stopQuestion(question.id)));
	});

	const view = {
		hasFailed: false,
		node: element('section', { className: 'questions', 'aria-label': '質問' }, list, replies, form),
		reload,
		/** まだ質問が無いときに出す例。 @param {string[]} texts */
		setStarters: (texts) => {
			starters = texts;
			showReplies();
		},
		/** 欄に入れずに、そのまま送る。 */
		ask: add,
		/** このタブを開いた。 */
		opened: () => {
			const box = scroller();
			box?.addEventListener('scroll', onScroll, { passive: true });
			isFollowing = true;
			fit();
			follow();
		},
		/** 答えの続きが届いた。 @param {import("../api.js").Answer} answer */
		answer: (answer) => {
			draft = answer;
			if (questions.some(({ id }) => id === answer.questionId)) show();
		},
		close: () => {
			isClosed = true;
		},
	};
	function onScroll() {
		const box = scroller();
		if (!box || !view.node.offsetParent) return;
		isFollowing = isAtBottom(box.scrollTop, box.clientHeight, box.scrollHeight);
	}
	return view;
}
