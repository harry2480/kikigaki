/**
 * サーバーから受け取る形。元は Sources/Web/Responses.swift。値が無い項目は省かれる。
 *
 * @typedef {"pending" | "processing" | "done" | "failed"} Status
 * @typedef {{state: "stopped" | "recording" | "paused", label: string, talkId: number | undefined,
 *   talkName: string, language: string | undefined, source: string | undefined, seconds: number,
 *   level: number, draft: Draft | undefined, warnings: {id: string, message: string}[], unfinishedSegments: number,
 *   unfinishedTranslations: number, unfinishedNotes: number,
 *   works: {talkId: number, kind: string, done: number, total: number}[],
 *   remaining: {talkId: number, kind: string, minutes: number}[],
 *   preparation: Preparation | undefined, imports: Import[], behindSeconds: number | undefined, isSuspended: boolean}} Live
 * @typedef {{step: "queued" | "waiting" | "downloading" | "received" | "converting" | "cutting", percent: number | undefined}} Preparation
 * @typedef {{id: number, title: string, preparation: Preparation | undefined, talkId: number | undefined, problem: string | undefined, isResuming: boolean}} Import 裏で進める取り込みと、その結果
 * @typedef {{talkId: number, position: number, at: string, text: string}} Draft
 * @typedef {{cursor: string, live: Live,
 *   sources: AudioSource[],
 *   languages: {id: string, label: string}[],
 *   checks: {id: string, label: string, ok: boolean | undefined, message: string}[],
 *   isOwnerRegistered: boolean, host: string, isLocal: boolean, pageVersion: string}} State
 * @typedef {{id: number, talkId: number, position: number, seconds: number, at: string, text: string | undefined,
 *   original: string | undefined, speaker: number | undefined, status: Status, translation: string | undefined, translationStatus: Status | undefined,
 *   whole: number | undefined, doubts: Doubt[]}} Segment `whole` は、分けた文の、分ける前の始まり
 * @typedef {{id: number, phrase: string, candidates: string[], reason: string, isChecked: boolean,
 *   isAutomatic: boolean}} Doubt `isAutomatic` は、アプリが自動で直した所
 * @typedef {{id: number, position: number, pausedAt: string, resumedAt: string | undefined}} Pause
 * @typedef {{id: number, position: number, takenAt: string}} Photo
 * @typedef {{number: number, name: string, displayName: string}} Speaker
 * @typedef {{number: number} | {name: string}} SpeakerChoice 今いる話者か、名前で足す話者
 * @typedef {{id: string, name: string, kind: 'builtInMicrophone' | 'microphone' | 'app' | 'system' | 'broadcast' | 'broadcastFromStart'}} AudioSource
 * @typedef {{id: number, text: string, answer: string | undefined, isStopped: boolean,
 *   suggestions: string[], createdAt: string, status: Status}} Question
 * @typedef {{id: number, name: string, displayName: string, language: string,
 *   languageLabel: string, startedAt: string, seconds: number | undefined, noteStatus: Status | undefined,
 *   noteStatusLabel: string, hasNote: boolean, isNoteOutdated: boolean,
 *   speakerStatus: Status | undefined, doubtStatus: Status | undefined,
 *   divisionStatus: Status | "applied" | undefined, originId: number | undefined, speakers: Speaker[], start: number, pauses: Pause[], photos: Photo[]}} Talk
 * @typedef {{first: number, last: number, name: string, isRepeated: boolean, isSure: boolean}} DivisionPart 1つの講演の、初めと終わりの文の番号
 * @typedef {{talk: Talk, segments: Segment[], note: string | undefined, divisionParts: DivisionPart[], divided: Talk[], origin: Talk | undefined, siblings: Talk[], videoUrl: string | undefined}} TalkDetail
 * @typedef {{questionId: number, talkId: number, text: string}} Answer 作っている途中の答え
 * @typedef {{segments: Segment[], removedSegments: number[], talks: Talk[], removedTalks: number[], hasDigests: boolean, questionTalks: number[]}} Updates
 * @typedef {{id: number, heard: string, written: string, note: string}} Term
 * @typedef {{id: number, talkIds: number[], body: string | undefined, createdAt: string,
 *   status: Status, statusLabel: string}} Digest
 */

