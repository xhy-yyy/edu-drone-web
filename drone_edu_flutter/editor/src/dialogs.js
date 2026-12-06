import * as Blockly from 'blockly/core';
import { locale } from './locale.js';
import {
  formatKeyDisplayLabel,
  normalizeKeyValue,
  resolveKeyboardEventKey,
} from './keys.js';

const STYLE_ID = 'edu-blockly-dialog-style';
let activeOverlay = null;
let activeKeyPickerHandler = null;
let installed = false;

function isZh() {
  return locale.value === 'zh-CN';
}

function ensureStyles() {
  if (typeof document === 'undefined' || document.getElementById(STYLE_ID)) return;
  const style = document.createElement('style');
  style.id = STYLE_ID;
  style.textContent = `
    /* Sky-blue inline input & dropdown polish (Desktop + Touch) */
    .blocklyHtmlInput {
      border-radius: 8px !important;
      border: 2px solid #0EA5E9 !important;
      background: #FFFFFF !important;
      color: #0F2942 !important;
      font-family: "Microsoft YaHei UI", "PingFang SC", sans-serif !important;
      font-weight: 700 !important;
      box-shadow: 0 3px 10px rgba(2, 132, 199, 0.22) !important;
      outline: none !important;
      padding: 0 4px !important;
    }
    .blocklyDropDownDiv {
      border-radius: 12px !important;
      border: 1px solid #BAE6FD !important;
      box-shadow: 0 10px 26px rgba(15, 41, 66, 0.16) !important;
      overflow: hidden !important;
    }
    .blocklyMenuItem {
      font-family: "Microsoft YaHei UI", "PingFang SC", sans-serif !important;
      font-weight: 600 !important;
      border-radius: 6px !important;
    }

    /* Compact modal overlay */
    .edu-dlg-backdrop {
      position: fixed;
      inset: 0;
      z-index: 99999;
      display: flex;
      align-items: center;
      justify-content: center;
      padding: 10px;
      background: rgba(15, 41, 66, 0.28);
      box-sizing: border-box;
      font-family: "Microsoft YaHei UI", "Microsoft YaHei", "PingFang SC", sans-serif;
      -webkit-tap-highlight-color: transparent;
      animation: eduDlgFade 0.12s ease-out;
    }
    @keyframes eduDlgFade {
      from { opacity: 0; }
      to { opacity: 1; }
    }
    .edu-dlg-card {
      width: 248px;
      max-width: calc(100vw - 24px);
      background: linear-gradient(165deg, #FFFFFF 0%, #F4FAFF 100%);
      border: 1.5px solid #CBE7F9;
      border-radius: 16px;
      box-shadow: 0 14px 36px rgba(14, 116, 184, 0.22), 0 2px 6px rgba(15, 41, 66, 0.08);
      padding: 11px 12px 12px;
      box-sizing: border-box;
      color: #0F2942;
      user-select: none;
      -webkit-user-select: none;
    }
    .edu-dlg-card.edu-dlg-text {
      width: 296px;
    }
    .edu-dlg-head {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 8px;
      margin-bottom: 8px;
    }
    .edu-dlg-title {
      font-size: 13px;
      font-weight: 800;
      color: #0F2942;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }
    .edu-dlg-close {
      width: 24px;
      height: 24px;
      border: none;
      border-radius: 8px;
      background: #EDF6FD;
      color: #64748B;
      font-size: 15px;
      line-height: 1;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      cursor: pointer;
      touch-action: manipulation;
      flex-shrink: 0;
    }
    .edu-dlg-close:active {
      background: #DBEFFE;
      color: #0F2942;
    }

    /* Numeric value display bar */
    .edu-num-display {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 6px;
      height: 38px;
      padding: 0 6px 0 12px;
      margin-bottom: 8px;
      background: #FFFFFF;
      border: 1.5px solid #7DD3FC;
      border-radius: 11px;
      box-shadow: inset 0 1px 3px rgba(14, 116, 184, 0.06);
    }
    .edu-num-value {
      flex: 1;
      min-width: 0;
      font-size: 19px;
      font-weight: 800;
      letter-spacing: 0.3px;
      font-variant-numeric: tabular-nums;
      color: #0F2942;
      overflow: hidden;
      text-overflow: ellipsis;
      white-space: nowrap;
    }
    .edu-num-value.is-fresh span {
      background: #E0F2FE;
      color: #0369A1;
      padding: 1px 6px;
      border-radius: 6px;
    }
    .edu-num-mini-btn {
      height: 26px;
      min-width: 28px;
      padding: 0 7px;
      border: 1px solid #D5ECF9;
      border-radius: 7px;
      background: #F4FAFF;
      color: #475569;
      font-size: 12px;
      font-weight: 700;
      cursor: pointer;
      touch-action: manipulation;
      flex-shrink: 0;
    }
    .edu-num-mini-btn:active {
      background: #E0F2FE;
      color: #0284C7;
    }

    /* Compact 4x3 tactile numeric keypad */
    .edu-num-grid {
      display: grid;
      grid-template-columns: repeat(3, 1fr);
      gap: 6px;
      margin-bottom: 9px;
    }
    .edu-num-key {
      height: 35px;
      border: 1px solid #D8ECFA;
      border-radius: 10px;
      background: #FFFFFF;
      color: #0F2942;
      font-size: 16px;
      font-weight: 800;
      font-variant-numeric: tabular-nums;
      cursor: pointer;
      touch-action: manipulation;
      box-shadow: 0 1px 2px rgba(15, 41, 66, 0.05);
      display: flex;
      align-items: center;
      justify-content: center;
    }
    .edu-num-key:active {
      background: #E0F2FE;
      border-color: #7DD3FC;
      transform: scale(0.97);
    }
    .edu-num-key.is-fn {
      background: #F1F8FE;
      color: #334155;
      font-size: 15px;
    }

    /* Text prompt input */
    .edu-dlg-input {
      width: 100%;
      height: 38px;
      padding: 0 11px;
      margin-bottom: 10px;
      border: 1.5px solid #7DD3FC;
      border-radius: 10px;
      background: #FFFFFF;
      color: #0F2942;
      font-size: 14px;
      font-weight: 600;
      box-sizing: border-box;
      outline: none;
      user-select: text;
      -webkit-user-select: text;
    }
    .edu-dlg-input:focus {
      border-color: #0284C7;
      box-shadow: 0 0 0 3px rgba(14, 165, 233, 0.16);
    }
    .edu-dlg-msg {
      font-size: 13px;
      line-height: 1.45;
      color: #334155;
      margin-bottom: 12px;
      word-break: break-word;
    }
    .edu-num-hint {
      font-size: 11px;
      font-weight: 600;
      color: #0369A1;
      background: #F0F9FF;
      border: 1px solid #D5ECF9;
      border-radius: 7px;
      padding: 4px 8px;
      margin: -2px 0 8px;
      line-height: 1.35;
    }

    /* Action buttons */
    .edu-dlg-actions {
      display: flex;
      gap: 7px;
    }
    .edu-dlg-btn {
      flex: 1;
      height: 34px;
      border-radius: 10px;
      border: 1px solid #CFE8F8;
      background: #FFFFFF;
      color: #475569;
      font-size: 13px;
      font-weight: 700;
      cursor: pointer;
      touch-action: manipulation;
    }
    .edu-dlg-btn:active {
      background: #F1F5F9;
    }
    .edu-dlg-btn.is-primary {
      border: none;
      background: linear-gradient(135deg, #0EA5E9 0%, #0284C7 100%);
      color: #FFFFFF;
      box-shadow: 0 3px 10px rgba(2, 132, 199, 0.28);
    }
    .edu-dlg-btn.is-primary:active {
      filter: brightness(0.95);
    }

    /* Custom key picker modal */
    .edu-dlg-card.edu-dlg-key {
      width: 344px;
      max-height: calc(100vh - 20px);
      overflow-y: auto;
    }
    .edu-key-capture {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
      padding: 9px 11px;
      margin-bottom: 8px;
      border-radius: 11px;
      background: #F0F9FF;
      border: 1.5px dashed #38BDF8;
      outline: none;
      cursor: pointer;
    }
    .edu-key-capture:focus {
      border-style: solid;
      border-color: #0284C7;
      box-shadow: 0 0 0 3px rgba(14, 165, 233, 0.18);
    }
    .edu-key-badge {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      min-width: 58px;
      padding: 5px 10px;
      border-radius: 8px;
      background: linear-gradient(135deg, #0EA5E9 0%, #0284C7 100%);
      color: #FFFFFF;
      font-size: 13px;
      font-weight: 800;
      box-shadow: 0 2px 8px rgba(2, 132, 199, 0.25);
      flex-shrink: 0;
    }
    .edu-key-tip {
      font-size: 11.5px;
      line-height: 1.35;
      color: #334155;
      font-weight: 600;
    }
    .edu-key-input-row {
      display: flex;
      align-items: center;
      gap: 6px;
      margin-bottom: 8px;
    }
    .edu-key-input {
      flex: 1;
      height: 34px;
      padding: 0 10px;
      border-radius: 9px;
      border: 1.5px solid #BAE6FD;
      background: #FFFFFF;
      color: #0F2942;
      font-size: 13px;
      font-weight: 700;
      outline: none;
      box-sizing: border-box;
    }
    .edu-key-input:focus {
      border-color: #0EA5E9;
      box-shadow: 0 0 0 3px rgba(14, 165, 233, 0.16);
    }
    .edu-key-grid {
      display: flex;
      flex-wrap: wrap;
      gap: 4px;
      margin-bottom: 9px;
    }
    .edu-key-chip {
      min-width: 28px;
      height: 27px;
      padding: 0 7px;
      border-radius: 7px;
      border: 1px solid #CBE7F9;
      background: #FFFFFF;
      color: #0F2942;
      font-size: 11.5px;
      font-weight: 700;
      cursor: pointer;
      touch-action: manipulation;
    }
    .edu-key-chip.is-selected {
      background: #0EA5E9;
      border-color: #0284C7;
      color: #FFFFFF;
    }
    .edu-key-chip:active {
      transform: scale(0.95);
    }

    /* Ultra-compact landscape phones (height <= 390px) */
    @media (max-height: 390px) {
      .edu-dlg-card {
        width: 236px;
        max-height: calc(100vh - 14px);
        overflow-y: auto;
        padding: 8px 10px 9px;
        border-radius: 14px;
      }
      .edu-dlg-head { margin-bottom: 5px; }
      .edu-num-display { height: 32px; margin-bottom: 5px; }
      .edu-num-hint { font-size: 10px; padding: 3px 6px; margin: -1px 0 5px; }
      .edu-num-value { font-size: 16px; }
      .edu-num-grid { gap: 4px; margin-bottom: 6px; }
      .edu-num-key { height: 28px; font-size: 14px; border-radius: 8px; }
      .edu-dlg-btn { height: 30px; font-size: 12px; }
    }
  `;
  document.head.appendChild(style);
}

