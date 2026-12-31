import { element, run } from './dom.js';

/** 終わったことを、画面の下にしばらく出す。 */
export class Toast {
	constructor() {
		this.node = element('div', { className: 'toast', role: 'status', hidden: true });
		this.timer = 0;
	}

	/** @param {string} message @param {() => Promise<void>} [undo] あれば「元に戻す」を付ける */
	show(message, undo) {
		this.node.replaceChildren(element('span', {}, message));
		if (undo) {
			const button = element('button', { type: 'button' }, '元に戻す');
			button.addEventListener('click', () =>
				run(button, async () => {
					await undo();
					this.close();
				}),
			);
			this.node.append(button);
		}
		this.node.hidden = false;
		clearTimeout(this.timer);
		this.timer = setTimeout(() => this.close(), undo ? 8000 : 4000);
	}

	close() {
		clearTimeout(this.timer);
		this.node.hidden = true;
	}
}
