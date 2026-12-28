/**
 * 要素を作る。文字は必ずテキストとして入れるので、HTMLとして解釈されない。
 *
 * @template {keyof HTMLElementTagNameMap} T
 * @param {T} tag
 * @param {Record<string, any>} [properties]
 * @param {...(Node | string | null | undefined)} children
 * @returns {HTMLElementTagNameMap[T]}
 */
export function element(tag, properties = {}, ...children) {
	const node = document.createElement(tag);
	for (const [name, value] of Object.entries(properties)) {
		if (name === 'dataset') Object.assign(node.dataset, value);
		else if (name in node) /** @type {any} */ (node)[name] = value;
		else node.setAttribute(name, value);
	}
	node.append(...children.filter((child) => child !== null && child !== undefined));
	return node;
}

/** @param {string} message 空なら消す。 */
export function showError(message) {
	const node = /** @type {HTMLElement} */ (document.getElementById('error'));
	node.textContent = message;
	node.hidden = message === '';
}

/**
 * 終わるまで押せないボタン。失敗は画面の上に出す。
 * @param {string} label @param {() => Promise<void>} action @param {string} [className]
 */
export function actionButton(label, action, className = '') {
	const button = element('button', { type: 'button', className }, label);
	button.addEventListener('click', () => run(button, action));
	return button;
}

/** @param {HTMLButtonElement} button @param {() => Promise<void>} action */
export async function run(button, action) {
	if (button.disabled) return;
	button.disabled = true;
	showError('');
	try {
		await action();
	} catch (error) {
		showError(error instanceof Error ? error.message : '処理に失敗しました');
	} finally {
		button.disabled = false;
	}
}

/**
 * 送信中は送れないフォーム。
 * @param {string} label @param {(data: Record<string, string>) => Promise<void>} submit
 * @param {...(Node | string | null)} children
 */
export function actionForm(label, submit, ...children) {
	const button = element('button', { className: 'primary' }, label);
	const form = element('form', { className: 'wide' }, ...children, button);
	form.addEventListener('submit', (event) => {
		event.preventDefault();
		const data = Object.fromEntries(
			[...new FormData(form)].map(([name, value]) => [name, String(value)]),
		);
		run(button, () => submit(data));
	});
	return form;
}

/** @param {string} label @param {string} name @param {string} [value] */
export function textField(label, name, value = '') {
	return element(
		'label',
		{},
		label,
		element('input', { name, value, maxLength: 200, autocomplete: 'off' }),
	);
}

/**
 * @param {string} label @param {string} name
 * @param {{id: string, label: string}[]} options @param {string} [value]
 */
export function selectField(label, name, options, value) {
	const select = element(
		'select',
		{ name },
		...options.map((option) => element('option', { value: option.id }, option.label)),
	);
	if (value !== undefined) select.value = value;
	return element('label', {}, label, select);
}
