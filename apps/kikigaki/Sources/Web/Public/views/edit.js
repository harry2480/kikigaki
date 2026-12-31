import { ApiError, api } from '../api.js';
import {
	actionButton,
	actionForm,
	closeButton,
	element,
	openSheet,
	run,
	sheetActions,
	submitButton,
} from '../dom.js';
import { time } from '../lib/format.js';

/**
 * 保存せずに閉じた書きかけ。講演の文章をブラウザに残さないよう、メモリにだけ持つ。
 * @type {Map<number, {text: string, base: string}>}
 */
const drafts = new Map();

/**
 * 1つの区間の文を直すシート。裏で一覧が更新されても、書きかけの文は変わらない。
 * @param {import("../api.js").Segment} segment
 */
export function openEdit(segment) {
	const { id, talkId, original } = segment;
	const draft = drafts.get(id);
	let base = draft?.base ?? segment.text ?? '';
	const input = element('textarea', {
		name: 'text',
		rows: 6,
		maxLength: 5000,
		required: true,
		value: draft?.text ?? base,
	});
	const isDirty = () => input.value !== base;

	const elsewhere = element('p', { hidden: true });
	const discard = element(
		'button',
		{ type: 'button', className: 'text', hidden: !draft },
		'書きかけを捨てて、今の文から直す',
	);
	discard.addEventListener('click', () =>
		run(discard, async () => {
			base = await latestText();
			input.value = base;
			discard.hidden = true;
			elsewhere.hidden = true;
			input.focus();
		}),
	);

	async function latestText() {
		const { segments } = await api.talk(talkId);
		return segments.find((item) => item.id === id)?.text ?? base;
	}

	let isDone = false;
	/** @param {string} [text] 無ければ、機械が文字にした文に戻す */
	async function save(text) {
		try {
			await api.editSegment(id, { text, base });
		} catch (error) {
			if (!(error instanceof ApiError) || error.status !== 409) throw error;
			// ほかの画面で直した文を見せ、それを見たうえでの保存だけを通す
			base = await latestText();
			elsewhere.textContent = `今の文: ${base}`;
			elsewhere.hidden = false;
			discard.hidden = false;
			throw new Error(`${error.message}。下の「今の文」を確かめてから、もう一度押してください`);
		}
		isDone = true;
		dialog.close();
	}

	const dialog = openSheet(
		`${time(segment.at)}の文を直す`,
		{
			className: 'edit',
			isKept: isDirty,
			onClose: () => {
				if (!isDone && isDirty()) drafts.set(id, { text: input.value, base });
				else drafts.delete(id);
			},
		},
		element('p', {}, '保存すると、日本語訳を作り直します。音声と、機械が文字にした文は残ります。'),
		actionForm(
			async ({ text }) => {
				if (isDirty()) await save(text);
				else dialog.close();
			},
			element('label', {}, draft ? '文（書きかけの続き）' : '文', input),
			elsewhere,
			original === undefined
				? null
				: element('p', { className: 'machine' }, `機械が文字にした文: ${original}`),
			sheetActions(
				submitButton('保存する', 'main'),
				original === undefined ? null : actionButton('機械の文に戻す', () => save()),
				discard,
				closeButton('戻る', 'text muted'),
			),
		),
	);
	input.focus();
}
