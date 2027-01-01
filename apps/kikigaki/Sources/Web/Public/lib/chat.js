/**
 * 質問の欄で、このキーで送るか。Enterで送り、Shift+Enterで改行する。⌘かCtrlとEnterでは、いつも送る。
 * スマホでは、Enterを改行に使い、ボタンで送る。
 * @param {Pick<KeyboardEvent, "key" | "keyCode" | "isComposing" | "shiftKey" | "altKey" | "metaKey" | "ctrlKey">} event
 * @param {boolean} isTouch
 */
export function isSend(event, isTouch) {
	// 変換を決めるEnterでは送らない。Safariでは isComposing が先にfalseになる
	if (event.key !== 'Enter' || event.isComposing || event.keyCode === 229) return false;
	if (event.metaKey || event.ctrlKey) return true;
	return !isTouch && !event.shiftKey && !event.altKey;
}

/**
 * 答え終わっていない質問か。
 * @param {Pick<import("../api.js").Question, "status">} question
 */
export const isUnfinished = ({ status }) => status === 'pending' || status === 'processing';

/**
 * 続けて聞けそうな質問の候補。最後の質問に答え終わっているときだけ出す。
 * @param {Pick<import("../api.js").Question, "status" | "isStopped" | "suggestions">[]} questions 古い順
 * @returns {string[]}
 */
export function smartReplies(questions) {
	const last = questions.at(-1);
	return last?.status === 'done' && !last.isStopped ? last.suggestions : [];
}

/**
 * 止めるボタンで止める質問。答えている途中のものが先で、次が順番を待つ一番古いもの。
 * @template {Pick<import("../api.js").Question, "status">} T
 * @param {T[]} questions 古い順
 */
export const stoppable = (questions) =>
	questions.find(({ status }) => status === 'processing') ?? questions.find(isUnfinished);

/** 質問に入れる、選んだ文字の長さ。 */
const quoteLimit = 500;

/**
 * 選んだ文字についての質問。何も選んでいなければ空。
 * @param {string} text @param {string} [time] 選んだ発言の時刻。同じ言い回しがほかにあっても、所が分かるようにする
 */
export function questionAbout(text, time) {
	const characters = [...text.replace(/\s+/g, ' ').trim()];
	if (characters.length === 0) return '';
	const quote =
		characters.length > quoteLimit
			? `${characters.slice(0, quoteLimit).join('')}…`
			: characters.join('');
	return `「${quote}」${time ? `（${time}の発言）` : ''}について教えてください`;
}