export function isCustomDialogOpen() {
  return Boolean(activeOverlay);
}

export function isKeyPickerOpen() {
  return Boolean(activeKeyPickerHandler);
}

export function feedKeyToActiveKeyPicker(rawKey) {
  if (!activeKeyPickerHandler) return false;
  return Boolean(activeKeyPickerHandler(rawKey));
}

export function closeActiveDialog() {
  if (!activeOverlay) return;
  const { el, cleanup } = activeOverlay;
  activeOverlay = null;
  activeKeyPickerHandler = null;
  cleanup?.();
  el?.remove();
}

function resolveNumberFieldInfo(field) {
  const fallback = isZh() ? '修改数值' : 'Edit Value';
  let title = fallback;
  let hint = '';
  try {
    const block = field?.getSourceBlock?.();
    const parent = block?.getParent?.();
    if (parent && Array.isArray(parent.inputList)) {
      for (const input of parent.inputList) {
        if (input?.connection?.targetBlock?.() === block) {
          const label = (input.fieldRow || [])
            .map((f) => (typeof f?.getText === 'function' ? f.getText() : ''))
            .join(' ')
            .replace(/[:：]\s*$/, '')
            .trim();
          if (label) title = label;
          hint = resolveRangeHint(parent.type, input.name);
          break;
        }
      }
    }
  } catch {
    // Ignore introspection errors and use fallback title.
  }
  return { title, hint };
}

