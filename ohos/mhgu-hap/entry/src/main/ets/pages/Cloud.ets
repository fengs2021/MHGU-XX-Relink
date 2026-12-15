import { router } from '@kit.ArkUI';
import mhgu from 'libmhgu.so';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { CancelFlag, DavItem, WebDavClient } from '../common/WebDav';
import { isMhxx, toSwitch } from '../common/SaveConvert';
import { encryptSecret, decryptSecret } from '../common/SecureStore';

const PREF_STORE: string = 'relink-cloud';
const K_EMAIL: string = 'user';
const K_PASSWORD: string = 'app_password';
const DECODER: util.TextDecoder = new util.TextDecoder();
const ENCODER: util.TextEncoder = new util.TextEncoder();

class CloudParams {
  system: string = '';
}

class ZipFormatError extends Error {}

class LocalZip {
  readonly bytes: Uint8Array;

  constructor(data: Uint8Array) {
    this.bytes = data;
  }

  static async fromFile(path: string): Promise<LocalZip> {
    const f: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      const info: fs.Stat = fs.statSync(f.fd);
      if (info.size > 64 * 1024 * 1024) throw new Error('存档太大，拒绝打包（上限 64 MiB）');
      const local: Uint8Array = LocalZip.localHeader();
      const central: Uint8Array = LocalZip.centralHeader();
      const eocd: Uint8Array = LocalZip.eocd();
      const out: Uint8Array = new Uint8Array(local.length + info.size + central.length + eocd.length);
      out.set(local, 0);
      const buf: ArrayBuffer = new ArrayBuffer(info.size);
      let off: number = 0;
      while (off < info.size) {
        const n: number = fs.readSync(f.fd, buf, { offset: off, length: Math.min(1 << 20, info.size - off) });
        if (n <= 0) break;
        off += n;
      }
      if (off !== info.size) throw new Error('读取存档不完整');
      const crc: number = LocalZip.crc32(new Uint8Array(buf));
      LocalZip.u32(local, 14, crc);
      LocalZip.u32(local, 18, info.size);
      LocalZip.u32(local, 22, info.size);
      out.set(new Uint8Array(buf), local.length);
      LocalZip.u32(central, 16, crc);
      LocalZip.u32(central, 20, info.size);
      LocalZip.u32(central, 24, info.size);
      LocalZip.u32(central, 42, local.length);
      out.set(central, local.length + info.size);
      LocalZip.u32(eocd, 16, local.length);
      LocalZip.u32(eocd, 20, local.length + info.size + central.length);
      out.set(eocd, local.length + info.size + central.length);
      return new LocalZip(out);
    } finally {
      fs.closeSync(f.fd);
    }
  }

  static parse(data: Uint8Array, wantEntry: string): Uint8Array {
    const dv: DataView = new DataView(data.buffer, data.byteOffset, data.byteLength);
    let eocd: number = -1;
    for (let i: number = data.length - 22; i >= 0 && i >= data.length - 65557; i--) {
      if (dv.getUint32(i, true) === 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) throw new ZipFormatError('不是 ZIP 文件（未找到 EOCD）');
    const count: number = dv.getUint16(eocd + 10, true);
    let p: number = dv.getUint32(eocd + 16, true);
    for (let i: number = 0; i < count; i++) {
      if (p + 46 > data.length || dv.getUint32(p, true) !== 0x02014b50) {
        throw new ZipFormatError('ZIP 中央目录损坏');
      }
      const method: number = dv.getUint16(p + 10, true);
      const comp: number = dv.getUint32(p + 20, true);
      const size: number = dv.getUint32(p + 24, true);
      const nameLen: number = dv.getUint16(p + 28, true);
      const extraLen: number = dv.getUint16(p + 30, true);
      const commentLen: number = dv.getUint16(p + 32, true);
      const name: string = DECODER.decodeToString(data.subarray(p + 46, p + 46 + nameLen));
      const lh: number = dv.getUint32(p + 42, true);
      if (name === wantEntry && lh + 30 <= data.length && dv.getUint32(lh, true) === 0x04034b50) {
        if (method !== 0 || comp !== size) throw new ZipFormatError('只接受未压缩的 system 条目');
        if (size !== 5159100) throw new ZipFormatError('system 大小不是 5,159,100 字节');
        const lnLen: number = dv.getUint16(lh + 26, true);
        const lxLen: number = dv.getUint16(lh + 28, true);
        const start: number = lh + 30 + lnLen + lxLen;
        if (start + size > data.length) throw new ZipFormatError('ZIP 数据越界');
        return data.slice(start, start + size);
      }
      p += 46 + nameLen + extraLen + commentLen;
    }
    throw new ZipFormatError('ZIP 里没有 ' + wantEntry + ' 条目');
  }

  private static localHeader(): Uint8Array {
    const a: Uint8Array = new Uint8Array(36);
    const v: DataView = new DataView(a.buffer);
    v.setUint32(0, 0x04034b50, true);
    v.setUint16(4, 20, true);
    v.setUint16(26, 6, true);
    a.set(ENCODER.encode('system'), 30);
    return a;
  }

  private static centralHeader(): Uint8Array {
    const a: Uint8Array = new Uint8Array(52);
    const v: DataView = new DataView(a.buffer);
    v.setUint32(0, 0x02014b50, true);
    v.setUint16(4, 20, true);
    v.setUint16(6, 20, true);
    v.setUint16(28, 6, true);
    a.set(ENCODER.encode('system'), 46);
    return a;
  }

  private static eocd(): Uint8Array {
    const a: Uint8Array = new Uint8Array(22);
    const v: DataView = new DataView(a.buffer);
    v.setUint32(0, 0x06054b50, true);
    v.setUint16(8, 1, true);
    v.setUint16(10, 1, true);
    v.setUint32(12, 52, true);
    return a;
  }

  private static u32(a: Uint8Array, off: number, value: number): void {
    new DataView(a.buffer, a.byteOffset, a.byteLength).setUint32(off, value >>> 0, true);
  }

  private static crc32(data: Uint8Array): number {
    let crc: number = 0xFFFFFFFF;
    for (let i: number = 0; i < data.length; i++) {
      crc ^= data[i];
      for (let k: number = 0; k < 8; k++) {
        crc = ((crc >>> 1) ^ (0xEDB88320 & (0 - (crc & 1)))) >>> 0;
      }
    }
    return (crc ^ 0xFFFFFFFF) >>> 0;
  }
}

