/**
 * 変化を受け取り続ける。切れたらブラウザが最後の番号を添えてつなぎ直す。
 *
 * @param {string} cursor
 * @param {{live: (live: import("./api.js").Live) => void,
 *   updates: (updates: import("./api.js").Updates) => void,
 *   answer: (answer: import("./api.js").Answer) => void,
 *   reset: () => void, connection: (isConnected: boolean) => void}} handlers
 */
export function listen(cursor, handlers) {
	/** @type {EventSource} */
	let source;
	let latest = cursor;
	let timer = 0;

	function connect() {
		source = new EventSource(`/events?after=${encodeURIComponent(latest)}`);
		source.addEventListener('open', () => handlers.connection(true));
		source.addEventListener('live', (event) => handlers.live(JSON.parse(event.data)));
		source.addEventListener('answer', (event) => handlers.answer(JSON.parse(event.data)));
		source.addEventListener('updates', (event) => {
			latest = event.lastEventId;
			handlers.updates(JSON.parse(event.data));
		});
		source.addEventListener('reset', (event) => {
			latest = event.lastEventId;
			handlers.reset();
		});
		source.addEventListener('error', () => {
			handlers.connection(false);
			// ブラウザがあきらめたときは、自分でつなぎ直す
			if (source.readyState === EventSource.CLOSED) {
				clearTimeout(timer);
				timer = setTimeout(connect, 2000);
			}
		});
	}

	connect();
}
