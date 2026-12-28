import { api } from '../api.js';
import { actionButton, actionForm, element, selectField, showError, textField } from '../dom.js';
import { clock, meterValue } from '../lib/format.js';
import { isAtBottom } from '../lib/lines.js';
import { LinesView } from '../lines-view.js';

/** 録音中の画面。 @param {import("../api.js").State} state @returns {import("../main.js").View} */
export function recordingView(state) {
	const status = element('p', { className: 'state' });
	const title = element('h1');
	const meter = element('meter', { min: 0, max: 100, title: '音量' });
	const late = element('p', { className: 'muted' });
	const lines = element('div', { className: 'lines-area' });

	/** @type {LinesView | null} */
	let view = null;
	/** @type {number | undefined} */
	let talkId;
	/** 読み込んでいる間に届いた変化。 @type {import("../api.js").Updates[]} */
	let waiting = [];
	let isClosed = false;

	/** 一番下を読んでいるときだけ、新しい文に合わせて送る。 @param {() => void} change */
	function keepBottom(change) {
		const page = document.documentElement;
		const isFollowing = isAtBottom(scrollY, innerHeight, page.scrollHeight);
		change();
		if (isFollowing) scrollTo(0, page.scrollHeight);
	}

	/** @param {import("../api.js").Updates} updates */
	function apply(updates) {
		view?.add(
			updates.segments.filter((segment) => segment.talkId === talkId),
			updates.talks.filter((talk) => talk.id === talkId).flatMap((talk) => talk.pauses),
		);
	}

	/** @param {number} id */
	async function load(id) {
		talkId = id;
		view = null;
		waiting = [];
		lines.replaceChildren(element('p', { className: 'muted' }, '読み込んでいます'));
		try {
			const detail = await api.talk(id);
			if (isClosed || talkId !== id) return;
			const loaded = new LinesView();
			loaded.add(detail.segments, detail.talk.pauses);
			view = loaded;
			waiting.forEach(apply);
			waiting = [];
			lines.replaceChildren(loaded.node);
			scrollTo(0, document.documentElement.scrollHeight);
		} catch (error) {
			if (isClosed || talkId !== id) return;
			showError(error instanceof Error ? error.message : '読み込めません');
			setTimeout(() => {
				if (!isClosed && talkId === id) load(id);
			}, 3000);
		}
	}

	const pause = actionButton('一時停止', async () => {
		live(await api.pause());
	});
	const resume = actionButton(
		'再開',
		async () => {
			live(await api.resume());
		},
		'primary',
	);
	const suspend = actionButton('録音だけ続ける', async () => {
		live(await api.suspend(!state.live.isSuspended));
	});
	const stop = actionButton(
		'停止',
		async () => {
			if (!confirm('録音を停止しますか。ここまでの音声は保存されます。')) return;
			await api.stop();
		},
		'danger stop',
	);

	const nextForm = actionForm(
		'この講演に切り替える',
		async ({ name, language }) => {
			live(await api.next({ name, language }));
			nextForm.reset();
			nextForm.hidden = true;
		},
		textField('次の講演名', 'name'),
		selectField('言語', 'language', state.languages, 'auto'),
	);
	nextForm.hidden = true;
	const next = element('button', { type: 'button' }, '次の講演');
	next.addEventListener('click', () => {
		nextForm.hidden = !nextForm.hidden;
		if (!nextForm.hidden) nextForm.querySelector('input')?.focus();
	});

	/** @param {import("../api.js").Live} current */
	function live(current) {
		state.live = current;
		if (current.state === 'stopped') return;
		const isPaused = current.state === 'paused';
		status.textContent = `${current.label} ${clock(current.seconds)}`;
		status.dataset.state = current.state;
		title.textContent = current.talkName || '名前のない講演';
		meter.value = isPaused ? 0 : meterValue(current.level);
		late.textContent = [
			`マイク: ${current.microphone ?? 'なし'}`,
			`文字起こし待ち ${current.unfinishedSegments}件`,
			`翻訳待ち ${current.unfinishedTranslations}件`,
			`ノート待ち ${current.unfinishedNotes}件`,
		].join(' / ');
		pause.hidden = isPaused;
		resume.hidden = !isPaused;
		suspend.textContent = current.isSuspended ? '後回しの処理を再開' : '録音だけ続ける';
		if (current.talkId !== undefined && current.talkId !== talkId) {
			load(current.talkId);
		}
	}
	live(state.live);

	return {
		node: element(
			'div',
			{ className: 'recording' },
			element('div', { className: 'live' }, status, title, meter, late),
			lines,
			element(
				'div',
				{ className: 'controls' },
				nextForm,
				element('div', { className: 'row' }, pause, resume, next, suspend, stop),
			),
		),
		live,
		updates: (updates) => {
			if (view) keepBottom(() => apply(updates));
			else waiting.push(updates);
		},
		close: () => {
			isClosed = true;
		},
	};
}
