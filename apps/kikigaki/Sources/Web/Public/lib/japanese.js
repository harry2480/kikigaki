/**
 * かなを含む文は日本語とみなす。サーバー側の `JapaneseText` と同じ規則で、訳を待つ文かを見分ける。
 * @param {string} text
 */
export function isJapanese(text) {
	return /[\u3041-\u3096\u30A1-\u30FA\uFF66-\uFF6F\uFF71-\uFF9D]/.test(text);
}

/** この割合以上の文が日本語でなければ、訳と原文を別々のタブに出す。 */
const FOREIGN_SHARE = 0.8;

/**
 * ほとんどが日本語以外の講演か。製品名だけの文などが少し混じっても、日本語の講演とみなす。
 * @param {{text?: string}[]} segments
 */
export function isMostlyForeign(segments) {
	const texts = segments.flatMap(({ text }) => (text ? [text] : []));
	const foreign = texts.filter((text) => !isJapanese(text)).length;
	return texts.length > 0 && foreign >= texts.length * FOREIGN_SHARE;
}