function stamp(): string {
  const d: Date = new Date();
  const p: (n: number) => string = (n: number): string => n.toString().padStart(2, '0');
  return '' + d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate()) + '-' + p(d.getHours())
    + p(d.getMinutes()) + p(d.getSeconds()) + '.zip';
}

function displayDate(raw: string): string {
  if (raw.length === 0) return '日期未知';
  const d: Date = new Date(raw);
  if (isNaN(d.getTime())) return raw;
  return d.getFullYear() + '-' + (d.getMonth() + 1).toString().padStart(2, '0')
    + '-' + d.getDate().toString().padStart(2, '0') + ' '
    + d.getHours().toString().padStart(2, '0') + ':' + d.getMinutes().toString().padStart(2, '0');
}

function errText(e: Object | string | number | undefined): string {
  if (e === undefined) return '未知错误';
  if (typeof e === 'string') return e;
  if (typeof e === 'number') return String(e);
  const o: Record<string, Object> = e as Record<string, Object>;
  const m: Object | undefined = o['message'];
  return m === undefined ? String(e) : String(m);
}

@Entry
@Component
struct Cloud {
  @State private page: string = 'menu';
  @State private status: string = '';
  @State private busy: boolean = false;
  @State private email: string = '';
  @State private password: string = '';
  @State private items: DavItem[] = [];
  @State private localItems: string[] = [];
  @State private folder: string = 'MHGU';

  private ctx: common.UIAbilityContext | null = null;
  private systemPath: string = '';
  private homeDir: string = '';
  private archiveDir: string = '';
  private store: preferences.Preferences | null = null;
  private cancel: CancelFlag | null = null;
  private currentItem: DavItem | null = null;
  private currentLocal: string = '';

  async aboutToAppear(): Promise<void> {
    const p: CloudParams = router.getParams() as CloudParams;
    this.systemPath = p && typeof p.system === 'string' ? p.system : '';
    const c: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.ctx = c;
    const nativeHome: string = mhgu.getEnv('MHGU_HOME');
    this.homeDir = nativeHome.length > 0 ? nativeHome : c.filesDir + '/home';
    this.archiveDir = this.homeDir + '/MHGUCloud/archives';
    try {
      fs.mkdirSync(this.archiveDir, true);
      this.store = preferences.getPreferencesSync(c, { name: PREF_STORE });
      this.email = String(this.store.getSync(K_EMAIL, ''));
      this.password = await decryptSecret(String(this.store.getSync(K_PASSWORD, '')));
    } catch (e) {
      this.status = '初始化失败：' + errText(e);
    }
  }

