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
