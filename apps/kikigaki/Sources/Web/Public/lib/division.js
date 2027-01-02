/**
 * 1つの録音を、いくつかの講演に分ける範囲。`first` と `last` は、文の並びの中の番号。
 * @typedef {{name: string, first: number, last: number, isRepeated: boolean, isSure: boolean}} Part
 */
/** @typedef {{position: number, seconds: number}} Sound */

/**
 * 届いた候補を、文の並びの中の番号にする。見つからない文のあるものは除く。
 * @param {import("../api.js").DivisionPart[]} found @param {{id: number}[]} segments
 * @returns {Part[]}
 */
export function partsOf(found, segments) {
	const index = new Map(segments.map(({ id }, at) => [id, at]));
	return found.flatMap(({ first, last, name, isRepeated, isSure }) => {
		const [from, to] = [index.get(first), index.get(last)];
		if (from === undefined || to === undefined || to < from) return [];
		return [{ name, first: from, last: to, isRepeated, isSure }];
	});
}

/** @param {Part[]} parts @param {number} at @param {Partial<Part>} change */
const changed = (parts, at, change) =>
	parts.map((part, index) => (index === at ? { ...part, ...change } : part));

/**
 * 始まりを変える。前の講演と重なる分は、前の講演を短くする。前の講演は、必ず1文は残す。
 * @param {Part[]} parts @param {number} at @param {number} to 始まりにする文の番号
 */
export function withStart(parts, at, to) {
	const before = parts[at - 1];
	const lowest = before ? before.first + 1 : 0;
	const first = Math.min(Math.max(to, lowest), parts[at].last);
	const result = changed(parts, at, { first });
	return before ? changed(result, at - 1, { last: Math.min(before.last, first - 1) }) : result;
}

/**
 * 終わりを変える。次の講演と重なる分は、次の講演を短くする。
 * @param {Part[]} parts @param {number} at @param {number} to 終わりにする文の番号
 * @param {number} count 文の数
 */
export function withEnd(parts, at, to, count) {
	const after = parts[at + 1];
	const highest = after ? after.last - 1 : count - 1;
	const last = Math.max(Math.min(to, highest), parts[at].first);
	const result = changed(parts, at, { last });
	return after ? changed(result, at + 1, { first: Math.max(after.first, last + 1) }) : result;
}

/** 次の講演とつなげる。間の文も入る。 @param {Part[]} parts @param {number} at */
export function joined(parts, at) {
	const next = parts[at + 1];
	if (!next) return parts;
	const { name } = parts[at];
	return changed(parts, at, { last: next.last, name: name || next.name }).filter(
		(_, index) => index !== at + 1,
	);
}

/**
 * どの講演にも入らない所。`before` は、後に続く講演の番号。
 * @param {Part[]} parts @param {number} count 文の数
 */
export function gaps(parts, count) {
	const result = [];
	let next = 0;
	for (const [before, { first, last }] of [...parts, { first: count, last: count }].entries()) {
		if (next < first) result.push({ before, first: next, last: first - 1 });
		next = last + 1;
	}
	return result;
}

/** 入らない所を、講演にする。 @param {Part[]} parts @param {ReturnType<typeof gaps>[number]} gap */
export function withGap(parts, { before, first, last }) {
	const part = { name: '', first, last, isRepeated: false, isSure: true };
	return [...parts.slice(0, before), part, ...parts.slice(before)];
}

/** 「1:02:03」「62:03」「3」(分)を秒にする。読めなければundefined。 @param {string} text */
export function secondsOf(text) {
	const normal = text.normalize('NFKC').trim();
	if (!/^\d+(:\d{1,2}){0,2}$/.test(normal)) return undefined;
	const numbers = normal.split(':').map(Number);
	if (numbers.length === 1) return numbers[0] * 60;
	return numbers.reduce((total, number) => total * 60 + number, 0);
}

/**
 * 入れた時刻に一番近い文。
 * @param {Sound[]} segments @param {number} position 録音の中の位置(秒)
 * @param {"first" | "last"} side 始まりの時刻か、終わりの時刻か
 */