  aboutToDisappear(): void {
    if (this.cancel) this.cancel.cancelled = true;
  }

  onBackPress(): boolean {
    if (this.page !== 'menu') {
      this.page = 'menu';
      this.status = '';
      return true;
    }
    router.back();
    return true;
  }

  private client(): WebDavClient {
    if (this.email.length === 0 || this.password.length === 0) {
      throw new Error('请先在连接设置填写邮箱和应用密码');
    }
    return new WebDavClient(this.email, this.password);
  }

  private async task(label: string, job: (flag: CancelFlag) => Promise<void>): Promise<void> {
    if (this.busy) return;
    const flag: CancelFlag = new CancelFlag();
    this.cancel = flag;
    this.busy = true;
    this.status = label + '…';
    try {
      await job(flag);
      if (!flag.cancelled) this.status = label + '完成';
    } catch (e) {
      if (!flag.cancelled) this.status = label + '失败：' + errText(e);
    } finally {
      this.busy = false;
      this.cancel = null;
    }
  }

  private async saveCredentials(): Promise<void> {
    try {
      if (!this.store) return;
      this.store.putSync(K_EMAIL, this.email.trim());
      this.store.putSync(K_PASSWORD, await encryptSecret(this.password.trim()));
      this.store.flushSync();
      this.status = '连接设置已保存';
    } catch (e) {
      this.status = '保存失败：' + errText(e);
    }
  }

  private testConnection(): void {
    const email: string = this.email.trim();
    const password: string = this.password.trim();
    if (email.length === 0 || password.length === 0) {
      this.status = '请填写邮箱和应用密码';
      return;
    }
    this.saveCredentials();
    const client: WebDavClient = new WebDavClient(email, password);
    this.task('连接测试', async (flag: CancelFlag): Promise<void> => { await client.test(flag); });
  }

  private openList(folder: string): void {
    this.folder = folder;
    this.page = 'cloud';
    this.items = [];
    this.status = '';
    this.refresh();
  }

  private refresh(): void {
    let client: WebDavClient;
    const folder: string = this.folder;
    try { client = this.client(); } catch (e) { this.status = errText(e); return; }
    this.task('读取云存档', async (flag: CancelFlag): Promise<void> => {
      this.items = await client.list(folder, flag);
      this.status = '/MH存档/' + folder + ' · 共 ' + this.items.length + ' 个存档';
    });
  }

  private zipPath(): string {
    return this.homeDir + '/saves/save_0/system';
  }

  private backupName(): string {
    return 'MHGU_' + stamp();
  }

