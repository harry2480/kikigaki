import { element } from './dom.js';
import { meterValue } from './lib/format.js';

/** 音の大きさの、直前の移り変わりを棒で表す。 */
export class LevelBars {
	/** @param {number} count 棒の数 @param {string} [className] */
	constructor(count, className = '') {
		this.values = Array(count).fill(0);
		this.bars = this.values.map(() => element('span'));
		this.node = element('div', { className: `bars ${className}`, role: 'img' }, ...this.bars);
		this.#show();
	}

	/** 最近の音が、しきい値を1度でも超えたか。 @param {number} [count] */
	hasSound(count = this.values.length) {
		return this.values.slice(-count).some((value) => value > 0);
	}

	/** @param {number} level 音の大きさ(dBFS) */
	push(level) {
		this.values.push(meterValue(level));
		this.values.shift();
		this.#show();
	}

	clear() {
		this.values.fill(0);
		this.#show();
	}

	#show() {
		this.bars.forEach((bar, index) => {
			// 音が無いときも棒の位置が分かるよう、少しだけ残す
			bar.style.height = `max(3px, ${this.values[index]}%)`;
		});
		const label = this.hasSound() ? '音が入っています' : '音が入っていません';
		if (this.node.getAttribute('aria-label') !== label) this.node.setAttribute('aria-label', label);
	}
}
