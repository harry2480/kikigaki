/**
 * サーバーから受け取る形。元は Sources/Web/Responses.swift。値が無い項目は省かれる。
 *
 * @typedef {"pending" | "processing" | "done" | "failed"} Status
 * @typedef {{state: "stopped" | "recording" | "paused", label: string, talkId: number | undefined,
 *   talkName: string, language: string | undefined, microphone: string | undefined, seconds: number,
 *   level: number, warnings: {id: string, message: string}[], unfinishedSegments: number,
 *   unfinishedTranslations: number, unfinishedNotes: number, isSuspended: boolean}} Live
 * @typedef {{cursor: string, live: Live,
 *   microphones: {id: string, name: string, isBuiltIn: boolean}[],
 *   languages: {id: string, label: string}[],
 *   checks: {id: string, label: string, ok: boolean | undefined, message: string}[],
 *   isOwnerRegistered: boolean, isLocal: boolean}} State
 * @typedef {{id: number, talkId: number, position: number, at: string, text: string | undefined,
 *   status: Status, translation: string | undefined, translationStatus: Status | undefined}} Segment
 * @typedef {{id: number, position: number, pausedAt: string, resumedAt: string | undefined}} Pause
 * @typedef {{id: number, name: string, displayName: string, language: string,
 *   languageLabel: string, startedAt: string, seconds: number | undefined, noteStatus: Status | undefined,
 *   noteStatusLabel: string, hasNote: boolean, pauses: Pause[]}} Talk
 * @typedef {{talk: Talk, segments: Segment[], note: string | undefined}} TalkDetail
 * @typedef {{segments: Segment[], talks: Talk[], hasDigests: boolean}} Updates
 * @typedef {{id: number, heard: string, written: string, note: string}} Term
 * @typedef {{id: number, talkIds: number[], body: string | undefined, createdAt: string,
 *   status: Status, statusLabel: string}} Digest
 */

/**
 * @param {string} method @param {string} path @param {unknown} [body]
 * @returns {Promise<any>}
 */
async function call(method, path, body) {
	let response;
	try {
		response = await fetch(path, {
			method,
			headers: body === undefined ? {} : { 'Content-Type': 'application/json' },
			body: body === undefined ? undefined : JSON.stringify(body),
		});
	} catch {
		throw new Error('Macにつながりません');
	}
	if (response.status === 204) return null;
	const result = await response.json().catch(() => null);
	if (!response.ok) throw new Error(result?.message ?? '処理に失敗しました');
	return result;
}

/** @typedef {{name: string, language: string}} TalkInput */
/** @typedef {{heard: string, written: string, note: string}} TermInput */

export const api = {
	/** @returns {Promise<State>} */
	state: () => call('GET', '/api/state'),
	/** @param {string} microphone @returns {Promise<{level: number}>} */
	check: (microphone) => call('POST', '/api/check', { microphone }),
	registerOwner: () => call('POST', '/api/owner'),
	/** @param {TalkInput & {microphone: string}} input @returns {Promise<Live>} */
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
	/** @returns {Promise<Talk[]>} */
	talks: () => call('GET', '/api/talks'),
	/** @param {number} id @returns {Promise<TalkDetail>} */
	talk: (id) => call('GET', `/api/talks/${id}`),
	/** @param {number} id @param {TalkInput} input @returns {Promise<TalkDetail>} */
	rename: (id, input) => call('PATCH', `/api/talks/${id}`, input),
	/** @param {number} id @param {boolean} remake */
	retry: (id, remake) => call('POST', `/api/talks/${id}/retry`, { remake }),
	/** @param {number} id @param {number} segmentId @returns {Promise<Talk>} */
	split: (id, segmentId) => call('POST', `/api/talks/${id}/split`, { segmentId }),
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
