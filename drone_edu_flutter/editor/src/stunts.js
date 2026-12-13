// Shared trajectory math & safety clamping for ACFly EDU stunt blocks
// Used by both real-drone execution (0x24 multi-axis waypoints) and 3D simulation.

export const STUNT_BLOCK_IDS = new Set([
  'stunt_circle',
  'stunt_figure_eight',
  'stunt_wave',
  'stunt_helix',
  'stunt_diamond',
  'stunt_spin_show',
]);

export const STUNT_RAINBOW_COLORS = [
  [14, 165, 233],  // Sky Blue
  [168, 85, 247],  // Violet
  [16, 185, 129],  // Emerald
  [245, 158, 11],  // Amber
];

function clampNum(value, min, max, fallback) {
  const n = Number(value);
  if (!Number.isFinite(n)) return fallback;
  return Math.max(min, Math.min(max, n));
}

function discretizeCurve(samplePoint, segments) {
  const steps = [];
  let prevF = 0;
  let prevL = 0;
  let prevU = 0;
  for (let i = 1; i <= segments; i++) {
    const t = i / segments;
    const pt = samplePoint(t);
    const nextF = Math.round(pt.fwdCm);
    const nextL = Math.round(pt.leftCm);
    const nextU = Math.round(pt.upCm);
    const dF = nextF - prevF;
    const dL = nextL - prevL;
    const dU = nextU - prevU;
    prevF = nextF;
    prevL = nextL;
    prevU = nextU;
    if (dF !== 0 || dL !== 0 || dU !== 0) {
      steps.push({ fwdCm: dF, leftCm: dL, upCm: dU });
    }
  }
  return steps;
}

/**
 * Returns both a continuous parametric curve (for 60fps 3D simulation) and
 * drift-free integer-cm FLU waypoint steps (for real drone 0x24 execution).
 */
