import { locale } from './locale.js';

export const CUSTOM_KEY_SENTINEL = '__custom__';

const SPECIAL_KEY_MAP = new Map([
  [' ', ' '],
  ['space', ' '],
  ['spacebar', ' '],
  ['arrowup', 'ArrowUp'],
  ['up', 'ArrowUp'],
  ['arrowdown', 'ArrowDown'],
  ['down', 'ArrowDown'],
  ['arrowleft', 'ArrowLeft'],
  ['left', 'ArrowLeft'],
  ['arrowright', 'ArrowRight'],
  ['right', 'ArrowRight'],
  ['enter', 'Enter'],
  ['return', 'Enter'],
  ['escape', 'Escape'],
  ['esc', 'Escape'],
  ['tab', 'Tab'],
  ['backspace', 'Backspace'],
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
  if (!code) return fromKey;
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
