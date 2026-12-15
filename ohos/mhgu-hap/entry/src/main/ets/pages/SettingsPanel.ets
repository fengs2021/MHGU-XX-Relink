// 全屏触控设置面板（对齐 Android 的独立原生 Activity 体验）。
// 只读写真实 mhgurecomp.ini 中已确认存在的 section/key；读不到显示默认值并标注「未设置」。
import { router } from '@kit.ArkUI';
import mhgu from 'libmhgu.so';

const TAG: string = 'SettingsPanel';

type SettingKind = 'choice' | 'slider' | 'text';

// 单行设置模型。optionValues 与 optionLabels 一一对应；slider 用 min/max/step。
class SettingRow {
  group: string;
  section: string;
  key: string;         // 写入 ini 的真实 key（不发明新 key）
  aliases: string[];   // 仅用于读取兼容（例如 Upscaler 的旧拼写 Method）
  title: string;       // 中文标题
  kind: SettingKind;
  value: string;       // 当前显示值
  fallback: string;    // ini 读不到时的默认值
  options: string[];   // choice 的可选值（即写入 ini 的字面值）
  labels: string[];    // choice 的中文显示
  min: number;
  max: number;
  step: number;
  suffix: string;
  unset: boolean;      // ini 读不到
  needsRestart: boolean;

  constructor(group: string, section: string, key: string, title: string, kind: SettingKind,
    fallback: string, options: string[], labels: string[], min: number, max: number,
    step: number, suffix: string, needsRestart: boolean, aliases: string[] = []) {
    this.group = group; this.section = section; this.key = key; this.title = title;
    this.kind = kind; this.value = fallback; this.fallback = fallback;
    this.options = options; this.labels = labels;
    this.min = min; this.max = max; this.step = step; this.suffix = suffix;
    this.unset = true; this.needsRestart = needsRestart; this.aliases = aliases;
  }

  // 从 ini 读值；主 key 优先，aliases 兜底（只读，不写别名）。
  reload(): void {
    let raw: string = '';
    try { raw = mhgu.iniGet(this.section, this.key); } catch (e) { raw = ''; }
    if (raw.length === 0) {
      for (const a of this.aliases) {
        try { raw = mhgu.iniGet(this.section, a); } catch (e) { raw = ''; }
        if (raw.length > 0) break;
      }
    }
    this.unset = raw.length === 0;
    this.value = this.unset ? this.fallback : raw.trim();
  }

  // 当前值对应的中文显示；未知值原样显示，便于排查。
  display(): string {
    if (this.kind !== 'choice') return this.value + this.suffix + (this.unset ? '（未设置）' : '');
    const i: number = this.options.indexOf(this.value);
    const shown: string = i >= 0 ? this.labels[i] : this.value;
    return shown + (this.unset ? '（未设置）' : '');
  }

  // 写入 ini。0 成功；非 0 返回 false 让 UI 提示。
  save(v: string): boolean {
    let rc: number = -1;
    try { rc = mhgu.iniSet(this.section, this.key, v); } catch (e) { rc = -1; }
    if (rc === 0) { this.value = v; this.unset = false; }
    return rc === 0;
  }
}

