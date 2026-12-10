// The on-screen layout: one record per key, serialisable to JSON so the editor can save/export it and
// so the same table drives both play and editing (xth's panel edits the very buttons it draws).
export class TouchKeySpec {
  label: string = '';
  codes: string = '';     // b<N> = SDL_GamepadButton N, a<N> = axis; "b:2,b:0" = combo (down in order, up reversed)
  x: number = 0.5;        // centre, fraction of the game area
  y: number = 0.5;
  factor: number = 1;     // size multiplier
  on: boolean = true;     // shown at all

  constructor(label: string, codes: string, x: number, y: number, factor: number = 1, on: boolean = true) {
    this.label = label; this.codes = codes; this.x = x; this.y = y; this.factor = factor; this.on = on;
  }
}

// MHGU layout, the same button placement xth ships (shoulders in the corners, A/B/X/Y diamond on the
// right, D-pad over the left stick, ± at the top centre) plus the Charge Blade's X+A on its own key.
export function defaultLayout(): TouchKeySpec[] {
  return [
    new TouchKeySpec('ZL', 'a:4', 0.062, 0.100, 1.0),
    new TouchKeySpec('L', 'b:9', 0.160, 0.100, 1.0),
    new TouchKeySpec('R', 'b:10', 0.945, 0.100, 1.0),
    new TouchKeySpec('ZR', 'a:5', 0.845, 0.100, 1.0),
    new TouchKeySpec('X', 'b:2', 0.845, 0.355, 1.0),
    new TouchKeySpec('Y', 'b:3', 0.775, 0.520, 1.0),
    new TouchKeySpec('A', 'b:0', 0.945, 0.520, 1.0),
    new TouchKeySpec('B', 'b:1', 0.845, 0.680, 1.0),
    new TouchKeySpec('−', 'b:4', 0.390, 0.085, 0.8),
    new TouchKeySpec('+', 'b:6', 0.610, 0.085, 0.8),
    new TouchKeySpec('▲', 'b:11', 0.130, 0.300, 0.85),
    new TouchKeySpec('◀', 'b:13', 0.062, 0.430, 0.85),
    new TouchKeySpec('▶', 'b:14', 0.198, 0.430, 0.85),
    new TouchKeySpec('▼', 'b:12', 0.130, 0.560, 0.85),
    new TouchKeySpec('X+A', 'b:2,b:0', 0.700, 0.880, 1.05),
    new TouchKeySpec('收刀', 'b:3', 0.560, 0.930, 0.9),
  ];
}

// One line per key, tab separated: label, codes, x, y, factor, on. Readable, diff-able, and it is what
// 导出配置 puts on the clipboard (a whole JSON blob is harder to hand-edit on a phone).
export function serialize(layout: TouchKeySpec[]): string {
  let out: string = 'mhgu-touch-1';
  for (let i = 0; i < layout.length; i++) {
    const k: TouchKeySpec = layout[i];
    out += '\n' + k.label + '\t' + k.codes + '\t' + k.x.toFixed(4) + '\t' + k.y.toFixed(4) + '\t'
      + k.factor.toFixed(2) + '\t' + (k.on ? '1' : '0');
  }
  return out;
}

export function deserialize(text: string): TouchKeySpec[] {
  const lines: string[] = text.split('\n');
  if (lines.length < 2 || lines[0].trim() !== 'mhgu-touch-1') return defaultLayout();
  const out: TouchKeySpec[] = [];
  for (let i = 1; i < lines.length; i++) {
    const parts: string[] = lines[i].split('\t');
    if (parts.length < 6) continue;
    out.push(new TouchKeySpec(parts[0], parts[1], parseFloat(parts[2]), parseFloat(parts[3]),
      parseFloat(parts[4]), parts[5] === '1'));
  }
  return out.length > 0 ? out : defaultLayout();
}
