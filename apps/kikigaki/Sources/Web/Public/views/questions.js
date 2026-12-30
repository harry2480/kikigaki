import { api } from '../api.js';
import { actionForm, element, showError, submitButton } from '../dom.js';
import { markdown } from '../markdown-view.js';

/** 講演への質問と答え。 @param {number} talkId */
export function questionsView(talkId) {
	const list = element('div');
	const input = element('textarea', {
		name: 'text',
		rows: 3,
		maxLength: 1000,
		required: true,
	});
	let isClosed = false;

	async function load() {
		const questions = await api.questions(talkId);
		if (isClosed) return;
		list.replaceChildren(
			...questions.map((question) =>
				element(
					'article',
					{ className: 'question' },
					element('h3', {}, question.text),
					question.answer === undefined
						? element(
								'p',
								{ className: question.status === 'failed' ? 'status bad' : 'muted' },
								question.status === 'failed'
									? '答えを作れませんでした。「失敗した分をやり直す」で、もう一度試せます。'
									: '答えを作っています。',
							)
						: markdown(question.answer),
				),
			),
		);
		view.hasFailed = questions.some((question) => question.status === 'failed');
	}

	const view = {
		hasFailed: false,
		node: element(
			'section',
			{ className: 'questions', 'aria-label': '質問' },
			element('h2', {}, 'この講演に質問する'),
			list,
			actionForm(
				async ({ text }) => {
					await api.ask(talkId, text);
					input.value = '';
					await load();
				},
				element('label', {}, '質問（この講演の文章だけをもとに答えます）', input),
				submitButton('質問する'),
			),
		),
		reload: () =>
			load().catch((error) => {
				if (!isClosed) showError(error.message);
			}),
		close: () => {
			isClosed = true;
		},
	};
	return view;
}
