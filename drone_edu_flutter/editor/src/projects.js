import { serialization } from 'blockly/core';
import { locale } from './locale.js';

const PROJECTS_KEY = 'edu_drone_projects_v1';
const LEGACY_AUTOSAVE_KEY = 'edu_drone_autosave_v1';

function countBlocksInState(state) {
  if (!state || typeof state !== 'object') return 0;
  let total = 0;
  const walk = (block, isShadow = false) => {
    if (!block || typeof block !== 'object') return;
    if (!isShadow) total++;
    if (block.inputs) {
      for (const input of Object.values(block.inputs)) {
        if (input?.block) walk(input.block, false);
        else if (input?.shadow) walk(input.shadow, true);
      }
    }
    if (block.next?.block) walk(block.next.block, false);
    else if (block.next?.shadow) walk(block.next.shadow, true);
  };
  for (const top of state.blocks?.blocks || []) walk(top, false);
  return total;
}

function makeId() {
  return `prj_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 6)}`;
}

function defaultProjectName() {
  return locale.value === 'zh-CN' ? '我的飞行项目' : 'My Flight Project';
}

export function createProjectStore(editor, showStatus, update) {
  let store = { activeId: null, items: [] };

  function persist() {
    try {
      if (typeof localStorage === 'undefined') return;
      localStorage.setItem(PROJECTS_KEY, JSON.stringify(store));
    } catch {
      // Ignore storage quota or private mode restrictions.
    }
  }

  function loadStore() {
    try {
      if (typeof localStorage === 'undefined') return;
      const raw = localStorage.getItem(PROJECTS_KEY);
      if (raw) {
        const parsed = JSON.parse(raw);
        if (parsed && Array.isArray(parsed.items)) {
          store = {
            activeId: parsed.activeId || parsed.items[0]?.id || null,
            items: parsed.items.filter((item) => item && item.id && item.name),
          };
        }
      }
      if (store.items.length === 0) {
        // Migrate legacy autosave draft seamlessly if present.
        let legacyState = {};
        try {
          const legacyRaw = localStorage.getItem(LEGACY_AUTOSAVE_KEY);
          if (legacyRaw) {
            const parsedLegacy = JSON.parse(legacyRaw);
            if (parsedLegacy && typeof parsedLegacy === 'object' && !Array.isArray(parsedLegacy)) {
              legacyState = parsedLegacy;
            }
          }
        } catch {}
        const id = makeId();
        store = {
          activeId: id,
          items: [
            {
              id,
              name: defaultProjectName(),
              updatedAt: Date.now(),
              blockCount: countBlocksInState(legacyState),
              state: legacyState,
            },
          ],
        };
        persist();
      }
    } catch {
      const id = makeId();
      store = {
        activeId: id,
        items: [
          { id, name: defaultProjectName(), updatedAt: Date.now(), blockCount: 0, state: {} },
        ],
      };
    }
  }

  function getActive() {
    let found = store.items.find((item) => item.id === store.activeId);
    if (!found && store.items.length > 0) {
      found = store.items[0];
      store.activeId = found.id;
    }
    return found || null;
  }

  function restoreActiveProject() {
    loadStore();
    const active = getActive();
    const ws = editor.blocklyWorkspace.value;
    if (!active || !ws) return false;
    const count = active.state?.blocks?.blocks?.length ?? 0;
    if (count > 0) {
      try {
        serialization.workspaces.load(active.state, ws);
        ws.clearUndo();
        const realCount = ws.getAllBlocks(false).filter(b => !b.isShadow?.()).length;
        showStatus(
          {
            zh: `已加载项目「${active.name}」（${realCount} 块）`,
            en: `Loaded project "${active.name}" (${realCount} blocks)`,
          },
          'info',
        );
        return true;
      } catch {
        return false;
      }
    }
    return false;
  }

  function syncActiveWorkspace() {
    const ws = editor.blocklyWorkspace.value;
    const active = getActive();
    if (!ws || !active) return;
    try {
      const state = serialization.workspaces.save(ws);
      active.state = state;
      active.blockCount = ws.getAllBlocks(false).filter(b => !b.isShadow?.()).length;
      active.updatedAt = Date.now();
      persist();
    } catch {
      // Ignore serialization errors.
    }
  }

  function openProject(id) {
    const ws = editor.blocklyWorkspace.value;
    const target = store.items.find((item) => item.id === id);
    if (!ws || !target) return;
    syncActiveWorkspace();
    store.activeId = target.id;
    ws.clear();
    if (target.state && Object.keys(target.state).length > 0) {
      serialization.workspaces.load(target.state, ws);
      ws.scrollCenter?.();
    }
    ws.clearUndo();
    persist();
    showStatus(
      { zh: `已切换至项目「${target.name}」`, en: `Switched to "${target.name}"` },
      'info',
    );
    update();
  }

  function createProject(name, copyCurrent = false) {
    const ws = editor.blocklyWorkspace.value;
    if (!ws) return;
    syncActiveWorkspace();
    const cleanName = String(name || '').trim() ||
      (locale.value === 'zh-CN' ? `新建项目 ${store.items.length + 1}` : `Project ${store.items.length + 1}`);
    const state = copyCurrent ? serialization.workspaces.save(ws) : {};
    const id = makeId();
    const entry = {
      id,
      name: cleanName,
      updatedAt: Date.now(),
      blockCount: copyCurrent ? ws.getAllBlocks(false).length : 0,
      state,
    };
    store.items.unshift(entry);
    store.activeId = id;
    if (!copyCurrent) {
      ws.clear();
      ws.clearUndo();
    }
    persist();
    showStatus(
      {
        zh: copyCurrent ? `已另存为项目「${cleanName}」` : `已新建项目「${cleanName}」`,
        en: copyCurrent ? `Saved as "${cleanName}"` : `Created project "${cleanName}"`,
      },
      'success',
    );
    update();
  }

  function renameProject(id, newName) {
    const cleanName = String(newName || '').trim();
    const target = store.items.find((item) => item.id === id);
    if (!target || !cleanName) return;
    target.name = cleanName;
    target.updatedAt = Date.now();
    persist();
    showStatus(
      { zh: `项目已重命名为「${cleanName}」`, en: `Renamed project to "${cleanName}"` },
      'info',
    );
    update();
  }

  function duplicateProject(id) {
    const target = store.items.find((item) => item.id === id);
    if (!target) return;
    if (target.id === store.activeId) syncActiveWorkspace();
    const copyName = locale.value === 'zh-CN' ? `${target.name} 副本` : `${target.name} Copy`;
    const copy = {
      id: makeId(),
      name: copyName,
      updatedAt: Date.now(),
      blockCount: target.blockCount,
      state: JSON.parse(JSON.stringify(target.state || {})),
    };
    store.items.unshift(copy);
    persist();
    showStatus(
      { zh: `已复制项目「${copyName}」`, en: `Duplicated as "${copyName}"` },
      'success',
    );
    update();
  }

  function deleteProject(id) {
    const idx = store.items.findIndex((item) => item.id === id);
    if (idx === -1) return;
    const removed = store.items[idx];
    if (store.items.length <= 1) {
      // Keep at least one empty project rather than leaving an invalid state.
      removed.state = {};
      removed.blockCount = 0;
      removed.updatedAt = Date.now();
      editor.blocklyWorkspace.value?.clear();
      persist();
      showStatus({ zh: '已清空当前唯一项目', en: 'Cleared the only project' }, 'info');
      update();
      return;
    }
    store.items.splice(idx, 1);
    if (store.activeId === id) {
      const next = store.items[0];
      store.activeId = next.id;
      const ws = editor.blocklyWorkspace.value;
      if (ws) {
        ws.clear();
        if (next.state && Object.keys(next.state).length > 0) {
          serialization.workspaces.load(next.state, ws);
          ws.scrollCenter?.();
        }
        ws.clearUndo();
      }
    }
    persist();
    showStatus(
      { zh: `已删除项目「${removed.name}」`, en: `Deleted project "${removed.name}"` },
      'info',
    );
    update();
  }

  function snapshot() {
    const active = getActive();
    return {
      activeProjectId: active?.id ?? null,
      activeProjectName: active?.name ?? defaultProjectName(),
      projects: store.items.map((item) => ({
        id: item.id,
        name: item.name,
        updatedAt: item.updatedAt,
        blockCount: item.blockCount ?? 0,
      })),
    };
  }

  return {
    restoreActiveProject,
    syncActiveWorkspace,
    openProject,
    createProject,
    renameProject,
    duplicateProject,
    deleteProject,
    snapshot,
  };
}
