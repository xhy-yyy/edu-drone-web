// Built-in classroom & mission demo templates (Blockly 12 serialization JSON)

import { lineLabDefaults, lineLabKeys, visionDemoTagId } from './vision.js';

const num = (value) => ({
  shadow: { type: 'math_number', fields: { NUM: value } },
});

const blk = (type, { fields, inputs, extraState } = {}) => {
  const node = { type };
  if (extraState) node.extraState = extraState;
  if (fields) node.fields = fields;
  if (inputs) node.inputs = inputs;
  return node;
};

const chain = (...blocks) => {
  if (blocks.length === 0) return null;
  const copy = blocks.map((b) => ({ ...b }));
  for (let i = 0; i < copy.length - 1; i++) {
    copy[i].next = { block: copy[i + 1] };
  }
  return copy[0];
};

const stack = (x, y, ...blocks) => ({
  ...chain(...blocks),
  x,
  y,
});

const workspaceState = (topBlocks, variables) => {
  const state = {
    blocks: {
      languageVersion: 0,
      blocks: topBlocks,
    },
  };
  if (variables && variables.length > 0) {
    state.variables = variables;
  }
  return state;
};

const rgb = (r, g, b) =>
  blk('drone_set_aircraft_light_rgb', {
    inputs: { R: num(r), G: num(g), B: num(b) },
  });

const takeOff = (height = 100) =>
  blk('drone_take_off', { inputs: { HEIGHT: num(height) } });

const land = (speed = 30) =>
  blk('drone_land_drone', { inputs: { SPEED: num(speed) } });

const waitSec = (duration = 1) =>
  blk('drone_wait', { inputs: { DURATION: num(duration) } });

const lineLab = () =>
  blk('drone_set_line_following_lab_threshold', {
    inputs: Object.fromEntries(lineLabKeys.map((key, index) => [key, num(lineLabDefaults[index])])),
  });

const fly = (direction, distance) =>
  blk('drone_fly_direction', {
    fields: { DIRECTION: direction },
    inputs: { DISTANCE: num(distance) },
  });

const rotate = (direction, angle) =>
  blk('drone_rotate_drone', {
    fields: { DIRECTION: direction },
    inputs: { ANGLE: num(angle) },
  });

const speed = (value) =>
  blk('drone_set_flight_speed', { inputs: { SPEED: num(value) } });

const repeat = (times, ...bodyBlocks) =>
  blk('controls_repeat_ext', {
    inputs: {
      TIMES: num(times),
      DO: { block: chain(...bodyBlocks) },
    },
  });

