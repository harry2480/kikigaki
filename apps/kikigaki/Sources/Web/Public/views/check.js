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

/** 点検の項目の説明。広い画面でだけ出す。 @type {Record<string, string>} */
const HINTS = {
	microphone: '録音に使うのは常にMac側のマイクです',
	disk: '5GB未満では始められません。音声は1時間で約115MBです',
	power: '長時間の録音は電源につなぐ前提です',
	tailscale: 'スマホから同じ画面を見るために使います',
	claude: '翻訳とノート作成に使います',
};

/** 開始前の点検。 @param {import("../api.js").State} state @returns {import("../main.js").View} */
export function checkView(state) {
	let isClosed = false;
	const bars = new LevelBars(40);

	/** @param {import("../api.js").State} from */
	const microphones = (from) =>
		from.microphones.map((item) => ({
			id: item.id,
			label: item.isBuiltIn && !item.name.includes('内蔵') ? `${item.name}（内蔵）` : item.name,
		}));
	const builtIn = state.microphones.find((item) => item.isBuiltIn) ?? state.microphones[0];
	const microphone = selectField('マイク', 'microphone', microphones(state), builtIn?.id);
	const select = /** @type {HTMLSelectElement} */ (microphone.querySelector('select'));

	// 点検の項目。確かめる項目があれば初めから開き、その後は押したとおりにする
	/** @type {{ok: boolean | undefined, message: string}} */
	let sound = { ok: undefined, message: '確認中' };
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
		const items = [{ id: 'microphone', label: 'マイク', ...sound }, ...checks];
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
		summary.className = bad > 0 ? 'bad' : '';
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
					element(
						'dd',
						{},
						element('p', { className: item.ok === false ? 'bad' : '' }, mark + item.message),
						element('p', { className: 'hint' }, HINTS[item.id]),
					),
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
				'このMacでTailscaleにログインしている人を、本人として登録します。登録した人だけがスマホから使えます。',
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
			// 見ていない間は、マイクを使い続けない
			if (!document.hidden && select.value) {
				try {
					const { level } = await api.check(select.value);
					bars.push(level);
					// 言葉の切れ目で表示が変わり続けないよう、直前の3秒ほどで判断する
					sound = bars.hasSound(10)
						? { ok: true, message: select.selectedOptions[0]?.label ?? '' }
						: { ok: false, message: '音が入っていません' };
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
			// 点検の途中でつないだマイクも選べるようにする
			if (JSON.stringify(latest.microphones) !== JSON.stringify(state.microphones)) {
				state.microphones = latest.microphones;
				setOptions(select, microphones(latest), select.value);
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
				element('section', { className: 'level' }, element('h2', {}, 'マイクの音量'), bars.node),
				element('section', { className: 'checks' }, toggle, list),
				owner,
			),
			element(
				'div',
				{ className: 'page-side' },
				actionForm(
					async ({ name, language, microphone }) => {
						// 画面は、サーバーから届く状態で切り替わる
						await api.start({ name, language, microphone });
					},
					textField('講演名（空欄でもよい）', 'name'),
					element(
						'div',
						{ className: 'pair' },
						selectField('言語', 'language', state.languages, 'auto'),
						microphone,
					),
					start,
				),
				element(
					'p',
					{ className: 'hint cautions' },
					'ふたは閉じないでください。閉じると内蔵マイクが切れます。録音してよいかは参加規約で確かめてください。',
					element('span', {}, '会場に着いたら30秒の試し録りを読んでください。'),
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
