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
	// 講演名などを1Passwordが氏名やログインの欄と見なし、文字の上に印を重ねるのを防ぐ
	if (tag === 'input' || tag === 'textarea') node.setAttribute('data-1p-ignore', '');
	for (const [name, value] of Object.entries(properties)) {
		if (name === 'dataset') Object.assign(node.dataset, value);
		else if (name in node) /** @type {any} */ (node)[name] = value;
		else node.setAttribute(name, value);
	}
	node.append(...children.filter((child) => child !== null && child !== undefined));
	return node;
}

/** 広い画面(Mac)の配置か。境目は wide.css と同じ。 */
export const wide = matchMedia('(min-width: 900px)');

/** @param {string} message 空なら消す。 @param {Element} [near] 押した所。シートの中なら、シートに出す */
export function showError(message, near) {
	const node = /** @type {HTMLElement} */ (
		near?.closest('dialog')?.querySelector('[role=alert]') ?? document.getElementById('error')
	);
	node.textContent = message;
	node.hidden = message === '';
}

/**
 * 終わるまで押せないボタン。失敗は画面に出す。
 * @param {string} label @param {() => Promise<void>} action @param {string} [className]
 */
export function actionButton(label, action, className = 'text') {
	const button = element('button', { type: 'button', className }, label);
	button.addEventListener('click', () => run(button, action));
	return button;
}

/** @param {string} text */
export async function copyText(text) {
	try {
		await navigator.clipboard.writeText(text);
	} catch {
		throw new Error('コピーできませんでした。文章を選んでコピーしてください');
	}
}

/** @param {HTMLButtonElement} button @param {() => Promise<void>} action */
export async function run(button, action) {
	if (button.disabled) return;
	button.disabled = true;
	// 待っていることが分かるよう、押したボタンの下に動く線を出す
	button.setAttribute('aria-busy', 'true');
	showError('', button);
	try {
		await action();
	} catch (error) {
		showError(error instanceof Error ? error.message : '処理に失敗しました', button);
	} finally {
		button.disabled = false;
		button.removeAttribute('aria-busy');
	}
}

/**
 * 送信中は送れないフォーム。送るボタンも `children` に入れる。
 * @param {(data: Record<string, string>) => Promise<void>} submit
 * @param {...(Node | string | null)} children
 */
export function actionForm(submit, ...children) {
	const form = element('form', {}, ...children);
	form.addEventListener('submit', (event) => {
		event.preventDefault();
		const button = /** @type {HTMLButtonElement | null} */ (
			event.submitter ?? form.querySelector('button[type=submit]')
		);
		const data = Object.fromEntries(
			[...new FormData(form)].map(([name, value]) => [name, String(value)]),
		);
		if (button) run(button, () => submit(data));
	});
	return form;
}

/** @param {string} label @param {string} [className] */
export function submitButton(label, className = 'text') {
	return element('button', { type: 'submit', className }, label);
}

/** 印を付けるかを選ぶ欄。付けたときだけ、値が `true` になる。 @param {string} label @param {string} name @param {string} hint */
export function checkField(label, name, hint) {
	return element(
		'label',
		{ className: 'choice' },
		element('input', { type: 'checkbox', name, value: 'true' }),
		element('span', {}, label, element('span', { className: 'hint' }, hint)),
	);
}

/** @param {string | Node} label @param {string} name @param {string} [value] */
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
	const select = element('select', { name });
	setOptions(select, options, value);
	return element('label', {}, label, select);
}

/**
 * @param {HTMLSelectElement} select @param {{id: string, label: string}[]} options
 * @param {string} [value]
 */
export function setOptions(select, options, value) {
	select.replaceChildren(
		...options.map((option) => element('option', { value: option.id }, option.label)),
	);
	if (value !== undefined && options.some((option) => option.id === value)) select.value = value;
}

/** 閉じてはいけない間はtrueを返す関数。 @type {WeakMap<HTMLDialogElement, () => boolean>} */
const keepers = new WeakMap();

/**
 * 画面に重ねて出すシート。Escでも閉じ、閉じると元の場所にフォーカスが戻る。
 * @param {string} title
 * @param {{isAlert?: boolean, className?: string, onClose?: () => void, isKept?: () => boolean}} options
 *   `isKept` がtrueを返す間は、画面が切り替わっても閉じない
 * @param {...Node} children
 */
export function openSheet(
	title,
	{ isAlert = false, className = '', onClose, isKept },
	...children
) {
	const heading = element('h2', { id: 'sheet-title' }, title);
	const dialog = element(
		'dialog',
		{ className: `sheet ${className}`, 'aria-labelledby': heading.id },
		heading,
		element('p', { className: 'sheet-error', role: 'alert', hidden: true }),
		...children,
	);
	if (isKept) keepers.set(dialog, isKept);
	if (isAlert) dialog.setAttribute('role', 'alertdialog');
	dialog.addEventListener('close', () => {
		dialog.remove();
		onClose?.();
	});
	document.body.append(dialog);
	dialog.showModal();
	return dialog;
}

/** 画面の切り替えで、出ているシートを閉じる。書きかけのものは残す。 */
export function closeSheets() {
	for (const dialog of document.querySelectorAll('dialog')) {
		if (!keepers.get(dialog)?.()) dialog.close();
	}
}

/** シートを閉じるだけのボタン。 @param {string} label @param {string} [className] */
export function closeButton(label, className = 'text') {
	const button = element('button', { type: 'button', className }, label);
	button.addEventListener('click', () => button.closest('dialog')?.close());
	return button;
}

/** シートの下に並べるボタン。進む側を先に渡す。 @param {...(Node | null)} buttons */
export function sheetActions(...buttons) {
	return element('div', { className: 'sheet-actions' }, ...buttons);
}

/**
 * 取り消せない操作の前の確認。初めのフォーカスは、やめる側に置く。
 * @param {string} title @param {string} message
 * @param {{yes: string, no: string, className?: string}} labels
 * @param {() => Promise<void>} action
 * @returns {HTMLDialogElement}
 */
export function confirmSheet(title, message, { yes, no, className = '' }, action) {
	const cancel = closeButton(no);
	const dialog = openSheet(
		title,
		{ isAlert: true, className: 'alert' },
		element('p', {}, message),
		sheetActions(
			actionButton(
				yes,
				async () => {
					await action();
					dialog.close();
				},
				`main ${className}`,
			),
			cancel,
		),
	);
	cancel.focus();
	return dialog;
}