// 只列真机 ini（mhgurecomp.ini）里确认存在的 key；不确定的不写。
function buildRows(): SettingRow[] {
  const onOff: string[] = ['On', 'Off'];
  const onOffZh: string[] = ['开', '关'];
  const r: SettingRow[] = [];
  // ── 显示 ────────────────────────────────────────────────
  r.push(new SettingRow('显示', 'Display', 'Mode', '显示模式', 'choice', 'Borderless',
    ['Fullscreen', 'Windowed', 'Borderless'], ['全屏', '窗口', '无边框'], 0, 0, 0, '', true));
  r.push(new SettingRow('显示', 'Display', 'Resolution', '分辨率', 'text', '1920x1080',
    [], [], 0, 0, 0, '', true));
  r.push(new SettingRow('显示', 'Display', 'RenderResolution', '渲染分辨率', 'text', 'Auto',
    [], [], 0, 0, 0, '', true));
  r.push(new SettingRow('显示', 'Display', 'AspectRatio', '宽高比', 'choice', 'Auto',
    ['Auto', '16:9'], ['自动', '16:9'], 0, 0, 0, '', true));
  r.push(new SettingRow('显示', 'Display', 'FOV', '视野范围', 'slider', '1.0',
    [], [], 0.5, 2, 0.05, '', false));
  r.push(new SettingRow('显示', 'Display', 'UIAnchor', 'HUD 锚点', 'choice', 'Center',
    ['Center', 'Edges'], ['居中', '贴边'], 0, 0, 0, '', true));
  // ── 画质（含抗锯齿 / 超分 / 性能）────────────────────────
  r.push(new SettingRow('画质', 'Anti-aliasing', 'MSAA', 'MSAA 抗锯齿', 'choice', 'Off',
    ['Off', '2x', '4x', '8x'], ['关', '2x', '4x', '8x'], 0, 0, 0, '', false));
  r.push(new SettingRow('画质', 'Anti-aliasing', 'FXAA', 'FXAA 抗锯齿', 'choice', 'Off',
    onOff, onOffZh, 0, 0, 0, '', false));
  r.push(new SettingRow('画质', 'Upscaler', 'FSR', 'FSR 超分', 'choice', 'Off',
    onOff, onOffZh, 0, 0, 0, '', true));
  // 真机 ini 的 key 是 Upscaler（FSR3 / SGSR2）；Method 仅作为旧拼写读取兼容。
  r.push(new SettingRow('画质', 'Upscaler', 'Upscaler', '超分算法', 'choice', 'FSR3',
    ['FSR3', 'SGSR2'], ['FSR 3.1', 'SGSR 2'], 0, 0, 0, '', true, ['Method']));
  r.push(new SettingRow('画质', 'Upscaler', 'FSRQuality', 'FSR 画质档', 'choice', 'Balanced',
    ['NativeAA', 'Quality', 'Balanced', 'Performance', 'UltraPerformance'],
    ['原生', '质量', '均衡', '性能', '极致性能'], 0, 0, 0, '', true));
  r.push(new SettingRow('画质', 'Upscaler', 'Sharpness', '锐化强度', 'slider', '0.8',
    [], [], 0, 1, 0.05, '', false));
  r.push(new SettingRow('画质', 'Graphics', 'DrawDistance', '绘制距离', 'slider', '1.0',
    [], [], 0, 10, 0.5, '', false));
  r.push(new SettingRow('画质', 'Graphics', 'AnisotropicFiltering', '各向异性过滤', 'choice', 'Off',
    ['Off', '2x', '4x', '8x', '16x'], ['关', '2x', '4x', '8x', '16x'], 0, 0, 0, '', false));
  r.push(new SettingRow('画质', 'Graphics', 'CompatibilityMode', '兼容模式', 'choice', 'On',
    onOff, onOffZh, 0, 0, 0, '', true));
  r.push(new SettingRow('画质', 'Performance', 'FPS', '帧率上限', 'slider', '60',
    [], [], 30, 240, 10, ' FPS', false)); // 真机 ini 无 FPSLimit，实际 key 是 FPS
  r.push(new SettingRow('画质', 'Performance', 'VSync', '垂直同步', 'choice', 'On',
    ['Off', 'On', 'Smooth'], ['关', '开', '平滑'], 0, 0, 0, '', false));
  r.push(new SettingRow('画质', 'Performance', 'ShaderPrewarm', '着色器预编译', 'choice', 'On',
    onOff, onOffZh, 0, 0, 0, '', true));
  // ── 控制 ────────────────────────────────────────────────
  r.push(new SettingRow('控制', 'Controls', 'PromptIcons', '按键提示图标', 'choice', 'Xbox',
    ['Switch', 'Xbox', 'PlayStation'], ['Switch', 'Xbox', 'PlayStation'], 0, 0, 0, '', false));
  r.push(new SettingRow('控制', 'Controls', 'KeyboardPrompts', '键鼠按键提示', 'choice', 'Off',
    onOff, onOffZh, 0, 0, 0, '', false));
  r.push(new SettingRow('控制', 'Controls', 'BackgroundInput', '后台输入', 'choice', 'On',
    onOff, onOffZh, 0, 0, 0, '', false));
  // ── 触屏 ────────────────────────────────────────────────
  r.push(new SettingRow('触屏', 'Touch', 'Controls', '触屏按键', 'choice', 'Auto',
    ['Auto', 'On', 'Off'], ['自动', '开', '关'], 0, 0, 0, '', false));
  r.push(new SettingRow('触屏', 'Touch', 'Opacity', '按键不透明度', 'slider', '0.8',
    [], [], 0.2, 1, 0.05, '', false));
  // Size 在 config.c 默认 100（60..160），真机 ini 未写出 → 读不到显示 100 + 未设置。
  r.push(new SettingRow('触屏', 'Touch', 'Size', '按键大小', 'slider', '100',
    [], [], 60, 160, 5, '%', false));
  r.push(new SettingRow('触屏', 'Touch', 'Vibration', '按键震动', 'choice', 'On',
    onOff, onOffZh, 0, 0, 0, '', false));
  r.push(new SettingRow('触屏', 'Touch', 'MoveHUD', 'HUD 避让', 'choice', 'Off',
    onOff, onOffZh, 0, 0, 0, '', false));
  r.push(new SettingRow('触屏', 'Touch', 'FloatingStick', '浮动摇杆', 'choice', 'Off',
    onOff, onOffZh, 0, 0, 0, '', false));
  // ── 应用 ────────────────────────────────────────────────
  r.push(new SettingRow('应用', 'Application', 'Language', '界面语言', 'choice', 'Simplified Chinese',
    ['English', 'Spanish', 'Simplified Chinese', '한국어'],
    ['English', 'Español', '中文', '한국어'], 0, 0, 0, '', false));
  r.push(new SettingRow('应用', 'Application', 'MenuScale', '菜单缩放', 'slider', '100',
    [], [], 50, 200, 5, '%', false));
  r.push(new SettingRow('应用', 'Application', 'ButtonIcons', '按钮图标', 'choice', 'Xbox',
    ['Xbox', 'Switch', 'PlayStation'], ['Xbox', 'Switch', 'PlayStation'], 0, 0, 0, '', false));
  r.push(new SettingRow('应用', 'Application', 'Theme', '菜单主题', 'choice', 'Hunter',
    ['Gold', 'Blue', 'Hunter'], ['金', '蓝', '猎人'], 0, 0, 0, '', false));
  r.push(new SettingRow('应用', 'Application', 'ConfirmExit', '退出确认', 'choice', 'On',
    onOff, onOffZh, 0, 0, 0, '', false));
  r.push(new SettingRow('应用', 'Application', 'Updates', '更新检查', 'choice', 'Ask',
    ['Ask', 'Auto', 'Off'], ['询问', '自动', '关'], 0, 0, 0, '', false));
  return r;
}

