/** Kikigakiを動かしているコンピューター。状態を読むまではMacとみなす。 */
export const host = { name: 'Mac' };

/** 話者を見分ける部品はMac用だけ。 */
export const canTellSpeakers = () => host.name === 'Mac';
