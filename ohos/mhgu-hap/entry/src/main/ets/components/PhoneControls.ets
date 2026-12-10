import { TouchKey } from './TouchKey';
import { TouchStick } from './TouchStick';
import { TouchKeySpec, defaultLayout, deserialize } from './TouchLayout';

// The whole on-screen controller: the saved layout's keys, the left stick (movement) and the right one
// (camera). `editing` turns presses into drags so the layout can be rearranged in place.
//
// Slide combo (xth's 滑动组合): hold a key and slide the same finger onto another one and both of its
// buttons go down together, released in reverse when the finger lifts. This is how a phone does the
// Charge Blade's X+A without a dedicated key: press X, slide onto A, the game sees X+A. The first
// target latches (sliding back out does not un-press it), which is what makes fast flicks reliable.
@Component
export struct PhoneControls {
  @Prop areaW: number = 0;
  @Prop areaH: number = 0;
  @Prop face: number = 0.55;
  @Prop layoutJson: string = '';
  @Prop editing: boolean = false;
  @Prop selIndex: number = -1;
  @Prop slideCombo: boolean = true;
  onKey: (codes: string, down: boolean) => void = () => {};
  onStick: (side: number, x: number, y: number) => void = () => {};
  onDragKey: (index: number, dx: number, dy: number) => void = () => {};
  onSelectKey: (index: number) => void = () => {};

  // partner[held key] = the key its finger slid onto; comboOrder keeps the release order straight
  private partner: Map<number, number> = new Map<number, number>();
  private comboOrder: number[] = [];

  private specs(): TouchKeySpec[] {
    return this.layoutJson.length > 0 ? deserialize(this.layoutJson) : defaultLayout();
  }

  private keySize(): number { return Math.max(38, Math.min(56, this.areaH * 0.125)); }
  private stickSize(): number { return Math.max(96, Math.min(132, this.areaH * 0.32)); }

  private centre(k: TouchKeySpec): number[] {
    return [this.areaW * k.x, this.areaH * k.y];
  }

  private slideMove(from: number, x: number, y: number): void {
    if (!this.slideCombo || this.editing) return;
    if (this.partner.has(from)) return;                 // latched: the first target wins
    const list: TouchKeySpec[] = this.specs();
    for (let j = 0; j < list.length; j++) {
      if (j === from || !list[j].on) continue;
      const c: number[] = this.centre(list[j]);
      const r: number = this.keySize() * list[j].factor * 0.62 + 8;   // a little slop for fast fingers
      const dx: number = x - c[0];
      const dy: number = y - c[1];
      if (dx * dx + dy * dy > r * r) continue;
      this.partner.set(from, j);
      this.comboOrder.push(j);
      this.onKey(list[j].codes, true);                  // the combo's second button goes down
      return;
    }
  }

  private slideRelease(from: number): void {
    const j: number = this.partner.has(from) ? this.partner.get(from) as number : -1;
    if (j < 0) return;
    const list: TouchKeySpec[] = this.specs();
    if (j < list.length) this.onKey(list[j].codes, false);   // release the combo's target first
    this.partner.delete(from);
    this.comboOrder = this.comboOrder.filter((v: number) => v !== j);
  }

  build() {
    Stack() {
      TouchStick({
        side: 0, diameter: this.stickSize(), px: 0.155, py: 0.735,
        areaW: this.areaW, areaH: this.areaH, face: this.face,
        onAxis: (x: number, y: number) => { if (!this.editing) this.onStick(0, x, y); }
      })
      TouchStick({
        side: 1, diameter: this.stickSize(), px: 0.805, py: 0.320,
        areaW: this.areaW, areaH: this.areaH, face: this.face * 0.9,
        onAxis: (x: number, y: number) => { if (!this.editing) this.onStick(1, x, y); }
      })
      ForEach(this.specs(), (k: TouchKeySpec, i: number) => {
        if (k.on || this.editing) {
          TouchKey({
            label: k.label, codes: k.codes, px: k.x, py: k.y,
            diam: this.keySize() * k.factor, areaW: this.areaW, areaH: this.areaH,
            face: k.on ? this.face : this.face * 0.4,
            editing: this.editing, selected: this.selIndex === i,
            onDown: (c: string) => { this.onKey(c, true); },
            onUp: (c: string) => { this.onKey(c, false); },
            onDrag: (dx: number, dy: number) => { this.onDragKey(i, dx, dy); },
            onSelect: () => { this.onSelectKey(i); },
            onMoveAbs: (x: number, y: number) => { this.slideMove(i, x, y); },
            onReleaseAbs: () => { this.slideRelease(i); }
          })
        }
      }, (k: TouchKeySpec, i: number) => k.label + i.toString() + k.x.toFixed(3) + k.y.toFixed(3))
    }
    .width('100%').height('100%')
  }
}
