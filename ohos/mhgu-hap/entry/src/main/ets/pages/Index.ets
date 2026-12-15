import { common, abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import { picker, fileIo as fs, fileUri, fileShare } from '@kit.CoreFileKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { router } from '@kit.ArkUI';
import mhgu from 'libmhgu.so';
import { parseUiRequest, executeUiRequest } from '../common/UiRequests';

const DOMAIN: number = 0x4D4755;
const TAG: string = 'MHGUShell';

// preferences 库名与 key 名（对齐 Android 版的「游戏目录 / 配置目录」两个记忆点）
const PREF_STORE: string = 'mhgu_launcher';
const K_GAME_DIR: string = 'game_dir';
const K_GAME_URI: string = 'game_uri';
const K_CFG_DIR: string = 'config_dir';
const K_CFG_URI: string = 'config_uri';
const K_DIRECT: string = 'direct_mode';

function mkdirs(path: string): void {
  try {
    if (fs.accessSync(path)) return;
    const parts = path.split('/');
    let cur = '';
    for (const p of parts) {
      if (p.length === 0) { cur = '/'; continue; }
      cur = cur === '' ? p : (cur === '/' ? '/' + p : cur + '/' + p);
      try { if (!fs.accessSync(cur)) fs.mkdirSync(cur); } catch (e) { /* keep going */ }
    }
  } catch (e) { /* best effort */ }
}

function probe(ctx: Object | null, line: string): void {
  if (ctx === null) return;
  try {
    const path = (ctx as common.UIAbilityContext).filesDir + '/ark_probe.log';
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
    fs.writeSync(f.fd, line + '\n');
    fs.closeSync(f);
  } catch (e) { /* 探针本身失败不算错误，这里只吞掉 */ }
}

function exists(p: string): boolean {
  try {
    return fs.accessSync(p);
  } catch (e) {
    return false;
  }
}

@Entry
@Component
struct Index {
  // SURFACE 才有 surfaceId（getXComponentSurfaceId 只对 SURFACE/TEXTURE 有效）；
  // 核心侧要走 OH_NativeWindow_CreateNativeWindowFromSurfaceId，所以必须是 SURFACE。
  @State directMode: boolean = false;
  @State showHelp: boolean = false;
  private xc: XComponentController = new XComponentController();
  private ctx: common.UIAbilityContext | null = null;

  @State private playing: boolean = false;
  @State private needPick: boolean = true;
  @State private busy: boolean = false;
  @State private status: string = '请选择游戏文件夹（含 exefs/ 与 romfs/ 的那个目录）';
  @State private gameDir: string = '';
  @State private cfgDir: string = '';
  @State private startError: string = '';

  private gameUri: string = '';
  private cfgUri: string = '';
  private startedSid: string = '';
  private compW: number = 0; // XComponent 的 vp 尺寸，触摸归一到 0..1 用
  private compH: number = 0;
  private cloudTimer: number = -1;

  aboutToAppear(): void {
    const c = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.ctx = c;
    this.cfgDir = c.filesDir + '/home'; // 默认沙箱；玩家在启动器选了真实文件夹后 cfgDir 换成 FileUri.path 直读
    probe(c, 'Index.aboutToAppear filesDir=' + c.filesDir);
    this.offerCrashLog(c);
    this.bootstrap();
    this.pollCloud();
  }

  aboutToDisappear(): void {
    // 只是切后台/弹系统窗时不要停：Android 的 SDL Activity 在这些情况下只 pause。真正退出走返回键。
    probe(this.ctx, 'Index.aboutToDisappear (runtime kept)');
  }

  // 设置面板的 MHGU CLOUD 行由 native 置标志；取到存档路径后进入独立云面板页。
  private pollCloud(): void {
    if (this.cloudTimer >= 0) return;
    this.cloudTimer = setInterval(() => {
      try {
        const path: string = mhgu.takeCloudRequest();
        if (path.length > 0) {
          router.pushUrl({ url: 'pages/Cloud', params: { system: path } });
        }
        // 设置面板的导入/导出/文件夹选择请求（Android ImportActivity 对应物）
        const raw: string = mhgu.takeUiRequest();
        const req = parseUiRequest(raw);
        if (req !== null && this.ctx !== null) {
          executeUiRequest(req, this.ctx, this.ctx.filesDir + '/home').then((r) => {
            this.status = r.status;
            probe(this.ctx, 'uiRequest ' + req.what + ' -> ' + r.result + ' ' + r.status);
            try { mhgu.finishUiRequest(r.result); } catch (e) { /* ignore */ }
          });
        }
      } catch (e) { /* core 还没起来时忽略，下一轮继续轮询 */ }
    }, 500);
  }

  onPageShow(): void {
    // 从 Cloud 页返回后恢复轮询；appEvent 由 EntryAbility 的前后台回调负责。
    this.pollCloud();
  }

  onPageHide(): void {
    if (this.cloudTimer >= 0) { clearInterval(this.cloudTimer); this.cloudTimer = -1; }
  }

  onBackPress(): boolean {
    // Android 的返回键：游戏里 = Escape（关设置面板/取消）。不在游戏页时才交回系统退出。
    if (this.playing) {
      try { mhgu.key(41, 27, 1); mhgu.key(41, 27, 0); } catch (e) { /* ignore */ }
      return true;
    }
    this.halt('backPress');
    return false;
  }

  private halt(why: string): void {
    if (this.errTimer >= 0) { clearInterval(this.errTimer); this.errTimer = -1; }
    this.startedSid = '';
    try {
      mhgu.stop();
      probe(this.ctx, 'stop (' + why + ')');
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'mhgu.stop failed: %{public}s', JSON.stringify(e));
    }
  }

  private err(e: Object | string | number): string {
    try {
      return JSON.stringify(e);
    } catch (e2) {
      return '' + e;
    }
  }

  /* ---------- 启动恢复：上次的授权还在就直接进游戏页 ---------- */

  // 上次运行被 runtime 的崩溃处理标记过（home/last-run-crashed，android_mark_crash 的 OHOS 版）：提示并可分享日志。
  // Android 上是 LogActivity 的「Share log」；OHOS 这边没有系统分享实现可用，复制到剪贴板也能发给别人。
  private offerCrashLog(c: common.UIAbilityContext): void {
    const marker = c.filesDir + '/home/last-run-crashed';
    try { if (!fs.accessSync(marker)) return; } catch (e) { return; }
    try { fs.unlinkSync(marker); } catch (e) { /* ignore */ }
    let log = '';
    for (const name of ['mhgu_stderr.log', 'log.txt', 'mhgu_stderr.log']) {
      try {
        const p = name === 'log.txt' ? (c.filesDir + '/home/log.txt') : (c.filesDir + '/' + name);
        const txt: string = fs.readTextSync(p);
        log += '== ' + name + ' ==\n' + txt.slice(-3000) + '\n';
      } catch (e) { /* next */ }
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, 'MHGU XX crash log\n' + log);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        probe(c, 'crash log copied to clipboard (' + log.length + ' chars)');
      }).catch((e: Object) => probe(c, 'clipboard failed: ' + JSON.stringify(e)));
    } catch (e) { probe(c, 'clipboard setup failed: ' + JSON.stringify(e)); }
    AlertDialog.show({
      title: '上次运行异常退出',
      message: '日志尾部已复制到剪贴板，可粘贴发给作者反馈。文件在应用目录 mhgu_stderr.log / home/log.txt。',
      confirm: { value: '好', action: () => {} },
    });
  }

  private async bootstrap(): Promise<void> {
    const ctx = this.ctx;
    if (ctx === null) return;
    try {
      const pref = await preferences.getPreferences(ctx, PREF_STORE);
      const gDir = await pref.get(K_GAME_DIR, '') as string;
      const gUri = await pref.get(K_GAME_URI, '') as string;
      const cDir = await pref.get(K_CFG_DIR, '') as string;
      const cUri = await pref.get(K_CFG_URI, '') as string;
      if (cDir.length > 0) this.cfgDir = cDir;
      this.directMode = (await pref.get(K_DIRECT, 0) as number) === 1;
      if (gDir.length > 0) this.gameDir = gDir;
      probe(ctx, 'restore game_dir=' + gDir + ' cfg_dir=' + this.cfgDir);
      // 恢复配置目录授权：activate 可能被系统拒（Operation not permitted），但只要 persist 授权还在就继续直读，
      // 最终以写探针为准（fileprobe 实证：activate 失败但 native 能读写）。
      if (cUri.length > 0) {
        this.cfgUri = cUri;
        await this.armGrant(cUri, true);
      }
      if (cDir.length > 0 && !this.directMode && !cDir.startsWith(ctx.filesDir)) {
        let writable: boolean = false;
        try {
          const t: string = cDir + '/.ohos_write_probe';
          const f: fs.File = fs.openSync(t, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
          fs.writeSync(f.fd, 'ok'); fs.closeSync(f.fd); fs.unlinkSync(t);
          writable = true;
        } catch (e) { probe(ctx, 'restore write probe failed: ' + JSON.stringify(e)); }
        if (writable) {
          this.directMode = true;
          await this.savePref([K_DIRECT, '1']);
          probe(ctx, 'restore: cfg became writable, direct on');
        } else {
          AlertDialog.show({
            title: '配置文件夹不可写',
            message: '上次选的目录「' + cDir + '」不能写入，存档和配置存在应用沙箱里（卸载会丢）。\n\n建议到手机「下载」目录新建英文文件夹（如 MHGU），再到启动器点「选择配置文件夹」重新选它。',
            confirm: { value: '知道了', action: () => {} },
          });
        }
      }
      if (gUri.length === 0) {
        probe(ctx, 'restore: 无已保存的游戏目录，停在选择页');
        return;
      }
      this.gameUri = gUri;
      // persist 的授权只证明「曾经授权过」，重装/清理会丢；只有 check 说还在才能直进。
      const alive = await this.grantAlive(gUri);
      if (!alive) {
        this.needPick = true;
        this.status = '授权已失效，请重新选择游戏文件夹';
        probe(ctx, 'restore: 授权已失效');
        return;
      }
      probe(ctx, 'restore: 授权有效，直接进入游戏');
      this.ensureFilePerm();  // 恢复路径也要申请：重装后这条权限会被收回
      this.beginPlay();
    } catch (e) {
      probe(ctx, 'restore failed: ' + this.err(e));
      hilog.error(DOMAIN, TAG, 'restore failed: %{public}s', this.err(e));
    }
  }

  /* ---------- 权限：persist 一次 + 每次启动 activate ---------- */

  private mode(write: boolean): number {
    return write
      ? (fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE)
      : fileShare.OperationMode.READ_MODE;
  }

  private async armGrant(uri: string, write: boolean): Promise<boolean> {
    const pol: fileShare.PolicyInfo[] = [{ uri: uri, operationMode: this.mode(write) }];
    try {
      await fileShare.activatePermission(pol);
      return true;
    } catch (e) {
      // 这版系统（HarmonyOS 6）上 activatePermission 会抛 Operation not permitted，但 persist 授权仍在，
      // native POSIX open 照样能读；不要因此放弃直读，交给后面的写探针去判定真实可用性。
      probe(this.ctx, 'activatePermission failed (continuing with persisted grant): ' + this.err(e));
      try {
        const st = await fileShare.checkPersistentPermission(pol) as boolean[];
        return st.length > 0 && st[0];
      } catch (e2) {
        return false;
      }
    }
  }

  private async grantAlive(uri: string): Promise<boolean> {
    if (uri.length === 0) return false;
    const pol: fileShare.PolicyInfo[] = [{ uri: uri, operationMode: this.mode(false) }];
    try {
      const st = await fileShare.checkPersistentPermission(pol) as boolean[];
      if (st.length === 0 || !st[0]) return false;
      await this.armGrant(uri, false); // 本进程内还得再 activate 一次才能 open
      return true;
    } catch (e) {
      probe(this.ctx, 'checkPersistentPermission failed: ' + this.err(e));
      return false;
    }
  }

  private async persistGrant(uri: string, write: boolean): Promise<void> {
    const pol: fileShare.PolicyInfo[] = [{ uri: uri, operationMode: this.mode(write) }];
    try {
      await fileShare.persistPermission(pol);
      await fileShare.activatePermission(pol);
      probe(this.ctx, 'persist+activate ok: ' + uri);
    } catch (e) {
      // 有的设备 persist 会 EPERM（需 READ_MODE|WRITE_MODE 组合），activate 仍可能成功
      probe(this.ctx, 'persist/activate failed: ' + this.err(e));
      await this.armGrant(uri, write);
    }
  }

  private async savePref(kv: string[]): Promise<void> {
    const ctx = this.ctx;
    if (ctx === null) return;
    try {
      const pref = await preferences.getPreferences(ctx, PREF_STORE);
      for (let i = 0; i + 1 < kv.length; i += 2) {
        await pref.put(kv[i], kv[i + 1]);
      }
      await pref.flush();
    } catch (e) {
      probe(ctx, 'savePref failed: ' + this.err(e));
    }
  }

  /* ---------- 选择目录 ---------- */

  private checkGameDir(dir: string): string {
    const miss: string[] = [];
    if (!exists(dir + '/exefs/main')) miss.push('缺 exefs/main');
    if (!exists(dir + '/romfs') && !exists(dir + '/romfs.bin')) miss.push('缺 romfs');
    return miss.join('、');
  }

  private async pick(dirKind: boolean): Promise<void> {
    const ctx = this.ctx;
    if (ctx === null || this.busy) return;
    this.busy = true;
    try {
      const opt = new picker.DocumentSelectOptions();
      opt.maxSelectNumber = 1;
      opt.selectMode = picker.DocumentSelectMode.FOLDER;
      const uris = await new picker.DocumentViewPicker(ctx).select(opt);
      if (uris.length === 0) {
        this.status = '已取消';
        return;
      }
      const uri = uris[0];
      // picker 给的是 URI，原生按 POSIX 路径 open，所以要映射出真实路径
      let mapped = '';
      try {
        mapped = new fileUri.FileUri(uri).path;
      } catch (e0) {
        probe(ctx, 'FileUri failed: ' + this.err(e0));
      }
      if (mapped.length === 0) {
        this.status = '无法解析所选文件夹的真实路径';
        return;
      }
      if (dirKind) {
        this.gameUri = uri;
        this.gameDir = mapped;
        await this.persistGrant(uri, false); // 只读：游戏文件不该被写
        const miss = this.checkGameDir(mapped);
        this.needPick = false;
        this.status = miss.length > 0
          ? '游戏文件夹: ' + mapped + '（' + miss + '）'
          : '游戏文件夹: ' + mapped;
        await this.savePref([K_GAME_DIR, mapped, K_GAME_URI, uri]);
        probe(ctx, 'pickGame ok ' + mapped + ' miss=' + miss);
      } else {
        this.cfgUri = uri;
        this.cfgDir = mapped;
        await this.persistGrant(uri, true); // 读 + 写：存档与配置要落在里面
        // 探测 native 能否按真实路径写：ArkTS 用同一 fileIo 写探针（其底层就是 POSIX open），能写才开直读。
        let canWrite: boolean = false;
        try {
          const t: string = mapped + '/.ohos_write_probe';
          const f: fs.File = fs.openSync(t, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
          fs.writeSync(f.fd, 'ok');
          fs.closeSync(f.fd);
          fs.unlinkSync(t);
          canWrite = true;
        } catch (e) { probe(ctx, 'pick write probe failed: ' + JSON.stringify(e)); }
        this.directMode = canWrite;
        if (canWrite) {
          this.status = '配置文件夹: ' + mapped + '（直读，配置/存档直接落此目录）';
        } else {
          // 虚拟路径 / 只读：明确告诉用户为什么，并引导到「下载」下新建英文文件夹重选。
          this.status = '配置文件夹不可写: ' + mapped + '（配置/存档暂存沙箱，请按提示重选）';
          AlertDialog.show({
            title: '这个文件夹不能写',
            message: '所选目录是系统的虚拟/只读位置，游戏无法把存档和配置写进去（会存在应用沙箱里，换机或卸载会丢）。\n\n请到手机「下载」目录里新建一个英文名的文件夹（例如 MHGU 或 GameSaves），然后回来重新选它作为配置文件夹。\n\n路径里不要有中文、空格或特殊符号。',
            confirm: {
              value: '重新选择',
              action: () => { this.pick(false); },
            },
            cancel: () => {},
          });
        }
        await this.savePref([K_CFG_DIR, mapped, K_CFG_URI, uri, K_DIRECT, canWrite ? '1' : '0']);
        probe(ctx, 'pickConfig ok ' + mapped + ' canWrite=' + canWrite);
      }
    } catch (e) {
      this.status = (dirKind ? '选择游戏文件夹失败: ' : '选择配置文件夹失败: ') + this.err(e);
      hilog.error(DOMAIN, TAG, 'pick failed: %{public}s', this.err(e));
    } finally {
      this.busy = false;
    }
  }

  /* ---------- 开始游戏：setHome / setEnv 先落地，surface 就绪再 start ---------- */

  private beginPlay(): void {
    this.startError = '';
    this.playing = true;
    this.status = '游戏目录: ' + this.gameDir;
    try {
      const ctx = this.ctx;
      if (ctx) mhgu.setEnv('MHGU_APP_HOME', ctx.filesDir);  // native 的 stderr 日志固定落在沙箱 files
      // 直读：配置/存档直接落玩家选的真实文件夹（FileUri.path，非虚拟路径），和 Android 的直读模式一致。
      // picker 已对该 URI 做 READ|WRITE persist+activate，native 的 POSIX open 走真实路径可直接读写。
      // 不再把存档/配置镜像进沙箱，改 ini / 存档后玩家用文件管理器就能直接看到。
      const sandbox: string = ctx !== null ? ctx.filesDir + '/home' : this.cfgDir;
      const home = (this.directMode && this.cfgDir.length > 0 && !this.cfgDir.startsWith(sandbox))
        ? this.cfgDir : sandbox;
      this.ensureCjkFont(ctx, home);
      mhgu.setHome(home);
      mhgu.setEnv('MHGU_GAME_DIR', this.gameDir);
      this.errTimer = setInterval(() => this.pollError(), 1500);
      mhgu.setEnv('MHGU_SAVE_DIR', this.saveDirFor(home));
      probe(this.ctx, 'setHome(direct)=' + home + ' MHGU_GAME_DIR=' + this.gameDir);
      hilog.info(DOMAIN, TAG, 'direct home=%{public}s game=%{public}s', home, this.gameDir);
    } catch (e) {
      this.startError = '设置启动参数失败: ' + this.err(e);
      hilog.error(DOMAIN, TAG, 'setHome/setEnv failed: %{public}s', this.err(e));
    }
  }

  // 存档目录：runtime 的 fs 在 <MHGU_SAVE_DIR>/save_0 挂载存档。Android 默认是 <files>/save，
  // 旧版 Relink 的配置文件夹用 <cfg>/Saves；两种都认（有 save_0 的那个优先），玩家不用手动搬。


  // 设置面板的 ImGui 字体需要 extras/mhgurecomp-cjk.otf（Noto Sans CJK 子集）：HAP rawfile 里带一份，
  // 首次启动落到 MHGU_HOME（cwd），runtime 的 release_font 会按相对名找到它，中文/韩文不再是 ?。
  private ensureCjkFont(ctx: common.UIAbilityContext | null, home: string): void {
    if (ctx === null) return;
    try {
      mkdirs(home);
      const dst = home + '/mhgurecomp-cjk.otf';
      try { if (fs.accessSync(dst)) return; } catch (e) { /* copy below */ }
      const bytes: Uint8Array = ctx.resourceManager.getRawFileContentSync('mhgurecomp-cjk.otf');
      const f = fs.openSync(dst, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, bytes.buffer);
      fs.closeSync(f);
      probe(ctx, 'cjk font -> ' + dst + ' (' + bytes.byteLength + ' bytes)');
    } catch (e) {
      probe(ctx, 'cjk font failed: ' + JSON.stringify(e));
    }
  }

  // 把所选配置文件夹里的存档（saves/ Saves/ save/ 或自身下的 save_0）导入沙箱 home/saves/save_0。
  private importSaves(src: string, home: string): void {
    try {
      const dst = home + '/saves/save_0';
      mkdirs(dst);
      const cands: string[] = [src + '/saves/save_0', src + '/Saves/save_0', src + '/save/save_0', src + '/save_0'];
      for (const c of cands) {
        try {
          const names: string[] = fs.listFileSync(c);
          let n = 0;
          for (const name of names) {
            const from = c + '/' + name, to = dst + '/' + name;
            try {
              if (fs.accessSync(to)) continue;
              fs.copyFileSync(from, to);
              n++;
            } catch (e) { /* skip one */ }
          }
          probe(this.ctx, 'importSaves ' + c + ' -> ' + dst + ' (' + n + ' files)');
          if (n > 0) break;
        } catch (e) { /* not there */ }
      }
    } catch (e) {
      probe(this.ctx, 'importSaves failed: ' + JSON.stringify(e));
    }
  }

  private saveDirFor(cfg: string): string {
    // 用 listFileSync 读真实名字，不用 accessSync 猜大小写（大小写敏感 + URI 授权下 accessSync 不可靠）。
    try {
      const names: string[] = fs.listFileSync(cfg);
      probe(this.ctx, 'cfg entries: ' + names.join(','));
      for (const n of names) {
        if (n.toLowerCase() === 'saves' || n.toLowerCase() === 'save') {
          try {
            const subs: string[] = fs.listFileSync(cfg + '/' + n);
            if (subs.indexOf('save_0') >= 0) {
              probe(this.ctx, 'save dir = ' + cfg + '/' + n);
              return cfg + '/' + n;   // 真实大小写，例如 Saves
            }
          } catch (e) { /* keep looking */ }
        }
      }
      // 目录存在但没有 save_0：仍用它（首次启动会创建 save_0）
      for (const n of names) {
        if (n.toLowerCase() === 'saves' || n.toLowerCase() === 'save') {
          probe(this.ctx, 'save dir (no save_0 yet) = ' + cfg + '/' + n);
          return cfg + '/' + n;
        }
      }
    } catch (e) {
      probe(this.ctx, 'saveDirFor list failed: ' + JSON.stringify(e));
    }
    probe(this.ctx, 'save dir = ' + cfg + '/Saves (default)');
    try { fs.mkdirSync(cfg + '/Saves/save_0', true); } catch (e) { /* best effort */ }
    return cfg + '/Saves';
  }

  // native 的 plat_error_box -> files/last_error.txt（Android 上是 AlertDialog）；取走后弹对话框
  private errTimer: number = -1;
  private pollError(): void {
    try {
      const msg: string = mhgu.pullError();
      if (msg.length === 0) return;
      AlertDialog.show({
        title: 'MHGU XX',
        message: msg,
        confirm: { value: '好', action: () => {} },
      });
    } catch (e) { /* ignore */ }
  }


  // picker 的 URI 授权不等于 native 的 POSIX 读写：这条 user_grant（Android「All files access」对应物）必须在
  // 前台用户手势里申请，系统才会弹窗。注意：值 0 = 已授予；2 = 未确定（未弹或拒弹）。
  @State filePerm: boolean = false;
  private async ensureFilePerm(force: boolean = false): Promise<boolean> {
    try {
      const ctx = this.ctx;
      if (ctx === null) return false;
      const at = abilityAccessCtrl.createAtManager();
      const perms: Permissions[] = ['ohos.permission.READ_WRITE_DOWNLOAD_DIRECTORY'];
      const tok = ctx.applicationInfo.accessTokenId;
      let granted: boolean = false;
      try { granted = at.checkAccessTokenSync(tok, perms[0]) === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED; } catch (e) {}
      if (!granted || force) {
        const r = await at.requestPermissionsFromUser(ctx, perms);
        granted = r.authResults.length > 0 && r.authResults[0] === 0;
        probe(ctx, 'perm request authResults=' + JSON.stringify(r.authResults) + ' granted=' + granted);
        if (!granted) {
          // 这条权限在系统里是「受限/需引导」类：requestPermissionsFromUser 返回 2（未确定）不弹窗，要走设置引导弹窗
          try {
            const rs = await at.requestPermissionOnSetting(ctx, perms);
            granted = rs.length > 0 && rs[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
            probe(ctx, 'perm onSetting=' + JSON.stringify(rs) + ' granted=' + granted);
          } catch (e2) {
            probe(ctx, 'perm onSetting failed: ' + JSON.stringify(e2));
          }
        }
      }
      this.filePerm = granted;
      return granted;
    } catch (e) {
      probe(this.ctx, 'perm failed: ' + JSON.stringify(e));
      return false;
    }
  }

  private async primary(): Promise<void> {
    if (this.busy) return;
    if (this.needPick || this.gameDir.length === 0) {
      await this.pick(true);
      return;
    }
    // 进游戏前再核一次授权：进程重启或授权被清理后 fopen 会 EPERM，宁可在这里拦下
    if (!(await this.grantAlive(this.gameUri))) {
      this.needPick = true;
      this.status = '授权已失效，请重新选择游戏文件夹';
      probe(this.ctx, 'primary: 授权失效，回到选择页');
      return;
    }
    this.ensureFilePerm();
    this.beginPlay();
  }

  private onSurface(why: string): void {
    if (!this.playing || this.ctx === null) return;
    try {
      const sid = this.xc.getXComponentSurfaceId();
      if (sid.length === 0) return;
      if (sid === this.startedSid) return;
      const rect = this.xc.getXComponentSurfaceRect();
      const w = rect.surfaceWidth;
      const h = rect.surfaceHeight;
      if (w <= 0 || h <= 0) return;
      this.startedSid = sid;
      const rc: number = mhgu.start(sid, w, h);
      probe(this.ctx, 'start(' + why + ') sid=' + sid + ' ' + w + 'x' + h + ' rc=' + rc);
      hilog.info(DOMAIN, TAG, 'start %{public}s sid=%{public}s %{public}dx%{public}d rc=%{public}d',
        why, sid, w, h, rc);
      if (rc !== 0) {
        this.startedSid = ''; // 核心还没装载好：允许下一次 areaChange 再试
        this.startError = '核心启动失败 rc=' + rc + '（libmhgucore.so 是否已随包投放？）';
      }
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'start failed: %{public}s', this.err(e));
      probe(this.ctx, 'start failed: ' + this.err(e));
    }
  }

  /* 触摸转发：XComponent 上的触摸转成 runtime 的 SDL finger 事件。
     TouchType: Down=0/Move=1/Up=2/Cancel=3，而 NAPI 的 phase 约定是 0 down / 1 motion / 2 up / 3 canceled
     （两者只有 Up/Move 的位置互换），所以这里显式映射，不要直接传 e.type。
     Up 用 changedTouches —— 抬起的那一刻 e.touches 里可能已没有该触点，漏发会让虚拟按键卡住。 */
  private forwardTouch(e: TouchEvent): void {
    if (!this.playing) return;
    let phase: number = 2;
    if (e.type === TouchType.Down) phase = 0;
    else if (e.type === TouchType.Move) phase = 1;
    else if (e.type === TouchType.Cancel) phase = 3;
    const pts: TouchObject[] = phase === 2 ? e.changedTouches : e.touches;
    const w: number = this.compW > 0 ? this.compW : 1;
    const h: number = this.compH > 0 ? this.compH : 1;
    try {
      for (let i = 0; i < pts.length; i++) {
        const t = pts[i];
        let x: number = t.x / w;
        let y: number = t.y / h;
        x = x < 0 ? 0 : (x > 1 ? 1 : x);
        y = y < 0 ? 0 : (y > 1 ? 1 : y);
        mhgu.touch(phase, t.id, x, y);
      }
    } catch (e1) {
      hilog.warn(DOMAIN, TAG, 'touch forward failed: %{public}s', this.err(e1));
    }
  }

  private onArea(oldV: Area, newV: Area): void {
    try {
      const w = newV.width as number;
      const h = newV.height as number;
      if (w > 0) this.compW = w;
      if (h > 0) this.compH = h;
    } catch (e) { /* 尺寸拿不到就退回 1：坐标会被夹到边界，不至于崩 */ }
    this.onSurface('area');
  }

  private primaryLabel(): string {
    return (this.gameDir.length > 0 && !this.needPick) ? '开始游戏' : '选择游戏文件夹';
  }

  /* ---------- UI ---------- */

  @Builder
  Launcher() {
    Column({ space: 18 }) {
      Text('MHGU XX · 鸿蒙移植')
        .fontSize(26)
        .fontWeight(FontWeight.Bold)
        .fontColor('#F2F2F7')

      Text(this.status)
        .fontSize(13)
        .fontColor('#9A9AA3')
        .width('88%')
        .textAlign(TextAlign.Center)
        .maxLines(4)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      // 中文使用提示：对齐 Android 的三段说明（游戏文件夹 / 配置文件夹 / 导入），沿用当前深色卡片风格
      Column() {
        Row() {
          Text('使用说明（点开）').fontSize(13).fontColor('#D4A94A')
          Blank()
          Text(this.showHelp ? '收起' : '展开').fontSize(12).fontColor('#8A8A93')
        }
        .width('100%')
        .onClick(() => { this.showHelp = !this.showHelp; })
        if (this.showHelp) {
          Column({ space: 8 }) {
            Text('① 游戏文件夹：选一个包含 exefs 和 romfs 的文件夹（就是你自己的游戏文件，必须 1.4.0 版本）。游戏直接读这个文件夹，不复制进来。')
              .fontSize(12).fontColor('#C8CDD4').width('100%')
            Text('② 配置文件夹：存档、设置、模组、截图都放这里。建议到「下载」目录新建一个英文名文件夹（如 MHGU 或 GameSaves），不要带中文或空格。能写的真实文件夹会自动开启直读，文件管理器里就能直接看到存档；虚拟或只读目录会自动退回应用沙箱并弹窗提醒。')
              .fontSize(12).fontColor('#C8CDD4').width('100%')
            Text('③ 导入游戏文件 / 存档：在启动器选好游戏文件夹即可直接玩；需要把游戏文件拷进应用目录时，用设置面板里的「导入游戏文件」，会显示扫描进度，可随时停止。')
              .fontSize(12).fontColor('#C8CDD4').width('100%')
            Text('④ 重装或换机后，重新选同一批文件夹即可继续；云存档在「设置 / 云存档」里。')
              .fontSize(12).fontColor('#8A8A93').width('100%')
          }
          .padding({ top: 8 })
        }
      }
      .width('88%')
      .padding(12)
      .backgroundColor('#1C1C22')
      .borderRadius(10)

      Button(this.primaryLabel())
        .width('68%')
        .height(48)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .enabled(!this.busy)
        .onClick(() => { this.primary(); })

      Button('选择配置文件夹')
        .width('68%')
        .height(42)
        .fontSize(15)
        .backgroundColor('#2C2C33')
        .fontColor('#E6E6EB')
        .enabled(!this.busy)
        .onClick(() => { this.pick(false); })

      Button('设置 / 云存档')
        .width('68%')
        .height(42)
        .fontSize(15)
        .backgroundColor('#1E2C28')
        .fontColor('#D8E8DF')
        .enabled(!this.busy)
        .onClick(() => {
          // 独立全屏触控面板：设置 + 云存档（对齐 Android 的独立 Activity）
          try { router.pushUrl({ url: 'pages/SettingsPanel' }); } catch (e) { /* ignore */ }
        })

      if (this.gameDir.length > 0) {
        Button('重新选择游戏文件夹')
          .width('68%')
          .height(38)
          .fontSize(13)
          .backgroundColor('#202027')
          .fontColor('#B9B9C2')
          .enabled(!this.busy)
          .onClick(() => { this.pick(true); })
      }

      Text('游戏目录: ' + (this.gameDir.length > 0 ? this.gameDir : '（未选择）'))
        .fontSize(11)
        .fontColor('#6E6E77')
        .width('88%')
        .textAlign(TextAlign.Center)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text('配置目录: ' + this.cfgDir)
        .fontSize(11)
        .fontColor('#6E6E77')
        .width('88%')
        .textAlign(TextAlign.Center)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.playing) {
        XComponent({ id: 'mhguSurface', type: XComponentType.SURFACE, controller: this.xc })
          .width('100%')
          .height('100%')
          .onLoad(() => { this.onSurface('load'); })
          .onAreaChange((o: Area, n: Area) => { this.onArea(o, n); })
          .onTouch((e: TouchEvent) => { this.forwardTouch(e); })
      } else {
        this.Launcher()
      }
      if (this.startError.length > 0) {
        Text(this.startError)
          .fontSize(13)
          .fontColor('#FF8A80')
          .padding(12)
          .backgroundColor('#CC1A1A20')
          .borderRadius(8)
          .margin({ top: 40 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#101014')
  }
}
