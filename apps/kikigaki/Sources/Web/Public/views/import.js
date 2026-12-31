import { api } from '../api.js';
import {
	actionButton,
	actionForm,
	closeButton,
	element,
	openSheet,
	selectField,
	sheetActions,
	showError,
	submitButton,
} from '../dom.js';
import { byName, fileSize, moved, talkName } from '../lib/imports.js';

/**
 * 取り込む1つのファイル。
 * @typedef {{file: File, state: "waiting" | "sending" | "done" | "failed", node: HTMLLIElement,
 *   name: HTMLInputElement, up: HTMLButtonElement, down: HTMLButtonElement,
 *   handle: HTMLElement, remove: HTMLButtonElement, status: HTMLElement}} Item
 */

/** 開いているシートに、ファイルを足す。 @type {((files: File[]) => void) | null} */
let addToOpen = null;

/**
 * 画面のどこに落とした音声ファイルでも受け取る。落とし損ねて、画面がそのファイルに切り替わるのも防ぐ。
 * @param {() => import("../api.js").State | undefined} current
 */
export function acceptDrops(current) {
	/** 並べ替えのドラッグは含まない。 @param {DragEvent} event */
	const hasFiles = (event) => event.dataTransfer?.types.includes('Files') === true;
	const mark = (/** @type {boolean} */ isOver) =>
		document.body.classList.toggle('dropping', isOver);
	addEventListener('dragover', (event) => {
		if (!hasFiles(event)) return;
		event.preventDefault();
		mark(true);
	});
	addEventListener('dragleave', (event) => {
		// 要素の間を移っただけなら、まだ画面の中にいる
		if (event.relatedTarget === null) mark(false);
	});
	addEventListener('drop', (event) => {
		if (!hasFiles(event) || !event.dataTransfer) return;
		event.preventDefault();
		mark(false);
		const items = [...event.dataTransfer.items].filter((item) => item.kind === 'file');
		const isFolder = items.some((item) => item.webkitGetAsEntry()?.isDirectory);
		const files = items.flatMap((item) =>
			item.webkitGetAsEntry()?.isDirectory ? [] : (item.getAsFile() ?? []),
		);
		const state = current();
		const dialog = document.querySelector('dialog[open]');
		// ほかのシートで書きかけのものを、隠さない
		if (!state || (dialog && !addToOpen)) return;
		if (!addToOpen && state.live.state !== 'stopped') {
			showError('録音中は取り込めません。停止してから、もう一度ドロップしてください');
			return;
		}
		showError('');
		if (files.length > 0) {
			if (addToOpen) addToOpen(files);
			else openImport(state, files);
		}
		if (isFolder) {
			showError(
				'フォルダは取り込めません。中のファイルを選んでドロップしてください',
				document.querySelector('dialog[open] form') ?? undefined,
			);
		}
	});
}

/**
 * ほかの機器で録った音声の取り込み。並んだ順に1つずつ送り、その順に文字起こしされる。
 * @param {import("../api.js").State} state @param {File[]} [first] 初めから並べておくファイル
 */