export function planStuntTrajectory(blockId, params = {}, currentAltCm = 100) {
  const altCm = Math.max(25, Math.min(280, Number(currentAltCm) || 100));

  switch (blockId) {
    case 'stunt_circle': {
      const dir = String(params.DIRECTION || 'clockwise');
      const signLeft = dir === 'counterclockwise' ? 1 : -1;
      const rCm = clampNum(params.RADIUS, 20, 200, 60);
      const sampleCm = (t) => {
        const theta = t * Math.PI * 2;
        return {
          fwdCm: rCm * Math.sin(theta),
          leftCm: signLeft * rCm * (1 - Math.cos(theta)),
          upCm: 0,
        };
      };
      const segments = rCm >= 100 ? 16 : 12;
      return {
        kind: 'curve',
        totalLengthM: (2 * Math.PI * rCm) / 100,
        steps: discretizeCurve(sampleCm, segments),
        sampleM: (t) => {
          const p = sampleCm(t);
          const theta = t * Math.PI * 2;
          return {
            fwdM: p.fwdCm / 100,
            leftM: p.leftCm / 100,
            upM: 0,
            tanFwd: Math.cos(theta),
            tanLeft: signLeft * Math.sin(theta),
            tanUp: 0,
          };
        },
        summaryZh: `绕圆飞行（${dir === 'counterclockwise' ? '逆时针' : '顺时针'} 半径 ${Math.round(rCm)}cm）`,
        summaryEn: `Circle (${dir === 'counterclockwise' ? 'CCW' : 'CW'} R=${Math.round(rCm)}cm)`,
      };
    }

    case 'stunt_figure_eight': {
      const rCm = clampNum(params.RADIUS, 20, 150, 50);
      const sampleCm = (t) => {
        if (t <= 0.5) {
          // Right (clockwise) loop: returns to (0,0) at t=0.5
          const theta = (t / 0.5) * Math.PI * 2;
          return {
            fwdCm: rCm * Math.sin(theta),
            leftCm: -rCm * (1 - Math.cos(theta)),
            upCm: 0,
          };
        }
        // Left (counterclockwise) loop: returns to (0,0) at t=1.0
        const theta = ((t - 0.5) / 0.5) * Math.PI * 2;
        return {
          fwdCm: rCm * Math.sin(theta),
          leftCm: rCm * (1 - Math.cos(theta)),
          upCm: 0,
        };
      };
      const halfSegs = rCm >= 90 ? 14 : 12;
      const steps = [
        ...discretizeCurve((u) => sampleCm(u * 0.5), halfSegs),
        ...discretizeCurve((u) => sampleCm(0.5 + u * 0.5), halfSegs),
      ];
      return {
        kind: 'curve',
        totalLengthM: (4 * Math.PI * rCm) / 100,
        steps,
        sampleM: (t) => {
          const p = sampleCm(t);
          const isFirst = t <= 0.5;
          const theta = ((isFirst ? t : t - 0.5) / 0.5) * Math.PI * 2;
          const signLeft = isFirst ? -1 : 1;
          return {
            fwdM: p.fwdCm / 100,
            leftM: p.leftCm / 100,
            upM: 0,
            tanFwd: Math.cos(theta),
            tanLeft: signLeft * Math.sin(theta),
            tanUp: 0,
          };
        },
        summaryZh: `8字绕飞（半径 ${Math.round(rCm)}cm）`,
        summaryEn: `Figure-8 (R=${Math.round(rCm)}cm)`,
      };
    }

    case 'stunt_wave': {
      const distCm = clampNum(params.DISTANCE, 40, 300, 120);
      const reqAmp = clampNum(params.HEIGHT, 15, 60, 30);
      // Respect indoor ceiling 280cm & floor 25cm
      const maxSafeAmp = Math.max(10, Math.min(280 - altCm, altCm - 25));
      const ampCm = Math.min(reqAmp, maxSafeAmp);
      const sampleCm = (t) => ({
        fwdCm: distCm * t,
        leftCm: 0,
        upCm: ampCm * Math.sin(t * Math.PI * 2),
      });
      const approxLenM = Math.hypot(distCm, 4 * ampCm) / 100;
      return {
        kind: 'curve',
        totalLengthM: approxLenM,
        steps: discretizeCurve(sampleCm, 8),
        sampleM: (t) => {
          const p = sampleCm(t);
          const dFwd = distCm;
          const dUp = ampCm * Math.PI * 2 * Math.cos(t * Math.PI * 2);
          const norm = Math.hypot(dFwd, dUp) || 1;
          return {
            fwdM: p.fwdCm / 100,
            leftM: 0,
            upM: p.upCm / 100,
            tanFwd: dFwd / norm,
            tanLeft: 0,
            tanUp: dUp / norm,
          };
        },
        summaryZh: `波浪起伏（前进 ${Math.round(distCm)}cm · 振幅 ${Math.round(ampCm)}cm）`,
        summaryEn: `Wave (${Math.round(distCm)}cm, ±${Math.round(ampCm)}cm)`,
      };
    }

    case 'stunt_helix': {
      const dir = String(params.DIRECTION || 'up');
      const isDown = dir === 'down';
      const rCm = clampNum(params.RADIUS, 20, 150, 50);
      const reqH = clampNum(params.HEIGHT, 20, 120, 60);
      const maxVert = isDown ? Math.max(0, altCm - 25) : Math.max(0, 280 - altCm);
      const hCm = Math.min(reqH, maxVert);
      const vSign = isDown ? -1 : 1;
      const sampleCm = (t) => {
        const theta = t * Math.PI * 2;
        return {
          fwdCm: rCm * Math.sin(theta),
          leftCm: -rCm * (1 - Math.cos(theta)),
          upCm: vSign * hCm * t,
        };
      };
      const circ = 2 * Math.PI * rCm;
      return {
        kind: 'curve',
        totalLengthM: Math.hypot(circ, hCm) / 100,
        steps: discretizeCurve(sampleCm, 12),
        sampleM: (t) => {
          const p = sampleCm(t);
          const theta = t * Math.PI * 2;
          const tanF = Math.cos(theta);
          const tanL = -Math.sin(theta);
          return {
            fwdM: p.fwdCm / 100,
            leftM: p.leftCm / 100,
            upM: p.upCm / 100,
            tanFwd: tanF,
            tanLeft: tanL,
            tanUp: (vSign * hCm) / (circ || 1),
          };
        },
        summaryZh: `${isDown ? '螺旋下降' : '螺旋上升'}（半径 ${Math.round(rCm)}cm · 高度 ${Math.round(hCm)}cm）`,
        summaryEn: `3D Helix ${isDown ? 'Down' : 'Up'} (R=${Math.round(rCm)}cm, H=${Math.round(hCm)}cm)`,
      };
    }

    case 'stunt_diamond': {
      const sideCm = clampNum(params.SIZE, 25, 200, 60);
      const d = Math.round(sideCm * Math.SQRT1_2);
      const corners = [
        { fwdCm: 0, leftCm: 0, upCm: 0 },
        { fwdCm: d, leftCm: -d, upCm: 0 },
        { fwdCm: 2 * d, leftCm: 0, upCm: 0 },
        { fwdCm: d, leftCm: d, upCm: 0 },
        { fwdCm: 0, leftCm: 0, upCm: 0 },
      ];
      const steps = [
        { fwdCm: d, leftCm: -d, upCm: 0 },
        { fwdCm: d, leftCm: d, upCm: 0 },
        { fwdCm: -d, leftCm: d, upCm: 0 },
        { fwdCm: -d, leftCm: -d, upCm: 0 },
      ];
      return {
        kind: 'curve',
        totalLengthM: (4 * sideCm) / 100,
        steps,
        sampleM: (t) => {
          const scaled = Math.min(3.9999, Math.max(0, t * 4));
          const idx = Math.floor(scaled);
          const localT = scaled - idx;
          const a = corners[idx];
          const b = corners[idx + 1];
          const df = b.fwdCm - a.fwdCm;
          const dl = b.leftCm - a.leftCm;
          const norm = Math.hypot(df, dl) || 1;
          return {
            fwdM: (a.fwdCm + df * localT) / 100,
            leftM: (a.leftCm + dl * localT) / 100,
            upM: 0,
            tanFwd: df / norm,
            tanLeft: dl / norm,
            tanUp: 0,
          };
        },
        summaryZh: `空中菱形（边长 ${Math.round(sideCm)}cm）`,
        summaryEn: `Diamond (Side ${Math.round(sideCm)}cm)`,
      };
    }

    case 'stunt_spin_show': {
      const turns = Math.round(clampNum(params.TURNS, 1, 5, 2));
      return {
        kind: 'spin',
        turns,
        colors: STUNT_RAINBOW_COLORS,
        summaryZh: `炫彩陀螺秀（${turns} 圈）`,
        summaryEn: `Rainbow Spin (${turns}x 360°)`,
      };
    }

    default:
      return null;
  }
}

