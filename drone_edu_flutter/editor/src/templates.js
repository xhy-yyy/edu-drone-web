// Built-in middle-school classroom flight mission templates (Blockly 12 serialization JSON)

export const TEMPLATE_WORKSPACES = {
  hover: {
    zh: '入门起降悬停',
    en: 'Basic Takeoff & Hover',
    state: {
      blocks: {
        languageVersion: 0,
        blocks: [
          {
            type: 'drone_when_run_clicked',
            x: 60,
            y: 40,
            next: {
              block: {
                type: 'drone_take_off',
                inputs: {
                  HEIGHT: { shadow: { type: 'math_number', fields: { NUM: 100 } } },
                },
                next: {
                  block: {
                    type: 'drone_wait',
                    inputs: {
                      DURATION: { shadow: { type: 'math_number', fields: { NUM: 2 } } },
                    },
                    next: {
                      block: {
                        type: 'drone_land_drone',
                        inputs: {
                          SPEED: { shadow: { type: 'math_number', fields: { NUM: 30 } } },
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        ],
      },
    },
  },
  square: {
    zh: '方形巡航（循环练习）',
    en: 'Square Patrol (Loop)',
    state: {
      blocks: {
        languageVersion: 0,
        blocks: [
          {
            type: 'drone_when_run_clicked',
            x: 60,
            y: 40,
            next: {
              block: {
                type: 'drone_take_off',
                inputs: {
                  HEIGHT: { shadow: { type: 'math_number', fields: { NUM: 100 } } },
                },
                next: {
                  block: {
                    type: 'controls_repeat_ext',
                    inputs: {
                      TIMES: { shadow: { type: 'math_number', fields: { NUM: 4 } } },
                      DO: {
                        block: {
                          type: 'drone_fly_direction',
                          fields: { DIRECTION: 'forward' },
                          inputs: {
                            DISTANCE: { shadow: { type: 'math_number', fields: { NUM: 80 } } },
                          },
                          next: {
                            block: {
                              type: 'drone_rotate_drone',
                              fields: { DIRECTION: 'clockwise' },
                              inputs: {
                                ANGLE: { shadow: { type: 'math_number', fields: { NUM: 90 } } },
                              },
                            },
                          },
                        },
                      },
                    },
                    next: {
                      block: {
                        type: 'drone_land_drone',
                        inputs: {
                          SPEED: { shadow: { type: 'math_number', fields: { NUM: 30 } } },
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        ],
      },
    },
  },
  lights: {
    zh: '灯光秀与 360° 旋转',
    en: 'RGB Light Show & 360° Spin',
    state: {
      blocks: {
        languageVersion: 0,
        blocks: [
          {
            type: 'drone_when_run_clicked',
            x: 60,
            y: 40,
            next: {
              block: {
                type: 'drone_set_aircraft_light_rgb',
                inputs: {
                  R: { shadow: { type: 'math_number', fields: { NUM: 14 } } },
                  G: { shadow: { type: 'math_number', fields: { NUM: 165 } } },
                  B: { shadow: { type: 'math_number', fields: { NUM: 233 } } },
                },
                next: {
                  block: {
                    type: 'drone_take_off',
                    inputs: {
                      HEIGHT: { shadow: { type: 'math_number', fields: { NUM: 120 } } },
                    },
                    next: {
                      block: {
                        type: 'drone_rotate_drone',
                        fields: { DIRECTION: 'clockwise' },
                        inputs: {
                          ANGLE: { shadow: { type: 'math_number', fields: { NUM: 360 } } },
                        },
                        next: {
                          block: {
                            type: 'drone_set_aircraft_light_rgb',
                            inputs: {
                              R: { shadow: { type: 'math_number', fields: { NUM: 16 } } },
                              G: { shadow: { type: 'math_number', fields: { NUM: 185 } } },
                              B: { shadow: { type: 'math_number', fields: { NUM: 129 } } },
                            },
                            next: {
                              block: {
                                type: 'drone_land_drone',
                                inputs: {
                                  SPEED: { shadow: { type: 'math_number', fields: { NUM: 30 } } },
                                },
                              },
                            },
                          },
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        ],
      },
    },
  },
  sensors: {
    zh: '传感器实时监测面板',
    en: 'Live Sensor Monitor',
    state: {
      blocks: {
        languageVersion: 0,
        blocks: [
          { type: 'drone_sensor_voltage', x: 60, y: 40 },
          { type: 'drone_sensor_laser_height', x: 60, y: 95 },
          { type: 'drone_sensor_optical_flow_x', x: 60, y: 150 },
          { type: 'drone_sensor_optical_flow_y', x: 60, y: 205 },
          { type: 'drone_sensor_gyro_z', x: 60, y: 260 },
        ],
      },
    },
  },
};
