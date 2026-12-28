import { api } from '../api.js';
import { actionButton, actionForm, element, selectField, showError, textField } from '../dom.js';
import { dateTime, duration } from '../lib/format.js';
import { LinesView } from '../lines-view.js';
import { markdown } from '../markdown-view.js';

/** 1つの講演。 @param {import("../api.js").State} state @param {number} id @returns {import("../main.js").View} */
export function talkView(state, id) {
	const title = element('h1');
	const facts = element('p', { className: 'muted' });
	const form = element('div');
	const note = element('div');
	const actions = element('div', { className: 'row' });
	const transcript = element('div');

	/** @type {import("../api.js").TalkDetail | null} */
	let detail = null;
	/** @type {LinesView | null} */
	let view = null;
	let isSplitting = false;
	let isClosed = false;

	/** @param {import("../api.js").Segment} segment */
	function splitButton(segment) {
		if (!isSplitting) return null;
		return actionButton('ここから後ろを新しい講演にする', async () => {
			if (!confirm('ここで講演を2つに分けますか。両方のノートを作り直します。')) return;
			const created = await api.split(id, segment.id);
			location.hash = `#/talks/${created.id}`;
		});
	}

	function showLines() {
		if (!detail) return;
		view = new LinesView(splitButton);
		view.add(detail.segments, detail.talk.pauses);
		transcript.replaceChildren(view.node);
	}

	function originalText() {
		return (view?.lines.items ?? [])
			.filter((line) => line.kind === 'segment' && line.value.text)
			.map((line) => line.value.text)
			.join('\n');
	}

	/** @param {import("../api.js").Talk} talk */
	function showTalk(talk) {
		title.textContent = talk.displayName;
		facts.textContent = [
			dateTime(talk.startedAt),
			duration(talk.seconds),
			talk.languageLabel,
			`ノート: ${talk.noteStatusLabel}`,
		].join(' / ');
		const isEnded = talk.seconds !== undefined;
		const split = actionButton(isSplitting ? '分割をやめる' : '講演を分割', async () => {
			isSplitting = !isSplitting;
			await load();
			if (isSplitting) transcript.scrollIntoView();
		});
		actions.replaceChildren(
			...(detail?.note ? [copyButton('ノートを写し取る', () => detail?.note ?? '')] : []),
			copyButton('原文を写し取る', originalText),
			actionButton('失敗した分をやり直す', async () => {
				await api.retry(id, false);
			}),
			...(isEnded
				? [
						actionButton('ノートを作り直す', async () => {
							if (!confirm('ノートを最初から作り直しますか。前のファイルは残ります。')) return;
							await api.retry(id, true);
						}),
						split,
					]
				: []),
		);
	}

	async function load() {
		const latest = await api.talk(id);
		if (isClosed) return;
		detail = latest;
		showTalk(latest.talk);
		note.replaceChildren(
			latest.note
				? markdown(latest.note)
				: element('p', { className: 'muted' }, 'ノートはまだありません'),
		);
		form.replaceChildren(
			actionForm(
				'名前と言語を変える',
				async ({ name, language }) => {
					await api.rename(id, { name, language });
					await load();
				},
				textField('講演名', 'name', latest.talk.name),
				selectField('言語', 'language', state.languages, latest.talk.language),
			),
		);
		showLines();
	}

	const reload = () =>
		load().catch((error) => {
			if (!isClosed) showError(error.message);
		});
	reload();

	return {
		node: element(
			'div',
			{},
			title,
			facts,
			actions,
			element('h2', {}, 'ノート'),
			note,
			element('h2', {}, '原文と日本語訳'),
			transcript,
			element('h2', {}, '名前と言語'),
			element('p', { className: 'muted' }, '変えても、ノートは自動では作り直しません。'),
			form,
		),
		updates: (updates) => {
			const talk = updates.talks.find((item) => item.id === id);
			const isNoteReady = talk?.noteStatus === 'done' && detail?.talk.noteStatus !== 'done';
			if (isNoteReady) {
				reload();
				return;
			}
			if (talk && detail) {
				detail.talk = talk;
				showTalk(talk);
			}
			view?.add(
				updates.segments.filter((segment) => segment.talkId === id),
				talk?.pauses ?? [],
			);
		},
		close: () => {
			isClosed = true;
		},
	};
}

/** @param {string} label @param {() => string} text */
function copyButton(label, text) {
	const button = actionButton(label, async () => {
		try {
			await navigator.clipboard.writeText(text());
		} catch {
			throw new Error('写し取れませんでした。文章を選んでコピーしてください');
		}
		button.textContent = '写し取りました';
		setTimeout(() => {
			button.textContent = label;
		}, 2000);
	});
	return button;
}