@Entry
@Component
struct SettingsPanel {
  private readonly groups: string[] = ['显示', '画质', '控制', '触屏', '应用'];
  private readonly groupIcons: string[] = ['▣', '✦', '⌨', '☝', '⚙'];
  @State private tab: number = 0;
  @State private rows: SettingRow[] = [];
  @State private expanded: string = '';
  @State private status: string = '';
  @State private draft: number = 0;      // slider 草稿值（滑动结束才落盘）
  @State private textDraft: string = ''; // text 输入框草稿

  aboutToAppear(): void {
    const all: SettingRow[] = buildRows();
    for (const row of all) { row.reload(); }
    this.rows = all;
    this.status = '修改设置后需重启游戏';
  }

  // 关闭：先发 SDL Escape 关掉 runtime 的 ImGui 面板，再退回上一页。
  private close(): void {
    try {
      mhgu.key(41, 27, 1);
      mhgu.key(41, 27, 0);
    } catch (e) { /* ignore */ }
    router.back();
  }

  private commit(row: SettingRow, v: string): void {
    const ok: boolean = row.save(v);
    this.status = ok
      ? (row.needsRestart ? '已保存：' + row.title + '（重启后生效）' : '已保存：' + row.title)
      : '写入失败：' + row.title + ' [' + row.section + '] ' + row.key;
    this.rows = this.rows.slice(); // 触发刷新
  }

  private visibleRows(): SettingRow[] {
    const g: string = this.groups[this.tab];
    return this.rows.filter((r: SettingRow) => r.group === g);
  }

  private isOpen(row: SettingRow): boolean { return this.expanded === row.section + '/' + row.key; }

  @Builder
  private optButtons(row: SettingRow): void {
    Row({ space: 8 }) {
      ForEach(row.options, (opt: string, idx: number) => {
        Button(row.labels[idx])
          .fontSize(15)
          .height(48)
          .layoutWeight(1)
          .backgroundColor(row.value === opt ? '#3A6EA5' : '#2A3038')
          .fontColor(row.value === opt ? '#FFFFFF' : '#C8D0D8')
          .borderRadius(10)
          .onClick(() => { this.commit(row, opt); })
      }, (opt: string) => opt)
    }
    .width('100%')
    .margin({ top: 6, bottom: 4 })
  }

  @Builder
  private sliderControl(row: SettingRow): void {
    Column() {
      Row() {
        Text(this.draft.toFixed(row.step < 1 ? 2 : 0) + row.suffix)
          .fontSize(20).fontColor('#FFFFFF')
        Blank()
        Text('范围 ' + row.min + ' ~ ' + row.max).fontSize(13).fontColor('#97A3B0')
      }.width('100%').margin({ bottom: 4 })
      Slider({ value: this.draft, min: row.min, max: row.max, step: row.step, style: SliderStyle.OutSet })
        .width('100%').height(48)
        .onChange((v: number, mode: SliderChangeMode) => {
          this.draft = v;
          if (mode === SliderChangeMode.End) {
            this.commit(row, row.step < 1 ? v.toFixed(2) : v.toFixed(0));
          }
        })
    }
    .width('100%').padding({ left: 4, right: 4 })
  }

