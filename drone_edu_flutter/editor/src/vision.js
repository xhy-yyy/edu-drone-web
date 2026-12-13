export const maxPhotoChunkSize = 128;
export const maxPhotoFragments = 81;
export const visionDemoTagId = 4;
export const maxVisionDemoTagId = 586;
export const maxJpegSize = 10 * 1024;
// Starting preset for matte black tape on a light surface.
export const lineLabDefaults = Object.freeze([0, 35, -20, 20, -20, 20]);
export const lineLabKeys = Object.freeze(['L_MIN', 'L_MAX', 'A_MIN', 'A_MAX', 'B_MIN', 'B_MAX']);
export const simLineTrack = Object.freeze({ startY: -1.5, endY: 2.5, halfWidth: 0.04 });

export function lineLabFromBlock(params) {
  return lineLabKeys.map((key, index) => params?.[key] ?? lineLabDefaults[index]);
}

export function validLineLab(values) {
  return Array.isArray(values) && values.length === lineLabDefaults.length &&
    values.every((value, index) => Number.isInteger(value) &&
      value >= (index < 2 ? 0 : -128) && value <= (index < 2 ? 100 : 127)) &&
    values[0] <= values[1] && values[2] <= values[3] && values[4] <= values[5];
}

export function readSimVision(vision, pose) {
  const x = pose.viewX ?? 0;
  const y = pose.viewY ?? 0;
  // Idealized downward camera: an approximately 60-degree view, with a
  // small near-field allowance for the finite size of the ground targets.
  const radius = 0.16 + Math.max(0, pose.viewAlt ?? 0) * 0.58;
  if (vision.simCameraMode === 'line') {
    const bounds = vision.simLineLab ?? lineLabDefaults;
    const { startY, endY, halfWidth } = simLineTrack;
    const onLine = Math.hypot(Math.max(0, Math.abs(x) - halfWidth), y - Math.max(startY, Math.min(endY, y))) <= radius;
    const lineColor = [2, 0, 0];
    const matches = lineColor.every((value, index) => value >= bounds[index * 2] && value <= bounds[index * 2 + 1]);
    return { qrCodeId: -1, simLineDetected: Number(onLine && matches) };
  }
  return { qrCodeId: Math.hypot(x, y) <= radius ? (vision.demoTagId ?? -1) : -1, simLineDetected: 0 };
}

export function readPhotoFragment(packet) {
  if (!packet || packet.length < 9) return null;
  const length = packet[4] | (packet[5] << 8);
  if (length > maxPhotoChunkSize || packet.length !== length + 9) return null;

  const end = 6 + length;
  const checksum = packet[end] | (packet[end + 1] << 8);
  let sum = 0;
  for (let i = 2; i < end; i++) sum += packet[i];
  // The stock firmware does not initialize the byte after the checksum.
  return (sum & 0xffff) === checksum ? packet.slice(6, end) : null;
}

export function assembleJpeg(fragments) {
  const size = Array.from(fragments.values()).reduce((sum, bytes) => sum + bytes.length, 0);
  if (size < 4 || size > maxJpegSize) return null;

  const jpeg = new Uint8Array(size);
  let offset = 0;
  for (let sequence = 0; sequence < fragments.size; sequence++) {
    const bytes = fragments.get(sequence);
    if (!bytes || (bytes.length === 0 && sequence !== fragments.size - 1)) return null;
    jpeg.set(bytes, offset);
    offset += bytes.length;
  }
  if (jpeg[0] !== 0xff || jpeg[1] !== 0xd8) return null;

  // Trim optional trailing 0x00 alignment padding after JPEG EOI (0xFF 0xD9).
  let end = jpeg.length;
  while (end > 2 && jpeg[end - 1] === 0x00) end--;
  if (end < 4 || jpeg[end - 2] !== 0xff || jpeg[end - 1] !== 0xd9) return null;
  return end === jpeg.length ? jpeg : jpeg.slice(0, end);
}
