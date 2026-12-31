import { api } from '../api.js';
import { actionButton, confirmSheet, element, run, showError, wide } from '../dom.js';
import { takenAt } from '../lib/exif.js';
import { audioFileName, dateTime, duration } from '../lib/format.js';
import { noteMessage } from '../lib/talks.js';
import { LinesView } from '../lines-view.js';
import { noteView } from '../note-view.js';
import { openEdit } from './edit.js';
import { openReprocess } from './import.js';
import { questionsView } from './questions.js';

const TABS = [
	{ id: 'note', label: 'ノート' },
	{ id: 'translation', label: '日本語訳' },
	{ id: 'original', label: '原文' },
	{ id: 'question', label: '質問' },
];

/** 1つの講演。 @param {import("../api.js").State} state @param {number} id @returns {import("../main.js").View} */
export function talkView(state, id) {
	const audioURL = `/api/talks/${id}/audio`;
	const title = element('h1');
	const facts = element('p', { className: 'hint' });
	const note = element('section', { className: 'talk-note', 'aria-label': '講演ノート' });
	const questions = questionsView(id);
	const player = element('audio', { controls: true, preload: 'none', hidden: true });
	const actions = element('div', { className: 'talk-actions' });
	const transcript = element('div');

	/** @type {import("../api.js").TalkDetail | null} */
	let detail = null;
	/** @type {LinesView | null} */
	let view = null;
	let isSplitting = false;
	let isClosed = false;

	// 狭い画面では、4つのうち1つだけを出す
	const tabs = TABS.map((tab) => {
		const button = element('button', { type: 'button' }, tab.label);
		button.addEventListener('click', () => pick(tab.id));
		return button;
	});
	const node = element('div', { className: 'talk' });
	/** @param {string} tab */
	function pick(tab) {
		node.dataset.tab = tab;
		tabs.forEach((button, index) => {
			button.setAttribute('aria-pressed', String(TABS[index].id === tab));
		});
	}

	/** @param {import("../api.js").Segment} segment */
	function splitButton(segment) {
		if (!isSplitting) return null;
		return actionButton('ここから後ろを新しい講演にする', async () =>
			confirmSheet(
				'ここで講演を2つに分けますか',
				'両方のノートを作り直します。音声と原文は変わりません。',
				{ yes: '2つに分ける', no: '戻る' },
				async () => {
					const created = await api.split(id, segment.id);
					location.hash = `#/talks/${created.id}`;
				},
			),
		);
	}

	function showLines() {
		if (!detail) return;
		const { talk } = detail;
		view = new LinesView(talk.language, {
			extra: splitButton,
			edit: openEdit,
			// 音声はMacの外に出さないので、Macのブラウザでだけ再生できる
			play: state.isLocal && talk.seconds !== undefined ? play : undefined,
			deletePhoto,
		});
		view.add(detail.segments, talk);
		transcript.replaceChildren(
			detail.segments.length + talk.photos.length > 0
				? view.node
				: element('p', { className: 'empty' }, '文字にした文はまだありません'),
		);
	}

	/** @param {number} position 録音の中の位置(秒) */
	function play(position) {
		if (!detail) return;
		if (!player.src) player.src = audioURL;
		player.hidden = false;
		player.currentTime = Math.max(0, position - detail.talk.start);
		player.play().catch((error) => {
			// 続けて別の時刻を押したときの中断は、失敗ではない
			if (!isClosed && error.name !== 'AbortError') showError('音声を再生できません');
		});
	}

	/** @param {import("../api.js").Photo} photo */
	function deletePhoto(photo) {
		confirmSheet(
			'写真を消しますか',
			'Kikigakiに保存した写真を消します。元の写真は、撮った端末に残ります。',
			{ yes: '消す', no: '残す', className: 'bad' },
			async () => {
				await api.deletePhoto(photo.id);
				await load();
			},
		);
	}

	const photoInput = element('input', {
		type: 'file',
		accept: 'image/jpeg,image/png,image/webp',
		multiple: true,
		hidden: true,
	});
	photoInput.addEventListener('change', () => {
		const files = [...(photoInput.files ?? [])];
		photoInput.value = '';
		run(photo, async () => {
			try {
				for (const [index, file] of files.entries()) {
					photo.textContent = `${files.length}枚中${index + 1}枚目を追加中`;
					const date = takenAt(await file.slice(0, 262_144).arrayBuffer());
					await api.addPhoto(id, file, date ?? new Date(file.lastModified));
				}
			} finally {
				photo.textContent = 'スライド写真を追加';
				await load();
			}
		});
	});
	const photo = actionButton('スライド写真を追加', async () => photoInput.click());

	/** 今読んでいる文章。広い画面では、訳と原文も入ったノート全体。 */
	function shownText() {
		const tab = node.dataset.tab;
		if (!wide.matches && tab === 'translation') return view?.text('translation') ?? '';
		if (!wide.matches && tab === 'original') return view?.text('text') ?? '';
		return detail?.note ?? view?.text('text') ?? '';
	}

	const copy = actionButton('文章をコピー', async () => {
		const text = shownText();
		if (text === '') throw new Error('コピーする文章がまだありません');
		try {
			await navigator.clipboard.writeText(text);
		} catch {
			throw new Error('コピーできませんでした。文章を選んでコピーしてください');
		}
		flash(copy, 'コピーしました', '文章をコピー');
	});
	const remake = actionButton('ノートを作り直す', async () => {
		await api.retry(id, true);
		flash(remake, '順番待ちに入れました', 'ノートを作り直す');
	});
	const retry = actionButton('失敗した分をやり直す', async () => {
		await api.retry(id, false);
		flash(retry, '順番待ちに入れました', '失敗した分をやり直す');
	});
	const split = actionButton('講演を分ける', async () => {
		isSplitting = !isSplitting;
		split.textContent = isSplitting ? '分けるのをやめる' : '講演を分ける';
		if (isSplitting) pick('original');
		showLines();
	});
	const reprocess = actionButton('文字起こしし直す', async () => {
		if (detail) openReprocess(detail.talk, state);
	});
	// 長い録音でもメモリに載せないよう、ブラウザのダウンロードに任せる
	const saveAudio = actionButton('音声を保存（WAV）', async () => {
		if (!detail) return;
		const { startedAt, displayName } = detail.talk;
		element('a', { href: audioURL, download: audioFileName(startedAt, displayName) }).click();
	});
	actions.append(copy, photo, remake, retry, split, reprocess, saveAudio, photoInput);

	/** @type {Map<HTMLButtonElement, number>} */
	const timers = new Map();
	/** 結果をしばらくボタンに出す。 @param {HTMLButtonElement} button @param {string} done @param {string} label */
	function flash(button, done, label) {
		button.textContent = done;
		clearTimeout(timers.get(button));
		timers.set(
			button,
			setTimeout(() => {
				button.textContent = label;
			}, 3000),
		);
	}

	function showTalk() {
		if (!detail) return;
		const { talk, segments } = detail;
		title.textContent = talk.displayName;
		facts.textContent = [dateTime(talk.startedAt), duration(talk.seconds), talk.languageLabel].join(
			' ・ ',
		);
		const isEnded = talk.seconds !== undefined;
		remake.hidden = !isEnded;
		reprocess.hidden = !isEnded;
		// 音声はMacの外に出さないので、Macのブラウザでだけ保存できる
		saveAudio.hidden = !isEnded || !state.isLocal;
		split.hidden = !isEnded || segments.length < 2;
		retry.hidden =
			!questions.hasFailed &&
			talk.noteStatus !== 'failed' &&
			!segments.some(
				(segment) => segment.status === 'failed' || segment.translationStatus === 'failed',
			);
	}

	function showNote() {
		if (!detail) return;
		const isDone = detail.talk.noteStatus === 'done';
		note.replaceChildren(
			...(detail.talk.isNoteOutdated
				? [
						element(
							'p',
							{ className: 'outdated' },
							'直した文は、まだこのノートに入っていません。直し終わったら「ノートを作り直す」を押してください。',
						),
					]
				: []),
			...(detail.note && isDone
				? []
				: [element('p', { className: 'muted' }, noteMessage(detail.talk))]),
			...(detail.note
				? [
						...(isDone ? [] : [element('p', { className: 'muted' }, '前に作ったノート:')]),
						noteView(detail.note),
					]
				: []),
		);
	}

	async function load() {
		const latest = await api.talk(id);
		if (isClosed) return;
		detail = latest;
		showTalk();
		showNote();
		showLines();
	}

	const reload = () =>
		load().catch((error) => {
			if (!isClosed) showError(error.message);
		});

	node.append(
		element('p', { className: 'page-head' }, '講演'),
		element(
			'div',
			{ className: 'talk-scroll' },
			element(
				'header',
				{ className: 'talk-head' },
				element('div', {}, element('a', { href: '#/talks' }, '講演の一覧へ戻る'), title, facts),
				actions,
			),
			element('div', { className: 'tabs' }, ...tabs),
			element(
				'div',
				{ className: 'talk-body' },
				element('aside', { className: 'talk-aside' }, note, questions.node),
				element(
					'section',
					{ className: 'talk-lines', 'aria-label': '原文と日本語訳' },
					element(
						'div',
						{ className: 'heads', 'aria-hidden': 'true' },
						element('span', {}, '時刻'),
						element('span', {}, '原文'),
						element('span', {}, '日本語訳'),
					),
					transcript,
				),
			),
		),
	);
	node.append(player);
	pick('note');
	reload();
	questions.reload().then(showTalk);

	return {
		node,
		updates: (updates) => {
			if (updates.questionTalks.includes(id)) questions.reload().then(showTalk);
			if (!detail) return;
			const talk = updates.talks.find((item) => item.id === id);
			const added = updates.segments.filter((segment) => segment.talkId === id);
			// ノートができたときと、初めの文が届いたときは、全体を読み直す
			const isNoteReady = talk?.noteStatus === 'done' && detail.talk.noteStatus !== 'done';
			const photos = (/** @type {import("../api.js").Talk} */ item) =>
				item.photos.map((photo) => photo.id).join();
			const hasNewPhotos = talk !== undefined && photos(talk) !== photos(detail.talk);
			if (isNoteReady || hasNewPhotos || (detail.segments.length === 0 && added.length > 0)) {
				reload();
				return;
			}
			if (added.length > 0) {
				const byId = new Map([...detail.segments, ...added].map((item) => [item.id, item]));
				detail.segments = [...byId.values()].sort((a, b) => a.position - b.position);
			}
			if (talk) {
				detail.talk = talk;
				showNote();
			}
			showTalk();
			view?.add(added, talk);
		},
		close: () => {
			isClosed = true;
			questions.close();
			player.pause();
			for (const timer of timers.values()) clearTimeout(timer);
		},
	};
}
