import { TouchKey } from './TouchKey';
import { TouchStick } from './TouchStick';
import { TouchKeySpec, defaultLayout, deserialize } from './TouchLayout';

// The whole on-screen controller: the saved layout's keys, the left stick (movement) and the right one
// (camera). `editing` turns presses into drags so the layout can be rearranged in place, exactly like
// xth's editor edits the buttons it draws.
@Component
export struct PhoneControls {
  @Prop areaW: number = 0;
  @Prop areaH: number = 0;
  @Prop face: number = 0.55;
  @Prop layoutJson: string = '';
  @Prop editing: boolean = false;
  @Prop selIndex: number = -1;
  onKey: (codes: string, down: boolean) => void = () => {};
  onStick: (side: number, x: number, y: number) => void = () => {};
  onDragKey: (index: number, dx: number, dy: number) => void = () => {};
  onSelectKey: (index: number) => void = () => {};

  private specs(): TouchKeySpec[] {
    return this.layoutJson.length > 0 ? deserialize(this.layoutJson) : defaultLayout();
  }

  private keySize(): number { return Math.max(38, Math.min(56, this.areaH * 0.125)); }
  private stickSize(): number { return Math.max(96, Math.min(132, this.areaH * 0.32)); }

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
            onSelect: () => { this.onSelectKey(i); }
          })
        }
      }, (k: TouchKeySpec, i: number) => k.label + i.toString() + k.x.toFixed(3) + k.y.toFixed(3))
    }
    .width('100%').height('100%')
  }
}
