import { api } from '../api.js';
import { actionButton, actionForm, element, selectField, textField } from '../dom.js';
import { meterValue } from '../lib/format.js';

/** 開始前の点検。 @param {import("../api.js").State} state @returns {import("../main.js").View} */
export function checkView(state) {
	const checks = element('dl', { className: 'checks' });
	const meter = element('meter', { min: 0, max: 100, value: 0, title: 'マイクの音量' });
	const level = element('span', {}, '確認中');
	const microphones = state.microphones.map((item) => ({ id: item.id, label: item.name }));
	const builtIn = state.microphones.find((item) => item.isBuiltIn) ?? state.microphones[0];
	const microphone = selectField('マイク', 'microphone', microphones, builtIn?.id);
	const select = /** @type {HTMLSelectElement} */ (microphone.querySelector('select'));

	/** @param {import("../api.js").State["checks"]} items */
	function showChecks(items) {
		checks.replaceChildren(
			...items.flatMap((item) => {
				const mark = item.ok === undefined ? '' : item.ok ? '良い: ' : '要確認: ';
				return [
					element('dt', {}, item.label),
					element('dd', { className: item.ok === false ? 'bad' : '' }, mark + item.message),
				];
			}),
		);
	}
	showChecks(state.checks);

	const owner = element('div');
	function showOwner() {
		owner.replaceChildren(
			...(state.isLocal && !state.isOwnerRegistered
				? [
						element('h2', {}, 'スマホから使う準備'),
						element(
							'p',
							{ className: 'muted' },
							'このMacでTailscaleにログインしている人を、本人として登録します。登録した人だけがスマホから使えます。',
						),
						actionButton('本人を登録', async () => {
							await api.registerOwner();
							state.isOwnerRegistered = true;
							showOwner();
						}),
					]
				: []),
		);
	}
	showOwner();

	let isClosed = false;
	async function watchLevel() {
		while (!isClosed) {
			// 見ていない間は、マイクを使い続けない
			if (!document.hidden && select.value) {
				try {
					const result = await api.check(select.value);
					meter.value = meterValue(result.level);
					level.textContent = result.level > -60 ? '音が入っています' : '音が入っていません';
				} catch (error) {
					meter.value = 0;
					level.textContent = error instanceof Error ? error.message : '確かめられません';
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
			if (latest && !isClosed) showChecks(latest.checks);
		}
	}
	watchLevel();
	watchChecks();

	const form = actionForm(
		'録音を始める',
		async ({ name, language, microphone }) => {
			// 画面は、サーバーから届く状態で切り替わる
			await api.start({ name, language, microphone });
		},
		textField('講演名', 'name'),
		selectField('言語', 'language', state.languages, 'auto'),
		microphone,
	);

	return {
		node: element(
			'div',
			{},
			element('h1', {}, '録音の前の点検'),
			element('p', { className: 'muted' }, 'マイクの音量: ', level, element('br'), meter),
			checks,
			element('h2', {}, '録音'),
			form,
			owner,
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