function resolveRangeHint(parentType, inputName) {
  const zh = isZh();
  switch (parentType) {
    case 'drone_take_off':
      return zh ? '推荐 50–200 cm · 飞控限高 300 cm' : 'Recommended 50–200 cm · Max 300 cm';
    case 'drone_fly_direction':
      return zh ? '推荐 20–300 cm · 飞控单次上限 65535 cm' : 'Recommended 20–300 cm · Max 65535 cm';
    case 'drone_rotate_drone':
      return zh ? '常用 0–360°（顺/逆时针由方向项选择）' : 'Typical 0–360° (direction via dropdown)';
    case 'drone_land_drone':
      return zh ? '推荐下降速度 20–50 cm/s（默认 30）' : 'Recommended speed 20–50 cm/s (default 30)';
    case 'drone_set_flight_speed':
      return zh ? '范围 1–100 · 室内建议 20–60 cm/s' : 'Range 1–100 · Indoor 20–60 cm/s';
    case 'drone_set_aircraft_light_rgb':
      return zh ? 'RGB 通道范围 0–255' : 'RGB channel range 0–255';
    case 'drone_control_drone_servo':
      return zh ? '舵机有效角度 0–180°' : 'Servo angle range 0–180°';
    case 'drone_wait':
      return zh ? '单位：秒，支持小数如 0.5' : 'Seconds, decimals allowed (e.g. 0.5)';
    case 'drone_fixed_point_current_tag_height':
    case 'drone_fixed_point_current_position_height':
    case 'drone_set_programming_station_takeoff_height':
      return zh ? '范围 30–300 cm（飞控最大高度 300 cm）' : 'Range 30–300 cm (firmware max 300 cm)';
    case 'drone_qr_code_calibration_offset':
      return zh ? '支持正负偏移（单位 cm，0 为无偏移）' : 'Signed offset in cm (0 = no offset)';
    case 'drone_emit_infrared_data':
      return zh ? '单字节范围 0–255' : 'Single byte range 0–255';
    case 'drone_stunt_circle':
      return zh ? '安全半径 20–200 cm（默认 60 cm）' : 'Safe radius 20–200 cm (default 60 cm)';
    case 'drone_stunt_figure_eight':
      return zh ? '单圆安全半径 20–150 cm（默认 50 cm）' : 'Loop radius 20–150 cm (default 50 cm)';
    case 'drone_stunt_wave':
      return inputName === 'HEIGHT'
        ? (zh ? '上下起伏振幅 15–60 cm（自动防撞地/限高）' : 'Wave amplitude 15–60 cm')
        : (zh ? '总前进距离 40–300 cm（默认 120 cm）' : 'Forward distance 40–300 cm');
    case 'drone_stunt_helix':
      return inputName === 'HEIGHT'
        ? (zh ? '爬升/下降高度 20–120 cm（自动限高保护）' : 'Vertical span 20–120 cm')
        : (zh ? '螺旋半径 20–150 cm（默认 50 cm）' : 'Helix radius 20–150 cm');
    case 'drone_stunt_diamond':
      return zh ? '菱形边长 25–200 cm（默认 60 cm）' : 'Diamond side 25–200 cm (default 60 cm)';
    case 'drone_stunt_spin_show':
      return zh ? '旋转圈数 1–5 圈（每 90° 自动切换机载炫彩灯光）' : 'Spins 1–5 full turns with RGB light cycle';
    default:
      if (inputName === 'TIMES') {
        return zh ? '循环次数，建议 1–50 的正整数' : 'Repeat count (positive integer)';
      }
      return '';
  }
}