/** サーバーが断った要求。 */
import { host } from './lib/host.js';

export class ApiError extends Error {
	/**
	 * @param {string} message @param {number} status
	 * @param {import("./lib/imports.js").Known} [known] 取り込み済みで断られたときの、前の音
	 */
	constructor(message, status, known) {
		super(message);
		this.status = status;
		this.known = known;
	}
}

/**
 * @param {string} method @param {string} path @param {unknown} [body]
 * @returns {Promise<any>}
 */
async function call(method, path, body) {
	const isFile = body instanceof Blob;
	let response;
	try {
		response = await fetch(path, {
			method,
			headers: body === undefined || isFile ? {} : { 'Content-Type': 'application/json' },
			body: body === undefined || isFile ? body : JSON.stringify(body),
		});
	} catch {
		throw new Error(`${host.name}につながりません`);
	}
	if (response.status === 204) return null;
	const result = await response.json().catch(() => null);
	if (!response.ok) {
		throw new ApiError(result?.message ?? '処理に失敗しました', response.status, result?.known);
	}
	return result;
}

/**
 * ファイルを送る。`fetch` では送った割合が分からないので、こちらを使う。
 * @param {string} path @param {Blob} body @param {(percent: number) => void} onSent
 * @returns {Promise<any>}
 */
function upload(path, body, onSent) {
	return new Promise((resolve, reject) => {
		const request = new XMLHttpRequest();
		request.open('POST', path);
		request.responseType = 'json';
		request.upload.addEventListener('progress', (event) => {
			if (event.lengthComputable) onSent(Math.floor((event.loaded / event.total) * 100));
		});
		request.addEventListener('load', () => {
			const { status, response } = request;
			if (status >= 200 && status < 300) resolve(response);
			else reject(new ApiError(response?.message ?? '処理に失敗しました', status, response?.known));
		});
		request.addEventListener('error', () => reject(new Error(`${host.name}につながりません`)));
		request.addEventListener('abort', () => reject(new Error(`${host.name}につながりません`)));
		request.send(body);
	});
}

/** @typedef {{name: string, language: string}} TalkInput */
/** @typedef {{heard: string, written: string, note: string}} TermInput */

