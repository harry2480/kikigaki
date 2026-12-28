import { api } from '../api.js';
import { actionButton, element, showError } from '../dom.js';
import { dateTime, duration } from '../lib/format.js';
import { markdown } from '../markdown-view.js';

/** 講演の一覧と、まとめ。 @param {import("../api.js").State} _state @returns {import("../main.js").View} */
export function talksView(_state) {
	const list = element('ul', { className: 'list' });
	const digests = element('div');
	/** @type {Set<number>} */
	const selected = new Set();
	let isClosed = false;

	const create = actionButton('選んだ講演をまとめる', async () => {
		await api.createDigest([...selected]);
		selected.clear();
		await load();
	});

	/** @param {import("../api.js").Talk} talk */
	function row(talk) {
		const checkbox = element('input', {
			type: 'checkbox',
			checked: selected.has(talk.id),
			disabled: talk.noteStatus !== 'done',
		});
		checkbox.addEventListener('change', () => {
			if (checkbox.checked) selected.add(talk.id);
			else selected.delete(talk.id);
			create.disabled = selected.size < 2;
		});
		return element(
			'li',
			{},
			element('a', { href: `#/talks/${talk.id}` }, talk.displayName),
			element(
				'div',
				{ className: 'muted' },
				[
					dateTime(talk.startedAt),
					duration(talk.seconds),
					talk.languageLabel,
					`ノート: ${talk.noteStatusLabel}`,
				].join(' / '),
			),
			element('label', { className: 'check' }, checkbox, 'まとめに入れる'),
		);
	}

	/** @type {Set<number>} */
	const opened = new Set();

	async function load() {
		const [talks, made] = await Promise.all([api.talks(), api.digests()]);
		if (isClosed) return;
		list.replaceChildren(...talks.map(row));
		if (talks.length === 0) list.append(element('li', {}, 'まだ講演がありません'));
		create.hidden = talks.length < 2;
		create.disabled = selected.size < 2;
		const names = new Map(talks.map((talk) => [talk.id, talk.displayName]));
		digests.replaceChildren(
			...(made.length === 0 ? [] : [element('h2', {}, 'まとめ')]),
			...made.map((digest) => {
				const details = element(
					'details',
					{ open: opened.has(digest.id) },
					element(
						'summary',
						{},
						`${dateTime(digest.createdAt)} (${digest.statusLabel}): ${digest.talkIds
							.map((id) => names.get(id) ?? '不明な講演')
							.join('、')}`,
					),
					digest.body === undefined
						? element('p', { className: 'muted' }, 'まだできていません')
						: markdown(digest.body),
				);
				details.addEventListener('toggle', () => {
					if (details.open) opened.add(digest.id);
					else opened.delete(digest.id);
				});
				return details;
			}),
		);
	}

	const reload = () =>
		load().catch((error) => {
			if (!isClosed) showError(error.message);
		});
	reload();

	return {
		node: element('div', {}, element('h1', {}, '講演の一覧'), create, list, digests),
		updates: (updates) => {
			if (updates.talks.length > 0 || updates.hasDigests) reload();
		},
		close: () => {
			isClosed = true;
		},
	};
}
