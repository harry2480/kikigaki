import { api } from '../api.js';
import { actionButton, confirmSheet, copyText, element, showError } from '../dom.js';
import { setIcon } from '../icons.js';
import { questionAbout } from '../lib/chat.js';
import { audioFileName, dateTime, duration, time } from '../lib/format.js';
import { isMostlyForeign } from '../lib/japanese.js';
import { isNone, items, leftDoubts, sections, starterQuestions } from '../lib/note.js';
import { dividedWork, talkWorks, workText } from '../lib/progress.js';
import { speakerMessage } from '../lib/speakers.js';
import { previousPart } from '../lib/split.js';
import { noteMessage } from '../lib/talks.js';
import { LinesView } from '../lines-view.js';
import { DOUBTS, noteView } from '../note-view.js';
import { loadFailed, loading, progressBar } from '../progress-view.js';
import { SelectionBar } from '../selection-bar.js';
import { Toast } from '../toast.js';
import { confirmDelete } from './delete.js';
import { divisionBar, openDivision, seriesBar } from './division.js';
import { openFixes } from './fixes.js';
import { openReprocess } from './import.js';
import { questionsView } from './questions.js';
import { openRename } from './rename.js';
import { openReplace } from './replace.js';
import { Review } from './review.js';
import { openReassign, openSpeaker } from './speaker.js';
import { openBoundary, openSplit } from './split.js';
import { timelineView } from './timeline.js';

/** @type {{id: import("../lib/cite.js").Tab, label: string}[]} */
const TABS = [
	{ id: 'note', label: 'ノート' },
	{ id: 'translation', label: '日本語訳' },
	{ id: 'original', label: '原文' },
	{ id: 'question', label: '質問' },
];

/**
 * 1つの講演。
 * @param {import("../api.js").State} state @param {number} id
 * @param {(ids: number[]) => void} onDeleted
 * @param {(tab: import("../lib/cite.js").Tab, isReplacing?: boolean) => void} onTab タブを替えたときに呼ぶ
 * @returns {import("../main.js").View}
 */