export const api = {
	/** @returns {Promise<State>} */
	state: () => call('GET', '/api/state'),
	/** @param {string} source @returns {Promise<{level: number}>} */
	check: (source) => call('POST', '/api/check', { source }),
	registerOwner: () => call('POST', '/api/owner'),
	/** @param {TalkInput & {source: string}} input @returns {Promise<Live>} */
	start: (input) => call('POST', '/api/record/start', input),
	/** @returns {Promise<Live>} */
	pause: () => call('POST', '/api/record/pause'),
	/** @returns {Promise<Live>} */
	resume: () => call('POST', '/api/record/resume'),
	/** 「次の講演」を押した位置を覚える。 @returns {Promise<{mark: number}>} */
	mark: () => call('POST', '/api/record/mark'),
	/** @param {number} mark */
	unmark: (mark) => call('POST', '/api/record/unmark', { mark }),
	/** @param {TalkInput & {mark: number}} input @returns {Promise<Live>} */
	next: (input) => call('POST', '/api/record/next', input),
	/** @returns {Promise<Live>} */
	stop: () => call('POST', '/api/record/stop'),
	/** @param {boolean} suspended @returns {Promise<Live>} */
	suspend: (suspended) => call('POST', '/api/suspend', { suspended }),
	/** @param {{url: string, name: string, language: string, fromStart: boolean, manyTalks: boolean, again: boolean}} input @returns {Promise<{started: "recording" | "importing"}>} */
	openVideo: (input) => call('POST', '/api/videos', input),
	/** 始める前に、題名や長さを調べる。数秒かかる。 @param {string} url @returns {Promise<import("./lib/video.js").VideoInfo>} */
	videoInfo: (url) => call('POST', '/api/videos/info', { url }),
	/** @returns {Promise<{version: string | undefined, isUpdating: boolean, problem: string | undefined}>} */
	videoTool: () => call('GET', '/api/videos/tool'),
	/** 裏で始めるだけで、終わるのを待たない。 @returns {Promise<void>} */
	updateVideoTool: () => call('POST', '/api/videos/tool'),
	/** 受け取りをやめるか、失敗の知らせを閉じる。 @param {number} id @returns {Promise<void>} */
	cancelVideo: (id) => call('DELETE', `/api/videos/${id}`),
	/** @returns {Promise<Talk[]>} */
	talks: () => call('GET', '/api/talks'),
	/** @param {number} id @returns {Promise<TalkDetail>} */
	talk: (id) => call('GET', `/api/talks/${id}`),
	/** @param {number} id @param {TalkInput} input @returns {Promise<TalkDetail>} */
	rename: (id, input) => call('PATCH', `/api/talks/${id}`, input),
	/** 1つでも消せなければ、何も消さない。 @param {number[]} talkIds */
	deleteTalks: (talkIds) => call('POST', '/api/talks/delete', { talkIds }),
	/** @param {number} id @param {boolean} remake */
	retry: (id, remake) => call('POST', `/api/talks/${id}/retry`, { remake }),
	/** @param {number} id @param {number} segmentId @returns {Promise<Talk>} */
	split: (id, segmentId) => call('POST', `/api/talks/${id}/split`, { segmentId }),
	/** 録音に入っている、複数の講演の区切りを探す。 @param {number} id */
	findDivision: (id) => call('POST', `/api/talks/${id}/division`),
	/** 分けずに、1つの講演として使う。 @param {number} id */
	dismissDivision: (id) => call('DELETE', `/api/talks/${id}/division`),
	/** @param {number} id @param {{first: number, last: number, name: string}[]} parts @returns {Promise<Talk[]>} */
	divide: (id, parts) => call('PUT', `/api/talks/${id}/division`, { parts }),
	/** 分けた講演を消し、分ける前に戻す。 @param {number} id */
	undoDivision: (id) => call('POST', `/api/talks/${id}/division/undo`),
	/** 話者を付ける。 @param {number} id */
	identifySpeakers: (id) => call('POST', `/api/talks/${id}/speakers`),
	/** 空の名前なら、初めの名前に戻す。 @param {number} id @param {number} number @param {string} name */
	renameSpeaker: (id, number, name) =>
		call('PATCH', `/api/talks/${id}/speakers/${number}`, { name }),
	/**
	 * 文を直す。`text` を省くと、機械が文字にした文に戻す。
	 * @param {number} id @param {{text?: string, base: string}} input `base` は直し始めたときの文
	 */
	editSegment: (id, input) => call('PATCH', `/api/segments/${id}`, input),
	/** 文を消す。戻すには `editSegment` を使う。 @param {number} id @param {string} base 今の文 */
	deleteSegment: (id, base) => call('DELETE', `/api/segments/${id}`, { base }),
	/** 見積もった位置に近い、声の切れ目。 @param {number} id @param {number} at @returns {Promise<{at: number}>} */
	quietPoint: (id, at) => call('GET', `/api/segments/${id}/quiet?at=${at}`),
	/**
	 * 文を2つに分け、後ろの文の番号を返す。
	 * @param {number} id @param {{first: string, base: string, at: number}} input `first` は前に残す文
	 * @returns {Promise<{id: number}>}
	 */
	splitSegment: (id, input) => call('POST', `/api/segments/${id}/split`, input),
	/** 分けた文の始まりを動かす。 @param {number} id @param {number} at */
	moveSegmentStart: (id, at) => call('PATCH', `/api/segments/${id}/start`, { at }),
	/** 分けた文を、前の文につないで戻す。 @param {number} id */
	joinSegment: (id) => call('POST', `/api/segments/${id}/join`),
	/** 文の話者を替える。 @param {number} id @param {number[]} segmentIds @param {SpeakerChoice} choice */
	assignSpeaker: (id, segmentIds, choice) =>
		call('PUT', `/api/talks/${id}/segments/speaker`, { segmentIds, ...choice }),
	/** 聞き取りが怪しい所を探す。 @param {number} id */
	findDoubts: (id) => call('POST', `/api/talks/${id}/doubts`),
	/** 自動の直しを戻す。戻せた数を返す。 @param {number} id @param {number[]} ids @returns {Promise<{undone: number}>} */
	undoFixes: (id, ids) => call('POST', `/api/talks/${id}/doubts/undo`, { ids }),
	/**
	 * いくつかの文と、怪しい所を確かめた印を、まとめて変える。1つでもできなければ、何も変えない。
	 * @param {number} id
	 * @param {{edits: {id: number, text?: string, base: string}[], checked: number[], reopened: number[]}} input
	 */
	changeSegments: (id, input) => call('PATCH', `/api/talks/${id}/segments`, input),
	/** @param {number} id @param {string} language @returns {Promise<Talk>} */
	reprocess: (id, language) => call('POST', `/api/talks/${id}/reprocess`, { language }),
	/** 前に取り込んだファイルか。 @param {string} key @returns {Promise<{known?: import("./lib/imports.js").Known}>} */
	knownFile: (key) => call('POST', '/api/import/known', { key }),
	/**
	 * 並んだ順につなぎ、1つの講演にする。
	 * @param {File[]} files @param {TalkInput & {manyTalks: boolean, again: boolean}} input
	 * @param {(string | undefined)[]} keys ファイルの見分け @param {(percent: number) => void} onSent 送った割合
	 * @returns {Promise<Talk>}
	 */
	importAudio: (files, input, keys, onSent) =>
		upload(
			// サーバーは「+」を空白に戻さない
			`/api/import?${String(
				new URLSearchParams([
					...Object.entries(input).map(([name, value]) => [name, String(value)]),
					...files.map((file) => ['file', file.name]),
					...keys.flatMap((key) => (key === undefined ? [] : [['key', key]])),
					['sizes', files.map((file) => file.size).join()],
					['endedAt', String(files[0].lastModified)],
				]),
			).replaceAll('+', '%20')}`,
			new Blob(files),
			onSent,
		),
	/** @param {number} id @returns {Promise<Question[]>} */
	questions: (id) => call('GET', `/api/talks/${id}/questions`),
	/** @param {number} id @param {string} text @returns {Promise<Question>} */
	ask: (id, text) => call('POST', `/api/talks/${id}/questions`, { text }),
	/** 講演の質問と答えをすべて消す。 @param {number} id */
	clearQuestions: (id) => call('DELETE', `/api/talks/${id}/questions`),
	/** 答えるのをやめる。 @param {number} questionId @returns {Promise<Question>} */
	stopQuestion: (questionId) => call('POST', `/api/questions/${questionId}/stop`),
	/** もう一度答える。 @param {number} questionId @returns {Promise<Question>} */
	redoQuestion: (questionId) => call('POST', `/api/questions/${questionId}/redo`),
	/** 最後の質問を書き直す。 @param {number} questionId @param {string} text @returns {Promise<Question>} */
	rewriteQuestion: (questionId, text) => call('PATCH', `/api/questions/${questionId}`, { text }),
	/** @param {number} id */
	deletePhoto: (id) => call('DELETE', `/api/photos/${id}`),
	/** @returns {Promise<Digest[]>} */
	digests: () => call('GET', '/api/digests'),
	/** @param {number[]} talkIds @returns {Promise<Digest>} */
	createDigest: (talkIds) => call('POST', '/api/digests', { talkIds }),
	/** @returns {Promise<Term[]>} */
	terms: () => call('GET', '/api/terms'),
	/** @param {TermInput} input @returns {Promise<Term>} */
	createTerm: (input) => call('POST', '/api/terms', input),
	/** @param {number} id @param {TermInput} input */
	updateTerm: (id, input) => call('PATCH', `/api/terms/${id}`, input),
	/** @param {number} id */
	deleteTerm: (id) => call('DELETE', `/api/terms/${id}`),
};
