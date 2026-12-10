// Analog stick, modelled on NX2Harmony's TouchStick: the finger that started the
// drag owns the control until it lifts (pointer id tracked), the knob is clamped to
// the radius, and lift/cancel always recentres.
@Component
export struct TouchStick {
  @Prop side: number = 0;        // 0 = left (move), 1 = right (camera)
  @Prop diameter: number = 120;
  @Prop px: number = 0.15;
  @Prop py: number = 0.75;
  @Prop areaW: number = 0;
  @Prop areaH: number = 0;
  @Prop face: number = 0.5;
  onAxis: (x: number, y: number) => void = () => {};

  @State private kx: number = 0;
  @State private ky: number = 0;
  @State private active: boolean = false;
  private pointer: number = -1;

  private release(): void {
    this.pointer = -1;
    this.kx = 0; this.ky = 0;
    this.active = false;
    this.onAxis(0, 0);
  }

  aboutToDisappear(): void { this.release(); }

  private handle(event: TouchEvent): void {
    if (event.type === TouchType.Cancel) { if (this.pointer >= 0) this.release(); return; }
    event.changedTouches.forEach((t: TouchObject) => {
      if (event.type === TouchType.Down) {
        if (this.pointer >= 0) return;
        this.pointer = t.id;
        this.active = true;
        this.move(t);
      } else if (event.type === TouchType.Move && t.id === this.pointer) {
        this.move(t);
      } else if (event.type === TouchType.Up && t.id === this.pointer) {
        this.release();
      }
    });
  }

  private move(t: TouchObject): void {
    const r: number = this.diameter * 0.36;
    let x: number = (t.x - this.diameter / 2) / r;
    let y: number = (this.diameter / 2 - t.y) / r;   // screen Y grows downward, stick Y upward
    const len: number = Math.sqrt(x * x + y * y);
    if (len > 1) { x = x / len; y = y / len; }
    this.kx = x * r;
    this.ky = -y * r;
    this.onAxis(x, y);
  }

  build() {
    Stack() {
      Circle().width(this.diameter).height(this.diameter)
        .fill('#0E0A06AA').stroke('#8FBF7A').strokeWidth(2).opacity(this.face)
      Circle().width(this.diameter * 0.34).height(this.diameter * 0.34)
        .fill('#E8D9B8').opacity(this.active ? 0.95 : 0.6)
        .translate({ x: this.kx, y: this.ky })
    }
    .width(this.diameter).height(this.diameter)
    .position({
      x: Math.max(4, Math.min(this.areaW - this.diameter - 4, this.areaW * this.px - this.diameter / 2)),
      y: Math.max(4, Math.min(this.areaH - this.diameter - 4, this.areaH * this.py - this.diameter / 2))
    })
    .onTouch((ev: TouchEvent) => this.handle(ev))
  }
}
