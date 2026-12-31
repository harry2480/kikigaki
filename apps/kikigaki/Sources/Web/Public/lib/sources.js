import { host } from './host.js';

/** @typedef {import("../api.js").AudioSource} AudioSource */

/** @param {AudioSource} source */
export const isMicrophone = ({ kind }) => kind === 'builtInMicrophone' || kind === 'microphone';

/** 録音元を選ぶ欄に出す名前。 @param {AudioSource} source */
export function sourceLabel({ kind, name }) {
	if (kind === 'app') return `${name}の音だけ`;
	return kind === 'builtInMicrophone' && !name.includes('内蔵') ? `${name}（内蔵）` : name;
}

/**
 * 録音元を選ぶ欄に並べるもの。選んでいたものが無くなっても残す。黙ってマイクに変わると、
 * 手元の話し声を録ってしまうため。
 * @param {AudioSource[]} sources @param {AudioSource | undefined} chosen
 */
export function sourceChoices(sources, chosen) {
	const isLost = chosen && !sources.some(({ id }) => id === chosen.id);
	return [
		...sources.map((source) => ({ id: source.id, label: sourceLabel(source) })),
		...(isLost ? [{ id: chosen.id, label: `${sourceLabel(chosen)}（見つかりません）` }] : []),
	];
}

/** 選んだ録音元の説明。マイクなら空。 @param {AudioSource | undefined} source */
export function sourceHint(source) {
	const permission = host.name === 'Mac' ? '初めて選ぶと、許可を求める画面が出ます。' : '';
	switch (source?.kind) {
		case 'app':
			return `${source.name}が鳴らす音だけを録ります。マイクは使わないので、手元の話し声は入りません。ブラウザでは、ほかのタブの音も入ります。${permission}`;
		case 'system':
			return `${host.name}の中で鳴る音をすべて録ります。通知音やほかのアプリの音も入ります。マイクは使わないので、手元の話し声は入りません。${permission}`;
		default:
			return '';
	}
}

/** 音が届いていないときの案内。 @param {AudioSource | undefined} source */
export function noSoundMessage(source) {
	if (!source || isMicrophone(source)) return '音が入っていません';
	return host.name !== 'Mac'
		? '音が入っていません。音を鳴らして確かめてください。鳴らしても変わらなければ、音の出力先を確かめてください'
		: '音が入っていません。音を鳴らして確かめてください。鳴らしても変わらなければ、システム設定の「プライバシーとセキュリティ」で、Kikigakiにシステムオーディオの録音を許可してください';
}
