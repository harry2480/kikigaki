import { api } from '../api.js';
import {
	actionForm,
	closeButton,
	element,
	openSheet,
	sheetActions,
	submitButton,
	textField,
} from '../dom.js';
import { sameSpeaker, speakerRun } from '../lib/speakers.js';

/** @typedef {import("../api.js").Segment} Segment */
/** @typedef {import("../api.js").Speaker} Speaker */

/** 一覧に無い人を足すときの値。 */
const NEW = 'new';

/**
 * 話者の名前の変更。
 * @param {number} talkId @param {Speaker} speaker
 * @param {{speakers: Speaker[], saved: (isJoined: boolean) => Promise<void>, reassign: () => void}} options
 *   `speakers` は講演の話者の一覧。`saved` には、同じ名前の人とまとめたかを渡す。`reassign` は、名前ではなく、付いている人が違うときに呼ぶ
 */
export function openSpeaker(talkId, speaker, { speakers, saved, reassign }) {
	const field = textField('話者の名前', 'name', speaker.name);
	const notice = element('p', { role: 'status' });
	const input = /** @type {HTMLInputElement} */ (field.querySelector('input'));
	input.addEventListener('input', () => {
		const same = sameSpeaker(speakers, speaker, input.value);
		notice.textContent = same
			? `「${same.displayName}」は、もう一覧にいます。保存すると、1人の話者にまとめます。`
			: '';
	});
	const other = element('button', { type: 'button', className: 'text' }, 'ここは別の人の発言です');
	other.addEventListener('click', () => {
		dialog.close();
		reassign();
	});
	const dialog = openSheet(
		`「${speaker.displayName}」の名前`,
		{},
		actionForm(
			async ({ name }) => {
				await api.renameSpeaker(talkId, speaker.number, name);
				dialog.close();
				await saved(sameSpeaker(speakers, speaker, name) !== undefined);
			},
			field,
			notice,
			element(
				'p',
				{},
				`この講演の、同じ話者の文すべてに付きます。空にすると「話者${speaker.number}」に戻ります。できているノートは作り直しません。`,
			),
			sheetActions(submitButton('保存する', 'main'), other, closeButton('戻る')),
		),
	);
}

/**
 * 話者を選ぶ欄。一覧に無い人は、名前を入れて足せる。
 * @param {string} label @param {Speaker[]} speakers @param {number | undefined} current 今の話者
 */
export function speakerField(label, speakers, current) {
	const select = element(
		'select',
		{},
		...(current === undefined ? [element('option', { value: '' }, '不明')] : []),
		...speakers.map(({ number, displayName }) =>
			element('option', { value: String(number) }, displayName),
		),
		element('option', { value: NEW }, '新しい話者を足す'),
	);
	select.value = current === undefined ? '' : String(current);
	const input = element('input', { maxLength: 50, autocomplete: 'off', placeholder: '例: 司会' });
	const name = element('label', { hidden: true }, '新しい話者の名前', input);
	select.addEventListener('change', () => {
		name.hidden = select.value !== NEW;
		if (!name.hidden) input.focus();
	});
	return {
		node: element('div', { className: 'speaker-field' }, element('label', {}, label, select), name),
		/** 選んだ話者。今のままならnull。 @returns {import("../api.js").SpeakerChoice | null} */
		choice() {
			if (select.value === NEW) {
				const text = input.value.trim();
				if (text === '') throw new Error('新しい話者の名前を入れてください');
				return { name: text };
			}
			return select.value === '' || Number(select.value) === current
				? null
				: { number: Number(select.value) };
		},
	};
}

/**
 * 付け間違えた話者を、別の人に替える。
 * @param {import("../api.js").Talk} talk @param {Segment} segment
 * @param {{segments: Segment[], isRun: boolean, reload: () => Promise<void>,
 *   toast: import("../toast.js").Toast}} options
 *   `isRun` なら、続く同じ話者の文もまとめて替えるのを、初めに選んでおく
 */
export function openReassign(talk, segment, { segments, isRun, reload, toast }) {
	const run = speakerRun(segments, segment.id);
	const field = speakerField('正しい話者', talk.speakers, segment.speaker);
	/** @param {string} value @param {string} label @param {boolean} checked */
	const scope = (value, label, checked) =>
		element(
			'label',
			{ className: 'choice' },
			element('input', { type: 'radio', name: 'scope', value, checked }),
			element('span', {}, label),
		);
	const dialog = openSheet(
		'話者を替える',
		{},
		actionForm(
			async ({ scope }) => {
				const choice = field.choice();
				if (!choice) throw new Error('別の話者を選んでください');
				const targets = scope === 'run' ? run : [segment];
				await api.assignSpeaker(
					talk.id,
					targets.map(({ id }) => id),
					choice,
				);
				dialog.close();
				const { speaker } = segment;
				toast.show(
					`${targets.length}つの文の話者を替えました`,
					speaker === undefined
						? undefined
						: async () => {
								await api.assignSpeaker(
									talk.id,
									targets.map(({ id }) => id),
									{ number: speaker },
								);
								await reload();
							},
				);
				await reload();
			},
			element('blockquote', { className: 'split-text' }, segment.text ?? ''),
			field.node,
			run.length > 1
				? element(
						'div',
						{ role: 'radiogroup', 'aria-label': '替える範囲' },
						scope('one', 'この文だけ', !isRun),
						scope('run', `この文から続く、同じ話者の${run.length}つの文`, isRun),
					)
				: null,
			element(
				'p',
				{},
				'録音と文は変わりません。できているノートには、「ノートを作り直す」を押すと入ります。',
			),
			sheetActions(submitButton('話者を替える', 'main'), closeButton('やめる')),
		),
	);
}