export function openImport(state, first = []) {
	/** @type {Item[]} */
	let items = [];
	let isSending = false;
	/** 今のファイルを送り終えたら止める。 */
	let isStopping = false;
	/** @type {Item | null} */
	let dragged = null;

	const list = element('ol', { className: 'import-files', 'aria-label': '取り込む順番' });
	const hint = element(
		'p',
		{ hidden: true },
		'上から順に文字起こしします。1つのファイルが1つの講演になります。',
	);
	// 拡張子では選ばせない。中身を見て、読めるかをMacで決める
	const input = element('input', { type: 'file', multiple: true, hidden: true });
	input.addEventListener('change', () => {
		add([...(input.files ?? [])]);
		input.value = '';
	});
	const choose = actionButton('ファイルを選ぶ', async () => input.click(), 'pill');
	const submit = submitButton('取り込む', 'main');
	const close = closeButton('戻る');
	const stop = actionButton('残りをやめる', async () => {
		isStopping = true;
		draw();
	});

	/** @param {File[]} files */
	function add(files) {
		items.push(...byName(files).map(makeItem));
		draw();
	}

	/** @param {File} file @returns {Item} */
	function makeItem(file) {
		const label = file.name;
		const name = element('input', {
			value: talkName(label),
			maxLength: 200,
			autocomplete: 'off',
			placeholder: '講演名（空欄でもよい）',
			'aria-label': `${label}の講演名`,
		});
		// 名前を決めるEnterで、取り込みを始めない
		name.addEventListener('keydown', (event) => {
			if (event.key === 'Enter') event.preventDefault();
		});
		const icon = (/** @type {string} */ text, /** @type {string} */ title) =>
			element('button', { type: 'button', className: 'icon', 'aria-label': title, title }, text);
		const up = icon('↑', `${label}を1つ上へ`);
		const down = icon('↓', `${label}を1つ下へ`);
		const remove = icon('×', `${label}を外す`);
		const handle = element(
			'span',
			{ className: 'handle', draggable: true, title: 'ドラッグで並べ替え', 'aria-hidden': 'true' },
			'⠿',
		);
		const status = element('span', { className: 'hint', role: 'status' });
		const node = element(
			'li',
			{},
			handle,
			element('div', { className: 'import-name' }, name, status),
			up,
			down,
			remove,
		);
		/** @type {Item} */
		const item = { file, state: 'waiting', node, name, up, down, handle, remove, status };
		up.addEventListener('click', () => step(item, -1));
		down.addEventListener('click', () => step(item, 1));
		remove.addEventListener('click', () => {
			items = items.filter((other) => other !== item);
			draw();
			choose.focus();
		});
		handle.addEventListener('dragstart', (event) => {
			dragged = item;
			event.dataTransfer?.setData('text/plain', '');
			event.dataTransfer?.setDragImage(node, 12, 12);
			node.classList.add('dragged');
		});
		handle.addEventListener('dragend', () => {
			dragged = null;
			node.classList.remove('dragged');
		});
		node.addEventListener('dragover', (event) => {
			if (!dragged) return;
			event.preventDefault();
			if (dragged === item || !isMovable(item) || !isMovable(dragged)) return;
			const from = items.indexOf(dragged);
			const to = items.indexOf(item);
			// 高さの違う行の間で、行き来を繰り返さないようにする
			const { top, height } = node.getBoundingClientRect();
			const isPast = event.clientY > top + height / 2;
			if (from < to ? isPast : !isPast) {
				items = moved(items, from, to);
				draw();
			}
		});
		node.addEventListener('drop', (event) => {
			if (dragged) event.preventDefault();
		});
		return item;
	}

	/** まだ送っていないものだけを動かせる。 @param {Item | undefined} item */
	const isMovable = (item) => item?.state === 'waiting' || item?.state === 'failed';

	/** @param {Item} item @param {-1 | 1} by */
	function step(item, by) {
		const index = items.indexOf(item);
		items = moved(items, index, index + by);
		draw();
		// 続けて押せるようにする。端に着いたら、反対向きのボタンに移す
		const [same, other] = by < 0 ? [item.up, item.down] : [item.down, item.up];
		(same.disabled ? other : same).focus();
	}

	function draw() {
		items.forEach((item, index) => {
			const canMove = isMovable(item);
			item.up.disabled = !canMove || !isMovable(items[index - 1]);
			item.down.disabled = !canMove || !isMovable(items[index + 1]);
			item.remove.disabled = !canMove;
			item.name.disabled = !canMove;
			item.handle.draggable = canMove;
			item.node.dataset.state = item.state;
			if (item.state !== 'failed') {
				const size = `${item.file.name} ・ ${fileSize(item.file.size)}`;
				item.status.textContent =
					item.state === 'sending'
						? '取り込んでいます'
						: item.state === 'done'
							? '取り込みました'
							: size;
			}
			// 動いていない行を入れ直すと、フォーカスやドラッグが途切れる
			if (list.children[index] !== item.node) {
				list.insertBefore(item.node, list.children[index] ?? null);
			}
		});
		while (list.children.length > items.length) list.lastElementChild?.remove();
		const waiting = items.filter(({ state }) => state === 'waiting').length;
		const rest = items.filter(isMovable).length;
		hint.hidden = items.length === 0;
		submit.disabled = isSending || rest === 0;
		submit.textContent = isSending
			? `取り込んでいます（残り${waiting + 1}件）。この画面を開いたままにしてください`
			: rest > 0
				? `${rest}件を取り込む`
				: '取り込む';
		close.hidden = isSending;
		stop.hidden = !isSending || waiting === 0;
		stop.disabled = isStopping;
	}

	/** @param {string} language */
	async function send(language) {
		isSending = true;
		isStopping = false;
		for (const item of items) if (item.state === 'failed') item.state = 'waiting';
		try {
			while (!isStopping) {
				// 送っている間に足したり並べ替えたりしたものも、今の順で送る
				const item = items.find(({ state }) => state === 'waiting');
				if (!item) break;
				item.state = 'sending';
				draw();
				try {
					await api.importAudio(item.file, { name: item.name.value.trim(), language });
					item.state = 'done';
				} catch (error) {
					item.state = 'failed';
					item.status.textContent = error instanceof Error ? error.message : '取り込めませんでした';
				}
			}
		} finally {
			isSending = false;
		}
		const failed = items.filter(({ state }) => state === 'failed').length;
		if (failed > 0) throw new Error(`${failed}件を取り込めませんでした`);
		if (items.some(isMovable)) return;
		dialog.close();
		if (!location.hash.startsWith('#/talks')) location.hash = '#/talks';
	}

	const warn = (/** @type {BeforeUnloadEvent} */ event) => {
		if (isSending) event.preventDefault();
	};
	const dialog = openSheet(
		'音声ファイルを取り込む',
		{
			className: 'import',
			isKept: () => items.length > 0,
			onClose: () => {
				addToOpen = null;
				removeEventListener('beforeunload', warn);
			},
		},
		element(
			'p',
			{},
			'録音した講演と同じように、文字起こし、翻訳、ノート作成をします。開始時刻は、ファイルの更新日時から求めます。',
		),
		actionForm(
			async ({ language }) => {
				try {
					await send(language);
				} finally {
					// ボタンを戻す処理より後に、残りの数に合わせる
					setTimeout(draw);
				}
			},
			element(
				'div',
				{ className: 'drop' },
				element('span', { className: 'wide-only' }, 'ここに音声ファイルをドロップ'),
				choose,
				input,
			),
			hint,
			list,
			selectField('言語（すべてに使う）', 'language', state.languages, 'auto'),
			sheetActions(submit, close, stop),
		),
	);
	// 送っている間に、Escで閉じさせない
	dialog.addEventListener('cancel', (event) => {
		if (isSending) event.preventDefault();
	});
	addEventListener('beforeunload', warn);
	addToOpen = add;
	add(first);
}

/**
 * 終わった講演を、音声から文字起こしし直す。
 * @param {import("../api.js").Talk} talk @param {import("../api.js").State} state
 */
export function openReprocess(talk, state) {
	const dialog = openSheet(
		'文字起こしし直す',
		{},
		element(
			'p',
			{},
			'同じ音声から、新しい講演を作ります。この講演の原文、直した文、訳、ノートはそのまま残ります。直した文は、新しい講演には入りません。',
		),
		actionForm(
			async ({ language }) => {
				const created = await api.reprocess(talk.id, language);
				dialog.close();
				location.hash = `#/talks/${created.id}`;
			},
			selectField('言語', 'language', state.languages, talk.language),
			sheetActions(submitButton('文字起こしし直す', 'main'), closeButton('戻る')),
		),
	);
}
