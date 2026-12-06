import { locale } from './locale.js';

export const CUSTOM_KEY_SENTINEL = '__custom__';

const SPECIAL_KEY_MAP = new Map([
  [' ', ' '],
  ['space', ' '],
  ['spacebar', ' '],
  ['空格', ' '],
  ['空格键', ' '],
  ['arrowup', 'ArrowUp'],
  ['up', 'ArrowUp'],
  ['↑', 'ArrowUp'],
  ['上', 'ArrowUp'],
  ['上键', 'ArrowUp'],
  ['上箭头', 'ArrowUp'],
  ['arrowdown', 'ArrowDown'],
  ['down', 'ArrowDown'],
  ['↓', 'ArrowDown'],
  ['下', 'ArrowDown'],
  ['下键', 'ArrowDown'],
  ['下箭头', 'ArrowDown'],
  ['arrowleft', 'ArrowLeft'],
  ['left', 'ArrowLeft'],
  ['←', 'ArrowLeft'],
  ['左', 'ArrowLeft'],
  ['左键', 'ArrowLeft'],
  ['左箭头', 'ArrowLeft'],
  ['arrowright', 'ArrowRight'],
  ['right', 'ArrowRight'],
  ['→', 'ArrowRight'],
  ['右', 'ArrowRight'],
  ['右键', 'ArrowRight'],
  ['右箭头', 'ArrowRight'],
  ['enter', 'Enter'],
  ['return', 'Enter'],
  ['回车', 'Enter'],
  ['回车键', 'Enter'],
  ['escape', 'Escape'],
  ['esc', 'Escape'],
  ['退出', 'Escape'],
  ['退出键', 'Escape'],
  ['tab', 'Tab'],
  ['backspace', 'Backspace'],
  ['退格', 'Backspace'],
  ['退格键', 'Backspace'],
  ['⌫', 'Backspace'],
  ['shift', 'Shift'],
]);

for (let i = 1; i <= 12; i++) {
  SPECIAL_KEY_MAP.set(`f${i}`, `F${i}`);
}

/**
 * 统一规范化按键值，支持空格、方向键、常用功能键、F1-F12 及任意单字符按键（a-z, 0-9 等）。
 */
export function normalizeKeyValue(raw) {
  if (typeof raw !== 'string') return '';
  if (raw === ' ') return ' ';
  const trimmed = raw.trim();
  if (!trimmed) return '';
  const lower = trimmed.toLowerCase();
  if (SPECIAL_KEY_MAP.has(lower)) return SPECIAL_KEY_MAP.get(lower);
  if (trimmed.length === 1) return lower;
  return '';
}

/**
 * 从浏览器 KeyboardEvent 解析按键；中文输入法激活时 event.key 常为 'Process'，
 * 自动回退到物理键码 event.code（全字母 A-Z、数字 0-9、小键盘、方向键、功能键、F1-F12）。
 */
export function resolveKeyboardEventKey(event) {
  const fromKey = normalizeKeyValue(event?.key);
  if (fromKey && event?.key !== 'Process' && event?.key !== 'Unidentified') {
    return fromKey;
  }
  const code = String(event?.code || '');
  if (code) {
    if (code === 'Space') return ' ';
    if (code === 'ArrowUp' || code === 'ArrowDown' || code === 'ArrowLeft' || code === 'ArrowRight') {
      return code;
    }
    if (code === 'Enter' || code === 'NumpadEnter') return 'Enter';
    if (code === 'Escape') return 'Escape';
    if (code === 'Tab') return 'Tab';
    if (code === 'Backspace') return 'Backspace';
    if (code === 'ShiftLeft' || code === 'ShiftRight') return 'Shift';
    if (/^Key([A-Z])$/.test(code)) return code.slice(3).toLowerCase();
    if (/^Digit([0-9])$/.test(code)) return code.slice(5);
    if (/^Numpad([0-9])$/.test(code)) return code.slice(6);
    if (/^F([1-9]|1[0-2])$/.test(code)) return code;
  }
  const kc = Number(event?.keyCode || event?.which || 0);
  if (kc === 38) return 'ArrowUp';
  if (kc === 40) return 'ArrowDown';
  if (kc === 37) return 'ArrowLeft';
  if (kc === 39) return 'ArrowRight';
  if (kc === 32) return ' ';
  if (kc === 13) return 'Enter';
  if (kc === 27) return 'Escape';
  if (kc === 9) return 'Tab';
  if (kc === 8) return 'Backspace';
  if (kc >= 112 && kc <= 123) return `F${kc - 111}`;
  return fromKey;
}

/**
 * 将规范化后的按键值转为友好的中/英文显示标签。
 */
export function formatKeyDisplayLabel(rawKey) {
  const key = normalizeKeyValue(rawKey);
  const isZh = locale.value === 'zh-CN';
  switch (key) {
    case ' ': return isZh ? '空格' : 'Space';
    case 'ArrowUp': return isZh ? '↑ 上箭头' : '↑ Up';
    case 'ArrowDown': return isZh ? '↓ 下箭头' : '↓ Down';
    case 'ArrowLeft': return isZh ? '← 左箭头' : '← Left';
    case 'ArrowRight': return isZh ? '→ 右箭头' : '→ Right';
    case 'Enter': return isZh ? '回车 Enter' : 'Enter';
    case 'Escape': return 'Esc';
    case 'Tab': return 'Tab';
    case 'Backspace': return isZh ? '退格 ⌫' : 'Backspace';
    case 'Shift': return 'Shift';
    default: return key.length === 1 ? key.toUpperCase() : key;
  }
}

export function getPresetKeyOptions() {
  const presets = [
    ' ',
    'ArrowUp',
    'ArrowDown',
    'ArrowLeft',
    'ArrowRight',
    'w',
    'a',
    's',
    'd',
    'b',
    'c',
    'Enter',
  ];
  return presets.map((value) => [formatKeyDisplayLabel(value), value]);
}