function createBackdrop(onCancel) {
  ensureStyles();
  closeActiveDialog();
  const backdrop = document.createElement('div');
  backdrop.className = 'edu-dlg-backdrop';
  // Guard against Android WebView synthetic ghost mouse/click events fired after
  // Blockly's pointerup/touchend opens this modal directly under the user's finger.
  // Genuine user taps or mouse clicks ALWAYS deliver pointerdown/touchstart to
  // the modal first; Android's post-touchend compatibility mousedown/click do not.
  let sawOwnPointerDown = false;
  const markOwnDown = () => {
    sawOwnPointerDown = true;
  };
  const stopBubble = (e) => e.stopPropagation();
  backdrop.addEventListener('pointerdown', markOwnDown, true);
  backdrop.addEventListener('touchstart', markOwnDown, { capture: true, passive: true });
  backdrop.addEventListener('pointerdown', stopBubble);
  backdrop.addEventListener('touchstart', stopBubble, { passive: true });
  backdrop.addEventListener('mousedown', (e) => {
    if (!sawOwnPointerDown && e.isTrusted) {
      e.preventDefault();
      e.stopPropagation();
    }
  }, true);
  backdrop.addEventListener('mousedown', stopBubble);
  backdrop.addEventListener('click', (e) => {
    if (!sawOwnPointerDown && e.isTrusted && e.detail !== 0) {
      e.preventDefault();
      e.stopPropagation();
    }
  }, true);
  backdrop.addEventListener('click', (e) => {
    e.stopPropagation();
    if (e.target === backdrop) onCancel();
  });
  return backdrop;
}

