/** 24×24の線だけのアイコン。1つの要素は1本の線。 */
const PATHS = {
	edit: ['M4 20l1-4L16.5 4.5a2.1 2.1 0 0 1 3 3L8 19z', 'M14.5 6.5l3 3'],
	copy: [
		'M11 9h7a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2h-7a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2z',
		'M5.5 15A1.5 1.5 0 0 1 4 13.5V6a2 2 0 0 1 2-2h7.5A1.5 1.5 0 0 1 15 5.5',
	],
	redo: ['M20 12a8 8 0 1 1-2.3-5.7L20 8.5', 'M20 4v4.5h-4.5'],
	done: ['M5 12.5l4.5 4.5L19 7.5'],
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
 * ボタンの中身をアイコンにし、文字の名前は、指したときと読み上げのために残す。
 * @param {HTMLButtonElement} button @param {keyof typeof PATHS} name @param {string} label
 */
export function setIcon(button, name, label) {
	button.classList.add('line-icon');
	button.replaceChildren(icon(name));
	button.title = label;
	button.setAttribute('aria-label', label);
	return button;
}
