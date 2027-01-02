import { element } from './dom.js';

/** 24×24の線だけのアイコン。1つの要素は1本の線。 */
const PATHS = {
	edit: ['M4 20l1-4L16.5 4.5a2.1 2.1 0 0 1 3 3L8 19z', 'M14.5 6.5l3 3'],
	copy: [
		'M11 9h7a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2h-7a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2z',
		'M5.5 15A1.5 1.5 0 0 1 4 13.5V6a2 2 0 0 1 2-2h7.5A1.5 1.5 0 0 1 15 5.5',
	],
	redo: ['M20 12a8 8 0 1 1-2.3-5.7L20 8.5', 'M20 4v4.5h-4.5'],
	done: ['M5 12.5l4.5 4.5L19 7.5'],
	listen: [
		'M4 9.5h3.5L12 5.5v13L7.5 14.5H4z',
		'M15.5 9a4 4 0 0 1 0 6',
		'M18 6.5a7.5 7.5 0 0 1 0 11',
	],
	swap: ['M4 8h15', 'M15.5 4.5L19 8l-3.5 3.5', 'M20 16H5', 'M8.5 12.5L5 16l3.5 3.5'],
	video: [
		'M5.5 5.5h13A2.5 2.5 0 0 1 21 8v8a2.5 2.5 0 0 1-2.5 2.5h-13A2.5 2.5 0 0 1 3 16V8a2.5 2.5 0 0 1 2.5-2.5z',
		'M10 9l5 3-5 3z',
	],
	trash: [
		'M4 7h16',
		'M9 7V5.5A1.5 1.5 0 0 1 10.5 4h3A1.5 1.5 0 0 1 15 5.5V7',
		'M6 7l1 11.5A1.5 1.5 0 0 0 8.5 20h7a1.5 1.5 0 0 0 1.5-1.5L18 7',
		'M10 11v5M14 11v5',
	],
};

const SVG = 'http://www.w3.org/2000/svg';

/** 色は文字の色に合わせる。意味は、ボタンの `aria-label` で伝える。 @param {keyof typeof PATHS} name */
function icon(name) {
	const svg = document.createElementNS(SVG, 'svg');
	svg.setAttribute('viewBox', '0 0 24 24');
	svg.setAttribute('aria-hidden', 'true');
	for (const d of PATHS[name]) {
		const path = document.createElementNS(SVG, 'path');
		path.setAttribute('d', d);
		svg.append(path);
	}
	return svg;
}

/**
 * ボタンかリンクの中身をアイコンにし、文字の名前は、指したときと読み上げのために残す。
 * @template {HTMLElement} T @param {T} button @param {keyof typeof PATHS} name @param {string} label
 */
export function setIcon(button, name, label) {
	button.classList.add('line-icon');
	button.replaceChildren(icon(name));
	button.title = label;
	button.setAttribute('aria-label', label);
	return button;
}

/** アイコンの右に、短い文字も出す。 @param {HTMLButtonElement} button @param {string} text */
export function withText(button, text) {
	button.classList.add('with-text');
	button.append(element('span', {}, text));
	return button;
}
