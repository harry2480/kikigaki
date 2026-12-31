import { api } from './api.js';
import { actionButton, closeSheets, element, showError } from './dom.js';
import { listen } from './events.js';
import { talkPath } from './lib/cite.js';
import { clock } from './lib/format.js';
import { host } from './lib/host.js';
import { checkView } from './views/check.js';
import { acceptDrops, onPreparation } from './views/import.js';
import { recordingView } from './views/recording.js';
import { talksView } from './views/talks.js';
import { termsView } from './views/terms.js';

/**
 * 1つの画面。変化を受け取る関数は、要る画面だけが持つ。`notices` は警告を置く場所で、無ければ一番上に出す。
 * `tools` は、広い画面の一番上の右に置く操作。`select` があれば、講演や発言を選び直しても画面を作り直さない。
 * @typedef {{node: Node, notices?: HTMLElement, tools?: Node, select?: (id?: number, segmentId?: number) => void,
 *   live?: (live: import("./api.js").Live) => void,
 *   updates?: (updates: import("./api.js").Updates) => void,
 *   answer?: (answer: import("./api.js").Answer) => void, opened?: () => void,
 *   close?: () => void}} View
 */

/** @param {string} id */
const find = (id) => /** @type {HTMLElement} */ (document.getElementById(id));
const main = find('view');
const notices = find('notices');
const warnings = find('warnings');
const connection = find('connection');
const strip = find('strip');
const tools = find('tools');

/** @type {import("./api.js").State} */
let state;
/** @type {View | null} */
let view = null;
let shown = '';

/** 今のURLと録音の状態で、出すべき画面の名前。 */
function wanted() {
	const path = location.hash.replace(/^#\/?/, '');
	return path === '' ? (state.live.state === 'stopped' ? 'check' : 'recording') : path;
}

function open() {
	const name = wanted();
	closeSheets();
	shown = name;
	showError('');
	const talk = talkPath(name);
	if (talk && view?.select) view.select(talk.talkId, talk.segmentId);
	else show(name, talk ? talksView(state, talk.talkId, talk.segmentId) : undefined);
	document.body.dataset.view = name;
	showStrip();
	const section = talk ? 'talks' : name;
	for (const link of document.querySelectorAll('nav a')) {
		const target = (link.getAttribute('href') ?? '').replace('#/', '');
		const isCurrent = target === (['check', 'recording'].includes(section) ? '' : section);
		if (isCurrent) link.setAttribute('aria-current', 'page');
		else link.removeAttribute('aria-current');
	}
}

/** 画面を入れ替える。 @param {string} name @param {View} [talks] */
function show(name, talks) {
	view?.close?.();
	if (talks) view = talks;
	else if (name === 'check') view = checkView(state);
	else if (name === 'recording') view = recordingView(state);
	else if (name === 'terms') view = termsView();
	else view = { node: element('p', { className: 'empty' }, 'この画面はありません') };
	if (view.notices) view.notices.append(notices);
	else main.before(notices);
	tools.replaceChildren(...(view.tools ? [view.tools] : []));
	main.replaceChildren(view.node);
	view.opened?.();
}

/** 録音中にほかの画面を見ているとき、録音が続いていることを一番上に出す。 */
function showStrip() {
	const { live } = state;
	strip.hidden = live.state === 'stopped' || shown === 'recording';
	const label = strip.querySelector('span');
	if (label) label.textContent = `${live.label} ${clock(live.seconds)}`;
}

let lastWarnings = '';

/** @param {import("./api.js").Live} live */
function showWarnings(live) {
	// 同じ警告を何度も読み上げさせない
	const key = JSON.stringify([live.warnings, live.isSuspended]);
	if (key === lastWarnings) return;
	lastWarnings = key;
	const isPowerLow = live.warnings.some((warning) => warning.id === 'power');
	const toggle = actionButton(
		!live.isSuspended
			? '録音だけ続ける'
			: isPowerLow
				? '録音だけ続けています'
				: 'ほかの処理も再開する',
		async () => onLive(await api.suspend(!live.isSuspended)),
	);
	if (isPowerLow) toggle.setAttribute('aria-pressed', String(live.isSuspended));
	if (isPowerLow && live.isSuspended) {
		toggle.append(element('span', { className: 'narrow' }, '（翻訳と文字起こしは後で）'));
	}
	warnings.replaceChildren(
		...live.warnings
			// 電池の警告が出ている間は、ボタンが同じことを伝える
			.filter((warning) => !(isPowerLow && warning.id === 'suspended'))
			.map((warning) => element('p', {}, `警告: ${warning.message}`)),
		...(isPowerLow || live.isSuspended ? [toggle] : []),
	);
	warnings.hidden = live.warnings.length === 0;
}

/** @param {import("./api.js").Live} live */
function onLive(live) {
	state.live = live;
	showWarnings(live);
	showStrip();
	onPreparation(live.preparation);
	if (['check', 'recording'].includes(shown) && wanted() !== shown) open();
	else view?.live?.(live);
}

async function reload() {
	try {
		const latest = await api.state();
		// アプリが新しくなったのに画面が古いままだと、新しい指定が送られない
		if (state && state.pageVersion !== latest.pageVersion) {
			location.reload();
			return;
		}
		state = latest;
		host.name = state.host;
		onLive(state.live);
		// 抜けた変化があるかもしれないので、講演の画面も作り直す
		view?.close?.();
		view = null;
		open();
	} catch (error) {
		showError(error instanceof Error ? error.message : '読み込めません');
	}
}

async function start() {
	await reload();
	if (!state) {
		setTimeout(start, 3000);
		return;
	}
	listen(state.cursor, {
		live: onLive,
		updates: (updates) => view?.updates?.(updates),
		answer: (answer) => view?.answer?.(answer),
		reset: reload,
		connection: (isConnected) => {
			connection.hidden = isConnected;
		},
	});
	addEventListener('hashchange', open);
}

acceptDrops(() => state);
start();