  @Builder
  private textControl(row: SettingRow): void {
    Row({ space: 8 }) {
      TextInput({ text: this.textDraft })
        .layoutWeight(1).height(48).fontSize(16)
        .backgroundColor('#1C222B').fontColor('#FFFFFF')
        .onChange((v: string) => { this.textDraft = v; })
      Button('保存').height(48).fontSize(16).backgroundColor('#3A6EA5')
        .onClick(() => { this.commit(row, this.textDraft.trim()); })
    }.width('100%').margin({ top: 6 })
  }

  @Builder
  private rowCard(row: SettingRow): void {
    Column() {
      Row() {
        Column() {
          Text(row.title).fontSize(18).fontWeight(FontWeight.Medium).fontColor('#F0F3F6')
          Text('[' + row.section + '] ' + row.key + (row.unset ? ' · 未设置' : ''))
            .fontSize(12).fontColor('#8FA0B2').margin({ top: 2 })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text(row.display()).fontSize(16).fontColor('#8FD3A6').margin({ right: 8 })
        Text(this.isOpen(row) ? '⌃' : '⌄').fontSize(22).fontColor('#9FB0C2')
      }
      .width('100%').height(64).padding({ left: 16, right: 12 })
      .onClick(() => {
        if (this.isOpen(row)) { this.expanded = ''; return; }
        this.expanded = row.section + '/' + row.key;
        this.draft = Number.parseFloat(row.value) || row.min;
        this.textDraft = row.value;
      })
      if (this.isOpen(row)) {
        Column() {
          if (row.kind === 'choice') { this.optButtons(row); }
          if (row.kind === 'slider') { this.sliderControl(row); }
          if (row.kind === 'text') { this.textControl(row); }
          if (row.needsRestart) {
            Text('此项目需要重启游戏后生效').fontSize(12).fontColor('#D9A85C').margin({ top: 2 });
          }
        }
        .width('100%').padding({ left: 16, right: 16, bottom: 12 })
      }
    }
    .width('100%')
    .backgroundColor('#232A33')
    .borderRadius(14)
    .margin({ bottom: 10 })
  }

  build() {
    Column() {
      // 顶栏
      Row() {
        Text('设置').fontSize(26).fontWeight(FontWeight.Bold).fontColor('#FFFFFF').layoutWeight(1)
        Button('关闭').height(48).fontSize(16).backgroundColor('#B54747').fontColor('#FFFFFF')
          .borderRadius(10).onClick(() => { this.close(); })
      }
      .width('100%').height(64).padding({ left: 20, right: 20 })
      .backgroundColor('#171C23')

      // 分组 Tab（横向可滚动，横竖屏都放得下）
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.groups, (g: string, i: number) => {
            Button(this.groupIcons[i] + ' ' + g)
              .height(48).fontSize(16).padding({ left: 16, right: 16 })
              .backgroundColor(this.tab === i ? '#3A6EA5' : '#262D36')
              .fontColor(this.tab === i ? '#FFFFFF' : '#B7C2CE')
              .borderRadius(10)
              .onClick(() => { this.tab = i; this.expanded = ''; })
          }, (g: string) => g)
        }.padding({ left: 12, right: 12 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .width('100%').height(64)

      // 内容区（可滚动）
      Scroll() {
        Column() {
          ForEach(this.visibleRows(), (row: SettingRow) => { this.rowCard(row); },
            (row: SettingRow) => row.section + '/' + row.key)
          Text('— 共 ' + this.visibleRows().length + ' 项 · 设置来自 mhgurecomp.ini —')
            .fontSize(12).fontColor('#7E8B99').margin({ top: 6, bottom: 12 })
        }
        .width('100%').padding({ left: 14, right: 14, top: 10 })
      }
      .scrollable(ScrollDirection.Vertical)
      .width('100%').layoutWeight(1)

      // 底部固定状态栏
      Row() {
        Text('●').fontSize(12).fontColor('#8FD3A6')
        Text(this.status).fontSize(14).fontColor('#C8D0D8').margin({ left: 6 })
      }
      .width('100%').height(52).padding({ left: 20, right: 20 })
      .backgroundColor('#171C23').borderWidth({ top: 1 }).borderColor('#2E3642')
    }
    .width('100%').height('100%')
    .backgroundColor('#12161C')
  }
}