  private readWhole(path: string): Uint8Array {
    const f: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      const size: number = fs.statSync(f.fd).size;
      const buf: ArrayBuffer = new ArrayBuffer(size);
      let off: number = 0;
      while (off < size) {
        const n: number = fs.readSync(f.fd, buf, { offset: off, length: Math.min(1 << 20, size - off) });
        if (n <= 0) break;
        off += n;
      }
      return new Uint8Array(buf, 0, off);
    } finally {
      fs.closeSync(f.fd);
    }
  }

  private writeFile(path: string, bytes: Uint8Array): void {
    const f: fs.File = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      let off: number = 0;
      while (off < bytes.length) {
        off += fs.writeSync(f.fd, bytes.buffer, { offset: off, length: Math.min(1 << 20, bytes.length - off) });
      }
    } finally {
      fs.closeSync(f.fd);
    }
  }

  private backupLocal(): void {
    const name: string = this.backupName();
    this.task('备份到本地', async (_flag: CancelFlag): Promise<void> => {
      const zip: LocalZip = await LocalZip.fromFile(this.zipPath());
      this.writeFile(this.archiveDir + '/' + name, zip.bytes);
      this.localItems = this.listLocal();
      this.status = '已备份到本地：' + name;
    });
  }

  private upload(): void {
    let client: WebDavClient;
    const folder: string = 'MHGU';
    const name: string = this.backupName();
    try { client = this.client(); } catch (e) { this.status = errText(e); return; }
    this.task('备份并上传', async (flag: CancelFlag): Promise<void> => {
      const zip: LocalZip = await LocalZip.fromFile(this.zipPath());
      await client.upload(folder, name, zip.bytes, flag);
      this.status = '已备份并上传：' + name;
    });
  }

  private listLocal(): string[] {
    const names: string[] = [];
    try {
      const all: string[] = fs.listFileSync(this.archiveDir);
      for (let i: number = 0; i < all.length; i++) {
        if (all[i].endsWith('.zip')) names.push(all[i]);
      }
    } catch (e) { /* 目录不存在时返回空列表 */ }
    names.sort((a: string, b: string): number => b.localeCompare(a));
    return names;
  }

  private openLocal(): void {
    this.page = 'local';
    this.localItems = this.listLocal();
    this.status = this.localItems.length === 0 ? '尚无本地存档' : '本地存档 ' + this.localItems.length + ' 个';
  }

  private downloadCloud(item: DavItem, apply: boolean): void {
    const folder: string = this.folder;
    let client: WebDavClient;
    try { client = this.client(); } catch (e) { this.status = errText(e); return; }
    this.task(apply ? '下载并恢复' : '下载存档', async (flag: CancelFlag): Promise<void> => {
      const raw: Uint8Array = new Uint8Array((await client.download(folder, item.name, flag)).body);
      let system: Uint8Array = LocalZip.parse(raw, 'system');
      this.writeFile(this.archiveDir + '/' + item.name, raw);
      // MHXX(3DS) 存档：用当前 MHGU 存档当模板转成 MHGU 再写回（对齐 Android 的 CloudFiles.download）
      if (isMhxx(system)) {
        const target0: string = this.systemPath.length > 0 ? this.systemPath : this.zipPath();
        let template: Uint8Array = new Uint8Array(0);
        try { template = this.readWhole(target0); } catch (e) { /* no current save */ }
        system = toSwitch(system, template);
      }
      if (apply) {
        const target: string = this.systemPath.length > 0 ? this.systemPath : this.zipPath();
        this.writeFile(target, system);
        this.status = '已恢复到存档并覆盖三个角色槽，请回标题界面选 Continue';
      } else {
        this.status = '已下载到「本地存档」，未改动游戏进度';
        this.localItems = this.listLocal();
      }
    });
  }

  private restoreLocal(name: string): void {
    const file: string = this.archiveDir + '/' + name;
    this.task('恢复本地存档', async (_flag: CancelFlag): Promise<void> => {
      const f: fs.File = fs.openSync(file, fs.OpenMode.READ_ONLY);
      let raw: Uint8Array = new Uint8Array(0);
      try {
        const size: number = fs.statSync(f.fd).size;
        raw = new Uint8Array(size);
        let off: number = 0;
        while (off < size) {
          off += fs.readSync(f.fd, raw.buffer, { offset: off, length: Math.min(1 << 20, size - off) });
        }
      } finally {
        fs.closeSync(f.fd);
      }
      const system: Uint8Array = LocalZip.parse(raw, 'system');
      const target: string = this.systemPath.length > 0 ? this.systemPath : this.zipPath();
      this.writeFile(target, system);
      this.status = '已恢复本地存档，请回标题界面选 Continue';
    });
  }

  private deleteLocal(name: string): void {
    try {
      fs.unlinkSync(this.archiveDir + '/' + name);
      this.localItems = this.listLocal();
      this.status = '已删除本地 ZIP：' + name;
    } catch (e) {
      this.status = '删除失败：' + errText(e);
    }
  }

  private title(): string {
    if (this.page === 'menu') return 'MHGU CLOUD';
    if (this.page === 'cloud') return this.folder + ' 云存档';
    if (this.page === 'local') return '本地存档';
    if (this.page === 'settings') return '连接设置';
    if (this.page === 'backup') return '备份与上传';
    if (this.page === 'guide') return '使用说明';
    return '存档详情';
  }

  @Builder
  Action(title: string, subtitle: string, action: () => void) {
    Row() {
      Column({ space: 3 }) {
        Text(title).fontSize(17).fontColor('#F2EED8')
        if (subtitle.length > 0) {
          Text(subtitle).fontSize(11).fontColor('#8FA398')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text('›').fontSize(22).fontColor('#DEB243')
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 13, bottom: 13 })
    .backgroundColor('#18231F')
    .borderRadius(8)
    .margin({ bottom: 8 })
    .onClick(action)
  }

  @Builder
  Content() {
    Column({ space: 8 }) {
      Row() {
        Text(this.title()).fontSize(24).fontWeight(FontWeight.Bold).fontColor('#DEB243').layoutWeight(1)
        Button('返回游戏').fontSize(12).height(32).backgroundColor('#23372E')
          .onClick(() => { router.back(); })
      }.width('100%').margin({ bottom: 14 })

      if (this.page === 'menu') {
        this.Action('MHGU', '云端列表 /MH存档/MHGU', () => { this.openList('MHGU'); })
        this.Action('MHXX', '云端列表 /MH存档/MHXX', () => { this.openList('MHXX'); })
        this.Action('本地存档', '下载与备份', () => { this.openLocal(); })
        this.Action('备份并上传', '把当前 system 打包上传至坚果云', () => { this.page = 'backup'; })
        this.Action('连接设置', '坚果云邮箱 + 应用密码', () => { this.page = 'settings'; })
        this.Action('使用说明', '应用密码与目录结构', () => { this.page = 'guide'; })
      } else if (this.page === 'cloud') {
        if (this.items.length === 0) {
          Text(this.busy ? '正在读取云端列表…' : '当前列表为空').fontSize(14).fontColor('#A8B8AF')
        }
        ForEach(this.items, (item: DavItem) => {
          this.Action(item.name, '上传日期：' + displayDate(item.modified), () => {
            this.currentItem = item;
            this.page = 'item';
          })
        }, (item: DavItem) => item.name)
        this.Action('刷新', '', () => { this.refresh(); })
      } else if (this.page === 'local') {
        if (this.localItems.length === 0) {
          Text('尚无已下载或备份的存档').fontSize(14).fontColor('#A8B8AF')
        }
        ForEach(this.localItems, (name: string) => {
          this.Action(name, 'ZIP', () => { this.currentLocal = name; this.page = 'localItem'; })
        }, (name: string) => name)
        this.Action('备份到本地', '', () => { this.backupLocal(); })
      } else if (this.page === 'settings') {
        Text('邮箱').fontSize(13).fontColor('#A8B8AF')
        TextInput({ text: this.email, placeholder: '坚果云登录邮箱' })
          .width('100%').height(42).backgroundColor('#18231F').fontColor('#F2EED8')
          .onChange((v: string) => { this.email = v; })
        Text('应用密码（不是登录密码）').fontSize(13).fontColor('#A8B8AF')
        TextInput({ text: this.password, placeholder: '坚果云第三方应用密码' })
          .type(InputType.Password).width('100%').height(42)
          .backgroundColor('#18231F').fontColor('#F2EED8')
          .onChange((v: string) => { this.password = v; })
        Row({ space: 10 }) {
          Button('保存').layoutWeight(1).enabled(!this.busy).onClick(() => { this.saveCredentials(); })
          Button('测试连接').layoutWeight(1).enabled(!this.busy).onClick(() => { this.testConnection(); })
        }.width('100%').margin({ top: 8 })
      } else if (this.page === 'backup') {
        this.Action('备份到本地', '仅本机保存 ZIP', () => { this.backupLocal(); })
        this.Action('备份并上传', '上传至 /MH存档/MHGU，不覆盖同名文件', () => { this.upload(); })
      } else if (this.page === 'item') {
        Text((this.currentItem ? this.currentItem.name : '') + '\n上传日期：'
          + (this.currentItem ? displayDate(this.currentItem.modified) : ''))
          .fontSize(13).fontColor('#A8B8AF')
        this.Action('下载并恢复', '覆盖三个角色槽', () => {
          if (this.currentItem) this.downloadCloud(this.currentItem, true);
        })
        this.Action('仅下载', '保存到本地存档，不覆盖游戏进度', () => {
          if (this.currentItem) this.downloadCloud(this.currentItem, false);
        })
      } else if (this.page === 'localItem') {
        this.Action('恢复', '覆盖三个角色槽', () => { this.restoreLocal(this.currentLocal); })
        this.Action('删除', '删除本地 ZIP', () => { this.deleteLocal(this.currentLocal); })
      } else {
        Text('1  登录坚果云网页版 → 账户信息 → 安全选项 → 第三方应用管理。\n'
          + '2  添加应用 MHGU CLOUD，生成「应用密码」；在连接设置填登录邮箱 + 应用密码并测试。\n'
          + '3  云端目录：/MH存档/MHGU 和 /MH存档/MHXX；从 MHXX 下载会按 MHGU 存档转换。\n'
          + '4  先在标题界面建立存档；覆盖后回到标题界面选 Continue 读取。')
          .fontSize(14).fontColor('#C8D6CB').lineHeight(24).width('100%')
      }

      if (this.status.length > 0) {
        Text(this.status).fontSize(12).fontColor(this.busy ? '#DEB243' : '#9AC7AC')
          .width('100%').padding(10).backgroundColor('#101714').borderRadius(6)
      }
    }
    .width('100%')
  }

  build() {
    Scroll() {
      this.Content()
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0A100D')
    .padding({ left: 20, right: 20, top: 24, bottom: 24 })
  }
}
