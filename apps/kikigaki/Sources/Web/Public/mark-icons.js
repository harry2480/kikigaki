/** 装飾のボタンの、24×24の線だけの絵。 @type {Record<import("./lib/marks.js").Mark, string>} */
const PATHS = {
	bold: 'M7 5h6a3.5 3.5 0 0 1 0 7H7zM7 12h7a3.5 3.5 0 0 1 0 7H7z',
	italic: 'M10 5h8M6 19h8M14 5l-4 14',
	strike:
		'M4 12h16M16 7c-1-1.5-2.5-2-4-2-2.5 0-4 1.2-4 3 0 1.7 1.3 2.7 4 4M8 17c1 1.5 2.5 2 4 2 2.5 0 4-1.2 4-3 0-.4-.1-.8-.3-1.2',
	heading: 'M6 5v14M18 5v14M6 12h12',
	bullets: 'M9 6h11M9 12h11M9 18h11M4 6h.01M4 12h.01M4 18h.01',
	numbers: 'M10 6h10M10 12h10M10 18h10M4 4.5L5.5 4v5M3.5 15.5c.5-1.5 3-1.5 2.5.5L3.5 20H6.5',
	tasks: 'M3.5 4h4v4h-4zM3 16.5L5 18.5l3.5-4M12 6h8M12 12h8M12 18h8',
	quote: 'M5 5v14M10 8h10M10 12h10M10 16h7',
	code: 'M8 7l-5 5 5 5M16 7l5 5-5 5',
	link: 'M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1',
};

const SVG = 'http://www.w3.org/2000/svg';

/** 意味は、ボタンの `aria-label` で伝える。 @param {import("./lib/marks.js").Mark} mark */
export function markIcon(mark) {
	const svg = document.createElementNS(SVG, 'svg');
	svg.setAttribute('viewBox', '0 0 24 24');
	svg.setAttribute('aria-hidden', 'true');
	const path = document.createElementNS(SVG, 'path');
	path.setAttribute('d', PATHS[mark]);
	svg.append(path);
	return svg;
}
