// One on-screen key over the game surface, modelled on NX2Harmony's ControlButton:
// every finger keeps its own pointer id, and Down/Up/Cancel are read from
// changedTouches -- iterating event.touches instead makes the first finger "lift"
// whenever a second one lands, which is the stuck-key bug on fast taps.
@Component
export struct TouchKey {
  @Prop label: string = '';
  @Prop codes: string = '';      // comma separated SDL_GamepadButton indices; >1 = combo (down in order, up reversed)
  @Prop px: number = 0.5;        // centre, fraction of the game area
  @Prop py: number = 0.5;
  @Prop diam: number = 54;       // diameter in vp (not "size": that is a built-in attribute)
  @Prop areaW: number = 0;
  @Prop areaH: number = 0;
  @Prop face: number = 0.6;      // shared opacity for the whole layer
  onDown: (codes: string) => void = () => {};
  onUp: (codes: string) => void = () => {};

  @State private pressed: boolean = false;
  private pointer: number = -1;

  aboutToDisappear(): void {
    if (this.pointer >= 0) { this.onUp(this.codes); this.pointer = -1; this.pressed = false; }
  }

  private handle(event: TouchEvent): void {
    if (event.type === TouchType.Cancel) {
      if (this.pointer >= 0) { this.onUp(this.codes); this.pointer = -1; this.pressed = false; }
      return;
    }
    event.changedTouches.forEach((t: TouchObject) => {
      if (event.type === TouchType.Down) {
        if (this.pointer >= 0) return;      // one finger per key
        this.pointer = t.id;
        this.pressed = true;
        this.onDown(this.codes);
      } else if (event.type === TouchType.Up && t.id === this.pointer) {
        this.pointer = -1;
        this.pressed = false;
        this.onUp(this.codes);
      }
    });
  }

  build() {
    Stack() {
      Circle()
        .width(this.diam).height(this.diam)
        .fill(this.pressed ? '#B58A2ACC' : '#120D08AA')
        .stroke(this.pressed ? '#FFD98A' : '#D4A02A')
        .strokeWidth(2)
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
