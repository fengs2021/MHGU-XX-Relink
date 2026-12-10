// One on-screen key. Modelled on NX2Harmony's ControlButton: each finger keeps its own pointer id and
// Down/Up/Cancel come from changedTouches (iterating event.touches makes the first finger look lifted
// whenever a second lands, which is the stuck-key bug). In edit mode it drags instead of pressing.
@Component
export struct TouchKey {
  @Prop label: string = '';
  @Prop codes: string = '';
  @Prop px: number = 0.5;
  @Prop py: number = 0.5;
  @Prop diam: number = 54;
  @Prop areaW: number = 0;
  @Prop areaH: number = 0;
  @Prop face: number = 0.55;
  @Prop editing: boolean = false;
  @Prop selected: boolean = false;
  onDown: (codes: string) => void = () => {};
  onUp: (codes: string) => void = () => {};
  onDrag: (dx: number, dy: number) => void = () => {};
  onSelect: () => void = () => {};
  // absolute finger position in the game area (vp), for the slide-combo hit test in PhoneControls
  onMoveAbs: (x: number, y: number) => void = () => {};
  onReleaseAbs: () => void = () => {};

  @State private pressed: boolean = false;
  private pointer: number = -1;
  private lastX: number = 0;
  private lastY: number = 0;

  aboutToDisappear(): void {
    if (this.pointer >= 0) { if (!this.editing) this.onUp(this.codes); this.pointer = -1; this.pressed = false; }
  }

  private handle(event: TouchEvent): void {
    if (event.type === TouchType.Cancel) {
      if (this.pointer >= 0) {
        if (!this.editing) { this.onUp(this.codes); this.onReleaseAbs(); }
        this.pointer = -1; this.pressed = false;
      }
      return;
    }
    event.changedTouches.forEach((t: TouchObject) => {
      if (event.type === TouchType.Down) {
        if (this.pointer >= 0) return;               // one finger per key
        this.pointer = t.id;
        this.lastX = t.x; this.lastY = t.y;
        this.onSelect();
        if (!this.editing) {
          this.pressed = true;
          this.onDown(this.codes);
          this.onMoveAbs(this.areaW * this.px - this.diam / 2 + t.x, this.areaH * this.py - this.diam / 2 + t.y);
        }
      } else if (event.type === TouchType.Move && t.id === this.pointer) {
        if (this.editing) {
          const dx: number = t.x - this.lastX;
          const dy: number = t.y - this.lastY;
          this.lastX = t.x; this.lastY = t.y;
          this.onDrag(dx, dy);
        } else {
          this.onMoveAbs(this.areaW * this.px - this.diam / 2 + t.x, this.areaH * this.py - this.diam / 2 + t.y);
        }
      } else if (event.type === TouchType.Up && t.id === this.pointer) {
        this.pointer = -1;
        if (!this.editing) { this.pressed = false; this.onUp(this.codes); this.onReleaseAbs(); }
      }
    });
  }

  build() {
    Stack() {
      Circle()
        .width(this.diam).height(this.diam)
        .fill(this.pressed ? '#B58A2ACC' : '#120D08AA')
        .stroke(this.selected ? '#7FE0FF' : (this.pressed ? '#FFD98A' : '#D4A02A'))
        .strokeWidth(this.selected ? 3 : 2)
        .opacity(this.face)
      Text(this.label)
        .fontSize(this.diam * (this.label.length > 2 ? 0.34 : 0.5))
        .fontColor(this.pressed ? '#FFF6E0' : '#F2E4C6')
        .fontWeight(FontWeight.Bold)
    }
    .width(this.diam).height(this.diam)
    .position({
      x: Math.max(4, Math.min(this.areaW - this.diam - 4, this.areaW * this.px - this.diam / 2)),
      y: Math.max(4, Math.min(this.areaH - this.diam - 4, this.areaH * this.py - this.diam / 2))
    })
    .onTouch((ev: TouchEvent) => this.handle(ev))
  }
}
