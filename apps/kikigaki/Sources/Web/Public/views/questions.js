import { api } from '../api.js';
import { actionButton, element, run, showError } from '../dom.js';
import { isSend } from '../lib/chat.js';
import { segmentHash, withoutOpenCitation } from '../lib/cite.js';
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
	const form = element(
		'form',
		{ className: 'composer' },
		element('div', { className: 'composer-box' }, input, send),
		element(
			'p',
			{ className: 'hint' },
			`この講演の文章だけをもとに、1問ずつ答えます。${touch.matches ? '' : 'Shift+Enterで改行'}`,
		),
	);
	/** 質問ごとの行と、今出している中身。 @type {Map<number, {node: HTMLElement, shown: string}>} */
	const rows = new Map();
	/** @type {Question[]} */
	let questions = [];
	/** 作っている途中の答え。 @type {import("../api.js").Answer | null} */
	let draft = null;
	let isClosed = false;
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
		if (question.answer !== undefined) return markdown(question.answer, cite);
		if (question.status === 'failed') {
			return element(
				'p',
				{ className: 'status bad' },
				'答えを作れませんでした。',
				actionButton('もう一度試す', () => api.retry(talkId, false)),
			);
		}
		if (draft?.questionId !== question.id || draft.text === '') return loading('考えています');
		const node = markdown(withoutOpenCitation(draft.text), cite);
		node.classList.add('writing');
		return node;
	}

	function show() {
		for (const question of questions) {
			const isWriting = question.answer === undefined && draft?.questionId === question.id;
			const shown = JSON.stringify([question.status, question.answer, isWriting && draft?.text]);
			const row = rows.get(question.id);
			// 変わっていない行は作り直さず、選んだ文字を残す
			if (row?.shown === shown) continue;
			const answer = element('div', { className: 'answer' }, answerNode(question));
			if (row) {
				row.shown = shown;
				row.node.lastElementChild?.replaceWith(answer);
				continue;
			}
			const node = element(
				'article',
				{},
				element('p', { className: 'asked', 'aria-label': '質問' }, question.text),
				answer,
			);
			rows.set(question.id, { node, shown });
			list.append(node);
		}
		if (questions.length > 0) list.querySelector(':scope > :not(article)')?.remove();
		else {
			list.replaceChildren(
				element('p', { className: 'empty' }, '講演の内容を、文章で質問できます'),
			);
		}
		follow();
	}

	async function load() {
		const latest = await api.questions(talkId);
		if (isClosed) return;
		questions = latest;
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

	/** 中身に合わせて、欄の高さと送るボタンを変える。 */
	function fit() {
		input.style.height = 'auto';
		input.style.height = `${input.scrollHeight}px`;
		send.disabled = input.value.trim() === '';
	}

	async function ask() {
		const text = input.value.trim();
		if (text === '') return;
		input.value = '';
		fit();
		isFollowing = true;
		try {
			const created = await api.ask(talkId, text);
			if (isClosed) return;
			if (!questions.some(({ id }) => id === created.id)) questions = [...questions, created];
			show();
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

	const view = {
		hasFailed: false,
		node: element('section', { className: 'questions', 'aria-label': '質問' }, list, form),
		reload,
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
