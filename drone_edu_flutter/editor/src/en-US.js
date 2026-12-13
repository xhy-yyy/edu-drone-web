export default {
  // Navigation menu
  nav: {
    file: 'File',
    edit: 'Edit',
    tutorial: 'Tutorial'
  },

  // File menu
  file: {
    openFromComputer: 'Open from Computer',
    saveToComputer: 'Save to Computer'
  },

  // Edit menu
  edit: {
    clear: 'Clear'
  },

  // Connection status
  connection: {
    notConnected: 'Not Connected',
    bluetooth: 'Bluetooth'
  },

  // Control buttons
  controls: {
    stopProgram: 'Stop Program',
    startProgram: 'Start Program',
    emergencyStop: 'Emergency Stop'
  },

  // Stage panel
  stage: {
    dragSensorBlocks: 'Drag sensor blocks to the programming area',
    viewDroneStatus: 'to view drone status here'
  },

  // Drone panel
  drone: {
    title: 'Drone',
    name: 'Name',
    display: 'Display',
    size: 'Size',
    direction: 'Direction'
  },

  // Console
  console: {
    title: 'Console Log',
    logsWillShow: 'Logs will be displayed here',
    filterTooltip: 'Filter byte data',
    clearTooltip: 'Clear console'
  },

  // Bluetooth panel
  bluetooth: {
    title: 'Bluetooth Devices',
    searching: 'Searching...',
    searchDevices: 'Search Devices',
    discoveredDevices: 'Discovered Devices',
    noDevicesFound: 'No devices found yet',
    searchNearbyDrones: 'Click the button above to search for nearby drones',
    disconnect: 'Disconnect',
    connect: 'Connect'
  },

  // Status messages
  status: {
    emergencyLandingComplete: 'Emergency landing complete',
    sendingEmergencyStop: 'Sending emergency stop command...',
    emergencyStopComplete: 'Emergency stop landing complete',
    emergencyStopFailed: 'Emergency stop failed',
    blockComplete: 'Complete',
    blockEmergencyComplete: 'Emergency execution complete',
    blockExecutionComplete: 'Execution complete',
    moduleGroupComplete: 'Module group execution complete',
    programComplete: 'Program execution complete',
    stoppingProgram: 'Stopping program execution...',
    programStopped: 'Program execution stopped',
    programInterrupted: 'Program execution interrupted',
    noRunBlockFound: 'No "when ▶️ clicked" block found',
    noRunnableBlocks: 'Attach blocks to the run event before starting',
    sendingPhotoCommand: 'Sending photo command...',
    connectBluetoothFirst: 'Please connect Bluetooth first',
    programStarting: 'Program starting...'
  },

  // Console logs
  vision: {
    cameraLocked: 'Enter the device PIN before changing the camera mode.',
    invalidMode: 'This camera mode is unavailable.',
    modeGroundRequired: 'Motors must be disarmed before changing the camera mode.',
    modeBusy: 'The camera mode is being changed.',
    modeTimeout: 'The flight controller did not confirm the camera mode.',
    lineLabTimeout: 'The flight controller did not confirm the LAB thresholds.',
    invalidLineLab: 'Check the LAB bounds: L is 0–100, A and B are −128–127, and each minimum must be at most its maximum.',
    simProgramOnly: 'Start this program from the 3D simulator.',
    simLineTakeoffRequired: 'Take off in the simulator before starting line following.',
    simLineDirectionMismatch: 'The requested direction does not follow the simulated line.',
    simLineFollowing: 'Following the detected line',
    simLineWaiting: 'Line lost · hovering until detected',
    simLineEnd: 'Reached the end of the simulated line',
    groundRequired: 'Motors must be disarmed (not flying) before taking a photo.',
    deviceLocked: 'Enter the device PIN before taking a photo.',
    photoBusy: 'A photo transfer is in progress.',
    photoCancelled: 'Photo transfer cancelled.',
    photoNoResponse: 'Photo capture timed out waiting for the flight controller to acknowledge (0x2C).',
    photoNoImage: 'Photo capture timed out. The flight controller acknowledged, but OpenMV sent no image data.',
    photoStalled: 'Photo transfer stalled after {count} fragments (auto-retry exhausted).',
    photoAckFailed: 'Could not acknowledge the photo fragment over Bluetooth.',
    photoFailed: 'The flight controller waited 8s with no photo from OpenMV. Check the UART wiring and OpenMV main.py (JPEG must be ≤ 10 KB).',
    photoIncomplete: 'The received JPEG is incomplete or invalid.',
    photoUnavailable: 'This photo is no longer available.',
    photoSaved: 'Photo saved',
    disconnected: 'Bluetooth disconnected during photo transfer.',
  },
  logs: {
    workspaceBlocksChanged: 'Workspace blocks count changed',
    sensorDataChanged: 'Sensor data changed, updating display',
    sensorBlocksChanged: 'Sensor blocks changed',
    connectingDevice: 'Starting device connection',
    bufferMonitoring: 'Starting buffer monitoring',
    bluetoothSending: 'Bluetooth sending',
    preparingSend: 'Preparing to send',
    description: 'Description',
    data: 'Data',
    parsing: 'Parsing',
    sending: 'Sending',
    sendComplete: 'Send complete',
    sendFailed: 'Send failed',
    twoPhaseResponse: 'Two-phase response',
    firstPhaseComplete: 'First phase complete, command sent, waiting for second phase (no timeout)',
    receivedInitialConfirm: 'Received initial confirmation, continue waiting for completion signal',
    executionComplete: 'Execution complete',
    receivedSecondPhase: 'Received second phase completion',
    resolvingTwoPhase: 'Execution complete, resolving',
    ignoringExtraSignal: 'Received an extra completion signal, ignored',
    droneAutonomousCommand: 'Received drone autonomous command completion signal',
    imageTransferComplete: 'Failed to process image transfer completion signal',
    clearHighlight: 'Clear highlight after each command execution',
    ensureClearHighlight: 'Ensure all highlights are cleared after execution',
    moduleGroupClick: 'Module group click',
    sendingEmergencyReset: 'Sending emergency stop command to reset drone state',
    droneResetComplete: 'Drone state reset complete',
    emergencyCommandFailed: 'Emergency command send failed, continuing execution',
    imageConfirmFailed: 'Failed to send image confirmation',
    waitingEmergencyComplete: 'Waiting for emergency command processing to complete'
  },

  // Language selector
  language: {
    chinese: '中文(简体)',
    english: 'English',
    selectLanguage: 'Select Language'
  },

  // Blockly module
  blockly: {
    // Categories
    events: 'Events',
    droneActions: 'Drone Actions',
    droneStunts: 'Stunt Moves',
    droneSettings: 'Drone Settings',
    control: 'Control',
    sensors: 'Sensors',
    logic: 'Logic',
    loops: 'Loops',
    math: 'Math',
    variables: 'Variables',
    functions: 'Functions',
    testing: 'Testing',
    testingActions: '── Vision / Peripheral Actions (Beta) ──',
    testingSettings: '── Vision / Station Settings (Beta) ──',
    testingSensors: '── Vision / Pending Sensors (Beta) ──',

    // Messages
    confirmClear: 'Are you sure you want to clear all blocks?',
    filename: 'Drone Program',

    // Error messages
    containerNotFound: 'Container not found',
    saveFileFailed: 'Failed to save to file',
    parseFileFailed: 'Failed to parse or load file',
    openDialogFailed: 'Failed to open file dialog',

    // Block names - Actions
    takeOff: 'Take Off',
    landDrone: 'Land',
    emergencyStop: 'Emergency Stop',
    flyDirection: 'Move',
    rotateDrone: 'Rotate',
    unlockDrone: 'Unlock Drone Idle',
    stuntCircle: 'Fly Circle',
    stuntFigureEight: 'Figure-8 Loop',
    stuntWave: 'Wave Flight',
    stuntHelix: '3D Helix',
    stuntDiamond: 'Diamond Path',
    stuntSpinShow: 'Rainbow Spin',
    flipDrone: 'Aerial Flip',
    flipBack: 'Backflip',
    flipFront: 'Frontflip',
    flipLeft: 'Left Flip',
    flipRight: 'Right Flip',
    radiusCm: 'Radius (cm)',
    waveHeightCm: 'Wave Height (cm)',
    helixHeightCm: 'Vertical Span (cm)',
    sideLengthCm: 'Side (cm)',
    turnsCount: 'Turns',
    climbUp: 'Climb Up',
    descendDown: 'Descend Down',
    wait: 'Wait',

    // Block names - Settings
    setFlightSpeed: 'Set Speed',
    switchOpenMvMode: 'Switch OpenMV Mode',
    switchPrevOpenMvMode: 'Switch Previous OpenMV Mode',
    setAircraftLightRgb: 'Set Aircraft Light RGB',
    setProgrammingStationTag: 'Set Programming Station Tag',
    setLineFollowingLabThreshold: 'Set Line Following LAB Threshold',
    setProgrammingStationTakeoffHeight: 'Set Programming Station Takeoff Height',

    // Block names - Events
    whenRunClicked: 'When ▶️ Clicked',
    whenSimulateClicked: 'When 3D Simulation Starts',
    whenKeyPressed: 'When Key Pressed',
    whenClicked: 'When This Module Group Clicked',
    waitUntilKey: 'Wait Until Key',
    isKeyPressed: 'Key Is Pressed',

    // Block names - Sensors
    sensorVoltage: 'Drone Voltage (V)',
    sensorPressureAltitude: 'Pressure Altitude (m)',
    sensorOpticalFlowX: 'Optical Flow X',
    sensorOpticalFlowY: 'Optical Flow Y',
    sensorLaserHeight: 'Laser Height (m)',
    sensorObstacleLaser: 'Obstacle Laser (m)',
    sensorAccelX: 'Accelerometer X',
    sensorAccelY: 'Accelerometer Y',
    sensorAccelZ: 'Accelerometer Z',
    sensorGyroX: 'Gyroscope X',
    sensorGyroY: 'Gyroscope Y',
    sensorGyroZ: 'Gyroscope Z',
    sensorOffsetX: 'X Offset',
    sensorOffsetY: 'Y Offset',
    sensorQrCodeId: 'AprilTag ID',

    // Input labels
    height: 'Height (cm)',
    distance: 'Distance (cm)',
    speed: 'Speed',
    direction: 'Direction',
    angle: 'Angle (°)',
    duration: 'Duration (seconds)',
    speedRange: 'Speed (1-100)',
    mode: 'Mode',
    rValue: 'R Value (0-255)',
    gValue: 'G Value (0-255)',
    bValue: 'B Value (0-255)',
    xOffset: 'X Offset',
    yOffset: 'Y Offset',
    offsetType: 'Offset Type',
    dataByte1: 'Data Byte 1',
    dataByte2: 'Data Byte 2',
    dataByte3: 'Data Byte 3',
    dataByte4: 'Data Byte 4',

    // Direction options
    forward: 'Forward',
    backward: 'Backward',
    left: 'Left',
    right: 'Right',
    up: 'Up',
    down: 'Down',
    clockwise: 'Clockwise',
    counterclockwise: 'Counterclockwise',

    // OpenMV mode options
    normal: 'Normal',
    qrCode: 'QR Code',
    colorPositioning: 'Color Positioning',
    lineFollowing: 'Line Following',
    specialMarker: 'Special Marker',
    colorRecognition: 'Color Recognition',
    colorDetection: 'Color Detection',

    // Direction options for line following
    front: 'Front',
    back: 'Back',

    // Direction options for distance offset
    frontBackDirection: 'Front / Back',
    leftRightDirection: 'Left / Right',
    offsetLong: 'Overshoot',
    offsetShort: 'Undershoot',

    // Key options
    space: 'Space',
    upArrow: '↑ Up Arrow',
    downArrow: '↓ Down Arrow',
    leftArrow: '← Left Arrow',
    rightArrow: '→ Right Arrow',

    // Additional block names
    takePhotoSaveCDrive: 'Capture & Save Photo',
    fixedPointCurrentTagHeight: 'Hold Altitude on Tag',
    lineFollowingFlight: 'Line Following Flight',
    stopLineFollowing: 'Stop Line Following',
    dataResponseAcknowledgment: 'Data Response Acknowledgment',
    droneQrCodeCalibration: 'Drone QR Code Calibration',
    qrCodeCalibrationOffset: 'QR Code Calibration Offset',
    distanceOffset: 'Distance Offset',
    controlDroneServo: 'Control Drone Servo',
    emitInfraredData: 'Emit Infrared Data',
    fixedPointCurrentPositionHeight: 'Hold Target Altitude'
  }
}
