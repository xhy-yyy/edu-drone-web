import zh from './zh-CN.js';
import en from './en-US.js';

export const locale = { value: 'zh-CN' };

export function t(key) {
  const find = messages => key.split('.').reduce((value, part) => value?.[part], messages);
  return find(locale.value === 'zh-CN' ? zh : en) ?? find(en) ?? key;
}
