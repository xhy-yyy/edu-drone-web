export default {
  // Navigation menu
  nav: {
    file: '文件',
    edit: '编辑',
    tutorial: '教程'
  },

  // File menu
  file: {
    openFromComputer: '从电脑中打开',
    saveToComputer: '保存到电脑'
  },

  // Edit menu
  edit: {
    clear: '清空'
  },

  // Connection status
  connection: {
    notConnected: '未连接',
    bluetooth: '蓝牙'
  },

  // Control buttons
  controls: {
    stopProgram: '停止程序',
    startProgram: '开始运行',
    emergencyStop: '急停'
  },

  // Stage panel
  stage: {
    dragSensorBlocks: '将传感器积木拖到编程区',
    viewDroneStatus: '以在此处查看无人机状态'
  },

  // Drone panel
  drone: {
    title: '无人机',
    name: '名称',
    display: '显示',
    size: '大小',
    direction: '方向'
  },

  // Console
  console: {
    title: '控制台日志',
    logsWillShow: '日志将在这里显示',
    filterTooltip: '过滤字节数据',
    clearTooltip: '清空控制台'
  },

  // Bluetooth panel
  bluetooth: {
    title: '蓝牙设备',
    searching: '搜索中...',
    searchDevices: '搜索设备',
    discoveredDevices: '发现的设备',
    noDevicesFound: '还没有发现设备',
    searchNearbyDrones: '点击上方按钮搜索附近的无人机',
    disconnect: '断开连接',
    connect: '连接'
  },

  // Status messages
  status: {
    emergencyLandingComplete: '紧急降落完成',
    sendingEmergencyStop: '发送急停指令...',
    emergencyStopComplete: '急停降落完成',
    emergencyStopFailed: '急停失败',
    blockComplete: '完成',
    blockEmergencyComplete: '紧急执行完成',
    blockExecutionComplete: '执行完成',
    moduleGroupComplete: '模块组执行完成',
    programComplete: '程序执行完成',
    stoppingProgram: '停止程序执行...',
    programStopped: '程序执行已停止',
    programInterrupted: '程序执行被中断',
    noRunBlockFound: '没有找到 "当▶️被点击时" 积木',
    noRunnableBlocks: '请在运行事件下连接要执行的积木',
    sendingPhotoCommand: '发送拍照指令...',
    connectBluetoothFirst: '请先连接蓝牙',
    programStarting: '程序开始执行...'
  },

  // Console logs
  vision: {
    cameraLocked: '请先验证设备连接密码，再切换相机模式。',
    invalidMode: '当前相机模式不可用。',
    modeGroundRequired: '请保持电机未解锁状态后再切换相机模式。',
    modeBusy: '正在切换相机模式，请稍候。',
    modeTimeout: '飞控未确认相机模式切换。',
    lineLabTimeout: '飞控未确认巡线 LAB 阈值。',
    invalidLineLab: '请核对 LAB 范围：L 为 0–100，A 和 B 为 −128–127，每组最小值须小于或等于最大值。',
    simProgramOnly: '请从「3D 模拟试飞」启动这段程序。',
    simLineTakeoffRequired: '请先在仿真中起飞，再开始循线。',
    simLineDirectionMismatch: '所选方向与仿真线路方向不一致。',
    simLineFollowing: '已识别线路，沿线飞行',
    simLineWaiting: '丢失线路，悬停等待识别',
    simLineEnd: '已到达仿真线路终点',
    groundRequired: '请保持电机未解锁（未飞行）状态后再拍照，避免阻塞飞行控制。',
    deviceLocked: '请先验证设备连接密码，再拍照。',
    photoBusy: '照片正在传输，请等待完成。',
    photoCancelled: '已取消本次拍照传输。',
    photoNoResponse: '拍照超时，未收到飞控的拍照确认（0x2C）。',
    photoNoImage: '拍照超时，飞控已确认拍照请求，但未收到 OpenMV 回传照片（请确认 OpenMV 已连接下视串口且运行 main.py）。',
    photoStalled: '照片传输中断，已收到 {count} 片（自动重传仍未恢复）。',
    photoAckFailed: '无法通过蓝牙确认照片分片。',
    photoFailed: '飞控等待 8 秒未收到下视 OpenMV 照片。请检查 OpenMV 串口连线及 main.py（JPEG 需 ≤ 10 KB）。',
    photoIncomplete: '收到的 JPEG 数据不完整或校验异常。',
    photoUnavailable: '这张照片已不可用。',
    photoSaved: '照片已保存',
    disconnected: '蓝牙已断开，照片传输已结束。',
  },
  logs: {
    workspaceBlocksChanged: '工作区块数量变化',
    sensorDataChanged: '传感器数据变化，更新显示',
    sensorBlocksChanged: '传感器块变化',
    connectingDevice: '开始连接设备',
    bufferMonitoring: '启动缓冲区监控',
    bluetoothSending: '蓝牙发送',
    preparingSend: '准备发送',
    description: '描述',
    data: '数据',
    parsing: '解析',
    sending: '正在发送',
    sendComplete: '发送完成',
    sendFailed: '发送失败',
    twoPhaseResponse: '两阶段响应',
    firstPhaseComplete: '第一阶段完成，指令已发送，等待第二阶段（无超时）',
    receivedInitialConfirm: '收到初步确认，继续等待完成信号',
    executionComplete: '执行完成',
    receivedSecondPhase: '收到第二阶段完成',
    resolvingTwoPhase: '执行完成，正在 resolve',
    ignoringExtraSignal: '收到一个额外的完成信号，已忽略',
    droneAutonomousCommand: '收到无人机自主执行的指令完成信号',
    imageTransferComplete: '处理图片传输完成信号失败',
    clearHighlight: '每个指令执行完成后清除高亮',
    ensureClearHighlight: '确保在执行完成后清除所有高亮',
    moduleGroupClick: '模块组点击',
    sendingEmergencyReset: '发送急停指令重置无人机状态',
    droneResetComplete: '无人机状态重置完成',
    emergencyCommandFailed: '急停指令发送失败，继续执行',
    imageConfirmFailed: '发送图片确认失败',
    waitingEmergencyComplete: '等待急停指令处理完成'
  },

  // Language selector
  language: {
    chinese: '中文(简体)',
    english: 'English',
    selectLanguage: '选择语言'
  },

  // Blockly module
  blockly: {
    // Categories
    events: '事件',
    droneActions: '无人机动作',
    droneStunts: '特技动作',
    droneSettings: '无人机设置',
    control: '控制',
    sensors: '传感器',
    logic: '逻辑',
    loops: '循环',
    math: '数学',
    variables: '变量',
    functions: '函数',
    testing: '测试中',
    testingActions: '── 视觉 / 外设动作（测试中）──',
    testingSettings: '── 视觉 / 编程台设置与控制（测试中）──',
    testingSensors: '── 视觉 / 待修固件传感器（测试中）──',

    // Messages
    confirmClear: '确定要清空所有积木吗？',
    filename: '无人机程序',

    // Error messages
    containerNotFound: '容器未找到',
    saveFileFailed: '保存到文件失败',
    parseFileFailed: '解析或加载文件失败',
    openDialogFailed: '打开文件对话框失败',

    // Block names - Actions
    takeOff: '起飞',
    landDrone: '降落',
    emergencyStop: '急停',
    flyDirection: '移动',
    rotateDrone: '旋转',
    unlockDrone: '无人机解锁怠速',
    stuntCircle: '绕圆飞行',
    stuntFigureEight: '8字绕飞',
    stuntWave: '波浪起伏',
    stuntHelix: '螺旋盘旋',
    stuntDiamond: '空中菱形',
    stuntSpinShow: '炫彩陀螺秀',
    flipDrone: '空中翻滚 (0x29)',
    flipBack: '后空翻',
    flipFront: '前空翻',
    flipLeft: '左空翻',
    flipRight: '右空翻',
    radiusCm: '半径 (cm)',
    waveHeightCm: '起伏高度 (cm)',
    helixHeightCm: '爬升/下降高度 (cm)',
    sideLengthCm: '边长 (cm)',
    turnsCount: '圈数',
    climbUp: '螺旋上升',
    descendDown: '螺旋下降',
    wait: '等待',

    // Block names - Settings
    setFlightSpeed: '设置速度',
    switchOpenMvMode: '切换OpenMV模式',
    switchPrevOpenMvMode: '切换前OpenMV模式',
    setAircraftLightRgb: '设置飞机大灯RGB',
    setProgrammingStationTag: '设置编程台定点标签',
    setLineFollowingLabThreshold: '设置巡线LAB阈值',
    setProgrammingStationTakeoffHeight: '设置编程台起飞高度',

    // Block names - Events
    whenRunClicked: '当▶️被点击时',
    whenSimulateClicked: '当 3D 模拟试飞开始时',
    whenKeyPressed: '当按下',
    whenClicked: '当此模块组被点击时',
    waitUntilKey: '等待按下',
    isKeyPressed: '按键被按下',

    // Block names - Sensors
    sensorVoltage: '无人机电压 (V)',
    sensorPressureAltitude: '气压高度 (m)',
    sensorOpticalFlowX: '光流X',
    sensorOpticalFlowY: '光流Y',
    sensorLaserHeight: '定高激光 (m)',
    sensorObstacleLaser: '避障激光 (m)',
    sensorAccelX: '加速度计 X',
    sensorAccelY: '加速度计 Y',
    sensorAccelZ: '加速度计 Z',
    sensorGyroX: '陀螺仪 X',
    sensorGyroY: '陀螺仪 Y',
    sensorGyroZ: '陀螺仪 Z',
    sensorOffsetX: 'X偏移',
    sensorOffsetY: 'Y偏移',
    sensorQrCodeId: 'AprilTag 标签 ID',

    // Input labels
    height: '高度 (cm)',
    distance: '距离 (cm)',
    speed: '速度',
    direction: '方向',
    angle: '角度 (°)',
    duration: '时长 (秒)',
    speedRange: '速度 (1-100)',
    mode: '模式',
    rValue: 'R值 (0-255)',
    gValue: 'G值 (0-255)',
    bValue: 'B值 (0-255)',
    xOffset: 'X偏移',
    yOffset: 'Y偏移',
    offsetType: '偏移类型',
    dataByte1: '数据字节1',
    dataByte2: '数据字节2',
    dataByte3: '数据字节3',
    dataByte4: '数据字节4',

    // Direction options
    forward: '前进',
    backward: '后退',
    left: '左移',
    right: '右移',
    up: '上升',
    down: '下降',
    clockwise: '顺时针',
    counterclockwise: '逆时针',

    // OpenMV mode options
    normal: '常规',
    qrCode: '二维码',
    colorPositioning: '颜色定位',
    lineFollowing: '循线',
    specialMarker: '特殊标志',
    colorRecognition: '颜色识别',
    colorDetection: '颜色检测',

    // Direction options for line following
    front: '前',
    back: '后',

    // Direction options for distance offset
    frontBackDirection: '前后方向',
    leftRightDirection: '左右方向',
    offsetLong: '偏长',
    offsetShort: '偏短',

    // Key options
    space: '空格',
    upArrow: '↑ 上箭头',
    downArrow: '↓ 下箭头',
    leftArrow: '← 左箭头',
    rightArrow: '→ 右箭头',

    // Additional block names
    takePhotoSaveCDrive: 'OpenMV 拍照并回传保存',
    fixedPointCurrentTagHeight: '定点当前标签高度',
    lineFollowingFlight: '循线飞行',
    stopLineFollowing: '巡线停止',
    dataResponseAcknowledgment: '收到数据应答',
    droneQrCodeCalibration: '无人机二维码校准',
    qrCodeCalibrationOffset: '二维码校准偏移',
    distanceOffset: '距离偏移',
    controlDroneServo: '控制无人机舵机',
    emitInfraredData: '发射红外数据',
    fixedPointCurrentPositionHeight: '定点当前位置高度'
  }
}
