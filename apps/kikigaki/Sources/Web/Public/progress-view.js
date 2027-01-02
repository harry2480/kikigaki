import { actionButton, element } from './dom.js';
import { preparationProgress, stepTimer } from './lib/progress.js';

/** 待っている間に出す、回る印と言葉。 @param {string} [text] */
export function loading(text = '読み込んでいます') {
	return element('p', { className: 'loading', role: 'status' }, text);
}

/** 初めの読み込みに失敗したとき、読み込み中の代わりに出す。 @param {() => Promise<void>} retry */
export function loadFailed(retry) {
	return element(
		'div',
		{ className: 'empty' },
		element('p', {}, '読み込めませんでした'),
		actionButton('もう一度読み込む', retry),
	);
}

/** 言葉と棒。割合が分からないときは、棒が動き続ける。 @param {string} label 読み上げに使う名前 */
export function progressBar(label) {
	const bar = element('progress', { 'aria-label': label });
	const text = element('span');
	return {
		node: element('div', { className: 'progress' }, text, bar),
		/** @param {string} words @param {number} [done] @param {number} [total] */
		show(words, done, total) {
			if (text.textContent !== words) text.textContent = words;
			if (done === undefined || total === undefined) {
				bar.removeAttribute('value');
				return;
			}
			bar.max = total;
			bar.value = done;
		},
	};
}

/** 音声を整えている間の言葉と棒。割合の増え方から、残り時間も出す。 */
export function preparationBar() {
	const bar = progressBar('音声の準備の進み具合');
	const timer = stepTimer();
	return {
		node: bar.node,
		/** @param {Parameters<typeof preparationProgress>[0]} step @param {number} [percent] */
		show(step, percent) {
			const minutes = timer(step, percent, performance.now());
			const { text, done, total } = preparationProgress(step, percent, minutes);
			bar.show(text, done, total);
		},
	};
}
