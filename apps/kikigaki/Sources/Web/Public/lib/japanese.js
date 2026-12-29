/**
 * かなを含む文は日本語とみなす。サーバー側の `JapaneseText` と同じ規則で、訳を待つ文かを見分ける。
 * @param {string} text
 */
export function isJapanese(text) {
	return /[\u3041-\u3096\u30A1-\u30FA\uFF66-\uFF6F\uFF71-\uFF9D]/.test(text);
}
