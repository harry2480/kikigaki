import { ApiError, api } from '../api.js';
import {
	actionButton,
	actionForm,
	checkField,
	closeButton,
	element,
	openSheet,
	selectField,
	sheetActions,
	submitButton,
} from '../dom.js';
import { host } from '../lib/host.js';
import { knownText } from '../lib/imports.js';
import { infoText, toolText } from '../lib/video.js';
import { knownLink } from './import.js';

const FROM = [
	{ id: 'start', label: '配信の最初から' },
	{ id: 'now', label: '今から' },
];

/** YouTubeのURLから、動画を取り込むか、配信を録音する。 @param {import("../api.js").State} state */
export function openVideo(state) {
	const url = element('input', {
		name: 'url',
		type: 'url',
		required: true,
		maxLength: 2000,
		autocomplete: 'off',
		placeholder: 'https://www.youtube.com/watch?v=…',
	});
	const name = element('input', { name: 'name', maxLength: 200, autocomplete: 'off' });
	const info = element('p', { className: 'hint', role: 'status', hidden: true });
	const known = element('p', { className: 'known', role: 'status', hidden: true });
	const submit = submitButton('始める', 'main');
	/** 取り込み済みだと知らせたURL。それでも始めるときだけ、もう一度取り込む。 */
	let told = '';
	/** @param {import("../lib/imports.js").Known | undefined} source */
	const showKnown = (source) => {
		told = source ? url.value.trim() : '';
		known.hidden = source === undefined;
		known.replaceChildren(
			...(source ? [knownText(source)] : []),
			...(source?.talkId === undefined ? [] : [knownLink(source.talkId)]),
		);
		submit.textContent = source ? 'それでも取り込む' : '始める';
	};
	fillTitle(url, name, info, showKnown);
	const dialog = openSheet(
		'YouTubeから文字起こしする',
		{ isKept: () => url.value !== '' },
		element(
			'p',
			{},
			`動画と終わった配信は、音だけを${host.name}に取り込みます。配信中なら、録音と同じ画面で文字起こしします。`,
		),
		actionForm(
			async ({ url, name, language, from, manyTalks }) => {
				const input = {
					...{ url, name, language },
					fromStart: from === 'start',
					manyTalks: manyTalks === 'true',
					again: told !== '' && told === url.trim(),
				};
				const { started } = await api.openVideo(input).catch((error) => {
					if (error instanceof ApiError && error.known) showKnown(error.known);
					throw error;
				});
				dialog.close();
				// 取り込みの進み具合は一覧に、録音は録音の画面に出る
				location.hash = started === 'recording' ? '#/' : '#/talks';
			},
			element('label', {}, 'YouTubeのURL', url),
			info,
			known,
			element('label', {}, '講演名（空欄なら動画の題名）', name),
			selectField('言語', 'language', state.languages, 'auto'),
			selectField('配信中のとき', 'from', FROM, 'start'),
			checkField(
				'複数の講演が入っている',
				'manyTalks',
				'文字にした後で、講演の区切りを探します。配信中なら、終わった後に講演の画面から探せます。',
			),
			sheetActions(submit, closeButton('戻る')),
		),
		element(
			'p',
			{ className: 'hint' },
			'自分が使ってよい動画か、YouTubeの利用規約と、動画の権利を持つ人の決まりを確かめてください。',
		),
		toolUpdate(),
	);
	url.focus();
}

/**
 * URLを入れると題名を調べ、講演名に入れる。本人が書いた講演名は変えない。
 * @param {HTMLInputElement} url @param {HTMLInputElement} name @param {HTMLElement} info
 * @param {(known: import("../lib/imports.js").Known | undefined) => void} showKnown 取り込み済みなら知らせる
 */
function fillTitle(url, name, info, showKnown) {
	let filled = '';
	let asked = '';
	let timer = 0;
	url.addEventListener('input', () => {
		const text = url.value.trim();
		if (text === asked) return;
		asked = text;
		clearTimeout(timer);
		// 前のURLの題名を残さない
		if (name.value === filled) name.value = '';
		filled = '';
		info.hidden = true;
		showKnown(undefined);
		// 打っている途中では調べない
		if (text !== '' && url.validity.valid) timer = setTimeout(() => look(text), 500);
	});

	/** @param {string} text */
	async function look(text) {
		info.hidden = false;
		info.textContent = '題名を調べています';
		try {
			const found = await api.videoInfo(text);
			// 待つ間にURLが変わっていれば、捨てる
			if (text !== asked) return;
			info.textContent = infoText(found);
			if (found.state === 'finished') showKnown(found.known);
			if (name.value !== '') return;
			filled = found.title;
			name.value = filled;
		} catch (error) {
			if (text === asked) info.textContent = error instanceof Error ? error.message : String(error);
		}
	}
}

/** yt-dlpの版と、更新するボタン。YouTubeが変わると、更新するまで動かなくなることがある。 */
function toolUpdate() {
	const text = element('p', { className: 'hint', role: 'status' }, 'yt-dlpの版を調べています');
	const update = actionButton('yt-dlpを更新', async () => {
		const before = (await api.videoTool()).version;
		await api.updateVideoTool();
		text.textContent = 'yt-dlpを更新しています。数分かかることがあります。閉じても続きます';
		show(await finished(), before);
	});
	update.hidden = true;
	const node = element('div', { className: 'tool' }, text, update);

	/** @param {Awaited<ReturnType<typeof api.videoTool>>} tool @param {string} [before] */
	function show(tool, before) {
		text.textContent = toolText(tool, before);
		update.hidden = tool.version === undefined;
	}

	/** 更新が終わるまで待つ。シートを閉じたら、調べるのをやめる。 */
	async function finished() {
		let tool = await api.videoTool();
		while (tool.isUpdating && node.isConnected) {
			await new Promise((resolve) => setTimeout(resolve, 1000));
			tool = await api.videoTool();
		}
		return tool;
	}

	// 開き直したときに更新の途中なら、終わるまで待つ
	api
		.videoTool()
		.then(async (tool) => {
			if (tool.isUpdating) text.textContent = 'yt-dlpを更新しています';
			show(tool.isUpdating ? await finished() : tool);
		})
		.catch(() => {
			text.textContent = 'yt-dlpの版を調べられません';
		});
	return node;
}
