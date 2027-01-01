/** @typedef {import("../api.js").Talk} Talk */
/** @typedef {import("../api.js").Live} Live */
/** 終わっていない処理。順番待ちなら `isWaiting`。数えられるものだけ `done` と `total` がある。
 * @typedef {{label: string, isWaiting: boolean, done?: number, total?: number}} Work */

/** 数を添えられない処理は `status` から知る。 @type {{kind: string, label: string, status?: (talk: Talk) => string | undefined}[]} */
const KINDS = [
	{ kind: 'transcription', label: '文字起こし' },
	{ kind: 'translation', label: '翻訳' },
	{ kind: 'speakers', label: '話者の見分け', status: (talk) => talk.speakerStatus },
	{ kind: 'division', label: '講演の区切り探し', status: (talk) => talk.divisionStatus },
	{ kind: 'doubts', label: '怪しい所の確認', status: (talk) => talk.doubtStatus },
	{ kind: 'note', label: 'ノート作成', status: (talk) => talk.noteStatus },
];

/** 終わった講演の、まだ終わっていない処理。処理する順に並べる。 @param {Talk} talk @param {Live} live @returns {Work[]} */
export function talkWorks(talk, live) {
	// 分けた後の元の録音では、処理を進めない
	if (talk.seconds === undefined || talk.divisionStatus === 'applied') return [];
	return KINDS.flatMap(({ kind, label, status }) => {
		// 分け方が決まるまで、順番が来ない
		const isHeld = kind === 'doubts' || kind === 'note';
		if (isHeld && talk.divisionStatus && status?.(talk) === 'pending') return [];
		const count = live.works.find((work) => work.kind === kind && work.talkId === talk.id);
		const current = status ? status(talk) : count && 'processing';
		if (current === 'pending') return [{ label, isWaiting: true }];
		if (current !== 'processing') return [];
		return [{ label, isWaiting: false, done: count?.done, total: count?.total }];
	});
}

/** 今動いている処理。無ければundefined。 @param {Work[]} works */
export const running = (works) => works.find((work) => !work.isWaiting);

/** @param {Work} work */
export function workText({ isWaiting, done, total }) {
	if (isWaiting) return '順番待ち';
	return total === undefined ? '処理中' : `${total}件中${done}件`;
}

/** 段階ごとの言葉と、何番目か。 */
const STEPS = {
	sending: { label: '音声を送っています', index: 0 },
	downloading: { label: 'YouTubeから音を受け取っています', index: 0 },
	converting: { label: '音声の形式を変えています', index: 1 },
	cutting: { label: '話している所を探しています', index: 2 },
};
const STEP_COUNT = 3;

/**
 * 音声を整えている間の言葉と割合。割合は、送るか受け取る、変える、区切るの3つを通したもの。
 * @param {keyof typeof STEPS} step @param {number} [percent] 分からなければ省く
 * @returns {{text: string, done: number, total: number}}
 */
export function preparationProgress(step, percent) {
	const { label, index } = STEPS[step];
	return {
		text: percent === undefined ? label : `${label} ${percent}%`,
		done: index * 100 + (percent ?? 0),
		total: STEP_COUNT * 100,
	};
}