function openNumberModal({ title, hint = '', initialValue, onConfirm }) {
  let value = String(initialValue ?? '0').trim() || '0';
  let fresh = true;
  let settled = false;

  const finish = (result) => {
    if (settled) return;
    settled = true;
    closeActiveDialog();
    onConfirm(result);
  };

  const backdrop = createBackdrop(() => finish(null));
  const card = document.createElement('div');
  card.className = 'edu-dlg-card';

  const head = document.createElement('div');
  head.className = 'edu-dlg-head';
  const titleEl = document.createElement('div');
  titleEl.className = 'edu-dlg-title';
  titleEl.textContent = title;
  const closeBtn = document.createElement('button');
  closeBtn.type = 'button';
  closeBtn.className = 'edu-dlg-close';
  closeBtn.textContent = '×';
  closeBtn.setAttribute('aria-label', isZh() ? '关闭' : 'Close');
  closeBtn.addEventListener('click', () => finish(null));
  head.append(titleEl, closeBtn);

  const display = document.createElement('div');
  display.className = 'edu-num-display';
  const valBox = document.createElement('div');
  valBox.className = 'edu-num-value is-fresh';
  const valSpan = document.createElement('span');
  valBox.appendChild(valSpan);

  const signBtn = document.createElement('button');
  signBtn.type = 'button';
  signBtn.className = 'edu-num-mini-btn';
  signBtn.textContent = '±';
  signBtn.title = isZh() ? '正负号' : 'Toggle sign';

  const clearBtn = document.createElement('button');
  clearBtn.type = 'button';
  clearBtn.className = 'edu-num-mini-btn';
  clearBtn.textContent = 'C';
  clearBtn.title = isZh() ? '清零' : 'Clear';

  display.append(valBox, signBtn, clearBtn);

  const render = () => {
    valSpan.textContent = value;
    valBox.classList.toggle('is-fresh', fresh);
  };

  const pressDigit = (ch) => {
    if (ch === '.') {
      if (fresh) {
        value = '0.';
        fresh = false;
      } else if (!value.includes('.')) {
        value = value === '-' ? '-0.' : `${value}.`;
      }
      render();
      return;
    }
    if (fresh) {
      value = ch;
      fresh = false;
    } else if (value === '0') {
      value = ch;
    } else if (value === '-0') {
      value = `-${ch}`;
    } else if (value.length < 10) {
      value += ch;
    }
    render();
  };

  const pressBackspace = () => {
    fresh = false;
    if (value.length <= 1 || (value.length === 2 && value.startsWith('-'))) {
      value = '0';
      fresh = true;
    } else {
      value = value.slice(0, -1);
    }
    render();
  };

  const pressToggleSign = () => {
    fresh = false;
    if (value === '0') {
      value = '-';
    } else if (value.startsWith('-')) {
      value = value.slice(1) || '0';
    } else {
      value = `-${value}`;
    }
    render();
  };

  const pressClear = () => {
    value = '0';
    fresh = true;
    render();
  };

  const submit = () => {
    let clean = value === '' || value === '-' || value === '.' || value === '-.'
      ? '0'
      : value;
    if (clean.endsWith('.')) clean = clean.slice(0, -1) || '0';
    finish(clean);
  };

  signBtn.addEventListener('click', pressToggleSign);
  clearBtn.addEventListener('click', pressClear);

  const grid = document.createElement('div');
  grid.className = 'edu-num-grid';
  const keys = ['7', '8', '9', '4', '5', '6', '1', '2', '3', '.', '0', 'BACK'];
  for (const key of keys) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = key === '.' || key === 'BACK' ? 'edu-num-key is-fn' : 'edu-num-key';
    if (key === 'BACK') {
      btn.setAttribute('aria-label', isZh() ? '退格' : 'Backspace');
      btn.innerHTML = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M21 6H9l-6 6 6 6h12a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2z"/><line x1="17" y1="10" x2="13" y2="14"/><line x1="13" y1="10" x2="17" y2="14"/></svg>';
    } else {
      btn.textContent = key;
    }
    btn.addEventListener('click', () => {
      if (key === 'BACK') pressBackspace();
      else pressDigit(key);
    });
    grid.appendChild(btn);
  }

  const actions = document.createElement('div');
  actions.className = 'edu-dlg-actions';
  const cancelBtn = document.createElement('button');
  cancelBtn.type = 'button';
  cancelBtn.className = 'edu-dlg-btn';
  cancelBtn.textContent = isZh() ? '取消' : 'Cancel';
  cancelBtn.addEventListener('click', () => finish(null));

  const okBtn = document.createElement('button');
  okBtn.type = 'button';
  okBtn.className = 'edu-dlg-btn is-primary';
  okBtn.textContent = isZh() ? '确定' : 'OK';
  okBtn.addEventListener('click', submit);
  actions.append(cancelBtn, okBtn);

  if (hint) {
    const hintEl = document.createElement('div');
    hintEl.className = 'edu-num-hint';
    hintEl.textContent = hint;
    card.append(head, display, hintEl, grid, actions);
  } else {
    card.append(head, display, grid, actions);
  }
  backdrop.appendChild(card);

  const onKeyDown = (e) => {
    if (e.key >= '0' && e.key <= '9') {
      e.preventDefault();
      pressDigit(e.key);
    } else if (e.key === '.') {
      e.preventDefault();
      pressDigit('.');
    } else if (e.key === '-') {
      e.preventDefault();
      pressToggleSign();
    } else if (e.key === 'Backspace') {
      e.preventDefault();
      pressBackspace();
    } else if (e.key === 'Delete') {
      e.preventDefault();
      pressClear();
    } else if (e.key === 'Enter') {
      e.preventDefault();
      submit();
    } else if (e.key === 'Escape') {
      e.preventDefault();
      finish(null);
    }
  };
  window.addEventListener('keydown', onKeyDown, true);
  activeOverlay = {
    el: backdrop,
    cleanup: () => window.removeEventListener('keydown', onKeyDown, true),
  };

  render();
  document.body.appendChild(backdrop);
}