/**
 * Builds the compact 0x2A (PZStudio_Stunt) on-board continuous trajectory command payload
 * matching firmware M35_Auto1.cpp case 15 (50Hz closed-loop Pos+Vel+Acc OffBoard tracking).
 */
export function buildStuntCommandPayload(blockId, params = {}, currentAltCm = 100, speedCm = 50) {
  const altCm = Math.max(25, Math.min(280, Number(currentAltCm) || 100));
  const spd = Math.round(clampNum(speedCm, 25, 85, 50));

  switch (blockId) {
    case 'stunt_circle': {
      const dir = String(params.DIRECTION || 'clockwise') === 'counterclockwise' ? 2 : 1;
      const rCm = Math.round(clampNum(params.RADIUS, 20, 200, 60));
      const v = Math.min(spd, Math.sqrt(135 * rCm));
      const sec = Math.max(2.2, (2 * Math.PI * rCm) / v + 0.70) + 0.35;
      return { TYPE: 1, DIR: dir, P1: rCm, P2: 0, SPEED: spd, EST_MS: Math.round(sec * 1000) };
    }
    case 'stunt_figure_eight': {
      const rCm = Math.round(clampNum(params.RADIUS, 20, 150, 50));
      const v = Math.min(spd, Math.sqrt(130 * rCm));
      const sec = Math.max(3.6, (4 * Math.PI * rCm) / v + 0.75) + 0.35;
      return { TYPE: 2, DIR: 1, P1: rCm, P2: 0, SPEED: spd, EST_MS: Math.round(sec * 1000) };
    }
    case 'stunt_wave': {
      const dCm = Math.round(clampNum(params.DISTANCE, 40, 300, 120));
      const reqAmp = Math.round(clampNum(params.HEIGHT, 15, 60, 30));
      const maxSafeAmp = Math.max(10, Math.min(280 - altCm, altCm - 25));
      const aCm = Math.round(Math.min(reqAmp, maxSafeAmp));
      const v = Math.min(spd, 75);
      const sec = Math.max(2.2, dCm / v + 0.70, (2 * Math.PI * aCm) / 40 + 0.70) + 0.35;
      return { TYPE: 3, DIR: 1, P1: dCm, P2: aCm, SPEED: spd, EST_MS: Math.round(sec * 1000) };
    }
    case 'stunt_helix': {
      const isDown = String(params.DIRECTION || 'up') === 'down';
      const dir = isDown ? 2 : 1;
      const rCm = Math.round(clampNum(params.RADIUS, 20, 150, 50));
      const reqH = Math.round(clampNum(params.HEIGHT, 20, 120, 60));
      const maxVert = isDown ? Math.max(0, altCm - 25) : Math.max(0, 280 - altCm);
      const hCm = Math.round(Math.min(reqH, maxVert));
      const v = Math.min(spd, Math.sqrt(130 * rCm));
      const sec = Math.max(2.5, (2 * Math.PI * rCm) / v + 0.75, hCm > 1 ? hCm / 35 + 0.75 : 0) + 0.35;
      return { TYPE: 4, DIR: dir, P1: rCm, P2: hCm, SPEED: spd, EST_MS: Math.round(sec * 1000) };
    }
    case 'stunt_diamond': {
      const sideCm = Math.round(clampNum(params.SIZE, 25, 200, 60));
      const v = Math.min(spd, 75);
      const legSec = Math.max(1.0, sideCm / v + 0.45);
      const sec = 4 * legSec + 0.35;
      return { TYPE: 5, DIR: 1, P1: sideCm, P2: 0, SPEED: spd, EST_MS: Math.round(sec * 1000) };
    }
    case 'stunt_spin_show': {
      const turns = Math.round(clampNum(params.TURNS, 1, 5, 2));
      const sec = (turns * 360) / 49.6 + 0.60 + 0.35;
      return { TYPE: 6, DIR: 1, P1: turns, P2: 0, SPEED: spd, EST_MS: Math.round(sec * 1000) };
    }
    default:
      return null;
  }
}