export function talkView(state, id, onDeleted, onTab) {
	const audioURL = `/api/talks/${id}/audio`;
	const title = element('h1');
	const video = setIcon(
		element('a', {
			className: 'video-link',
			target: '_blank',
			rel: 'noopener noreferrer',
			hidden: true,
		}),
		'video',
		'YouTubeで元の動画を開く',
	);
	const facts = element('p', { className: 'hint' });
	const note = element('section', { className: 'talk-note', 'aria-label': '講演ノート' });
	/** 初めの読み込みが終わるまで、中身の代わりに出す。 */
	const waiting = element('div', {}, loading('講演を読み込んでいます'));
	const works = element('ul', {
		className: 'works',
		'aria-label': 'この講演の処理の進み具合',
		hidden: true,
	});
	/** 処理の名前ごとの棒。 @type {Map<string, ReturnType<typeof progressBar>>} */
	const bars = new Map();
	const questions = questionsView(id, jump);
	/** 根拠の発言へ移る前に見ていた所。 @type {{tab: import("../lib/cite.js").Tab, top: number} | null} */
	let origin = null;
	/** 文を読み込んだ後に移る発言。 @type {import("../lib/cite.js").Citation | null} */
	let waitingJump = null;
	const goBack = element(
		'button',
		{ type: 'button', className: 'pill go-back', hidden: true },
		'質問に戻る',
	);
	goBack.addEventListener('click', () => {
		leaveEvidence();
		onTab('question');
	});
	const player = element('audio', { controls: true, preload: 'none', hidden: true });
	if (!state.isLocal) {
		player.setAttribute('controlslist', 'nodownload');
		// 狭い画面を空ける
		player.addEventListener('ended', () => {
			player.hidden = true;
		});
	}
	const actions = element('div', { className: 'talk-actions' });
	const transcript = element('div');
	/** ノートの「聞き取りが怪しい所」。直すたびに中身を入れ替える。 */
	const doubts = element('div');
	const toast = new Toast();
	const review = new Review(id, toast, {
		play: listen,
		showOriginal: () => go('original'),
		replace,
		showFixes: () =>
			openFixes(id, {
				segments: () => view?.segments() ?? [],
				reload: load,
				show: (segmentId) => {
					go('original');
					view?.cite(segmentId);
				},
				toast,
			}),
		changed: showDoubts,
	});
	const selection = new SelectionBar((range) => view?.locate(range) ?? null, {
		play: listen,
		replace: (phrase) => replace(phrase),
		question: (range) => {
			const at = view?.locate(range)?.segment.at;
			return questionAbout(readText(range), at && time(at));
		},
		ask: (text) => {
			go('question');
			questions.ask(text).catch((error) => {
				if (!isClosed) showError(error.message);
			});
		},
		split: splitAt,
		canSplit,
		reassign: (segment) => reassign(segment, false),
		canReassign,
	});
	const series = seriesBar();
	const division = divisionBar({
		open: () => {
			if (!detail) return;
			openDivision(
				{ ...detail, segments: view?.segments() ?? detail.segments },
				{
					play: state.isLocal ? play : undefined,
					player,
					done: async (count) => {
						toast.show(`${count}つの講演に分けました`);
						await load();
					},
				},
			);
		},
		reload: () => load(),
		undo: () =>
			confirmSheet(
				'分ける前に戻しますか',
				'分けた講演をすべて消します。分けた後に直した文、質問、話者の名前も消えます。ノートのファイルはゴミ箱に入ります。分ける前の録音は変わりません。',
				{ yes: '分ける前に戻す', no: '戻る', className: 'bad' },
				async () => {
					await api.undoDivision(id);
					await load();
				},
			),
	});
	const timeline = timelineView((segmentId) => {
		go('original');
		view?.cite(segmentId);
	});
	const speakerState = element('p', { className: 'hint', role: 'status', hidden: true });

	/** @type {import("../api.js").TalkDetail | null} */
	let detail = null;
	/** @type {LinesView | null} */
	let view = null;
	/** 文を直していたために、まだ作り直していない。 */
	let isStale = false;
	let isSplitting = false;
	let isClosed = false;

	// 1つだけを出す
	const tabs = TABS.map((tab) => {
		const button = element('button', { type: 'button' }, tab.label);
		button.addEventListener('click', () => go(tab.id));
		return button;
	});
	const node = element('div', { className: 'talk unread' });
	/** タブを替え、URLも合わせる。 @param {import("../lib/cite.js").Tab} tab */
	function go(tab) {
		// 返事を待つ間に別の画面へ移っていたら、URLを変えない
		if (isClosed) return;
		pick(tab);
		onTab(tab);
	}

	/** @param {import("../lib/cite.js").Tab} tab */
	function pick(tab) {
		node.dataset.tab = tab;
		if (tab === 'question') origin = null;
		goBack.hidden = origin === null;
		tabs.forEach((button, index) => {
			button.setAttribute('aria-pressed', String(TABS[index].id === tab));
		});
		if (tab === 'question') questions.opened();
	}

	/** 選んだ所のうち、ノート、原文、訳の文章だけ。時刻、話者の名前、案内の文は除く。 @param {Range} range */
	function readText(range) {
		const texts = [];
		for (const block of node.querySelectorAll(
			'.talk-note .note :is(p, li, h3, h4), .lines :is(.original, .translation):not(.state)',
		)) {
			const isShown = /** @type {HTMLElement} */ (block).offsetParent !== null;
			if (!isShown || !range.intersectsNode(block)) continue;
			const part = document.createRange();
			part.selectNodeContents(block);
			if (range.compareBoundaryPoints(Range.START_TO_START, part) > 0) {
				part.setStart(range.startContainer, range.startOffset);
			}
			if (range.compareBoundaryPoints(Range.END_TO_END, part) < 0) {
				part.setEnd(range.endContainer, range.endOffset);
			}
			texts.push(part.toString());
		}
		return texts.join(' ');
	}

	const scroller = () => /** @type {HTMLElement} */ (node.querySelector('.talk-scroll'));

	/** 根拠の発言を、原文の中で見せる。 @param {import("../lib/cite.js").Citation} citation */
	function jump(citation) {
		if (!detail || !view) {
			waitingJump = citation;
			return;
		}
		const spoken = view.segments().filter(({ text }) => text);
		const target =
			citation.id === undefined
				? spoken.find(({ at }) => time(at) === citation.time)
				: spoken.find((segment) => segment.id === citation.id);
		if (!target) {
			toast.show('この発言は見つかりません。消したか、分けた講演に移っています');
			return;
		}
		if (node.dataset.tab === 'question') origin = { tab: 'question', top: scroller().scrollTop };
		pick('original');
		// 番号のある発言は、発言のURLのままにする
		if (citation.id === undefined) onTab('original');
		view.cite(target.id);
	}

	/** 根拠を見る前の所に戻る。 */
	function leaveEvidence() {
		if (!origin) return;
		const { tab, top } = origin;
		origin = null;
		pick(tab);
		scroller().scrollTop = top;
	}

	/** 日本語の講演では訳のタブを出さず、文字起こしを1つにまとめる。 */
	function showTabs() {
		const isForeign = isMostlyForeign(detail?.segments ?? []);
		node.classList.toggle('foreign', isForeign);
		TABS.forEach(({ id: tab, label }, index) => {
			if (tab === 'translation') tabs[index].hidden = !isForeign;
			if (tab === 'original') tabs[index].textContent = isForeign ? label : '文字起こし';
		});
		if (detail && !isForeign && node.dataset.tab === 'translation') {
			pick('original');
			onTab('original', true);
		}
	}

	/** @param {import("../api.js").Segment} segment */
	function rowButton(segment) {
		const before = isSplitting ? undefined : previousPart(view?.segments() ?? [], segment.id);
		if (!before || detail?.talk.divisionStatus === 'applied') return splitButton(segment);
		const button = element(
			'button',
			{ type: 'button', className: 'plain split-edit' },
			'分け目を直す',
		);
		button.addEventListener('click', () => openBoundary(before, segment, splitOptions()));
		return button;
	}

	const splitOptions = () => ({
		play: detail?.talk.seconds !== undefined ? listen : undefined,
		player,
		reload: load,
		toast,
	});

	// 複数の講演に分けた後の、元の録音は変えない
	function canSplit() {
		return detail !== null && detail.talk.divisionStatus !== 'applied';
	}

	function canReassign() {
		return canSplit() && detail?.talk.speakerStatus === 'done';
	}

	/** @param {import("../api.js").Segment} segment @param {number} offset */
	function splitAt(segment, offset) {
		if (detail) openSplit(detail.talk, segment, offset, splitOptions());
	}

	/** 付いている話者が違う文を直す。 @param {import("../api.js").Segment} segment @param {boolean} isRun */
	function reassign(segment, isRun) {
		if (!detail) return;
		const segments = view?.segments() ?? detail.segments;
		openReassign(detail.talk, segment, { segments, isRun, reload: load, toast });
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
		isStale = view?.isHeld === true;
		if (isStale) {
			view?.add(detail.segments, talk);
			showReview();
			return;
		}
		view = new LinesView(talk.language, {
			extra: rowButton,
			toast,
			review,
			released: () => {
				if (isStale) showLines();
			},
			// 続けて再生できるのは、音声のあるMacのブラウザだけ
			play: state.isLocal && talk.seconds !== undefined ? play : undefined,
			listen: talk.seconds !== undefined ? listen : undefined,
			replace,
			split: canSplit() ? splitAt : undefined,
			reassign: canReassign() ? (segment) => reassign(segment, false) : undefined,
			deletePhoto,
			speakers: talk.speakers,
			nameSpeaker: (speaker, segment) => {
				const change = () => reassign(segment, true);
				if (!speaker) {
					change();
					return;
				}
				openSpeaker(id, speaker, {
					speakers: detail?.talk.speakers ?? [],
					saved: async (isJoined) => {
						if (isJoined) toast.show('同じ名前の話者を、1人にまとめました');
						await load();
					},
					reassign: change,
				});
			},
		});
		review.view = view;
		view.add(detail.segments, talk);
		showReview();
		transcript.replaceChildren(
			detail.segments.length + talk.photos.length > 0
				? view.node
				: element('p', { className: 'empty' }, '文字にした文はまだありません'),
		);
	}

	function showReview() {
		review.talk = detail?.talk ?? null;
		review.draw();
	}

	/** 語句をまとめて、または選んだ所だけ置き換える。 @param {string} phrase @param {string} [value] */
	function replace(phrase, value) {
		openReplace(
			id,
			{ phrase, value },
			{
				segments: () => view?.segments() ?? [],
				put: (segments) => {
					for (const segment of segments) view?.put(segment);
					showReview();
				},
				reload: load,
				toast,
				play: detail?.talk.seconds !== undefined ? listen : undefined,
				player,
			},
		);
	}

	/** @param {number} position 録音の中の位置(秒) */
	function play(position) {
		if (!detail) return;
		if (!player.src) player.src = audioURL;
		player.hidden = false;
		player.currentTime = Math.max(0, position - detail.talk.start);
		startPlayer();
	}

	/**
	 * 1つの文の音を聞く。Macの外の端末には、その文の短い音だけを送る。
	 * @param {number} position 録音の中の位置(秒)
	 */
	function listen(position) {
		if (state.isLocal) {
			play(position);
			return;
		}
		player.src = `/api/talks/${id}/clip?at=${position}`;
		player.hidden = false;
		startPlayer();
	}

	function startPlayer() {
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

	const replaceAll = actionButton('語句を置き換える', async () => replace(''));

	/** 今読んでいる文章。 */
	function shownText() {
		const tab = node.dataset.tab;
		if (tab === 'translation') return view?.text('translation') ?? '';
		if (tab === 'original') return view?.text('text') ?? '';
		return detail?.note ?? view?.text('text') ?? '';
	}

	const copy = actionButton('文章をコピー', async () => {
		const text = shownText();
		if (text === '') throw new Error('コピーする文章がまだありません');
		await copyText(text);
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
	const rename = setIcon(
		actionButton('', async () => {
			if (detail) openRename(detail.talk, state, load);
		}),
		'edit',
		'名前と言語を変更',
	);
	const split = actionButton('講演を分ける', async () => {
		isSplitting = !isSplitting;
		split.textContent = isSplitting ? '分けるのをやめる' : '講演を分ける';
		if (isSplitting) go('original');
		showLines();
	});
	const divide = actionButton('講演の区切りを探す', async () => {
		await api.findDivision(id);
		await load();
	});
	const identify = actionButton('話者を付ける', async () => {
		await api.identifySpeakers(id);
		// 様子と結果は、文の一覧に出る
		if (node.dataset.tab !== 'translation') go('original');
		await load();
	});
	const findAgain = actionButton('怪しい所を探し直す', async () =>
		confirmSheet(
			'怪しい所を探し直しますか',
			'確実な聞き間違いは自動で直し、迷うものは候補を出します。自動で直した所は、後から戻せます。自分で直した文と、確かめ終わった所は変わりません。',
			{ yes: '探し直す', no: '戻る' },
			async () => {
				await api.findDoubts(id);
				// 様子と結果は、原文の上の帯に出る
				go('original');
				await load();
			},
		),
	);
	const reprocess = actionButton('文字起こしし直す', async () => {
		if (detail) openReprocess(detail.talk, state);
	});
	// 長い録音でもメモリに載せないよう、ブラウザのダウンロードに任せる
	const saveAudio = actionButton('音声を保存（WAV）', async () => {
		if (!detail) return;
		const { startedAt, displayName } = detail.talk;
		element('a', { href: audioURL, download: audioFileName(startedAt, displayName) }).click();
	});
	const remove = actionButton(
		'講演を削除',
		async () => {
			if (detail) confirmDelete([detail.talk], onDeleted);
		},
		'text bad',
	);
	// よく使う操作だけを並べ、残りは「その他の操作」にまとめる
	const menu = element('div', {
		id: 'talk-menu',
		className: 'talk-menu',
		'aria-label': 'その他の操作',
	});
	menu.setAttribute('popover', '');
	/** @param {string} label @param {...HTMLButtonElement} buttons */
	const group = (label, ...buttons) =>
		element('section', { className: 'menu-group' }, element('h2', {}, label), ...buttons);
	menu.append(
		group('文章を直す', replaceAll, findAgain, identify),
		group('講演を分ける', split, divide),
		group('音声', saveAudio),
		group('作り直し', reprocess),
		group('削除', remove),
	);
	menu.addEventListener('click', (event) => {
		if (event.target instanceof Element && event.target.closest('button')) menu.hidePopover();
	});
	const more = element('button', { type: 'button', className: 'action more' }, 'その他の操作');
	more.popoverTargetElement = menu;
	copy.className = 'action main';
	remake.className = 'action';
	retry.className = 'action retry';
	actions.append(copy, remake, retry, more, menu);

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
		showTabs();
		title.textContent = talk.displayName;
		video.hidden = detail.videoUrl === undefined;
		if (detail.videoUrl !== undefined) video.href = detail.videoUrl;
		facts.textContent = [dateTime(talk.startedAt), duration(talk.seconds), talk.languageLabel].join(
			' ・ ',
		);
		const isEnded = talk.seconds !== undefined;
		const isDivided = talk.divisionStatus === 'applied';
		const isUndecided = talk.divisionStatus !== undefined;
		remake.hidden = !isEnded || isUndecided;
		reprocess.hidden = !isEnded;
		remove.hidden = !isEnded;
		replaceAll.hidden = !segments.some(({ text }) => text);
		identify.hidden =
			!isEnded ||
			isDivided ||
			(talk.speakerStatus !== undefined && talk.speakerStatus !== 'failed');
		// 初めて探すボタンと、失敗したときのボタンは、原文の上の帯に出る
		findAgain.hidden = !isEnded || isUndecided || talk.doubtStatus !== 'done';
		speakerState.textContent = speakerMessage(talk);
		speakerState.hidden = speakerState.textContent === '';
		// 講演全体の音声はMacの外に出さないので、Macのブラウザでだけ保存できる
		saveAudio.hidden = !isEnded || !state.isLocal;
		split.hidden = !isEnded || isUndecided || segments.length < 2;
		divide.hidden = split.hidden;
		division.show(detail);
		timeline.show(talk, segments);
		series.show(detail);
		retry.hidden =
			isDivided ||
			(!questions.hasFailed &&
				talk.noteStatus !== 'failed' &&
				talk.doubtStatus !== 'failed' &&
				!segments.some(
					(segment) => segment.status === 'failed' || segment.translationStatus === 'failed',
				));
	}

	/** 終わっていない処理を、どのタブからも見える所に出す。 */
	function showProgress() {
		if (!detail) return;
		const divided = dividedWork(detail.divided, state.live);
		const current =
			detail.talk.divisionStatus === 'applied'
				? divided
					? [divided]
					: []
				: talkWorks(detail.talk, state.live);
		works.hidden = current.length === 0;
		const nodes = current.map((work) => {
			const bar = bars.get(work.label) ?? progressBar(`${work.label}の進み具合`);
			bars.set(work.label, bar);
			bar.node.classList.toggle('waiting', work.isWaiting);
			bar.show(`${work.label} ${workText(work)}`, work.done, work.total);
			return bar.node;
		});
		// 同じ並びなら入れ直さず、動いている棒を途切れさせない
		if (nodes.some((bar, index) => works.children[index]?.firstChild !== bar)) {
			works.replaceChildren(...nodes.map((bar) => element('li', {}, bar)));
		}
		while (works.children.length > nodes.length) works.lastElementChild?.remove();
	}

	function showNote() {
		if (!detail) return;
		showProgress();
		questions.setStarters(starterQuestions(detail.note ?? ''));
		const isDone = detail.talk.noteStatus === 'done';
		note.replaceChildren(
			...(detail.talk.isNoteOutdated
				? [
						element(
							'p',
							{ className: 'outdated' },
							'直した文や話者の名前が、まだこのノートに入っていません。直し終わったら「ノートを作り直す」を押してください。',
						),
					]
				: []),
			...(detail.note && isDone
				? []
				: [element('p', { className: 'muted' }, noteMessage(detail.talk))]),
			...(detail.note
				? [
						...(isDone ? [] : [element('p', { className: 'muted' }, '前に作ったノート:')]),
						noteView(detail.note, doubts),
					]
				: []),
		);
	}

	/** 直した所がノートに残って見えないよう、今の文字起こしから作る。 */
	function showDoubts() {
		if (!detail?.note) return;
		const { talk } = detail;
		const left = review.left();
		const segments = view?.segments() ?? detail.segments;
		if (left.length > 0) {
			doubts.className = 'doubt';
			doubts.replaceChildren(
				...left.map((place) => {
					const { phrase, candidates, reason } = place.doubt;
					const button = element(
						'button',
						{ type: 'button' },
						element('time', { dateTime: place.segment.at }, time(place.segment.at)),
						element('strong', {}, phrase),
						candidates.length > 0 ? ` → ${candidates[0]}` : '',
						element('small', {}, reason),
					);
					button.addEventListener('click', () => review.open(place));
					return button;
				}),
			);
			return;
		}
		// まだ探していない講演では、ノートに書かれた分から、直した語句を除く
		const written = talk.doubtStatus === 'done' ? [] : writtenDoubts(detail.note);
		const texts = leftDoubts(written, segments);
		const isAnyFixed =
			texts.length < written.length ||
			segments.some((segment) => segment.doubts.some((doubt) => doubt.isChecked));
		doubts.className = texts.length > 0 ? 'doubt' : 'muted';
		doubts.replaceChildren(
			...(texts.length > 0
				? texts.map((text) => element('p', {}, text))
				: [isAnyFixed ? 'すべて確かめました' : 'なし']),
		);
	}

	async function load() {
		const latest = await api.talk(id);
		if (isClosed) return;
		const isFirst = detail === null;
		detail = latest;
		waiting.remove();
		node.classList.remove('unread');
		showTalk();
		showNote();
		showLines();
		// 質問のURLで開いたときは、中身が出てから一番下を見せる
		if (isFirst && node.dataset.tab === 'question') questions.opened();
		if (waitingJump) {
			const citation = waitingJump;
			waitingJump = null;
			jump(citation);
		}
	}

	const reload = () =>
		load().catch((error) => {
			if (isClosed) return;
			showError(error.message);
			if (detail) return;
			waiting.replaceChildren(
				loadFailed(async () => {
					showError('');
					waiting.replaceChildren(loading('講演を読み込んでいます'));
					await Promise.all([reload(), questions.reload()]);
					showTalk();
				}),
			);
		});

	node.append(
		element('p', { className: 'page-head' }, '講演'),
		element(
			'div',
			{ className: 'talk-scroll' },
			element(
				'header',
				{ className: 'talk-head' },
				element(
					'div',
					{},
					element('a', { href: '#/talks' }, '講演の一覧へ戻る'),
					element('div', { className: 'talk-title' }, title, rename, video),
					facts,
				),
				actions,
			),
			series.node,
			waiting,
			division.node,
			works,
			timeline.node,
			element('div', { className: 'tabs' }, ...tabs),
			review.node,
			element(
				'div',
				{ className: 'talk-body' },
				element('aside', { className: 'talk-aside' }, note, questions.node),
				element(
					'section',
					{ className: 'talk-lines', 'aria-label': '原文と日本語訳' },
					speakerState,
					transcript,
				),
			),
		),
	);
	node.append(
		element('div', { className: 'talk-float' }, goBack, toast.node),
		player,
		selection.node,
	);
	pick('note');
	showTabs();
	reload();
	questions.reload().then(showTalk);

	return {
		node,
		live: showProgress,
		select: ({ segmentId, tab = 'note' }) => {
			waitingJump = null;
			if (segmentId !== undefined) {
				jump({ time: '', id: segmentId });
			} else if (origin?.tab === tab) {
				// 戻るボタンで、根拠の発言から質問に戻ったとき
				leaveEvidence();
			} else if (node.dataset.tab !== tab) {
				pick(tab);
				showTabs();
			}
		},
		answer: (answer) => {
			if (answer.talkId === id) questions.answer(answer);
		},
		updates: (updates) => {
			if (updates.questionTalks.includes(id)) questions.reload().then(showTalk);
			if (!detail) return;
			const talk = updates.talks.find((item) => item.id === id);
			const added = updates.segments.filter((segment) => segment.talkId === id);
			// ノートができたとき、話者が変わったとき、初めの文が届いたときは、全体を読み直す
			const isNoteReady = talk?.noteStatus === 'done' && detail.talk.noteStatus !== 'done';
			const photos = (/** @type {import("../api.js").Talk} */ item) =>
				item.photos.map((photo) => photo.id).join();
			const hasNewPhotos = talk !== undefined && photos(talk) !== photos(detail.talk);
			const speakers = (/** @type {import("../api.js").Talk} */ item) =>
				JSON.stringify([item.speakerStatus === 'done', item.speakers]);
			const hasNewDivision =
				(talk !== undefined && talk.divisionStatus !== detail.talk.divisionStatus) ||
				[...detail.divided, ...detail.siblings].some(({ id }) => updates.removedTalks.includes(id));
			const hasNewSpeakers = talk !== undefined && speakers(talk) !== speakers(detail.talk);
			if (
				isNoteReady ||
				hasNewPhotos ||
				hasNewSpeakers ||
				hasNewDivision ||
				detail.segments.some((segment) => updates.removedSegments.includes(segment.id)) ||
				(detail.segments.length === 0 && added.length > 0)
			) {
				reload();
				return;
			}
			if (added.length > 0) {
				const byId = new Map([...detail.segments, ...added].map((item) => [item.id, item]));
				detail.segments = [...byId.values()].sort((a, b) => a.position - b.position);
			}
			// 分けた講演の進み具合も、この画面に出す
			detail.divided = detail.divided.map(
				(item) => updates.talks.find(({ id }) => id === item.id) ?? item,
			);
			if (talk) {
				detail.talk = talk;
				showNote();
			} else showProgress();
			showTalk();
			view?.add(added, talk);
			showReview();
		},
		close: () => {
			isClosed = true;
			view?.leave();
			toast.close();
			selection.close();
			questions.close();
			player.pause();
			for (const timer of timers.values()) clearTimeout(timer);
		},
	};
}

/** ノートに書かれた、聞き取りが怪しい所。 @param {string} note */
function writtenDoubts(note) {
	const blocks = sections(note).find(({ title }) => title === DOUBTS)?.blocks ?? [];
	return isNone(blocks) ? [] : items(blocks);
}
