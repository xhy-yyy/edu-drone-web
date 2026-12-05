// Built-in classroom & mission demo templates (Blockly 12 serialization JSON)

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
            blk('variables_set', {
              fields: { VAR: { id: 'var_step' } },
              inputs: {
                VALUE: {
                  block: blk('math_arithmetic', {
                    fields: { OP: 'ADD' },
                    inputs: {
                      A: {
                        block: blk('variables_get', {
                          fields: { VAR: { id: 'var_step' } },
                        }),
                      },
                      B: num(20),
                    },
                  }),
                },
              },
            }),
          ),
          land(30),
        ),
      ],
      [{ name: '步长', id: 'var_step' }],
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

  payload_photo: {
    zh: '航拍取证与舵机空投任务',
    en: 'Aerial Photo & Servo Drop Mission',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        speed(45),
        takeOff(110),
        fly('forward', 100),
        rgb(14, 165, 233),
        blk('drone_take_photo_save_c_drive'),
        waitSec(1),
        rgb(249, 115, 22),
        blk('drone_control_drone_servo', { inputs: { ANGLE: num(90) } }),
        waitSec(1),
        blk('drone_control_drone_servo', { inputs: { ANGLE: num(0) } }),
        fly('backward', 100),
        land(30),
      ),
    ]),
  },

  vision_line: {
    zh: 'OpenMV 视觉巡线与标签定点',
    en: 'OpenMV Line Following & Tag Hold',
    state: workspaceState([
      stack(
        60,
        40,
        blk('drone_when_run_clicked'),
        blk('drone_unlock_drone'),
        takeOff(100),
        blk('drone_switch_open_mv_mode', { fields: { MODE: '03' } }),
        blk('drone_line_following_flight', { fields: { DIRECTION: '01' } }),
        waitSec(4),
        blk('drone_stop_line_following'),
        blk('drone_switch_open_mv_mode', { fields: { MODE: '01' } }),
        blk('drone_fixed_point_current_tag_height', {
          inputs: { HEIGHT: num(100) },
        }),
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
      { type: 'drone_sensor_obstacle_laser', x: 60, y: 150 },
      { type: 'drone_sensor_optical_flow_x', x: 60, y: 205 },
      { type: 'drone_sensor_optical_flow_y', x: 60, y: 260 },
      { type: 'drone_sensor_gyro_z', x: 60, y: 315 },
      { type: 'drone_sensor_qr_code_id', x: 60, y: 370 },
    ]),
  },
};
