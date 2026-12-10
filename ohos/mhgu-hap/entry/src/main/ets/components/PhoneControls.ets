import { TouchKey } from './TouchKey';
import { TouchStick } from './TouchStick';

// The MHGU on-screen controller, arranged like the layout xth ships (shoulders in the
// top corners, A/B/X/Y in their diamond on the right, D-pad over the left stick, start
// and select at the top centre) plus the one combo this port exists for: X+A.
//
// "codes" is what the key sends: b<N> = SDL_GamepadButton N, a<N> = SDL_GamepadAxis N
// (pressed = 32767). Several codes separated by commas are a combo: they go down in
// order and come up in reverse, so the game reads them as one action.
class KeySpec {
  label: string;
  codes: string;
  x: number;
  y: number;
  factor: number;
  constructor(label: string, codes: string, x: number, y: number, factor: number = 1) {
    this.label = label; this.codes = codes; this.x = x; this.y = y; this.factor = factor;
  }
}

const MHGU_KEYS: KeySpec[] = [
  new KeySpec('ZL', 'a:4', 0.062, 0.10, 1),
  new KeySpec('L', 'b:9', 0.160, 0.10, 1),
  new KeySpec('R', 'b:10', 0.945, 0.10, 1),
  new KeySpec('ZR', 'a:5', 0.845, 0.10, 1),
  new KeySpec('X', 'b:2', 0.845, 0.355, 1),
  new KeySpec('Y', 'b:3', 0.775, 0.520, 1),
  new KeySpec('A', 'b:0', 0.945, 0.520, 1),
  new KeySpec('B', 'b:1', 0.845, 0.680, 1),
  new KeySpec('−', 'b:4', 0.390, 0.085, 0.8),
  new KeySpec('+', 'b:6', 0.610, 0.085, 0.8),
  new KeySpec('▲', 'b:11', 0.130, 0.300, 0.85),
  new KeySpec('◀', 'b:13', 0.062, 0.430, 0.85),
  new KeySpec('▶', 'b:14', 0.198, 0.430, 0.85),
  new KeySpec('▼', 'b:12', 0.130, 0.560, 0.85),
  new KeySpec('X+A', 'b:2,b:0', 0.700, 0.880, 1.05),
  new KeySpec('收刀', 'b:3', 0.560, 0.930, 0.9),
];

@Component
export struct PhoneControls {
  @Prop areaW: number = 0;
  @Prop areaH: number = 0;
  @Prop face: number = 0.55;
  onKey: (codes: string, down: boolean) => void = () => {};
  onStick: (side: number, x: number, y: number) => void = () => {};

  private keySize(): number { return Math.max(40, Math.min(56, this.areaH * 0.125)); }
  private stickSize(): number { return Math.max(96, Math.min(132, this.areaH * 0.32)); }

  build() {
    Stack() {
      TouchStick({
        side: 0, diameter: this.stickSize(), px: 0.155, py: 0.735,
        areaW: this.areaW, areaH: this.areaH, face: this.face,
        onAxis: (x: number, y: number) => { this.onStick(0, x, y); }
      })
      TouchStick({
        side: 1, diameter: this.stickSize(), px: 0.805, py: 0.320,
        areaW: this.areaW, areaH: this.areaH, face: this.face * 0.9,
        onAxis: (x: number, y: number) => { this.onStick(1, x, y); }
      })
      ForEach(MHGU_KEYS, (k: KeySpec) => {
        TouchKey({
          label: k.label, codes: k.codes, px: k.x, py: k.y,
          diam: this.keySize() * k.factor, areaW: this.areaW, areaH: this.areaH, face: this.face,
          onDown: (c: string) => { this.onKey(c, true); },
          onUp: (c: string) => { this.onKey(c, false); }
        })
      }, (k: KeySpec) => k.label + k.codes)
    }
    .width('100%').height('100%')
  }
}