function openTextModal({ title, defaultValue, onResult }) {
  let settled = false;
  const finish = (result) => {
    if (settled) return;
    settled = true;
    closeActiveDialog();
    onResult(result);
  };

  const backdrop = createBackdrop(() => finish(null));
  const card = document.createElement('div');
  card.className = 'edu-dlg-card edu-dlg-text';

  const head = document.createElement('div');
  head.className = 'edu-dlg-head';
  const titleEl = document.createElement('div');
  titleEl.className = 'edu-dlg-title';
  titleEl.textContent = (title || (isZh() ? '请输入' : 'Input')).replace(/[:：]\s*$/, '');
  const closeBtn = document.createElement('button');
  closeBtn.type = 'button';
  closeBtn.className = 'edu-dlg-close';
  closeBtn.textContent = '×';
  closeBtn.addEventListener('click', () => finish(null));
  head.append(titleEl, closeBtn);

  const input = document.createElement('input');
  input.type = 'text';
  input.className = 'edu-dlg-input';
  input.value = defaultValue ?? '';
  input.autocomplete = 'off';
  input.spellcheck = false;

  const actions = document.createElement('div');
  actions.className = 'edu-dlg-actions';
  const cancelBtn = document.createElement('button');
  cancelBtn.type = 'button';
  cancelBtn.className = 'edu-dlg-btn';
  cancelBtn.textContent = isZh() ? '取消' : 'Cancel';
  cancelBtn.addEventListener('click', () => finish(null));

  const okBtn = document.createElement('button');
  okBtn.type = 'button';
  okBtn.className = 'edu-dlg-btn is-primary';
  okBtn.textContent = isZh() ? '确定' : 'OK';
  okBtn.addEventListener('click', () => finish(input.value));
  actions.append(cancelBtn, okBtn);

  card.append(head, input, actions);
  backdrop.appendChild(card);

  const onKeyDown = (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      finish(input.value);
    } else if (e.key === 'Escape') {
      e.preventDefault();
      finish(null);
    }
  };
  input.addEventListener('keydown', onKeyDown);
  activeOverlay = {
    el: backdrop,
    cleanup: () => input.removeEventListener('keydown', onKeyDown),
  };

  document.body.appendChild(backdrop);
  requestAnimationFrame(() => {
    input.focus();
    input.select();
  });
}

function openConfirmOrAlert({ message, isConfirm, onDone }) {
  let settled = false;
  const finish = (ok) => {
    if (settled) return;
    settled = true;
    closeActiveDialog();
    onDone?.(ok);
  };

  const backdrop = createBackdrop(() => finish(false));
  const card = document.createElement('div');
  card.className = 'edu-dlg-card edu-dlg-text';

  const head = document.createElement('div');
  head.className = 'edu-dlg-head';
  const titleEl = document.createElement('div');
  titleEl.className = 'edu-dlg-title';
  titleEl.textContent = isConfirm
    ? (isZh() ? '请确认' : 'Confirm')
    : (isZh() ? '提示' : 'Notice');
  head.appendChild(titleEl);

  const msg = document.createElement('div');
  msg.className = 'edu-dlg-msg';
  msg.textContent = String(message ?? '');

  const actions = document.createElement('div');
  actions.className = 'edu-dlg-actions';
  if (isConfirm) {
    const cancelBtn = document.createElement('button');
    cancelBtn.type = 'button';
    cancelBtn.className = 'edu-dlg-btn';
    cancelBtn.textContent = isZh() ? '取消' : 'Cancel';
    cancelBtn.addEventListener('click', () => finish(false));
    actions.appendChild(cancelBtn);
  }
  const okBtn = document.createElement('button');
  okBtn.type = 'button';
  okBtn.className = 'edu-dlg-btn is-primary';
  okBtn.textContent = isZh() ? '确定' : 'OK';
  okBtn.addEventListener('click', () => finish(true));
  actions.appendChild(okBtn);

  card.append(head, msg, actions);
  backdrop.appendChild(card);

  const onKeyDown = (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      finish(true);
    } else if (e.key === 'Escape') {
      e.preventDefault();
      finish(false);
    }
  };
  window.addEventListener('keydown', onKeyDown, true);
  activeOverlay = {
    el: backdrop,
    cleanup: () => window.removeEventListener('keydown', onKeyDown, true),
  };

  document.body.appendChild(backdrop);
}