export const TEMPLATE_WORKSPACES = {
  hover: {
    zh: '入门起降悬停',
    en: 'Basic Takeoff & Hover',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        takeOff(100),
        waitSec(2),
        land(30),
      ),
    ]),
  },

  elevator: {
    zh: '阶梯升降练习',
    en: 'Step Climb & Descent',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        speed(40),
        takeOff(60),
        waitSec(1),
        fly('up', 60),
        waitSec(1),
        fly('up', 60),
        waitSec(2),
        fly('down', 80),
        waitSec(1),
        land(30),
      ),
    ]),
  },

  lights: {
    zh: '灯光秀与 360° 旋转',
    en: 'RGB Light Show & 360° Spin',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        rgb(14, 165, 233),
        takeOff(120),
        rotate('clockwise', 180),
        rgb(168, 85, 247),
        rotate('clockwise', 180),
        rgb(16, 185, 129),
        waitSec(1),
        land(30),
      ),
    ]),
  },

  square: {
    zh: '方形巡航（循环练习）',
    en: 'Square Patrol (Loop)',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        takeOff(100),
        repeat(4, fly('forward', 80), rotate('clockwise', 90)),
        land(30),
      ),
    ]),
  },

  triangle: {
    zh: '正三角形航线（外角 120°）',
    en: 'Equilateral Triangle (120°)',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        speed(45),
        rgb(245, 158, 11),
        takeOff(100),
        repeat(3, fly('forward', 100), rotate('clockwise', 120)),
        land(30),
      ),
    ]),
  },

  hexagon: {
    zh: '正六边形巡航（高阶循环）',
    en: 'Hexagon Patrol (60° Loop)',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        speed(50),
        rgb(6, 182, 212),
        takeOff(110),
        repeat(6, fly('forward', 65), rotate('clockwise', 60)),
        land(30),
      ),
    ]),
  },

  zigzag: {
    zh: 'S 形绕桩航线',
    en: 'S-Curve Slalom Path',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        speed(55),
        takeOff(100),
        repeat(
          2,
          rgb(14, 165, 233),
          fly('forward', 60),
          fly('right', 60),
          rgb(16, 185, 129),
          fly('forward', 60),
          fly('left', 60),
        ),
        land(30),
      ),
    ]),
  },

  stunt_circle_demo: {
    zh: '绕圆与空中菱形（平面特技）',
    en: 'Circle & Diamond (2D Stunts)',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        speed(60),
        rgb(14, 165, 233),
        takeOff(100),
        blk('drone_stunt_circle', {
          fields: { DIRECTION: 'clockwise' },
          inputs: { RADIUS: num(60) },
        }),
        rgb(168, 85, 247),
        blk('drone_stunt_diamond', {
          inputs: { SIZE: num(60) },
        }),
        rgb(16, 185, 129),
        land(30),
      ),
    ]),
  },

  stunt_wave_helix: {
    zh: '波浪起伏与螺旋爬升（3D 特技）',
    en: 'Wave & 3D Helix Climb',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        speed(55),
        rgb(6, 182, 212),
        takeOff(90),
        blk('drone_stunt_wave', {
          inputs: { DISTANCE: num(120), HEIGHT: num(30) },
        }),
        rgb(245, 158, 11),
        blk('drone_stunt_helix', {
          fields: { DIRECTION: 'up' },
          inputs: { RADIUS: num(50), HEIGHT: num(60) },
        }),
        rgb(16, 185, 129),
        land(30),
      ),
    ]),
  },

  stunt_show: {
    zh: '特技飞行秀（画圆 + 8字 + 炫彩陀螺）',
    en: 'Stunt Flight Show (Circle + Fig-8 + Spin)',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        speed(60),
        rgb(14, 165, 233),
        takeOff(110),
        blk('drone_stunt_circle', {
          fields: { DIRECTION: 'clockwise' },
          inputs: { RADIUS: num(60) },
        }),
        rgb(168, 85, 247),
        blk('drone_stunt_figure_eight', {
          inputs: { RADIUS: num(50) },
        }),
        blk('drone_stunt_spin_show', {
          inputs: { TURNS: num(2) },
        }),
        rgb(16, 185, 129),
        land(30),
      ),
    ]),
  },

  stunt_key_stage: {
    zh: '键盘一键特技秀（1–7 键触发）',
    en: 'Keyboard Stunt Stage (Keys 1–7)',
    state: workspaceState([
      stack(
        40,
        30,
        blk('drone_when_key_pressed', { fields: { KEY: ' ' } }),
        blk('drone_unlock_drone'),
        speed(60),
        takeOff(100),
      ),
      stack(
        40,
        220,
        blk('drone_when_key_pressed', { fields: { KEY: '1' } }),
        blk('drone_stunt_circle', {
          fields: { DIRECTION: 'clockwise' },
          inputs: { RADIUS: num(60) },
        }),
      ),
      stack(
        40,
        355,
        blk('drone_when_key_pressed', { fields: { KEY: '2' } }),
        blk('drone_stunt_figure_eight', {
          inputs: { RADIUS: num(50) },
        }),
      ),
      stack(
        40,
        490,
        blk('drone_when_key_pressed', { fields: { KEY: '3' } }),
        blk('drone_stunt_wave', {
          inputs: { DISTANCE: num(120), HEIGHT: num(30) },
        }),
      ),
      stack(
        430,
        30,
        blk('drone_when_key_pressed', { fields: { KEY: '4' } }),
        blk('drone_stunt_diamond', {
          inputs: { SIZE: num(60) },
        }),
      ),
      stack(
        430,
        165,
        blk('drone_when_key_pressed', { fields: { KEY: '5' } }),
        blk('drone_stunt_spin_show', {
          inputs: { TURNS: num(2) },
        }),
      ),
      stack(
        430,
        300,
        blk('drone_when_key_pressed', { fields: { KEY: '6' } }),
        blk('drone_stunt_helix', {
          fields: { DIRECTION: 'up' },
          inputs: { RADIUS: num(50), HEIGHT: num(50) },
        }),
      ),
      stack(
        430,
        435,
        blk('drone_when_key_pressed', { fields: { KEY: '7' } }),
        blk('drone_stunt_helix', {
          fields: { DIRECTION: 'down' },
          inputs: { RADIUS: num(50), HEIGHT: num(50) },
        }),
      ),
      stack(
        430,
        570,
        blk('drone_when_key_pressed', { fields: { KEY: 'a' } }),
        land(30),
      ),
    ]),
  },

  spiral: {
    zh: '变量螺旋爬升（变量与调试）',
    en: 'Variable Spiral Climb',
    state: workspaceState(
      [
        stack(
          60,
          40,
          blk('drone_when_run_clicked'),
          blk('drone_unlock_drone'),
          blk('variables_set', {
            fields: { VAR: { id: 'var_step' } },
            inputs: { VALUE: num(50) },
          }),
          takeOff(70),
          repeat(
            4,
            blk('drone_fly_direction', {
              fields: { DIRECTION: 'forward' },
              inputs: {
                DISTANCE: {
                  block: blk('variables_get', {
                    fields: { VAR: { id: 'var_step' } },
                  }),
                },
              },
            }),
            fly('up', 25),
            rotate('clockwise', 90),
            blk('math_change', {
              fields: { VAR: { id: 'var_step' } },
              inputs: { DELTA: num(20) },
            }),
          ),
          land(30),
        ),
      ],
      [{ name: '前进距离', id: 'var_step' }],
    ),
  },

  keyboard: {
    zh: '键盘连续遥控（多事件入口）',
    en: 'Continuous Keyboard Control',
    state: workspaceState([
      stack(
        40,
        30,
        blk('drone_when_key_pressed', { fields: { KEY: ' ' } }),
        blk('drone_unlock_drone'),
        takeOff(100),
      ),
      stack(
        40,
        195,
        blk('drone_when_key_pressed', { fields: { KEY: 'ArrowUp' } }),
        fly('forward', 50),
      ),
      stack(
        40,
        330,
        blk('drone_when_key_pressed', { fields: { KEY: 'ArrowDown' } }),
        fly('backward', 50),
      ),
      stack(
        360,
        30,
        blk('drone_when_key_pressed', { fields: { KEY: 'ArrowLeft' } }),
        fly('left', 50),
      ),
      stack(
        360,
        165,
        blk('drone_when_key_pressed', { fields: { KEY: 'ArrowRight' } }),
        fly('right', 50),
      ),
      stack(
        360,
        300,
        blk('drone_when_key_pressed', { fields: { KEY: 'a' } }),
        land(30),
      ),
      stack(
        360,
        435,
        blk('drone_when_key_pressed', { fields: { KEY: 'b' } }),
        blk('drone_emergency_stop'),
      ),
    ]),
  },

  step_key_mission: {
    zh: '按键分段任务（过程中等待按键）',
    en: 'Step-by-Step Key Mission',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        rgb(14, 165, 233),
        takeOff(100),
        blk('drone_wait_until_key', { fields: { KEY: 'ArrowUp' } }),
        fly('forward', 80),
        blk('drone_wait_until_key', { fields: { KEY: 'ArrowRight' } }),
        fly('right', 80),
        rgb(16, 185, 129),
        blk('drone_wait_until_key', { fields: { KEY: 'a' } }),
        land(30),
      ),
    ]),
  },

  interactive_loop: {
    zh: '互动步进巡航（循环 + 过程事件）',
    en: 'Interactive Loop Patrol',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        takeOff(100),
        repeat(
          4,
          blk('drone_wait_until_key', { fields: { KEY: ' ' } }),
          rgb(14, 165, 233),
          fly('forward', 60),
          rotate('clockwise', 90),
          blk('controls_if', {
            inputs: {
              IF0: {
                block: blk('drone_is_key_pressed', { fields: { KEY: 'c' } }),
              },
              DO0: {
                block: rgb(168, 85, 247),
              },
            },
          }),
        ),
        rgb(16, 185, 129),
        land(30),
      ),
    ]),
  },

  safety_sensor: {
    zh: '避障激光条件绕行（逻辑判断）',
    en: 'Obstacle Sensor Conditional Detour',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        takeOff(100),
        repeat(
          3,
          blk('controls_if', {
            extraState: { hasElse: true },
            inputs: {
              IF0: {
                block: blk('logic_compare', {
                  fields: { OP: 'LT' },
                  inputs: {
                    A: { block: blk('drone_sensor_obstacle_laser') },
                    B: num(0.8),
                  },
                }),
              },
              DO0: {
                block: chain(rgb(239, 68, 68), fly('left', 60), waitSec(0.5)),
              },
              ELSE: {
                block: chain(rgb(16, 185, 129), fly('forward', 60)),
              },
            },
          }),
        ),
        land(30),
      ),
    ]),
  },

  battery_guard: {
    zh: '电量安全检测起降（条件判断）',
    en: 'Battery Safety Takeoff Check',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('controls_if', {
          extraState: { hasElse: true },
          inputs: {
            IF0: {
              block: blk('logic_compare', {
                fields: { OP: 'GT' },
                inputs: {
                  A: { block: blk('drone_sensor_voltage') },
                  B: num(3.7),
                },
              }),
            },
            DO0: {
              block: chain(
                rgb(16, 185, 129),
                blk('drone_unlock_drone'),
                takeOff(100),
                waitSec(2),
                land(30),
              ),
            },
            ELSE: {
              block: chain(rgb(239, 68, 68), waitSec(1)),
            },
          },
        }),
      ),
    ]),
  },

  vision_tag: {
    zh: 'AprilTag 识别点灯',
    en: 'AprilTag Light Demo',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        takeOff(100),
        repeat(
          60,
          blk('controls_if', {
            extraState: { hasElse: true },
            inputs: {
              IF0: { block: blk('logic_compare', {
                fields: { OP: 'EQ' },
                inputs: { A: { block: blk('drone_sensor_qr_code_id') }, B: num(visionDemoTagId) },
              }) },
              DO0: { block: rgb(0, 255, 0) },
              ELSE: { block: rgb(14, 165, 233) },
            },
          }),
          waitSec(0.5),
        ),
        land(30),
      ),
    ]),
  },

  vision_line_lab: {
    zh: '巡线 LAB 空中识线',
    en: 'Airborne Line Detection with LAB',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_simulate_clicked'),
        blk('drone_switch_open_mv_mode', { fields: { MODE: '03' } }),
        lineLab(),
        takeOff(100),
        waitSec(2),
        blk('drone_line_following_flight', { fields: { DIRECTION: '01' } }),
        waitSec(2),
        land(30),
      ),
    ]),
  },

  sensors: {
    zh: '传感器实时监测面板',
    en: 'Live Sensor Monitor',
    state: workspaceState([
      { type: 'drone_sensor_voltage', x: 60, y: 40 },
      { type: 'drone_sensor_laser_height', x: 60, y: 95 },
      { type: 'drone_sensor_pressure_altitude', x: 60, y: 150 },
      { type: 'drone_sensor_obstacle_laser', x: 60, y: 205 },
      { type: 'drone_sensor_optical_flow_x', x: 60, y: 260 },
      { type: 'drone_sensor_optical_flow_y', x: 60, y: 315 },
      { type: 'drone_sensor_accel_z', x: 60, y: 370 },
    ]),
  },
};
