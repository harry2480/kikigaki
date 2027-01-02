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
	showError,
	submitButton,
	textField,
} from '../dom.js';
import { fileKey } from '../lib/fingerprint.js';
import { byName, fileSize, knownText, moved, talkName } from '../lib/imports.js';
import { preparationBar } from '../progress-view.js';

/**
 * 取り込む1つのファイル。`known` は取り込み済みで、選ばれるまで送らない。`looked` は調べ終わり。
 * @typedef {{file: File, state: "waiting" | "sending" | "done" | "failed" | "known", node: HTMLLIElement,
 *   name: HTMLInputElement, up: HTMLButtonElement, down: HTMLButtonElement,
 *   handle: HTMLElement, remove: HTMLButtonElement, status: HTMLElement,
 *   key: Promise<string | undefined>, looked: Promise<void>, isAgain: boolean}} Item
 */

/** すべてのファイルに使う指定。 @typedef {{language: string, manyTalks: boolean}} Input */

/** 開いているシートに、ファイルを足す。 @type {((files: File[]) => void) | null} */
let addToOpen = null;

/** 開いているシートに、音声の準備の進み具合を出す。 @type {((preparation: import("../api.js").Preparation) => void) | null} */
let showInSheet = null;

/** 届いた進み具合を、待っているシートに渡す。 @param {import("../api.js").Preparation | undefined} preparation */
export function onPreparation(preparation) {
	if (preparation) showInSheet?.(preparation);
}

/** 音声の準備を待っているシートがあるか。 */
export const isPreparingInSheet = () => showInSheet !== null;

/** シートの中の棒。待っている間だけ出す。 */
function sheetBar() {
	const bar = preparationBar();
	bar.node.hidden = true;
	return {
		node: bar.node,
		/** @param {number} percent 送った割合 */
		sent: (percent) => {
			if (percent < 100) bar.show('sending', percent);
			else bar.show('converting');
		},
		/** @template T @param {"sending" | "cutting"} first @param {() => Promise<T>} action */
		async during(first, action) {
			bar.show(first, 0);
			bar.node.hidden = false;
			showInSheet = ({ step, percent }) => bar.show(step, percent);
			try {
				return await action();
			} finally {
				showInSheet = null;
				bar.node.hidden = true;
			}
		},
	};
}

/**
 * 画面のどこに落とした音声や動画でも受け取る。落とし損ねて、画面がそのファイルに切り替わるのも防ぐ。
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
 * ほかの機器で録った音声の取り込み。ファイルごとに別の講演にするか、つなげて1つの講演にする。
 * 並んだ順に送り、その順に文字起こしされる。
 * @param {import("../api.js").State} state @param {File[]} [first] 初めから並べておくファイル
 */