/**
 * 弹出自定义按键选择窗：支持物理键盘直接按任意键捕获（含中文输入法物理键码回退）、
 * 文本框手动输入、以及触屏/鼠标快捷点选（A–Z、0–9、方向键、常用功能键）。
 */
export function openKeyPickerModal({ currentKey = ' ', onConfirm }) {
  ensureStyles();
  let selectedKey = normalizeKeyValue(currentKey) || ' ';
  let settled = false;

  const finish = (result) => {
    if (settled) return;
    settled = true;
    closeActiveDialog();
    onConfirm?.(result);
  };

  const backdrop = createBackdrop(() => finish(null));
  const card = document.createElement('div');
  card.className = 'edu-dlg-card edu-dlg-key';

  const head = document.createElement('div');
  head.className = 'edu-dlg-head';
  const titleEl = document.createElement('div');
  titleEl.className = 'edu-dlg-title';
  titleEl.textContent = isZh() ? '⌨️ 自定义触发按键' : '⌨️ Custom Trigger Key';
  const closeBtn = document.createElement('button');
  closeBtn.type = 'button';
  closeBtn.className = 'edu-dlg-close';
  closeBtn.textContent = '×';
  closeBtn.addEventListener('click', () => finish(null));
  head.append(titleEl, closeBtn);

  const captureBox = document.createElement('div');
  captureBox.className = 'edu-key-capture';
  captureBox.tabIndex = 0;
  captureBox.addEventListener('click', () => captureBox.focus());
  const tipEl = document.createElement('div');
  tipEl.className = 'edu-key-tip';
  tipEl.textContent = isZh()
    ? '直接按下键盘任意键（含 ↑↓←→）即可录入，或在下方输入 / 点选'
    : 'Press any key (including ↑↓←→), or type / tap below';
  const badgeEl = document.createElement('div');
  badgeEl.className = 'edu-key-badge';
  captureBox.append(tipEl, badgeEl);

  const inputRow = document.createElement('div');
  inputRow.className = 'edu-key-input-row';
  const input = document.createElement('input');
  input.type = 'text';
  input.className = 'edu-key-input';
  input.maxLength = 12;
  input.placeholder = isZh()
    ? '输入字母/数字/键名（如 w、1、上、ArrowUp）或直接按 ↑↓←→'
    : 'Type letter/digit/key name (e.g. w, 1, up) or press ↑↓←→';
  input.addEventListener('focus', () => {
    requestAnimationFrame(() => input.select());
  });
  inputRow.appendChild(input);

  const quickKeys = [
    ' ', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight',
    'Enter', 'Escape', 'Tab', 'Shift', 'Backspace',
    ...'0123456789'.split(''),
    ...'abcdefghijklmnopqrstuvwxyz'.split(''),
  ];
  const grid = document.createElement('div');
  grid.className = 'edu-key-grid';
  const chipButtons = new Map();

  const renderSelection = (syncInput = true) => {
    badgeEl.textContent = formatKeyDisplayLabel(selectedKey);
    if (syncInput) {
      input.value = selectedKey === ' ' ? 'Space' : selectedKey;
    }
    for (const [k, btn] of chipButtons.entries()) {
      btn.classList.toggle('is-selected', k === selectedKey);
    }
  };

  for (const keyVal of quickKeys) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'edu-key-chip';
    btn.textContent =
      keyVal === ' '
        ? (isZh() ? '空格' : 'Space')
        : keyVal === 'ArrowUp'
          ? '↑'
          : keyVal === 'ArrowDown'
            ? '↓'
            : keyVal === 'ArrowLeft'
              ? '←'
              : keyVal === 'ArrowRight'
                ? '→'
                : keyVal === 'Backspace'
                  ? '⌫'
                  : keyVal === 'Escape'
                    ? 'Esc'
                    : keyVal.length === 1
                      ? keyVal.toUpperCase()
                      : keyVal;
    btn.addEventListener('click', () => {
      selectedKey = keyVal;
      renderSelection(true);
    });
    chipButtons.set(keyVal, btn);
    grid.appendChild(btn);
  }

  input.addEventListener('input', () => {
    const raw = input.value;
    const norm = normalizeKeyValue(raw) || (raw.length > 0 ? normalizeKeyValue(raw.slice(-1)) : '');
    if (norm) {
      selectedKey = norm;
      renderSelection(false);
    }
  });

  const actions = document.createElement('div');
  actions.className = 'edu-dlg-actions';
  const cancelBtn = document.createElement('button');
  cancelBtn.type = 'button';
  cancelBtn.className = 'edu-dlg-btn';
  cancelBtn.textContent = isZh() ? '取消' : 'Cancel';
  cancelBtn.addEventListener('click', () => finish(null));

  const okBtn = document.createElement('button');
  okBtn.type = 'button';
  okBtn.className = 'edu-dlg-btn is-primary';
  okBtn.textContent = isZh() ? '确定使用' : 'Apply Key';
  okBtn.addEventListener('click', () => finish(selectedKey));
  actions.append(cancelBtn, okBtn);

  card.append(head, captureBox, inputRow, grid, actions);
  backdrop.appendChild(card);

  const applyPickedKey = (rawKey) => {
    const norm = normalizeKeyValue(rawKey);
    if (!norm) return false;
    selectedKey = norm;
    renderSelection(true);
    return true;
  };

  const ALWAYS_CAPTURE_IN_INPUT = new Set([
    'ArrowUp',
    'ArrowDown',
    'ArrowLeft',
    'ArrowRight',
    'Tab',
    'F1', 'F2', 'F3', 'F4', 'F5', 'F6', 'F7', 'F8', 'F9', 'F10', 'F11', 'F12',
  ]);

  const onCaptureKeyDown = (e) => {
    const resolved = resolveKeyboardEventKey(e);
    if (document.activeElement === input) {
      // 方向键、Tab、F1-F12 在文本框内不产生字符，直接作为按键录入
      if (resolved && ALWAYS_CAPTURE_IN_INPUT.has(resolved)) {
        e.preventDefault();
        e.stopImmediatePropagation();
        applyPickedKey(resolved);
        return;
      }
      if (e.key === 'Enter') {
        e.preventDefault();
        e.stopImmediatePropagation();
        finish(selectedKey);
      } else if (e.key === 'Escape') {
        e.preventDefault();
        e.stopImmediatePropagation();
        finish(null);
      }
      return;
    }
    if (!resolved) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    applyPickedKey(resolved);
  };

  activeKeyPickerHandler = applyPickedKey;
  window.addEventListener('keydown', onCaptureKeyDown, true);
  activeOverlay = {
    el: backdrop,
    cleanup: () => {
      activeKeyPickerHandler = null;
      window.removeEventListener('keydown', onCaptureKeyDown, true);
    },
  };

  renderSelection(true);
  document.body.appendChild(backdrop);
  // 等 Blockly 关闭 DropDownDiv 后把焦点放到捕获框，确保方向键/空格直接进入捕获而不被画布抢走
  requestAnimationFrame(() => captureBox.focus());
  setTimeout(() => {
    if (activeOverlay?.el === backdrop && document.activeElement !== input) {
      captureBox.focus();
    }
  }, 50);
}

