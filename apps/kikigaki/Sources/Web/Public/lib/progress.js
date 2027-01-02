/** @typedef {import("../api.js").Talk} Talk */
/** @typedef {import("../api.js").Live} Live */
/** 終わっていない処理。順番待ちなら `isWaiting`。数えられるものだけ `done` と `total` がある。
 * `minutes` は終わるまでのおよその分。見積もれなければ無い。
 * @typedef {{label: string, isWaiting: boolean, done?: number, total?: number, minutes?: number}} Work */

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
		const minutes = live.remaining.find(
			(work) => work.kind === kind && work.talkId === talk.id,
		)?.minutes;
		if (current === 'pending') return [{ label, isWaiting: true, minutes }];
		if (current !== 'processing') return [];
		return [{ label, isWaiting: false, done: count?.done, total: count?.total, minutes }];
	});
}

/** 今動いている処理。無ければundefined。 @param {Work[]} works */
export const running = (works) => works.find((work) => !work.isWaiting);

/**
 * 分けてできた講演の処理を、まとめて1つに数える。すべて終わっていればundefined。
 * @param {Talk[]} divided @param {Live} live @returns {Work | undefined}
 */
export function dividedWork(divided, live) {
	const left = divided.map((talk) => talkWorks(talk, live)).filter((works) => works.length > 0);
	if (left.length === 0) return undefined;
	// 1つでも分からなければ、全体が終わる時刻も分からない
	const minutes = Math.max(...left.flat().map((work) => work.minutes ?? Number.NaN));
	return {
		label: '分けた講演の処理',
		isWaiting: false,
		done: divided.length - left.length,
		total: divided.length,
		minutes: Number.isNaN(minutes) ? undefined : minutes,
	};
}

/** 見積もりのずれに合わせて、長いほど大まかに言う。 @param {number | undefined} minutes 切り上げた分 */
export function remainingText(minutes) {
	if (minutes === undefined) return '';
	if (minutes <= 1) return '残り1分以内';
	const rough = minutes <= 10 ? 1 : minutes <= 60 ? 5 : 10;
	const rounded = Math.ceil(minutes / rough) * rough;
	const hours = Math.floor(rounded / 60);
	const rest = rounded % 60;
	return `残り約${hours > 0 ? `${hours}時間` : ''}${rest > 0 ? `${rest}分` : ''}`;
}

/** 言葉の後ろに、分かれば残り時間を添える。 @param {string} text @param {number} [minutes] */
export const withRemaining = (text, minutes) =>
	[text, remainingText(minutes)].filter(Boolean).join('・');

/** @param {Work} work */
export function workText({ isWaiting, done, total, minutes }) {
	const state = isWaiting ? '順番待ち' : total === undefined ? '処理中' : `${total}件中${done}件`;
	return withRemaining(state, minutes);
}

/**
 * 段階の割合の増え方から、その段階が終わるまでの分を見積もる。段階が変わると測り直す。
 * @returns {(step: string, percent: number | undefined, now: number) => number | undefined}
 *   `now` はミリ秒。まだ分からなければundefined
 */
export function stepTimer() {
	/** @type {{step: string, percent: number, at: number} | undefined} */
	let first;
	return (step, percent, now) => {
		if (percent === undefined) {
			first = undefined;
			return undefined;
		}
		if (first?.step !== step || percent < first.percent) first = { step, percent, at: now };
		const moved = percent - first.percent;
		const spent = now - first.at;
		// 始まってすぐは、速さがばらつく
		if (moved < 2 || spent < 2000 || percent >= 100) return undefined;
		return Math.max(1, Math.ceil(((spent / moved) * (100 - percent)) / 60_000));
	};
}

/** 段階ごとの言葉と、何番目か。 */
const STEPS = {
	sending: { label: '音声を送っています', index: 0 },
	queued: { label: 'ほかの動画を受け取り終えるのを待っています', index: 0 },
	waiting: { label: 'インターネットにつながるまで、取り込みを保留しています', index: 0 },
	downloading: { label: 'YouTubeから音を受け取っています', index: 0 },
	received: { label: 'ほかの音声の準備が終わるのを待っています', index: 1 },
	converting: { label: '音声の形式を変えています', index: 1 },
	cutting: { label: '話している所を探しています', index: 2 },
};
const STEP_COUNT = 3;

/**
 * 音声を整えている間の言葉と割合。割合は、送るか受け取る、変える、区切るの3つを通したもの。
 * @param {keyof typeof STEPS} step @param {number} [percent] 分からなければ省く
 * @param {number} [minutes] この段階が終わるまでの分。分からなければ省く
 * @returns {{text: string, done: number, total: number}}
 */
export function preparationProgress(step, percent, minutes) {
	const { label, index } = STEPS[step];
	return {
		text: withRemaining(percent === undefined ? label : `${label} ${percent}%`, minutes),
		done: index * 100 + (percent ?? 0),
		total: STEP_COUNT * 100,
	};
}