export function nearest(segments, position, side) {
	let best = 0;
	let distance = Number.POSITIVE_INFINITY;
	for (const [index, { position: start, seconds }] of segments.entries()) {
		const away = Math.abs((side === 'first' ? start : start + seconds) - position);
		if (away < distance) [best, distance] = [index, away];
	}
	return best;
}

/** 文末の記号まで。英語のピリオドは、後に空白があるときだけ文末とみなす。 */
const SENTENCE = /.+?(?:[。！？!?]+[」』）)"”]*|\.+["”)]*(?=\s)|$)\s*/g;
/** 見せる長さの目安と、切れ目の無い文を切る長さ。 */
const USUAL = 100;
const LONGEST = 200;

/**
 * 講演の始まりの言葉か、終わりの言葉。文の途中で切らず、短ければ隣の文も合わせる。
 * @param {{text?: string}[]} segments @param {{first: number, last: number}} range
 * @param {"first" | "last"} side
 */
export function edgeText(segments, { first, last }, side) {
	const isStart = side === 'first';
	let text = '';
	for (let index = isStart ? first : last; index >= first && index <= last; ) {
		const next = (segments[index].text ?? '').replace(/\s+/g, ' ').trim();
		const [left, right] = isStart ? [text, next] : [next, text];
		const isSpaced = /[!-~]$/.test(left) && /^[!-~]/.test(right);
		text = left + (isSpaced ? ' ' : '') + right;
		if (text.length >= LONGEST) break;
		index += isStart ? 1 : -1;
	}
	const sentences = text.match(SENTENCE) ?? [];
	if (!isStart) sentences.reverse();
	let result = '';
	for (const sentence of sentences) {
		if (result !== '' && result.length + sentence.length > USUAL) break;
		result = isStart ? result + sentence : sentence + result;
	}
	result = result.trim();
	if (result.length <= LONGEST) return result;
	// 文末の無いまま続くときだけ、読点か空白で切る
	if (isStart) {
		const head = result.slice(0, LONGEST);
		const at = Math.max(head.lastIndexOf('、'), head.lastIndexOf(' '));
		return `${head.slice(0, at > USUAL ? at + 1 : LONGEST).trim()}…`;
	}
	const tail = result.slice(-LONGEST);
	const at = tail.search(/[、 ]/);
	return `…${tail.slice(at >= 0 && at < USUAL ? at + 1 : 0).trim()}`;
}

/** 範囲の長さ(秒)。 @param {Sound[]} segments @param {{first: number, last: number}} range */
export function lengthOf(segments, { first, last }) {
	return segments[last].position + segments[last].seconds - segments[first].position;
}

/**
 * 同じ録音を分けた講演の中での、何番目かと前後。1つしか無ければ返さない。
 * @param {Pick<import("../api.js").TalkDetail, "talk" | "siblings">} detail
 */
export function seriesOf({ talk, siblings }) {
	const index = siblings.findIndex(({ id }) => id === talk.id);
	if (index < 0 || siblings.length < 2) return undefined;
	return {
		position: `${index + 1}/${siblings.length}`,
		previous: siblings[index - 1],
		next: siblings[index + 1],
	};
}

/** 講演の区切りを探す間と、分け方を決めるまでの言葉。 @param {import("../api.js").TalkDetail} detail */
export function divisionMessage({ talk, divisionParts, divided }) {
	switch (talk.divisionStatus) {
		case 'pending':
		case 'processing':
			return {
				text: '講演の区切りを探しています',
				hint: '文字起こしと話者の見分けが終わってから探します。分け方を決めるまで、ノートは作りません。',
			};
		case 'done':
			return divisionParts.length > 1
				? {
						text: `${divisionParts.length}つの講演が見つかりました`,
						hint: '区切りを確かめて分けると、講演ごとにノートを作ります。',
					}
				: {
						text: '複数の講演は見つかりませんでした',
						hint: '区切りを自分で決めて分けることもできます。',
					};
		case 'failed':
			return { text: '講演の区切りを探せませんでした', hint: '文字起こしは残っています。' };
		case 'applied':
			return {
				text: `この録音を${divided.length}つの講演に分けました`,
				hint: 'ノートは、分けた講演ごとに作ります。この録音は元のまま残っています。',
			};
		default:
			return undefined;
	}
}