export function openImport(state, first = []) {
	/** @type {Item[]} */
	let items = [];
	let isSending = false;
	/** 今のファイルを送り終えたら止める。 */
	let isStopping = false;
	/** つなげて送っている間。 */
	let isJoining = false;
	/** @type {Item | null} */
	let dragged = null;

	const list = element('ol', { className: 'import-files', 'aria-label': '取り込む順番' });
	const hint = element('p', { hidden: true });
	const separate = element('input', { type: 'radio', name: 'grouping', checked: true });
	const joined = element('input', { type: 'radio', name: 'grouping' });
	const grouping = element(
		'div',
		{ className: 'choices', role: 'radiogroup', 'aria-label': '講演の分け方', hidden: true },
		element('label', { className: 'choice' }, separate, 'ファイルごとに別の講演にする'),
		element('label', { className: 'choice' }, joined, 'つなげて1つの講演にする'),
	);
	grouping.addEventListener('change', () => draw());
	const joinedField = textField('講演名（空欄でもよい）', 'joinedName');
	const joinedName = /** @type {HTMLInputElement} */ (joinedField.querySelector('input'));
	/** 自分で直した講演名は、並べ替えても変えない。 */
	let isNamed = false;
	joinedName.addEventListener('input', () => {
		isNamed = true;
	});
	joinedName.addEventListener('keydown', keepOpen);
	// 拡張子では選ばせない。中身を見て、読めるかをMacで決める
	const input = element('input', { type: 'file', multiple: true, hidden: true });
	input.addEventListener('change', () => {
		add([...(input.files ?? [])]);
		input.value = '';
	});
	const bar = sheetBar();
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
		name.addEventListener('keydown', keepOpen);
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
		const item = {
			...{ file, state: 'waiting', node, name, up, down, handle, remove, status },
			...{ key: fileKey(file), looked: Promise.resolve(), isAgain: false },
		};
		item.looked = look(item);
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

	/** 取り込み済みなら、送る前に知らせる。調べられなくても、送った後に分かる。 @param {Item} item */
	async function look(item) {
		try {
			const key = await item.key;
			if (key === undefined) return;
			const { known } = await api.knownFile(key);
			if (known && item.state === 'waiting' && !item.isAgain) showKnown(item, known);
		} catch {}
	}

	/** @param {Item} item @param {import("../lib/imports.js").Known} known */
	function showKnown(item, known) {
		item.state = 'known';
		const again = element('button', { type: 'button', className: 'plain' }, 'それでも取り込む');
		again.setAttribute('aria-label', `${item.file.name}を、それでも取り込む`);
		again.addEventListener('click', () => {
			item.isAgain = true;
			item.state = 'waiting';
			draw();
			item.name.focus();
		});
		item.status.replaceChildren(
			knownText(known),
			element(
				'span',
				{ className: 'known-actions' },
				known.talkId === undefined ? null : knownLink(known.talkId),
				again,
			),
		);
		draw();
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

	/** つなげるのは、2つ以上あるときだけ。 */
	const isJoined = () => isJoining || (joined.checked && items.filter(isMovable).length > 1);

	function draw() {
		const isOne = isJoined();
		items.forEach((item, index) => {
			const canMove = isMovable(item);
			item.up.disabled = !canMove || !isMovable(items[index - 1]);
			item.down.disabled = !canMove || !isMovable(items[index + 1]);
			item.remove.disabled = !canMove && item.state !== 'known';
			item.name.disabled = !canMove;
			item.name.hidden = isOne;
			item.handle.draggable = canMove;
			item.node.dataset.state = item.state;
			if (item.state !== 'failed' && item.state !== 'known') {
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
		hint.textContent = isOne
			? '上から順につなげて、1つの講演として文字起こしします。'
			: '上から順に文字起こしします。1つのファイルが1つの講演になります。';
		grouping.hidden = !isJoining && rest < 2;
		separate.disabled = isSending;
		joined.disabled = isSending;
		joinedField.hidden = !isOne;
		joinedName.disabled = isSending;
		const top = items.find(isMovable);
		if (!isNamed && top) joinedName.value = talkName(top.file.name);
		submit.disabled = isSending || rest === 0;
		submit.textContent = isJoining
			? '取り込んでいます。この画面を開いたままにしてください'
			: isSending
				? `取り込んでいます（残り${waiting + 1}件）。この画面を開いたままにしてください`
				: rest > 0
					? `${rest}件を${isOne ? 'つなげて' : ''}取り込む`
					: '取り込む';
		close.hidden = isSending;
		stop.hidden = !isSending || isJoining || waiting === 0;
		stop.disabled = isStopping;
	}

	/** 全部を1回で送る。1つでも読めなければ、何も加わらない。 @param {Input} input */
	async function sendJoined(input) {
		const before = items.filter(isMovable);
		await Promise.all(before.map(({ looked }) => looked));
		const group = items.filter(isMovable);
		if (group.length < before.length) {
			throw new Error(
				'取り込み済みのファイルがあります。外すか、「それでも取り込む」を押してください',
			);
		}
		isSending = true;
		isJoining = true;
		for (const item of group) item.state = 'sending';
		draw();
		const keys = await Promise.all(group.map(({ key }) => key));
		try {
			await bar.during('sending', () =>
				api.importAudio(
					group.map(({ file }) => file),
					{
						name: joinedName.value.trim(),
						...input,
						again: group.some(({ isAgain }) => isAgain),
					},
					keys,
					bar.sent,
				),
			);
			for (const item of group) item.state = 'done';
		} catch (error) {
			for (const item of group) {
				item.state = 'waiting';
				if (error instanceof ApiError && error.known) showKnown(item, error.known);
			}
			throw error;
		} finally {
			isSending = false;
			isJoining = false;
		}
		finish();
	}

	/** 残りが無ければ閉じ、講演の一覧を出す。 */
	function finish() {
		if (items.some((item) => isMovable(item) || item.state === 'known')) return;
		dialog.close();
		if (!location.hash.startsWith('#/talks')) location.hash = '#/talks';
	}

	/** @param {Input} input */
	async function send(input) {
		isSending = true;
		isStopping = false;
		for (const item of items) if (item.state === 'failed') item.state = 'waiting';
		try {
			while (!isStopping) {
				// 送っている間に足したり並べ替えたりしたものも、今の順で送る
				const item = items.find(({ state }) => state === 'waiting');
				if (!item) break;
				await item.looked;
				// 待つ間に、取り込み済みと分かるか、外されることがある
				if (item.state !== 'waiting' || !items.includes(item)) continue;
				item.state = 'sending';
				draw();
				const key = await item.key;
				try {
					await bar.during('sending', () =>
						api.importAudio(
							[item.file],
							{ name: item.name.value.trim(), ...input, again: item.isAgain },
							[key],
							bar.sent,
						),
					);
					item.state = 'done';
				} catch (error) {
					if (error instanceof ApiError && error.known) {
						showKnown(item, error.known);
						continue;
					}
					item.state = 'failed';
					item.status.textContent = error instanceof Error ? error.message : '取り込めませんでした';
				}
			}
		} finally {
			isSending = false;
		}
		const failed = items.filter(({ state }) => state === 'failed').length;
		if (failed > 0) throw new Error(`${failed}件を取り込めませんでした`);
		finish();
	}

	const warn = (/** @type {BeforeUnloadEvent} */ event) => {
		if (isSending) event.preventDefault();
	};
	const dialog = openSheet(
		'音声や動画を取り込む',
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
			'録音した講演と同じように、文字起こし、翻訳、ノート作成をします。開始時刻は、ファイルの更新日時から求めます。動画は、音だけを取り出して残します。',
		),
		actionForm(
			async ({ language, manyTalks }) => {
				const input = { language, manyTalks: manyTalks === 'true' };
				try {
					await (isJoined() ? sendJoined(input) : send(input));
				} finally {
					// ボタンを戻す処理より後に、残りの数に合わせる
					setTimeout(draw);
				}
			},
			element(
				'div',
				{ className: 'drop' },
				element('span', { className: 'wide-only' }, 'ここに音声や動画をドロップ'),
				choose,
				input,
			),
			grouping,
			hint,
			joinedField,
			list,
			selectField('言語（すべてに使う）', 'language', state.languages, 'auto'),
			checkField(
				'複数の講演が入っている',
				'manyTalks',
				'文字にした後で、講演の区切りを探します。分け方を確かめてから、講演ごとにノートを作ります。',
			),
			bar.node,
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

/** 前の講演を、選びかけのものを残したまま、別のタブで開く。 @param {number} talkId */
export function knownLink(talkId) {
	return element(
		'a',
		{ href: `#/talks/${talkId}`, target: '_blank', rel: 'noopener' },
		'その講演を開く',
	);
}

/** 名前を決めるEnterで、取り込みを始めない。 @param {KeyboardEvent} event */
function keepOpen(event) {
	if (event.key === 'Enter') event.preventDefault();
}

/**
 * 終わった講演を、音声から文字起こしし直す。
 * @param {import("../api.js").Talk} talk @param {import("../api.js").State} state
 */
export function openReprocess(talk, state) {
	const bar = sheetBar();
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
				const created = await bar.during('cutting', () => api.reprocess(talk.id, language));
				dialog.close();
				location.hash = `#/talks/${created.id}`;
			},
			selectField('言語', 'language', state.languages, talk.language),
			bar.node,
			sheetActions(submitButton('文字起こしし直す', 'main'), closeButton('戻る')),
		),
	);
}
