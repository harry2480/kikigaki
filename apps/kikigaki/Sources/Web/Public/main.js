import { api } from './api.js';
import { element, showError } from './dom.js';
import { listen } from './events.js';
import { checkView } from './views/check.js';
import { recordingView } from './views/recording.js';
import { talkView } from './views/talk.js';
import { talksView } from './views/talks.js';
import { termsView } from './views/terms.js';

/**
 * 1つの画面。変化を受け取る関数は、要る画面だけが持つ。
 * @typedef {{node: Node, live?: (live: import("./api.js").Live) => void,
 *   updates?: (updates: import("./api.js").Updates) => void, close?: () => void}} View
 */

const main = /** @type {HTMLElement} */ (document.getElementById('view'));
const warnings = /** @type {HTMLElement} */ (document.getElementById('warnings'));
const connection = /** @type {HTMLElement} */ (document.getElementById('connection'));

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
	view?.close?.();
	shown = name;
	showError('');
	const talk = /^talks\/(\d+)$/.exec(name);
	if (name === 'check') view = checkView(state);
	else if (name === 'recording') view = recordingView(state);
	else if (name === 'talks') view = talksView(state);
	else if (talk) view = talkView(state, Number(talk[1]));
	else if (name === 'terms') view = termsView();
	else view = { node: element('p', {}, 'この画面はありません') };
	main.replaceChildren(view.node);
	const section = talk ? 'talks' : name;
	for (const link of document.querySelectorAll('nav a')) {
		const target = (link.getAttribute('href') ?? '').replace('#/', '');
		const isCurrent = target === (['check', 'recording'].includes(section) ? '' : section);
		if (isCurrent) link.setAttribute('aria-current', 'page');
		else link.removeAttribute('aria-current');
	}
	scrollTo(0, 0);
}

let lastWarnings = '';

/** @param {import("./api.js").Live} live */
function onLive(live) {
	state.live = live;
	// 同じ警告を何度も読み上げさせない
	const key = JSON.stringify(live.warnings);
	if (key !== lastWarnings) {
		lastWarnings = key;
		warnings.replaceChildren(
			...live.warnings.map((warning) => element('li', {}, `警告: ${warning.message}`)),
		);
		warnings.hidden = live.warnings.length === 0;
	}
	if (['check', 'recording'].includes(shown) && wanted() !== shown) open();
	else view?.live?.(live);
}

async function reload() {
	try {
		state = await api.state();
		onLive(state.live);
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
		reset: reload,
		connection: (isConnected) => {
			connection.hidden = isConnected;
		},
	});
	addEventListener('hashchange', open);
}

start();