/**
 * Replaces Blockly's ugly native browser window.prompt / alert / confirm dialogs
 * with clean, landscape-friendly Sky Glass modals + a built-in numeric keypad
 * for touch devices (so Android's fullscreen soft keyboard never covers blocks).
 */
export function installCustomDialogs() {
  if (installed) return;
  installed = true;
  ensureStyles();

  // Dedicated clean numeric keypad for FieldNumber when modal editing triggers (Android/iOS/touch)
  if (Blockly.FieldNumber?.prototype) {
    Blockly.FieldNumber.prototype.showPromptEditor = function () {
      const { title, hint } = resolveNumberFieldInfo(this);
      openNumberModal({
        title,
        hint,
        initialValue: this.getText(),
        onConfirm: (raw) => {
          if (raw !== null) {
            const val = typeof this.getValueFromEditorText_ === 'function'
              ? this.getValueFromEditorText_(raw)
              : Number(raw);
            this.setValue(val);
          }
          if (typeof this.onFinishEditing_ === 'function') {
            this.onFinishEditing_(this.value_);
          }
        },
      });
    };
  }

  Blockly.dialog.setPrompt((message, defaultValue, callback) => {
    openTextModal({
      title: message,
      defaultValue,
      onResult: (value) => callback(value),
    });
  });

  Blockly.dialog.setConfirm((message, callback) => {
    openConfirmOrAlert({
      message,
      isConfirm: true,
      onDone: (ok) => callback(ok),
    });
  });

  Blockly.dialog.setAlert((message, callback) => {
    openConfirmOrAlert({
      message,
      isConfirm: false,
      onDone: () => callback?.(),
    });
  });
}
