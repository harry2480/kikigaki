import { api } from '../api.js';
import {
	actionButton,
	actionForm,
	element,
	selectField,
	setOptions,
	submitButton,
	textField,
} from '../dom.js';
import { LevelBars } from '../level-bars.js';
import { host } from '../lib/host.js';
import { noSoundMessage, sourceChoices, sourceHint } from '../lib/sources.js';
import { openVideo } from './video.js';

/** 開始前の点検。 @param {import("../api.js").State} state @returns {import("../main.js").View} */
export function checkView(state) {
	let isClosed = false;
	const bars = new LevelBars(32);

	let chosen = state.sources.find(({ kind }) => kind === 'builtInMicrophone') ?? state.sources[0];
	const source = selectField(
		'録る音',
		'source',
		sourceChoices(state.sources, undefined),
		chosen?.id,
	);
	const select = /** @type {HTMLSelectElement} */ (source.querySelector('select'));
	const hint = element('p', { className: 'hint source-note', role: 'status', hidden: true });
	select.addEventListener('change', () => {
		chosen = state.sources.find(({ id }) => id === select.value) ?? chosen;
		hint.textContent = sourceHint(chosen);
		hint.hidden = hint.textContent === '';
		// 前に選んでいた所の結果を残さない
		bars.clear();
		checkCount = 0;
		sound = { ok: undefined, message: '確認中' };
		showChecks();
	});

	// 点検の項目。確かめる項目があれば初めから開き、その後は押したとおりにする
	/** @type {{ok: boolean | undefined, message: string}} */
	let sound = { ok: undefined, message: '確認中' };
	// 今の録音元の音量を見た回数
	let checkCount = 0;
	let checks = state.checks;
	/** @type {boolean | null} */
	let isOpen = null;
	const summary = element('span');
	const toggleLabel = element('span', { className: 'muted' });
	const toggle = element(
		'button',
		{ type: 'button', className: 'summary', 'aria-controls': 'checks' },
		summary,
		toggleLabel,
	);
	toggle.addEventListener('click', () => {
		isOpen = toggle.getAttribute('aria-expanded') !== 'true';
		showChecks();
	});
	const list = element('dl', { id: 'checks' });
	const start = element('div', { className: 'start' });
	const startButton = submitButton('録音を始める', 'round start-button');
	const blocked = element('p', { className: 'bad' });
	start.append(startButton, blocked);

	let lastChecks = '';
	function showChecks() {
		const items = [{ id: 'source', label: '録る音', ...sound }, ...checks];
		const bad = items.filter((item) => item.ok === false).length;
		const isChecking = items.some((item) => item.ok === undefined);
		const isShown = isOpen ?? bad > 0;
		const key = JSON.stringify([items, isShown]);
		// 読み上げや選択を邪魔しないよう、変わったときだけ描き直す
		if (key === lastChecks) return;
		lastChecks = key;
		summary.textContent =
			bad > 0
				? `確かめる項目が${bad}つあります`
				: isChecking
					? `${items.length}項目を確認中`
					: `${items.length}項目すべて良好`;
		summary.className = bad > 0 ? 'bad' : isChecking ? 'busy' : '';
		toggleLabel.textContent = isShown ? '閉じる' : '詳しく';
		toggle.setAttribute('aria-expanded', String(isShown));
		list.classList.toggle('closed', !isShown);
		list.replaceChildren(
			...items.map((item) => {
				const mark = item.ok === undefined ? '' : item.ok ? '良好 ・ ' : '要確認 ・ ';
				return element(
					'div',
					{},
					element('dt', {}, item.label),
					element('dd', { className: item.ok === false ? 'bad' : '' }, mark + item.message),
				);
			}),
		);
		const disk = checks.find((item) => item.id === 'disk');
		startButton.hidden = disk?.ok === false;
		blocked.hidden = !startButton.hidden;
		blocked.textContent = disk?.message.includes('確かめられません')
			? '空き容量を確かめられないため始められません'
			: '空き容量が5GB未満のため始められません';
	}
	showChecks();

	const owner = element('section', { className: 'owner' });
	function showOwner() {
		owner.hidden = !state.isLocal || state.isOwnerRegistered;
		owner.replaceChildren(
			element('h2', {}, 'スマホから使う準備'),
			element(
				'p',
				{},
				`この${host.name}でTailscaleにログインしている人を、本人として登録します。登録した人だけがスマホから使えます。`,
			),
			actionButton('本人を登録する', async () => {
				await api.registerOwner();
				state.isOwnerRegistered = true;
				showOwner();
			}),
		);
	}
	showOwner();

	async function watchLevel() {
		while (!isClosed) {
			// 見ていない間は、マイクやMacの音を使い続けない
			if (!document.hidden && select.value) {
				try {
					const { value } = select;
					const { level } = await api.check(value);
					// 待つ間に選び直していたら、前の所の音量は使わない
					if (value !== select.value) continue;
					bars.push(level);
					checkCount += 1;
					// 言葉の切れ目で表示が変わり続けないよう、直前の3秒ほどで判断する
					if (bars.hasSound(10)) {
						sound = { ok: true, message: select.selectedOptions[0]?.label ?? '' };
					} else if (checkCount >= 10) {
						sound = { ok: false, message: noSoundMessage(chosen) };
					}
					showChecks();
				} catch (error) {
					bars.push(Number.NEGATIVE_INFINITY);
					sound = {
						ok: false,
						message: error instanceof Error ? error.message : '確かめられません',
					};
					showChecks();
					await sleep(3000);
				}
			}
			await sleep(300);
		}
	}
	async function watchChecks() {
		while (!isClosed) {
			await sleep(3000);
			if (document.hidden) continue;
			const latest = await api.state().catch(() => null);
			if (!latest || isClosed) continue;
			checks = latest.checks;
			showChecks();
			// 点検の途中でつないだマイクや、開いたアプリも選べるようにする
			if (JSON.stringify(latest.sources) !== JSON.stringify(state.sources)) {
				state.sources = latest.sources;
				setOptions(select, sourceChoices(latest.sources, chosen), chosen?.id);
			}
		}
	}
	watchLevel();
	watchChecks();

	return {
		node: element(
			'div',
			{ className: 'page check' },
			element(
				'div',
				{ className: 'page-main' },
				element('h1', { className: 'page-head' }, '開始前の点検'),
				element('section', { className: 'level' }, element('h2', {}, '録る音の大きさ'), bars.node),
				element('section', { className: 'checks' }, toggle, list),
				owner,
			),
			element(
				'div',
				{ className: 'page-side' },
				actionForm(
					async ({ name, language, source }) => {
						// 画面は、サーバーから届く状態で切り替わる
						await api.start({ name, language, source });
					},
					textField('講演名（空欄でもよい）', 'name'),
					element(
						'div',
						{ className: 'pair' },
						selectField('言語', 'language', state.languages, 'auto'),
						source,
					),
					hint,
					start,
				),
				element(
					'div',
					{ className: 'other' },
					actionButton('YouTubeの配信や動画を文字起こしする', async () => openVideo(state)),
				),
				element(
					'p',
					{ className: 'hint cautions' },
					'ふたは閉じないでください。',
					element('span', { className: 'narrow' }, '閉じると内蔵マイクが切れます。'),
					'録音してよいかは参加規約で確かめてください。',
				),
			),
		),
		close: () => {
			isClosed = true;
		},
	};
}

/** @param {number} milliseconds */
function sleep(milliseconds) {
	return new Promise((resolve) => setTimeout(resolve, milliseconds));
}
