import { common, abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import { runConfigSync } from '../common/ConfigSync';
import { ConfigSyncParams } from '../common/ConfigSyncParams';
import { sCopyOut } from '../common/ConfigSyncHelpers';
import { syncInMain, syncOutMain, SyncCfg } from '../common/ConfigSyncMain';
import { KeyboardAvoidMode } from '@ohos.arkui.UIContext';
import { picker, fileIo as fs, fileUri, fileShare } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { preferences } from '@kit.ArkData';
import pasteboard from '@ohos.pasteboard';
import mhguMod from 'libmhgu.so';
import { PhoneControls } from '../components/PhoneControls';
import { TouchKeySpec, defaultLayout, serialize as tlSerialize, deserialize as tlParse, } from '../components/TouchLayout';
import { TouchKey } from '../components/TouchKey';

class MhguSurfaceController extends XComponentController {
  private native: MhguNative | null = null;
  private owner: Index | null = null;
  bindNative(n: MhguNative, owner: Index): void { this.native = n; this.owner = owner; }
  onSurfaceCreated(surfaceId: string): void {
    hilog.info(0x4D4755, 'MHGU', 'surface created %{public}s', surfaceId);
  }
  onSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    const w: number = Math.round(rect.surfaceWidth);
    const h: number = Math.round(rect.surfaceHeight);
    hilog.info(0x4D4755, 'MHGU', 'surface changed %{public}s %{public}d x %{public}d', surfaceId, w, h);
    if (this.owner) this.owner.onSurfaceReady(surfaceId, w, h);
    if (this.native && w > 0 && h > 0) {
      try { const rc: number = this.native.setSurface(surfaceId, w, h);
        hilog.info(0x4D4755, 'MHGU', 'setSurface rc=%{public}d', rc);
      } catch (e) { hilog.error(0x4D4755, 'MHGU', 'setSurface err %{public}s', JSON.stringify(e)); }
    }
  }
  onSurfaceDestroyed(surfaceId: string): void {
    hilog.info(0x4D4755, 'MHGU', 'surface destroyed %{public}s', surfaceId);
  }
}

interface MhguNative {
  start: (filesDir: string, gameDir: string, surfaceId?: string, width?: number, height?: number, configDir?: string) => string;
  isStarted: () => boolean;
  setSurface: (surfaceId: string, width: number, height: number) => number;
  setTouch: (action: number, nx: number, ny: number, id: number) => number;
  gamepad: (action: number, idx: number, val: number) => number;
  padIdle: () => number;
  setPadCallback: (cb: (active: number) => void) => number;
  ime: (start: number) => number;
  probe: (dir: string) => number;
  toggleMenu: () => number;
  isTextInput: () => number;
  setEnv: (key: string, value: string) => number;
  textInput: (text: string, action: number) => number;
  cloud: (action: number, user: string, pass: string, path?: string) => number | string;
  getLog: (filesDir?: string) => string;
}

const PREF_KEY_GAME_DIR: string = 'mhgu_game_dir';
const PREF_KEY_SRC_URI: string = 'mhgu_src_uri';
const PREF_KEY_CONFIG_DIR: string = 'mhgu_config_dir';
const PREF_KEY_CONFIG_URI: string = 'mhgu_config_uri';

@Entry
@Component
struct Index {
  @State status: string = '未启动';
  // Set when the config folder's grant has expired: a persistent warning that must not be hidden by
  // the game-ready line. The user has to re-pick the config folder (only the picker can renew a grant).
  @State configNeedsPick: boolean = false;
  @State syncPct: number = 0;
  @State syncLabel: string = '';
  private syncTimer: number = -1;
  private logTimer: number = -1;
  // Auto-sync OUT while the game runs: the native fs_commit touches config_dirty.txt on every change;
  // this poll watches its mtime and mirrors the sandbox out at most once every few seconds.
  private lastDirtyMtime: number = -1;
  private lastSyncOutMs: number = 0;
  private syncingOut: boolean = false;
  @State logText: string = '';
  @State showLog: boolean = false;
  @State moduleType: string = '';
  private ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
  private mhgu: MhguNative = mhguMod as MhguNative;
  @State surfaceReady: boolean = false;
  private xc: MhguSurfaceController = new MhguSurfaceController();

  @State surfaceId: string = '';
  @State surfaceW: number = 0;
  @State surfaceH: number = 0;
  // Component size in vp: TouchObject.x/y are vp, NOT the surface's px size.
  private viewW: number = 0;
  private viewH: number = 0;
  onSurfaceReady(sid: string, w: number, h: number): void {
    this.surfaceId = sid; this.surfaceW = w; this.surfaceH = h; this.surfaceReady = true;
  }

  // System Back must not leave the game (it used to drop straight to the launcher).
  // In game: typing -> delete a character; otherwise send ESC to close the game's
  // settings panel. Returning true consumes the press so the ability stays alive.
  onBackPress(): boolean {
    if (!this.inGame) {
      // On the home screens, go back to home instead of exiting.
      if (this.page !== 'home') { this.page = 'home'; return true; }
      return false;
    }
    try {
      // While typing, the system IME owns Back; let it handle the key.
      if (!this.textEntry) {
        this.mhgu.textInput('', 3);   // SDL ESC: closes the in-game settings
      }
    } catch (e) { this.uiLog('back key err: ' + this.err(e)); }
    return true;
  }

  aboutToAppear(): void {
    this.xc.bindNative(this.mhgu, this);
    /* The software keyboard must not resize the page: a smaller XComponent changes the surface and the
       swapchain (the picture would jump every time the keyboard opens). */
    try { this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.NONE); } catch (eKb) { /* ignore */ }
    this.uiLog('=== app start v63 ===');
    // Prepare the sandbox game folders (hdc pushes the game data in).
    try {
      const base: string = this.ctx.filesDir + '/game';
      for (const d of ['', '/exefs', '/romfs', '/romfs/nativeNX']) {
        const p: string = base + d;
        if (!fs.accessSync(p)) fs.mkdirSync(p);
      }
      this.gameDir = base;
      // NOTE: do NOT default configDir to the sandbox here. The setup wizard keys off 'is a config
      // folder picked', so pre-filling it silently skipped step 1 on every fresh install: no picker ->
      // no persist grant -> no configUri -> the log copy in saveLogsToConfig returned early. start()
      // already falls back to the sandbox for the runtime root, so an empty value is safe.
    } catch (e) { /* ignore */ }
    try {
      this.moduleType = 'module=' + (this.mhgu === undefined ? 'UNDEFINED' : typeof this.mhgu) +
        ' keys=' + (this.mhgu ? Object.keys(this.mhgu).join(',') : '-');
      this.status = this.moduleType;
    } catch (e) {
      this.status = '模块诊断失败: ' + this.err(e);
    }
    this.loadTouchLayout();
    this.registerPadCallback();
    this.loadDir();
    // Periodic log save: a sudden crash must cost at most ~30 s of logs (the user shares them from
    // the config folder). Runs while in game; the write itself goes through the folder URI.
    this.logTimer = setInterval(() => {
      if (this.inGame) this.saveLogsToConfig();
    }, 30000);
    // Poll the game's SWKBD state: when the game asks for text, show a native keyboard.
    this.textTimer = setInterval(() => {
      if (this.inGame && this.mhgu) {
        try {
          const active: number = this.mhgu.isTextInput();
          // Official system IME: native attaches/detaches the input method directly;
          // text arrives via native callbacks and is pushed into SDL (no ArkTS overlay).
          /* System keyboard through a focused TextInput instead of the InputMethod C API:
             OH_InputMethodController_Attach returns 12802000 (IME_ERR_NULL_POINTER) without a
             UIContext, which the native side has no way to get. A 1x1 transparent TextInput takes
             focus, the system IME shows, and every edit is forwarded as game text (the "hidden
             EditText" trick xth uses on Android). */
          if (active === 1 && !this.textEntry) {
            this.textEntry = true;
            this.typedName = '';
            try { this.getUIContext().getFocusController().requestFocus('mhguKbd'); } catch (eF) { /* ignore */ }
          } else if (active === 0 && this.textEntry) {
            this.textEntry = false;
            this.typedName = '';
            try { this.getUIContext().getFocusController().clearFocus(); } catch (eF) { /* ignore */ }
          }
          /* No auto-sync OUT any more. Direct mode makes the game write mhgurecomp.ini, Saves and mods
             straight into the player's folder, so mirroring is both pointless and harmful: the copy ran
             on the UI thread in 400 ms slices and that is what made fast taps feel stuck. */
          /* GameControllerKit monitors are the ONLY source of real gamepad input: they must be
             registered (action 9) or the pad's buttons never reach the game. Registering must not
             attach a virtual pad (action 0 does): a "connected" pad makes the runtime's Auto touch
             setting hide the on-screen controls. The pad is attached by the first real button press
             instead (native lazy attach in core_gamepad). Kept a few seconds after the game starts:
             early registration raced with guest JIT page setup (v119/v120/v123 SIGILL). */
          if (this.inGame && !this.gamepadInited) {
            this.gamepadInited = true;
            setTimeout(() => {
              try {
                const rc: number = this.mhgu.gamepad(9, 0, 0);
                this.uiLog('gamepad monitors rc=' + rc.toString());
              } catch (e9) { this.uiLog('gamepad init err: ' + this.err(e9)); }
            }, 5000);
          }
        } catch (e) { /* ignore */ }
      }
    }, 200);
  }

  /* Capability matrix on the REAL config folder. The probe app cannot hold this app's grant, so the only
     place to measure it is here. Runs on the main thread at launch; results land in ui.log (hdc-readable). */

  async loadDir(): Promise<void> {
    this.filesDir = this.ctx.filesDir;
    const permState: string = await this.requestFileAccess();
    this.uiLog('file access permission: ' + permState);
    if (permState.startsWith('denied') || permState.startsWith('err')) {
      this.status = '需要「文件」权限才能直接读取游戏文件夹：' + permState;
    }
    this.gameDir = this.filesDir + '/game';
    try {
      const pref = await preferences.getPreferences(this.ctx, 'mhgu_settings');
      const saved: string = await pref.get(PREF_KEY_GAME_DIR, '') as string;
      if (saved.length > 0) this.sourceDir = saved;
      const savedCfg: string = await pref.get(PREF_KEY_CONFIG_DIR, '') as string;
      if (savedCfg.length > 0) this.configDir = savedCfg;
      const savedCfgUri: string = await pref.get(PREF_KEY_CONFIG_URI, '') as string;
      if (savedCfgUri.length > 0) {
        this.configUri = savedCfgUri;
        // Auto-request the config folder's grant on EVERY launch (the user asked for exactly this):
        // activate both modes right away, again ~1.5 s later — the file service sometimes needs a
        // second call before it serves the whole tree for this session.
        try {
          const cp: fileShare.PolicyInfo[] = [
            { uri: savedCfgUri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE },
          ];
          await fileShare.activatePermission(cp);
          setTimeout(() => {
            fileShare.activatePermission(cp).catch(() => { /* best-effort warm-up */ });
          }, 1500);
        } catch (e3) { /* dead grant: importConfig will report and ask for a re-pick */ }
      }
      const savedUri: string = await pref.get(PREF_KEY_SRC_URI, '') as string;
      if (savedUri.length > 0) {
        this.srcUri = savedUri;
        try {
          const policies: fileShare.PolicyInfo[] = [
            { uri: savedUri, operationMode: fileShare.OperationMode.READ_MODE }
          ];
          await fileShare.activatePermission(policies);
          setTimeout(() => {
            fileShare.activatePermission(policies).catch(() => { /* second warm-up call */ });
          }, 1500);
        } catch (e2) { hilog.warn(0x4D4755, 'MHGU', 'activatePermission failed'); }
      }
    } catch (e) { /* ignore */ }
    this.checkDir();
    /* Authorisation probe: reinstalling the HAP clears persisted grants, so the saved
       folder may exist on disk yet be unreadable (native fopen would get EPERM and the
       game would die with "cannot load exefs/main"). Mirror that check here. */
    if (this.sourceDir && !this.dirValid) {
      try {
        const f = fs.openSync(this.sourceDir + '/exefs/main', fs.OpenMode.READ_ONLY);
        fs.closeSync(f);
        this.dirValid = true;
      } catch (e4) {
        // The picked folder only feeds the import, so a dead grant matters only when the sandbox
        // has no game files yet.
        let sandboxOk = false;
        try { sandboxOk = !!fs.accessSync(this.gameDir + '/exefs/main'); } catch (e5) { /* no copy */ }
        if (!sandboxOk) this.status = '还没有导入过游戏文件，请选择游戏文件夹';
      }
    }
    /* xth behaviour: the launch page is only a gate. Once the folders are usable the
       game starts by itself. The native probe decides: ArkTS can hold a picker grant
       that native open() no longer has (a reinstall drops it), and starting on a dead
       grant ends in "cannot load exefs/main". */
    if (this.sourceDir && !this.inGame) {
      // Direct read: the picked folder IS what the game opens, so probe exactly that one.
      // native reads with plain open(). Comparing the two tells a wrong path from a dead grant.
      let arkRc = 'ok';
      try {
        const af = fs.openSync(this.sourceDir + '/exefs/main', fs.OpenMode.READ_ONLY);
        fs.closeSync(af);
      } catch (eA) { arkRc = 'fail:' + this.err(eA); }
      this.uiLog('arkts exefs/main(' + this.sourceDir + ') = ' + arkRc);
      let prc = -99;
      try { prc = this.mhgu.probe(this.sourceDir); }
      catch (e6) { prc = -99; this.uiLog('probe threw: ' + this.err(e6)); }
      this.uiLog('probe(' + this.sourceDir + ') = ' + prc.toString());
      this.nativeProbeOk = prc === 0;
      // Never let the probe veto the launch. v1's pickGameDir() hard-set dirValid = true and only used
      // the verdict for logging; gating on it (as an earlier v2 build did) turns a wrong probe into a
      // game that cannot start even though the runtime may well open the folder. Warn, then try.
      //   -999 = the core library did not load, -998 = it lacks core_probe,
      //   -N   = core_probe's fopen() failed with errno N (1 = EPERM, 2 = ENOENT, 13 = EACCES).
      this.dirValid = this.sourceDir.length > 0;
      if (prc === 0) {
        this.playDir = this.sourceDir;
        this.status = '游戏文件已就绪（直读）';
      } else {
        const why: string = prc === -999 ? '核心库未加载' : prc === -998 ? '核心库缺少 core_probe'
          : prc === -99 ? '调用异常' : ('fopen errno ' + (0 - prc).toString());
        this.status = '直读探测未通过（' + why + '），仍会尝试启动；黑屏或闪退就点「复制游戏文件到应用目录」';
        this.playDir = this.sourceDir;
        this.uiLog('probe verdict: ' + prc.toString() + ' (' + why + ')');
      }
    }
    // A reinstall wipes the picker grants, and direct read is dead without them. Check both and walk
    // the player back to whichever folder must be picked again instead of failing with "cannot load".
    let cfgAlive: boolean = true;
    let gameAlive: boolean = true;
    if (this.configUri) cfgAlive = await this.grantAlive(this.configUri, true);
    if (this.srcUri) gameAlive = await this.grantAlive(this.srcUri, false);
    this.uiLog('grants: config=' + cfgAlive.toString() + ' game=' + gameAlive.toString());
    // Two-step setup, then straight into the game on every later launch.
    // The uri is the grant itself: a saved path without a uri can never be opened natively.
    if (this.configUri.length === 0) this.setupStep = 0;
    else if (this.srcUri.length === 0) this.setupStep = 1;
    else this.setupStep = 2;
    if (this.setupStep === 2 && !cfgAlive) {
      this.setupStep = 0;
      this.status = '配置文件夹的授权已失效（重装应用会清掉），请重新选择';
    } else if (this.setupStep === 2 && !gameAlive) {
      this.setupStep = 1;
      this.status = '游戏文件夹的授权已失效（重装应用会清掉），请重新选择';
    }
    if (this.setupStep === 2 && this.dirValid && !this.inGame) {
      this.status = '正在进入游戏…';
      // (the game is NOT started automatically: the launcher stays up so the logs can be exported)
    }
  }

  @State filesDir: string = '';
  @State gameDir: string = '';
  @State srcDir: string = '';
  @State srcUri: string = '';
  @State sourceDir: string = '';
  @State configDir: string = '';
  @State configUri: string = '';
  @State copyPct: number = 0;
  @State dirValid: boolean = false;
  @State inGame: boolean = false;
  @State page: string = 'home';  // home | saves | cloud
  @State saveSlot: string = '';
  @State saveInfo: string = '';
  @State webdavUser: string = '';
  @State cloudInfo: string = '';
  @State cloudPass: string = '';
  @State noAudio: boolean = false;
  @State textEntry: boolean = false;
  @State typedName: string = '';
  private textTimer: number = -1;
  private textInputController: TextInputController = new TextInputController();
  // The folder the game actually runs from: decided by the native probe, never re-decided in start().
  private playDir: string = '';
  @State hasRomfs: boolean = false;
  @State copying: boolean = false;
  @State copyDone: number = 0;
  @State copyTotal: number = 0;
  private gamepadInited: boolean = false;

  private checkDir(): void {
    this.filesDir = this.ctx.filesDir;
    // The sandbox copy first: on OHOS the picked folder is a file-service virtual path that native
    // fopen() cannot open (EPERM), so only the sandbox can be run from. The picked folder is the
    // import source, not a run location.
    let d: string = this.gameDir || this.sourceDir || '';
    let ok = false;
    try { ok = !!fs.accessSync(d + '/exefs/main'); } catch (e) { ok = false; }
    if (!ok && this.gameDir) {
      d = this.gameDir;
      try { ok = !!fs.accessSync(d + '/exefs/main'); } catch (e) { ok = false; }
    }
    this.dirValid = ok;
    try { this.hasRomfs = !!fs.accessSync(d + '/romfs'); }
    catch (e) { this.hasRomfs = false; }
  }

  /* Is the persisted picker grant for this URI still valid? A reinstall drops it. */
  private async grantAlive(uri: string, needWrite: boolean): Promise<boolean> {
    const mode: number = needWrite
      ? (fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE)
      : fileShare.OperationMode.READ_MODE;
    const pol: fileShare.PolicyInfo[] = [{ uri: uri, operationMode: mode }];
    try {
      const st = await fileShare.checkPersistentPermission(pol) as boolean[];
      const alive: boolean = st.length > 0 && st[0];
      if (!alive) return false;
      // re-arm it for this process
      try { await fileShare.activatePermission(pol); } catch (e2) { /* keep going: check said it exists */ }
      return true;
    } catch (e) {
      this.uiLog('grant check failed: ' + this.err(e));
      return false;
    }
  }

  private async pickConfigDir(): Promise<void> {
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      const uris = await new picker.DocumentViewPicker(this.ctx).select(options);
      if (uris.length === 0) { this.status = '已取消'; return; }
      this.configUri = uris[0];
      let mapped: string = '';
      try { mapped = new fileUri.FileUri(uris[0]).path; } catch (e0) { /* ignore */ }
      this.configDir = mapped;
      // persist read/write grant (runtime writes saves + config here)
      try {
        const policies: fileShare.PolicyInfo[] = [
          { uri: uris[0], operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE }
        ];
        await fileShare.persistPermission(policies);
        await fileShare.activatePermission(policies);
        this.uiLog('config persist+activate ok: ' + mapped);
      } catch (e) { this.uiLog('config persist/activate failed: ' + this.err(e)); }
      const pref = await preferences.getPreferences(this.ctx, 'mhgu_settings');
      await pref.put(PREF_KEY_CONFIG_DIR, mapped);
      await pref.put(PREF_KEY_CONFIG_URI, uris[0]);
      await pref.flush();
      this.status = '配置文件夹: ' + mapped;
      this.configNeedsPick = false;
      this.uiLog('config folder re-picked');
      // step 1: the game folder is the next thing to ask for
      if (!this.sourceDir) {
        this.setupStep = 1;
        this.status = '配置文件夹已就绪，接着选择游戏文件夹';
      }
    } catch (e) { this.status = '配置夹选择失败: ' + this.err(e); }
  }

  private async pickGameDir(): Promise<void> {
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      const uris = await new picker.DocumentViewPicker(this.ctx).select(options);
      this.uiLog('picker returned n=' + uris.length.toString() + ' uri=' + (uris.length > 0 ? uris[0] : '(none)'));
      if (uris.length === 0) { this.status = '已取消'; return; }
      // The picker grants access to the URI, not to the mapped path: keep the URI for reading.
      this.srcUri = uris[0];
      let mapped: string = '';
      try { mapped = new fileUri.FileUri(uris[0]).path; } catch (e0) { this.uiLog('FileUri failed: ' + JSON.stringify(e0)); }
      this.sourceDir = mapped;
      this.gameDir = this.ctx.filesDir + '/game';
      this.uiLog('ready: source=' + this.sourceDir + ' (direct read + romfs index)');
      // Direct read: no copy. The first start walks the romfs once and caches the
      // directory index, so later launches open it in about a second.
      // Persist the grant so a later run needs no picking.
      try {
        const policies: fileShare.PolicyInfo[] = [
          { uri: uris[0], operationMode: fileShare.OperationMode.READ_MODE }
        ];
        await fileShare.persistPermission(policies);
        // persist alone is NOT enough for THIS session: without activatePermission the native
        // fopen of <dir>/exefs/main gets EPERM and the launcher keeps asking to re-pick.
        await fileShare.activatePermission(policies);
        setTimeout(() => {
          fileShare.activatePermission(policies).catch(() => { /* the file service sometimes
            needs a second call before it serves the whole tree for this session */ });
        }, 1500);
        this.uiLog('persist+activate ok');
      } catch (e) {
        this.uiLog('persist/activate failed: ' + JSON.stringify(e));
      }
      const pref = await preferences.getPreferences(this.ctx, 'mhgu_settings');
      await pref.put(PREF_KEY_GAME_DIR, this.sourceDir);
      await pref.put(PREF_KEY_SRC_URI, uris[0]);
      await pref.flush();
      this.checkDir();
      // Direct read only: nothing is copied. The native side opens this folder by POSIX path, so the
      // check below is advisory — probe() is the authority (see start()).
      let srcReady = false;
      try { srcReady = !!fs.accessSync(this.sourceDir + '/exefs/main'); } catch (e8) { srcReady = false; }
      this.dirValid = true;
      this.playDir = this.sourceDir;
      if (!srcReady) {
        // Not fatal: a picker folder can hide files from ArkTS while native still reads them.
        this.uiLog('warning: exefs/main not visible through ArkTS in ' + this.sourceDir);
      }
      this.setupStep = 2;
      this.status = '游戏文件夹已就绪，正在进入游戏…';
      // (manual start only: 开始游戏)
    } catch (e) { this.status = '选择失败: ' + this.err(e); this.uiLog('pickGameDir failed: ' + this.err(e)); }
  }

  private removeTree(p: string): void {
    if (!fs.accessSync(p)) return;
    const st = fs.statSync(p);
    if (st.isDirectory()) {
      const names: string[] = fs.listFileSync(p);
      for (let i = 0; i < names.length; i++) this.removeTree(p + '/' + names[i]);
      fs.rmdirSync(p);
    } else {
      fs.unlinkSync(p);
    }
  }

  // Async + resumable: a 12 GB ROMFS copied synchronously triggers an ANR, so yield
  // to the UI thread every 100 entries and skip files already copied at the same size.
  private async copyTreeAsync(from: string, to: string, counter: number[]): Promise<void> {
    if (!fs.accessSync(to)) fs.mkdirSync(to);
    let names: string[] = [];
    try { names = fs.listFileSync(from); } catch (e) { return; }
    for (let i = 0; i < names.length; i++) {
      const f: string = from + '/' + names[i];
      const t: string = to + '/' + names[i];
      let st: fs.Stat | null = null;
      try { st = fs.statSync(f); } catch (e) { continue; }
      if (st === null) continue;
      if (st.isDirectory()) {
        await this.copyTreeAsync(f, t, counter);
      } else {
        let skip = false;
        try {
          const dt = fs.statSync(t);
          if (dt.size === st.size) skip = true;
        } catch (e2) { skip = false; }
        if (skip) { counter[1] = counter[1] + 1; }
        else {
          const sf = fs.openSync(f, fs.OpenMode.READ_ONLY);
          const df = fs.openSync(t, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
          try {
            fs.copyFileSync(sf.fd, df.fd);
          } finally {
            fs.closeSync(sf);
            fs.closeSync(df);
          }
          counter[0] = counter[0] + 1;
        }
      }
      this.copyDone = this.copyDone + 1;
      if ((this.copyDone % 50) === 0) {
        this.status = '复制中… 已处理 ' + this.copyDone.toString() + ' 个（新增 '
          + counter[0].toString() + '，跳过 ' + counter[1].toString() + '）';
        await new Promise<void>((resolve) => setTimeout(() => resolve(), 1));
      }
    }
  }

  /* Mirror the picked folder into the sandbox. This is the route that actually works on this system:
     ArkTS reaches the picker path (URI grant) while native open() there is EPERM, so the files have to
     be copied in through file descriptors. Incremental and resumable -- re-running only tops up what
     changed, and the UI thread yields every 50 entries so a 13 GB romfs cannot trigger an ANR. */
  private async mirrorGame(): Promise<void> {
    if (!this.sourceDir) { this.status = '请先选择游戏文件夹'; return; }
    this.status = '正在导入游戏文件到应用目录（exefs → romfs，约 13 GB，可中断后继续）…';
    await this.importPart('exefs');
    await this.importPart('romfs');
    let ok: boolean = false;
    try { ok = !!fs.accessSync(this.ctx.filesDir + '/game/exefs/main'); } catch (e) { ok = false; }
    if (ok) {
      this.dirValid = true;
      this.status = '导入完成，正在进入游戏…';
      this.status = '导入完成。确认无误后点「开始游戏」。';
    } else {
      this.status = '导入后应用目录里仍没有 exefs/main，请确认所选文件夹是 date（含 exefs / romfs）';
    }
  }

  private async importPart(part: string): Promise<void> {
    // accessSync/statSync/listFileSync take a path, not a uri; the persisted grant covers the path.
    let src: string = this.sourceDir || this.srcDir;
    if (!src) { this.status = '请先选择游戏目录（需要重新选一次以取得访问授权）'; return; }
    this.uiLog('importPart start part=' + part + ' src=' + src);
    const dst: string = this.filesDir + '/game';
    const from: string = src.replace(/\/+$/, '') + '/' + part;
    const to: string = dst + '/' + part;
    this.status = '正在导入 ' + part + ' …';
    try {
      // No upfront count: listFileSync(recursion) over 35k entries blocks the UI thread
      // long enough for the system to kill the app (ANR). The bar is indeterminate and
      // reports the live file count instead.
      if (part === 'romfs' || part === 'exefs') {
        this.copying = true;
        this.copyDone = 0;
        this.copyTotal = 0;
      }
      if (!fs.accessSync(dst)) fs.mkdirSync(dst);
      if (!fs.accessSync(from)) { this.status = '源目录里没有 ' + part; this.uiLog('src missing: ' + from); return; }
      this.uiLog('copying from ' + from);
      // Incremental for both parts: a file already copied at the same size is skipped, so
      // re-picking a folder (or a reinstall that kept the sandbox) costs seconds, not 12 GB.
      const counter: number[] = [0, 0];
      await this.copyTreeAsync(from, to, counter);
      this.gameDir = dst;
      this.checkDir();
      this.copying = false;
      this.status = part + ' 导入完成（新增 ' + counter[0].toString() + '，跳过 ' + counter[1].toString() + '）';
      this.uiLog(part + ' import done new=' + counter[0].toString() + ' skip=' + counter[1].toString());
      if (part === 'romfs') {
        // Done copying: what matters is the sandbox now, not the picker grant.
        let ready = false;
        try { ready = !!fs.accessSync(this.ctx.filesDir + '/game/exefs/main'); } catch (e9) { ready = false; }
        if (ready) {
          this.dirValid = true;
          this.status = '导入完成，3 秒后自动开始游戏…';
          this.status = '导入完成。确认无误后点「开始游戏」。';
        } else {
          this.status = '导入完成，但沙箱里没有 exefs/main，请重新选择游戏文件夹';
        }
      }
    } catch (e) {
      this.status = part + ' 导入失败: ' + this.err(e);
      this.uiLog(part + ' import failed: ' + this.err(e));
    }
  }

  private uiLog(msg: string): void {
    // hilog is the channel that always works: it needs no file permission, so "hdc hilog -T MHGU"
    // still shows everything when the config folder's grant is dead and the copy below cannot land.
    try { hilog.info(0x4D4755, 'MHGU', '%{public}s', msg); } catch (eH) { /* ignore */ }
    try {
      const p: string = this.ctx.filesDir + '/ui.log';
      const f = fs.openSync(p, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.APPEND);
      fs.writeSync(f.fd, msg + '\n');
      fs.closeSync(f);
    } catch (e) { /* ignore */ }
  }

  private err(e: object): string {
    const err = e as Error;
    return (err && err.message) ? err.message : JSON.stringify(e);
  }

  /* Native open() of the picked Download tree needs READ_WRITE_DOWNLOAD_DIRECTORY: the picker grant
     only covers the file-service URI form, so core_probe()'s plain fopen() gets EPERM while ArkTS
     (same open() through the file service) succeeds. That mismatch is the "no permission asked"
     symptom -- this is the call that raises the system dialog. */
  private async requestFileAccess(): Promise<string> {
    try {
      const at = abilityAccessCtrl.createAtManager();
      const perm: Permissions = 'ohos.permission.READ_WRITE_DOWNLOAD_DIRECTORY';
      const res = await at.requestPermissionsFromUser(this.ctx, [perm]);
      const r: number = (res.authResults.length > 0) ? res.authResults[0] : -999;
      return (r === 0 ? 'granted' : 'denied(' + r.toString() + ')');
    } catch (e) { return 'err: ' + this.err(e); }
  }

  /* ---- diagnostics -------------------------------------------------------------------------
     The config folder's log copy needs a live grant, and the system has no "all files access"
     toggle to fall back on, so the channel that always works is a) what is drawn on this screen
     and b) hilog. runDiag() measures every capability in one pass; saveDiag() writes the result
     through a save-picker URI, which needs no permission beyond that URI. */
  @State diagText: string = '';
  // True only when core_probe() returned 0: native POSIX open() of a picker path is EPERM here,
  // so "ArkTS can read it" proves nothing (docs/ohos-pitfalls.md 坑 1).
  @State nativeProbeOk: boolean = false;

  private probeArkts(dir: string, sub: string): string {
    if (!dir) return 'n/a';
    try {
      const f = fs.openSync(dir + '/' + sub, fs.OpenMode.READ_ONLY);
      fs.closeSync(f);
      return 'ok';
    } catch (e) { return 'fail: ' + this.err(e); }
  }

  private probeDirArkts(dir: string, sub: string): string {
    if (!dir) return 'n/a';
    try {
      const n: string[] = fs.listFileSync(sub ? dir + '/' + sub : dir);
      return 'ok(' + n.length.toString() + ')';
    } catch (e) { return 'fail: ' + this.err(e); }
  }

  private probeWriteArkts(dir: string): string {
    if (!dir) return 'n/a';
    try {
      const p: string = dir + '/.mhgu_write_probe';
      const f = fs.openSync(p, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, 'probe');
      fs.closeSync(f);
      try { fs.unlinkSync(p); } catch (e2) { /* ignore */ }
      return 'ok';
    } catch (e) { return 'fail: ' + this.err(e); }
  }

  private tailOf(path: string, max: number): string {
    try {
      const t: string = fs.readTextSync(path);
      return t.length > max ? t.substring(t.length - max) : t;
    } catch (e) { return '(unreadable: ' + this.err(e) + ')'; }
  }

  private async runDiag(): Promise<void> {
    const L: string[] = [];
    L.push('--- 诊断 ' + new Date().toISOString() + ' ---');
    L.push('filesDir  = ' + this.ctx.filesDir);
    L.push('configDir = ' + (this.configDir || '(未选)'));
    L.push('gameDir   = ' + (this.sourceDir || '(未选)'));
    L.push('configUri = ' + (this.configUri || '(无)'));
    L.push('gameUri   = ' + (this.srcUri || '(无)'));
    L.push('playDir   = ' + (this.playDir || '(空)'));
    // ArkTS side (same open() syscall the native runtime uses)
    L.push('arkts open   game/exefs/main  = ' + this.probeArkts(this.sourceDir, 'exefs/main'));
    L.push('arkts opendir game/romfs     = ' + this.probeDirArkts(this.sourceDir, 'romfs'));
    L.push('arkts opendir config/mods    = ' + this.probeDirArkts(this.configDir, 'mods'));
    L.push('arkts write  config/         = ' + this.probeWriteArkts(this.configDir));
    // native side (the authority for the launch decision)
    let prc = -99;
    try { prc = this.mhgu.probe(this.sourceDir); } catch (e) { prc = -99; }
    L.push('native probe = ' + prc.toString() + (prc === 0 ? ' (ok)' : prc === -2 ? ' (ENOENT)' : prc === -13 ? ' (EACCES)' : prc === -1 ? ' (EPERM/bad arg)' : ''));
    // persisted grants: a reinstall drops them and only the picker can renew them
    if (this.configUri) L.push('grant config alive = ' + (await this.grantAlive(this.configUri, true)).toString());
    if (this.srcUri) L.push('grant game   alive = ' + (await this.grantAlive(this.srcUri, false)).toString());
    L.push('--- mhgu.log 末尾 ---');
    L.push(this.tailOf(this.ctx.filesDir + '/mhgu.log', 1500));
    L.push('--- ui.log 末尾 ---');
    L.push(this.tailOf(this.ctx.filesDir + '/ui.log', 4000));
    L.push('--- probe_err.log (native errno) ---');
    L.push(this.tailOf(this.ctx.filesDir + '/probe_err.log', 800));
    L.push('--- stub_dlopen.log ---');
    L.push(this.tailOf(this.ctx.filesDir + '/stub_dlopen.log', 800));
    L.push('--- apply_surface.log ---');
    L.push(this.tailOf(this.ctx.filesDir + '/apply_surface.log', 400));
    L.push('--- direct_probe.log ---');
    L.push(this.tailOf(this.ctx.filesDir + '/direct_probe.log', 1200));
    this.diagText = L.join('\n');
    this.uiLog('diag: arkts=' + this.probeArkts(this.sourceDir, 'exefs/main') + ' native=' + prc.toString());
  }

  private async saveDiag(): Promise<void> {
    try {
      if (this.diagText.length === 0) await this.runDiag();
      const opt = new picker.DocumentSaveOptions();
      opt.newFileNames = ['mhgu-diag.txt'];
      const uris: string[] = await new picker.DocumentViewPicker(this.ctx).save(opt);
      if (!uris || uris.length === 0) { this.status = '已取消'; return; }
      const f = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, this.diagText + '\n');
      fs.closeSync(f);
      this.status = '诊断已保存到 ' + uris[0];
      this.uiLog('diag saved -> ' + uris[0]);
    } catch (e) {
      this.status = '保存失败: ' + this.err(e);
      this.uiLog('saveDiag failed: ' + this.err(e));
    }
  }

  private onSurfaceChanged(rect: SurfaceRect): void {
    const w: number = Math.round(rect.surfaceWidth);
    const h: number = Math.round(rect.surfaceHeight);
    if (w <= 0 || h <= 0) return;
    try {
      const sid: string = this.xc.getXComponentSurfaceId();
      const rc: number = this.mhgu.setSurface(sid, w, h);
      this.surfaceReady = (rc === 0);
      this.status = 'surface ' + w + 'x' + h + ' -> ' + rc.toString();
      hilog.info(0x4D4755, 'MHGU', 'setSurface %{public}s %{public}dx%{public}d rc=%{public}d', sid, w, h, rc);
    } catch (e) {
      this.status = 'setSurface 异常: ' + this.err(e);
    }
  }

  // "shot" saves the next presented window image as PNG under files/shots/, which tells a black picture
  // (the game renders black) apart from a picture that never reaches the screen (present/compositing).
  /* The TextInput reports the whole buffer; the game/overlay wants the edit. Appending sends the new
     tail, deleting sends that many BACKSPACEs, and a replaced buffer is replayed as clear + retype
     (only the IME's composing path does that, and it settles on the final string). */
  private kbdReplay: boolean = false;
  private onKbdChange(v: string): void {
    const prev: string = this.typedName;
    if (v === prev) return;
    try {
      if (!this.mhgu) return;
      if (this.kbdReplay) { this.typedName = v; return; }
      if (v.length > prev.length && v.startsWith(prev)) {
        const add: string = v.substring(prev.length);
        if (add.length > 0) this.mhgu.textInput(add, 0);
      } else if (v.length < prev.length && prev.startsWith(v)) {
        for (let i = 0; i < prev.length - v.length; i++) this.mhgu.textInput('', 2);
      } else if (v.length > 0) {
        // an IME rewrite (composition): let the game clear and retype
        this.kbdReplay = true;
        for (let i = 0; i < prev.length; i++) this.mhgu.textInput('', 2);
        this.mhgu.textInput(v, 0);
        this.kbdReplay = false;
      } else {
        for (let i = 0; i < prev.length; i++) this.mhgu.textInput('', 2);
      }
    } catch (eK) { this.uiLog('kbd forward failed: ' + this.err(eK)); }
    this.typedName = v;
  }

  private onKbdSubmit(): void {
    try {
      if (this.mhgu) this.mhgu.textInput('', 1);  // RETURN: confirms the name / the field
    } catch (eS) { /* ignore */ }
    this.typedName = '';
  }

  private ctlReset(): void {
    try {
      const cp: string = this.ctx.filesDir + '/control.txt';
      const cf = fs.openSync(cp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      fs.closeSync(cf);
    } catch (eC) { /* ignore */ }
  }

  private ctlWrite(cmd: string): void {
    try {
      const cp: string = this.ctx.filesDir + '/control.txt';
      const cf = fs.openSync(cp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.APPEND);
      fs.writeSync(cf.fd, cmd + '\n');
      fs.closeSync(cf);
      this.uiLog('ctl: ' + cmd);
    } catch (eC) { this.uiLog('ctl write failed: ' + this.err(eC)); }
  }

  private start(): void {
    try {
      if (!this.mhgu) { this.status = '模块未加载: ' + this.moduleType; return; }
      if (!this.dirValid) { this.status = '请先选目录'; return; }
      // 主动取 surfaceId，不依赖 XComponentController 回调是否触发
      let sid: string = this.surfaceId;
      let sw: number = this.surfaceW || 1208;
      let sh: number = this.surfaceH || 680;
      try { const got: string = this.xc.getXComponentSurfaceId(); if (got && got.length > 0) sid = got; } catch (e) { /* ignore */ }
      // Run from the folder the native probe approved (the sandbox copy), never from the picker path:
      // that one is a file-service virtual path and native fopen() there is EPERM (exit 20 in the loader).
      // Run from wherever the NATIVE probe succeeded. A picker folder is a file-service path: ArkTS
      // reaches it through the URI grant, native open() gets EPERM (docs/ohos-pitfalls.md 坑 1). When
      // the probe says no, the game runs from the sandbox copy that mirrorGame() fills via fd copies.
      const useDirect: boolean = this.nativeProbeOk && this.sourceDir.length > 0;
      let playDir: string = useDirect ? this.sourceDir : (this.ctx.filesDir + '/game');
      let srcOk: boolean = false;
      try { srcOk = !!fs.accessSync(playDir + '/exefs/main'); } catch (e0) { srcOk = false; }
      this.uiLog('start: playDir=' + playDir + ' direct=' + useDirect.toString() + ' ok=' + srcOk.toString());
      if (!srcOk && !useDirect) {
        this.dirValid = false;
        this.status = '沙箱里还没有可用的游戏文件：请选择游戏文件夹导入一次';
        return;
      }
      this.status = 'start with surface=' + (sid || '(empty)') + ' dir=' + playDir;
      // Diagnostic switches must be set before main() starts.
      try { this.mhgu.setEnv('MHGU_NO_AUDIO', this.noAudio ? '1' : '0'); } catch (eE) { /* ignore */ }
      // Directory index cache on: the first start walks the picked folder once and
      // stores the result; later starts read it instead of 35k file-service calls.
      try { this.mhgu.setEnv('MHGU_ROMFS_INDEX', '1'); } catch (eF) { /* ignore */ }
      try { this.mhgu.setEnv('MHGU_DIRECT', useDirect ? '1' : '0'); } catch (eG) { /* ignore */ }
      // Switch 系统语言（set::GetLanguageCode，mod 读它决定界面语言）：固定简体中文。
      try { this.mhgu.setEnv('MHGU_LANG', 'zh-CN'); } catch (eH) { /* ignore */ }
      // The game itself stores its language in the save (sGameControl+0xa5), so the system-language answer above
      // is not enough: MHGU_LANGUAGE makes the runtime force that byte on the next area load (8 = 简体中文,
      // 7 = 繁体, 1 = English). Without it a save made in English stays English.
      try { this.mhgu.setEnv('MHGU_LANGUAGE', '8'); } catch (eH2) { /* ignore */ }
      // Direct mode cannot write the picked folder either, so the writable root follows the same verdict.
      const cfg: string = useDirect ? (this.configDir || this.ctx.filesDir) : this.ctx.filesDir;
      this.ctlReset();
      // core_start() runs the game loop on THIS thread and never returns, so every ArkTS timer
      // (log copy, watchdog) is dead the moment it is entered. Whatever we want to know about a black
      // screen therefore has to be on disk BEFORE the call -- that includes stub_dlopen.log, which the
      // probe() above already produced.

      this.uiLog('--- before start: playDir=' + playDir + ' cfg=' + cfg + ' direct=' + useDirect.toString());
      let preProbe: number = -1;
      try { preProbe = this.mhgu.probe(playDir); } catch (eP0) { preProbe = -99; }
      this.uiLog('--- before start: native probe=' + preProbe.toString() + ' logLen=' + this.logLen().toString());
      this.saveLogsToConfig();
      const before: number = this.logLen();
      const r: string = this.mhgu.start(this.filesDir, playDir, sid, sw, sh, cfg);
      this.status = 'start() -> ' + r;
      try {
        const lf = fs.openSync(this.ctx.filesDir + '/last-start.txt', fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        fs.writeSync(lf.fd, 'start() -> ' + r + '\nplayDir=' + playDir + '\nMHGU_DIRECT=' + (useDirect ? '1' : '0') + '\ncfg=' + cfg + '\n');
        fs.closeSync(lf);
      } catch (eLS) { /* ignore */ }
      this.armStartWatchdog(before);
      hilog.info(0x4D4755, 'MHGU', 'start: %{public}s', r);
    } catch (e) { this.status = '启动异常: ' + this.err(e); }
  }

  private exportLog(): void {
    try {
      if (!this.mhgu) { this.status = '模块未加载: ' + this.moduleType; return; }
      this.logText = this.mhgu.getLog(this.filesDir);
      this.showLog = true;
      if (this.logText.length > 0) {
        const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.logText);
        pasteboard.getSystemPasteboard().setData(data);
        this.status = '日志已复制 (' + this.logText.length + '字符)';
      } else { this.status = '日志为空(先启动)'; }
    } catch (e) { this.status = '读日志失败: ' + this.err(e); }
  }

  /* ---- on-screen controls ---------------------------------------------------------------
     The runtime only offers a virtual gamepad (core_gamepad) and finger events (core_touch), so the
     controls are drawn in ArkUI over the XComponent (components/PhoneControls.ets, modelled on
     NX2Harmony) and pushed into the pad. A pressed key is one SDL_GamepadButton (b<N>) or a trigger
     axis (a<N>); a comma list is a combo, pressed in order and released in reverse. */
  // OFF by default: the runtime now carries the portable build's own touch controls (runtime/touch.cpp,
  // drawn in-game with its editor, weapon layouts and combos). This ArkUI layer stays as a fallback for
  // when that one is switched off in Settings -> Touch.
  @State touchOn: boolean = false;
  @State touchFace: number = 0.55;
  @State layoutJson: string = '';          // the saved layout (components/TouchLayout.ets format)
  @State editing: boolean = false;         // edit mode: presses drag keys instead of playing
  @State selIndex: number = -1;            // the key the editor acts on
  @State showGrid: boolean = false;
  @State slideCombo: boolean = true;   // 滑动组合：按住一键滑到另一键 = 两者同时按下
  // A physical pad in hand hides the on-screen controls (both drive the same virtual gamepad).
  @State padActive: boolean = false;
  private layoutDirty: boolean = false;
  private padReady: boolean = false;

  /* The runtime reports "controller in use / idle" the moment it changes (mhgu_stub.cpp turns the runtime's
     push into a NAPI threadsafe callback), so there is no polling in the hot path: this runs only on the
     transitions, at most twice per pickup. A pad hides the on-screen controls; setting it down 8 s later
     brings them back. */
  private registerPadCallback(): void {
    try {
      const rc: number = this.mhgu.setPadCallback((active: number) => {
        const on: boolean = active !== 0;
        if (on === this.padActive) return;
        this.padActive = on;
        this.uiLog('pad: ' + (on ? 'in use -> on-screen controls hidden' : 'idle -> on-screen controls shown'));
        if (on) this.padReleaseAll();   // never leave a touch key held while the pad plays
      });
      this.uiLog('pad callback rc=' + rc.toString());
    } catch (e) { this.uiLog('pad callback threw: ' + this.err(e)); }
  }

  private padAttach(): void {
    if (this.padReady) return;
    try {
      const rc: number = this.mhgu.gamepad(0, 0, 0);
      this.padReady = rc === 0;
      this.uiLog('touch: virtual pad attach rc=' + rc.toString());
    } catch (e) { this.uiLog('touch: attach threw ' + this.err(e)); }
  }

  private padOne(tok: string, down: boolean): void {
    const kind: string = tok.substring(0, 1);
    const n: number = parseInt(tok.substring(2));
    if (n < 0) return;
    try {
      if (kind === 'a') this.mhgu.gamepad(2, n, down ? 32767 : 0);
      else this.mhgu.gamepad(1, n, down ? 1 : 0);
    } catch (e) { this.uiLog('touch: ' + tok + ' err ' + this.err(e)); }
  }

  private async loadTouchLayout(): Promise<void> {
    try {
      const pref = await preferences.getPreferences(this.ctx, 'mhgu_touch');
      const saved: string = await pref.get('layout', '') as string;
      this.layoutJson = saved.length > 0 ? saved : tlSerialize(defaultLayout());
    } catch (e) { this.layoutJson = tlSerialize(defaultLayout()); }
  }

  private async saveTouchLayout(): Promise<void> {
    try {
      const pref = await preferences.getPreferences(this.ctx, 'mhgu_touch');
      await pref.put('layout', this.layoutJson);
      await pref.flush();
      this.layoutDirty = false;
      this.status = '布局已保存';
    } catch (e) { this.status = '布局保存失败: ' + this.err(e); }
  }

  private specList(): TouchKeySpec[] { return tlParse(this.layoutJson); }

  private dragKey(index: number, dx: number, dy: number): void {
    const list: TouchKeySpec[] = this.specList();
    if (index < 0 || index >= list.length) return;
    const k: TouchKeySpec = list[index];
    k.x = Math.max(0.03, Math.min(0.97, k.x + dx / Math.max(1, this.viewW)));
    k.y = Math.max(0.03, Math.min(0.97, k.y + dy / Math.max(1, this.viewH)));
    this.layoutJson = tlSerialize(list);
    this.layoutDirty = true;
  }

  private scaleSel(delta: number): void {
    const list: TouchKeySpec[] = this.specList();
    if (this.selIndex >= 0 && this.selIndex < list.length) {
      for (let i = 0; i < list.length; i++) {
        if (i === this.selIndex) list[i].factor = Math.max(0.4, Math.min(2.5, list[i].factor + delta));
      }
    } else {
      for (let i = 0; i < list.length; i++) list[i].factor = Math.max(0.4, Math.min(2.5, list[i].factor + delta));
    }
    this.layoutJson = tlSerialize(list);
    this.layoutDirty = true;
  }

  private toggleSelVisible(): void {
    const list: TouchKeySpec[] = this.specList();
    if (this.selIndex < 0 || this.selIndex >= list.length) { this.status = '先在编辑里点一个按键'; return; }
    list[this.selIndex].on = !list[this.selIndex].on;
    this.layoutJson = tlSerialize(list);
    this.layoutDirty = true;
  }

  private resetLayout(): void {
    this.layoutJson = tlSerialize(defaultLayout());
    this.selIndex = -1;
    this.layoutDirty = true;
    this.status = '已恢复默认布局（记得保存）';
  }

  private async exportLayout(): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.layoutJson);
      await pasteboard.getSystemPasteboard().setData(data);
      this.status = '布局已复制到剪贴板';
    } catch (e) { this.status = '导出失败: ' + this.err(e); }
  }

  private async importLayout(): Promise<void> {
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      const text: string = data.getPrimaryText();
      if (!text || text.indexOf('mhgu-touch-1') < 0) { this.status = '剪贴板里没有布局文本'; return; }
      this.layoutJson = tlSerialize(tlParse(text));
      this.layoutDirty = true;
      this.status = '布局已导入（记得保存）';
    } catch (e) { this.status = '导入失败: ' + this.err(e); }
  }

  private padKey(codes: string, down: boolean): void {
    this.padAttach();
    if (!this.padReady) return;
    const parts: string[] = codes.split(',');
    for (let i = 0; i < parts.length; i++) {
      const tok: string = down ? parts[i] : parts[parts.length - 1 - i];
      if (i === 0) this.padOne(tok, down);
      else setTimeout(() => { this.padOne(tok, down); }, i * 24);
    }
  }

  private padStick(side: number, x: number, y: number): void {
    this.padAttach();
    if (!this.padReady) return;
    const base: number = side === 0 ? 0 : 2;
    try {
      this.mhgu.gamepad(2, base, Math.round(x * 32767));
      this.mhgu.gamepad(2, base + 1, Math.round(y * 32767));
    } catch (e) { /* ignore */ }
  }

  /* Everything released: leaving the game with a finger down used to leave the pad holding that
     button, and the next launch read it as already pressed. */
  private padReleaseAll(): void {
    const all: string[] = ['b:0','b:1','b:2','b:3','b:4','b:6','b:9','b:10','b:11','b:12','b:13','b:14','a:4','a:5'];
    for (let i = 0; i < all.length; i++) this.padOne(all[i], false);
    try {
      this.mhgu.gamepad(2, 0, 0); this.mhgu.gamepad(2, 1, 0);
      this.mhgu.gamepad(2, 2, 0); this.mhgu.gamepad(2, 3, 0);
    } catch (e) { /* ignore */ }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 常驻 surface：首页时 1x1 隐藏，进游戏后全屏
      // Always full size: shrinking it to 1vp made the surface 3x3 px (density 2.75) and the
      // swapchain was rebuilt every frame. Visibility alone hides it on the home screen.
      XComponent({ id: 'mhguSurface', type: XComponentType.SURFACE, controller: this.xc })
        .width('100%')
        .height('100%')
        // Always opaque: an opacity-0 XComponent is dropped from the compositor's tree on OHOS, and the
        // window the Vulkan surface was made for keeps accepting frames that never reach the screen (a
        // fully black app with a healthy [frame] counter). The home page's own (opaque) UI covers it instead.
        .opacity(1)
        .onAreaChange((oldArea: Area, newArea: Area) => {
          this.viewW = parseFloat(newArea.width.toString());
          this.viewH = parseFloat(newArea.height.toString());
        })
        .onTouch((event: TouchEvent) => this.onGameTouch(event))

      // The system keyboard's landing point (1x1, all but invisible, off the top-left corner), mounted
      // ONLY while text is wanted. A always-present hidden TextInput is the page's only focusable
      // component, so a gamepad d-pad tap moved ArkUI's focus into it and the IME popped up on every
      // press. Mounting it on demand (onAppear focuses it) keeps the d-pad for the game.
      if (this.textEntry) {
        TextInput({ text: this.typedName })
          .id('mhguKbd')
          .width(1)
          .height(1)
          .opacity(0.01)
          .position({ x: -8, y: -8 })
          .caretColor(Color.Transparent)
          .onAppear(() => {
            try { this.getUIContext().getFocusController().requestFocus('mhguKbd'); } catch (eA) { /* ignore */ }
          })
          .onChange((v: string) => this.onKbdChange(v))
          .onSubmit(() => { this.onKbdSubmit(); })
      }

      if (this.inGame && this.touchOn && !this.padActive) {
        PhoneControls({
          areaW: this.viewW, areaH: this.viewH, face: this.touchFace,
          layoutJson: this.layoutJson, editing: this.editing, selIndex: this.selIndex,
          slideCombo: this.slideCombo,
          onKey: (codes: string, down: boolean) => { this.padKey(codes, down); },
          onStick: (side: number, x: number, y: number) => { this.padStick(side, x, y); },
          onDragKey: (i: number, dx: number, dy: number) => { this.dragKey(i, dx, dy); },
          onSelectKey: (i: number) => { this.selIndex = i; }
        })
      }
      if (this.inGame) {
        Row({ space: 6 }) {
          if (this.padActive) {
            Text('手柄已接管').height(30).fontSize(11).fontColor('#8FBF7A')
              .backgroundColor('#00000088').borderRadius(6).padding({ left: 8, right: 8 })
          }
          Button(this.touchOn ? '触屏 开' : '触屏 关').height(30).fontSize(11)
            .backgroundColor('#00000088').fontColor('#E8D9B8').borderRadius(6)
            .onClick(() => { this.touchOn = !this.touchOn; if (!this.touchOn) this.padReleaseAll(); })
          Button(this.editing ? '编辑中' : '编辑').height(30).fontSize(11)
            .backgroundColor(this.editing ? '#B58A2ACC' : '#00000088')
            .fontColor(this.editing ? '#2A1912' : '#E8D9B8').borderRadius(6)
            .onClick(() => {
              this.editing = !this.editing;
              this.padReleaseAll();          // never leave a key held while the layout is edited
              if (this.editing && this.layoutJson.length === 0) this.layoutJson = tlSerialize(defaultLayout());
            })
          Button(this.slideCombo ? '滑动组合 开' : '滑动组合 关').height(30).fontSize(11)
            .backgroundColor('#00000088').fontColor('#E8D9B8').borderRadius(6)
            .onClick(() => { this.slideCombo = !this.slideCombo; this.padReleaseAll(); })
          Button('⛭').height(30).width(34).fontSize(13).backgroundColor('#00000088')
            .fontColor('#E8D9B8').borderRadius(6)
            .onClick(() => { this.showGrid = !this.showGrid; })
        }.position({ x: 10, y: 10 })
      }
      if (this.inGame && this.showGrid) {
        Column() {
          ForEach([1, 2, 3, 4, 5, 6, 7, 8, 9], (i: number) => {
            Divider().color('#40FFFFFF').position({ x: this.viewW * (i / 10), y: 0 }).width(1).height(this.viewH)
          }, (i: number) => 'vg' + i.toString())
          ForEach([1, 2, 3, 4, 5, 6, 7, 8, 9], (i: number) => {
            Divider().color('#40FFFFFF').position({ x: 0, y: this.viewH * (i / 10) }).width(this.viewW).height(1)
          }, (i: number) => 'hg' + i.toString())
        }.width('100%').height('100%').hitTestBehavior(HitTestMode.Transparent)
      }
      if (this.inGame && this.editing) {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Button('− 缩放').height(34).fontSize(12).layoutWeight(1).backgroundColor('#3A2A1A')
              .fontColor('#E8D9B8').onClick(() => { this.scaleSel(-0.1); })
            Button('+ 缩放').height(34).fontSize(12).layoutWeight(1).backgroundColor('#3A2A1A')
              .fontColor('#E8D9B8').onClick(() => { this.scaleSel(0.1); })
            Button('− 透明').height(34).fontSize(12).layoutWeight(1).backgroundColor('#3A2A1A')
              .fontColor('#E8D9B8').onClick(() => { this.touchFace = Math.max(0.2, this.touchFace - 0.1); })
            Button('+ 透明').height(34).fontSize(12).layoutWeight(1).backgroundColor('#3A2A1A')
              .fontColor('#E8D9B8').onClick(() => { this.touchFace = Math.min(1.0, this.touchFace + 0.1); })
          }.width('100%')
          Row({ space: 6 }) {
            Button('显示/隐藏').height(34).fontSize(12).layoutWeight(1).backgroundColor('#3A2A1A')
              .fontColor('#E8D9B8').onClick(() => { this.toggleSelVisible(); })
            Button('默认值').height(34).fontSize(12).layoutWeight(1).backgroundColor('#3A2A1A')
              .fontColor('#E8D9B8').onClick(() => { this.resetLayout(); })
            Button('导出').height(34).fontSize(12).layoutWeight(1).backgroundColor('#3A2A1A')
              .fontColor('#E8D9B8').onClick(() => { this.exportLayout(); })
            Button('导入').height(34).fontSize(12).layoutWeight(1).backgroundColor('#3A2A1A')
              .fontColor('#E8D9B8').onClick(() => { this.importLayout(); })
          }.width('100%')
          Row({ space: 6 }) {
            Button('取消').height(36).fontSize(13).layoutWeight(1).backgroundColor('#4A3520')
              .fontColor('#C9B18A').onClick(() => {
                this.editing = false;
                this.showGrid = false;
                this.loadTouchLayout();
              })
            Button('保存').height(36).fontSize(13).layoutWeight(1).backgroundColor('#D4A02A')
              .fontColor('#2A1912').onClick(() => {
                this.editing = false;
                this.showGrid = false;
                this.saveTouchLayout();
              })
          }.width('100%')
          Text('拖动按键改位置 · 点选后缩放/显隐只作用于它').fontSize(10).fontColor('#C9B18A')
        }
        .width('96%').padding(8).backgroundColor('#1A0F0ADD').borderRadius(10)
        .position({ x: this.viewW * 0.02, y: this.viewH * 0.62 })
      }
      if (!this.inGame && this.page === 'home') {
        // Minimal launcher. Two setup steps on first run (config folder, then game folder), then the
        // game starts by itself; later launches never show this screen at all.
        Column() {
          Text('MHGU XX').fontSize(26).fontWeight(FontWeight.Bold).fontColor('#D4A02A')
            .margin({ top: 26, bottom: 4 })

          if (this.setupStep < 2) {
            Text(this.setupStep === 0 ? '第 1 步 / 共 2 步' : '第 2 步 / 共 2 步')
              .fontSize(13).fontColor('#A9906A').margin({ top: 8 })
            Text(this.setupStep === 0 ? '选择配置文件夹' : '选择游戏文件夹')
              .fontSize(22).fontColor('#E8D9B8').fontWeight(FontWeight.Bold).margin({ top: 10 })
            Text(this.setupStep === 0
              ? '存放 mhgurecomp.ini（设置）、Saves（存档）与 mods。之后所有改动都直接写回这里。'
              : '包含 exefs 与 romfs 的那一层文件夹（约 35,000 个文件）。')
              .fontSize(13).fontColor('#C9B18A').width('72%').textAlign(TextAlign.Center)
              .margin({ top: 8 })
            Button(this.setupStep === 0 ? '选择配置文件夹' : '选择游戏文件夹')
              .width('46%').height(56).fontSize(19).fontWeight(FontWeight.Bold)
              .backgroundColor('#D4A02A').fontColor('#2A1912').borderRadius(8)
              .margin({ top: 28 })
              .onClick(() => {
                if (this.setupStep === 0) this.pickConfigDir();
                else this.pickGameDir();
              })
            if (this.setupStep === 1) {
              Button('重新选择配置文件夹').height(40).fontSize(13).fontColor('#C9B18A')
                .backgroundColor('#4A3520').borderRadius(6).margin({ top: 14 })
                .onClick(() => { this.setupStep = 0; })
            }
          } else {
            Text('正在进入游戏…').fontSize(15).fontColor('#C9B18A').margin({ top: 18 })
            LoadingProgress().width(34).height(34).color('#D4A02A').margin({ top: 16 })
            Button('开始游戏').width('46%').height(54).fontSize(19).fontWeight(FontWeight.Bold)
              .backgroundColor('#D4A02A').fontColor('#2A1912').borderRadius(8).margin({ top: 22 })
              .onClick(() => this.startGame())
            if (!this.nativeProbeOk) {
              Text('系统不允许直接读取所选文件夹（native 打开报 EPERM），需要先复制到应用目录一次')
                .fontSize(11).fontColor('#D4A02A').width('80%').textAlign(TextAlign.Center).margin({ top: 10 })
              Button('复制游戏文件到应用目录（约 13 GB）').width('74%').height(52).fontSize(15)
                .fontWeight(FontWeight.Bold).backgroundColor('#8FBF7A').fontColor('#1A2A12')
                .borderRadius(8).margin({ top: 8 })
                .onClick(() => { this.mirrorGame(); })
              if (this.copying) {
                Text('复制中… 已处理 ' + this.copyDone.toString() + ' 个')
                  .fontSize(11).fontColor('#C9B18A').margin({ top: 6 })
              }
              Button('导入配置文件夹（Saves / mods / ini）').width('74%').height(44).fontSize(13)
                .backgroundColor('#4A3520').fontColor('#E8D9B8').borderRadius(6).margin({ top: 8 })
                .onClick(() => { this.importConfig(); })
            }
            Row({ space: 10 }) {
              Button('改配置文件夹').height(38).fontSize(12).fontColor('#C9B18A')
                .backgroundColor('#4A3520').borderRadius(6).onClick(() => { this.setupStep = 0; })
              Button('改游戏文件夹').height(38).fontSize(12).fontColor('#C9B18A')
                .backgroundColor('#4A3520').borderRadius(6).onClick(() => { this.setupStep = 1; })
            }.margin({ top: 14 })
          }

          Blank().layoutWeight(1)
          Column() {
            Text('✓ 配置：' + (this.configDir || '(未选择)'))
              .fontSize(11).fontColor(this.configDir ? '#8FBF7A' : '#A9906A').width('100%').maxLines(1)
            Text('✓ 游戏：' + (this.sourceDir || '(未选择)'))
              .fontSize(11).fontColor(this.sourceDir ? '#8FBF7A' : '#A9906A').width('100%')
              .margin({ top: 3 }).maxLines(1)
            Text(this.status).fontSize(11).fontColor('#A9906A').width('100%').margin({ top: 6 }).maxLines(3)
            Row({ space: 10 }) {
              Button('诊断').height(34).fontSize(11).fontColor('#E8D9B8')
                .backgroundColor('#5A3F26').borderRadius(6)
                .onClick(() => { this.runDiag(); })
              Button('导出日志').height(34).fontSize(11).fontColor('#E8D9B8')
                .backgroundColor('#5A3F26').borderRadius(6)
                .onClick(() => { this.saveDiag(); })
            }.margin({ top: 8 })
            if (this.diagText.length > 0) {
              Scroll() {
                Text(this.diagText).fontSize(9).fontColor('#C9B18A').width('100%')
                  .copyOption(CopyOptions.LocalDevice)
              }
              .width('100%').height(150).margin({ top: 8 })
              .backgroundColor('#1A0F0A').borderRadius(6).padding(6)
            }
          }.width('86%').alignItems(HorizontalAlign.Start).margin({ bottom: 16 })
        }
        .width('100%').height('100%')
        .backgroundColor('#2A1912')
      
      } else if (!this.inGame && this.page === 'saves') {
        // ---- 存档管理（对照 xth SaveImportActivity / SaveExportActivity）----
        Column() {
          Text('存档管理').fontSize(22).fontWeight(FontWeight.Bold).margin({ top: 18, bottom: 12 })
          Text('存档位置：' + this.saveSlot).fontSize(11).fontColor('#666666').width('92%').margin({ bottom: 10 })
          Text(this.saveInfo).fontSize(12).width('92%').margin({ bottom: 14 })

          Button('从文件导入存档').width('92%').height(46).fontSize(16).backgroundColor('#16824b')
            .onClick(() => this.importSave())
          Button('备份当前存档到配置文件夹').width('92%').height(46).fontSize(16)
            .backgroundColor('#0f5f9c').margin({ top: 10 }).onClick(() => this.backupSave())
          Button('刷新').width('92%').height(40).margin({ top: 10 }).backgroundColor('#6b6b6b')
            .onClick(() => this.refreshSaves())
          Button('返回').width('92%').height(44).margin({ top: 20 }).onClick(() => { this.page = 'home'; })
          Text(this.status).fontSize(11).fontColor('#555555').margin({ top: 12 }).width('92%').maxLines(6)
        }.width('100%').height('100%').padding({ left: 12, right: 12 })
      } else if (!this.inGame && this.page === 'cloud') {
        // ---- 云同步（对照 xth CloudActivity：坚果云 WebDAV）----
        Scroll() {
          Column() {
            Text('云同步').fontSize(22).fontWeight(FontWeight.Bold).margin({ top: 18, bottom: 12 })
            Text('坚果云 WebDAV，服务器 dav.jianguoyun.com。上传到 /MH存档/MHGU；3DS 应用上传的 MHXX 存档下载时自动转换。')
              .fontSize(12).fontColor('#666666').width('92%').margin({ bottom: 14 })
            Text('邮箱：' + (this.webdavUser || '(未设置)')).fontSize(12).width('92%').margin({ bottom: 8 })
            TextInput({ text: this.webdavUser, placeholder: '坚果云邮箱' })
              .width('92%').height(44).fontSize(15).margin({ bottom: 8 })
              .backgroundColor('#262626').fontColor('#FFFFFF').placeholderColor('#888888')
              .borderRadius(8).border({ width: 1, color: '#3A3A3A' }).padding({ left: 12, right: 12 })
              .onChange((v: string) => { this.webdavUser = v; })
            TextInput({ text: this.cloudPass, placeholder: '应用密码（WebDAV）' })
              .width('92%').height(44).fontSize(15).type(InputType.Password).margin({ bottom: 8 })
              .backgroundColor('#262626').fontColor('#FFFFFF').placeholderColor('#888888')
              .borderRadius(8).border({ width: 1, color: '#3A3A3A' }).padding({ left: 12, right: 12 })
              .onChange((v: string) => { this.cloudPass = v; })
            Text(this.cloudInfo).fontSize(12).width('92%').margin({ bottom: 14 }).maxLines(10)
            Row() {
              Button('保存账号').layoutWeight(1).height(42).backgroundColor('#2d6a7a').onClick(() => this.setWebdav())
              Button('测试连接').layoutWeight(1).height(42).backgroundColor('#2d6a7a').margin({ left: 8 })
                .onClick(() => this.cloudAction(0))
            }.width('92%')
            Row() {
              Button('列出存档').layoutWeight(1).height(42).backgroundColor('#16824b').margin({ top: 8 })
                .onClick(() => this.cloudAction(3))
              Button('上传存档').layoutWeight(1).height(42).backgroundColor('#16824b').margin({ top: 8, left: 8 })
                .onClick(() => this.cloudAction(1))
            }.width('92%')
            Button('下载选中存档').width('92%').height(42).backgroundColor('#8a6d1f')
              .margin({ top: 8 }).onClick(() => this.cloudAction(2))
            Button('备份到配置文件夹').width('92%').height(42).backgroundColor('#6b6b6b')
              .margin({ top: 8 }).onClick(() => { this.syncConfig(false).then(() => { this.cloudInfo = '已备份到配置文件夹'; }); })
            Button('返回').width('92%').height(44).margin({ top: 20 }).onClick(() => { this.page = 'home'; })
            Text(this.status).fontSize(11).fontColor('#555555').margin({ top: 12 }).width('92%').maxLines(6)
          }.width('100%')
        }.width('100%').height('100%').padding({ left: 12, right: 12 })
      } else if (this.inGame) {
        // Pure game view (xth-style): no overlay buttons. Leave via the system home
        // gesture; the app suspends in the background and surface recovery rebuilds
        // the picture on return.
      }
      // Text input is handled by the official system IME attached in native code
      // (ohos_inputmethod.cpp); no ArkTS overlay needed.
    }
    .width('100%').height('100%')
  }

  /* Touch -> runtime. The action must be sent ONLY for the points that changed in this event:
     event.touches lists every finger still on the glass, so an Up used to send "release" for the
     fingers that were still down. Pressing a second button quickly then dropped the first one (the
     "button sticks / input freezes" report). Move events carry no changed point, so they use touches. */
  private onGameTouch(event: TouchEvent): void {
    try {
      const sw: number = this.viewW > 0 ? this.viewW : 1;
      const sh: number = this.viewH > 0 ? this.viewH : 1;
      const all: TouchObject[] = event.touches;
      let act: number = 1;
      let list: TouchObject[] = all;
      if (event.type === TouchType.Down) {
        act = 0;
        list = event.changedTouches.length > 0 ? event.changedTouches : all;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        act = 2;
        list = event.changedTouches.length > 0 ? event.changedTouches : all;
      }
      if (list.length === 0) {
        // nothing to report (e.g. the last finger left before ArkUI filled changedTouches): release all
        for (let i = 0; i < all.length; i++) this.mhgu.setTouch(2, 0, 0, all[i].id);
        return;
      }
      for (let i = 0; i < list.length; i++) {
        const t: TouchObject = list[i];
        this.mhgu.setTouch(act, t.x / sw, t.y / sh, t.id);
      }
    } catch (e) { /* ignore */ }
  }

  // Native writes to the app sandbox (file-service paths can't be renamed). This mirrors the
  // runtime's files folder (settings, saves, mods, cheats) between the sandbox and the folder
  // the player chose, so the real data always ends up in the picked config folder (like xth).
  private refreshSaves(): void {
    const slot: string = this.ctx.filesDir + '/Saves/save_0';
    this.saveSlot = slot;
    try {
      const sys = fs.statSync(slot + '/system');
      const bak = fs.statSync(slot + '/system_backup');
      this.saveInfo = 'system: ' + sys.size + ' 字节；system_backup: ' + bak.size + ' 字节';
    } catch (e) {
      this.saveInfo = '尚未发现存档（进入游戏存档后会出现）';
    }
  }

  private async importSave(): Promise<void> {
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(this.ctx).select(options);
      if (uris.length === 0) { this.status = '已取消'; return; }
      // Picker-file URIs are only valid through the file service: open the URI directly
      // (a mapped path would fail with ENOENT, unlike the persisted folder grant).
      const srcUri: string = uris[0];
      const slot: string = this.ctx.filesDir + '/Saves/save_0';
      if (!fs.accessSync(slot)) fs.mkdirSync(slot);
      const dst: string = slot + '/system.import';
      const sfd = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
      const dfd = fs.openSync(dst, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try { fs.copyFileSync(sfd.fd, dfd.fd); } finally { fs.closeSync(sfd); fs.closeSync(dfd); }
      // Keep the live save as a timestamped backup; the runtime applies system.import on next start.
      const stamp: string = Date.now().toString();
      const backup: string = this.ctx.filesDir + '/MHGURecomp/save_backups/' + stamp;
      try {
        if (!fs.accessSync(backup)) fs.mkdirSync(backup);
        if (fs.accessSync(slot + '/system')) fs.copyFileSync(slot + '/system', backup + '/system');
        if (fs.accessSync(slot + '/system_backup')) fs.copyFileSync(slot + '/system_backup', backup + '/system_backup');
      } catch (e2) { /* backup best-effort */ }
      this.status = '存档已导入，下次启动游戏生效（旧存档已备份）';
      this.uiLog('save imported from ' + srcUri);
      this.refreshSaves();
    } catch (e) { this.status = '存档导入失败: ' + this.err(e); this.uiLog('save import failed: ' + this.err(e)); }
  }

  private async backupSave(): Promise<void> {
    const dst: string = this.configDir;
    if (!dst || dst === this.ctx.filesDir) { this.status = '请先选择配置文件夹'; return; }
    await this.syncConfig(false);
    this.status = '存档与设置已备份到 ' + dst;
  }

  private async setWebdav(): Promise<void> {
    // Credentials are kept in preferences, never logged.
    try {
      const pref = await preferences.getPreferences(this.ctx, 'mhgu_settings');
      await pref.put('webdav_user', this.webdavUser);
      await pref.put('webdav_pass', this.cloudPass);
      await pref.flush();
      this.cloudInfo = this.webdavUser ? '账号已保存' : '请先填入邮箱与应用密码';
    } catch (e) { this.status = '保存云账号失败: ' + this.err(e); }
  }

  private cloudAction(action: number): void {
    if (!this.webdavUser || !this.cloudPass) {
      this.cloudInfo = '请先填入坚果云邮箱与应用密码';
      return;
    }
    const savePath: string = this.ctx.filesDir + '/Saves/save_0/system';
    try {
      if (action === 0) {
        const rc: number = this.mhgu.cloud(0, this.webdavUser, this.cloudPass) as number;
        this.cloudInfo = rc === 0 ? '✓ 连接成功' : '连接失败（code ' + rc.toString() + '）';
      } else if (action === 1) {
        if (!fs.accessSync(savePath)) { this.cloudInfo = '没有可上传的存档（先进入游戏存档）'; return; }
        const rc: number = this.mhgu.cloud(1, this.webdavUser, this.cloudPass, savePath) as number;
        this.cloudInfo = rc === 0 ? '✓ 存档已上传到 /MH存档/MHGU' : '上传失败（code ' + rc.toString() + '）';
      } else if (action === 2) {
        const rc: number = this.mhgu.cloud(2, this.webdavUser, this.cloudPass, savePath) as number;
        this.cloudInfo = rc === 0 ? '✓ 存档已下载' : '下载失败（code ' + rc.toString() + '）';
      } else if (action === 3) {
        const res: number | string = this.mhgu.cloud(3, this.webdavUser, this.cloudPass);
        this.cloudInfo = typeof res === 'string' ? (res.length > 0 ? res : '(云端无存档)') : '列表失败（code ' + res.toString() + '）';
      }
      this.uiLog('cloud action ' + action.toString() + ' -> ' + JSON.stringify(this.cloudInfo));
    } catch (e) { this.cloudInfo = '云操作异常: ' + this.err(e); }
  }

  // Delegates the whole mirror sync to a TaskPool worker (ets/common/ConfigSync.ets): copying or
  // comparing hundreds of MB of mods on the main thread tripped the 6 s watchdog and the system
  // killed the app (THREAD_BLOCK_6S) right after pressing 导入配置.
  // One sync attempt. Re-activates BOTH grant modes first: after an app restart the persisted grant
  // exists but the session grant is gone, and the file service also needs a beat before it serves the
  // whole tree (first walks sometimes saw only a handful of entries — the "复制中 8944/4" case).
  private async syncConfigRaw(toSandbox: boolean): Promise<string> {
    const picked: string = this.configDir;
    if (!picked || picked === this.ctx.filesDir) return toSandbox ? 'no config folder' : 'ok new=0 skip=0';
    try {
      if (this.configUri) {
        // One policy per URI with combined mode flags — the same URI split into two entries makes
        // activatePermission fail with EPERM (Huawei docs: combine via READ_MODE | WRITE_MODE).
        const cps: fileShare.PolicyInfo[] = [
          { uri: this.configUri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE },
        ];
        try { await fileShare.activatePermission(cps); }
        catch (eA) { this.uiLog('config activate failed: ' + this.err(eA)); }
      }
      // Main thread, chunked: a TaskPool worker STALLS on the config folder's virtual path (measured:
      // the job parked in "count" until the ceiling), while the main thread has the live grant and works.
      // Yielding every ~400 ms keeps the 6 s watchdog happy.
      const cfg: SyncCfg = {
        configDir: picked,
        configUri: this.configUri,
        filesDir: this.ctx.filesDir,
      };
      const prog: string = this.ctx.filesDir + '/sync_progress.txt';
      const r: string = toSandbox ? await syncInMain(cfg, prog) : await syncOutMain(cfg, prog);
      this.uiLog('syncConfig ' + (toSandbox ? 'IN' : 'OUT') + ' -> ' + r);
      return r;
    } catch (e) {
      this.uiLog('syncConfig ' + (toSandbox ? 'IN' : 'OUT') + ' failed: ' + this.err(e));
      return 'failed: ' + this.err(e);
    }
  }

  private async syncConfig(toSandbox: boolean): Promise<boolean> {
    const picked: string = this.configDir;
    if (!picked || picked === this.ctx.filesDir) return !toSandbox;  // no config folder picked: only OUT is a no-op
    const r1: string = await this.syncConfigRaw(toSandbox);
    return r1.startsWith('ok');
  }

  // Just enter the game with whatever the sandbox holds. The config folder is pulled in only via
  // the explicit 导入配置 button (importConfig), so a dead grant can never block or surprise a launch.
  private startGame(): void {
    if (!this.dirValid) { this.status = '还没有可用的游戏文件：请选择游戏文件夹导入一次'; return; }
    this.inGame = true;
    setTimeout(() => { this.start(); }, 300);
  }

  /* Copy the two log files into the config folder so the player can share them (the mirror sync skips
     logs on purpose — they are sandbox-only). Writes go through the folder URI: the plain path form is
     EPERM for files under a picker-granted folder, which is exactly why the logs never landed there. */
  private saveLogsToConfig(): void {
    if (!this.configUri || this.configDir === this.ctx.filesDir) return;
    const pairs: string[][] = [['ui.log', 'ui-log.txt'], ['mhgu.log', 'mhgu-log.txt'], ['stub_start.log', 'stub-log.txt'], ['stub_dlopen.log', 'stub-dlopen-log.txt'], ['probe_err.log', 'probe-err-log.txt'], ['last-start.txt', 'last-start.txt']];
    for (let i = 0; i < pairs.length; i++) {
      const src: string = this.filesDir + '/' + pairs[i][0];
      // path first, then uri: with a live grant the path form works (measured); the uri form covers the
      // virtual areas that only answer to it.
      const w = sCopyOut(src, this.configDir + '/' + pairs[i][1], this.configUri + '/' + pairs[i][1]);
      if (w < 0 && pairs[i][0] === 'ui.log') this.uiLog('ui.log -> config failed (no grant?)');
    }
  }

  // 导入配置: activate the config folder's grant, then mirror it into the sandbox (copy changed files,
  // delete entries removed from the folder). The game data folders (game/, date/) and logs are skipped.
  // @State is required: the progress bar's visibility is bound to this flag, and ArkTS only
  // re-renders on @State changes (a plain private field never shows the bar).
  // Direct-read is the only mode now: the picked folders are handed straight to the native runtime
  // (no mirroring into the sandbox). 0 = pick config folder, 1 = pick game folder, 2 = ready.
  @State setupStep: number = 0;
  private directMode: boolean = true;
  private setDirectMode(on: boolean): void {
    this.directMode = on;
    try { this.mhgu.setEnv('MHGU_DIRECT', on ? '1' : '0'); } catch (e) { /* not loaded yet */ }
    preferences.getPreferences(this.ctx, 'mhgu_settings').then((pref) => {
      pref.put('mhgu_direct', on);
      pref.flush();
    }).catch(() => { /* ignore */ });
    this.uiLog('direct mode=' + on.toString());
    this.status = on ? '直读模式已开启：游戏与配置都直接读写所选文件夹' : '直读模式已关闭：走沙箱镜像';
  }

  @State importingConfig: boolean = false;
  /* Persisted grants survive a process restart but NOT a reinstall (the system drops them by design).
     checkPersistentPermission reports the truth; a dead grant can only be renewed through the picker, so
     raise it here and continue the import instead of running an empty sync. */
  private async ensureGrant(): Promise<boolean> {
    if (!this.configUri) return false;
    const pol: fileShare.PolicyInfo[] = [
      { uri: this.configUri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE },
    ];
    let alive = false;
    try {
      const st = await fileShare.checkPersistentPermission(pol) as boolean[];
      alive = st.length > 0 && st[0];
      this.uiLog('grant check=' + JSON.stringify(st));
    } catch (e) { this.uiLog('grant check threw: ' + this.err(e)); }
    if (alive) {
      try {
        await fileShare.activatePermission(pol);
        this.uiLog('grant activate ok');
        return true;
      } catch (e2) { this.uiLog('grant activate threw: ' + this.err(e2)); }
    }
    this.status = '授权已失效，请重新选择配置文件夹（选同一个目录即可）';
    await this.pickConfigDir();
    if (!this.configUri) return false;
    // the picker may have returned a different URI string: re-check against the current one
    const pol2: fileShare.PolicyInfo[] = [
      { uri: this.configUri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE },
    ];
    try {
      const st2 = await fileShare.checkPersistentPermission(pol2) as boolean[];
      return st2.length > 0 && st2[0];
    } catch (e3) { return false; }
  }

  private async importConfig(): Promise<void> {
    if (this.importingConfig) return;
    if (!this.configDir || !this.configUri || this.configDir === this.ctx.filesDir) {
      this.status = '请先选择配置文件夹';
      return;
    }
    this.importingConfig = true;
    this.syncPct = 0;
    this.syncLabel = '准备中…';
    this.status = '正在导入配置…';
    // A reinstall wipes the persisted grant (the system does that by design). Ask the picker to renew it
    // instead of failing with an empty sync: one tap and the import continues.
    const granted: boolean = await this.ensureGrant();
    if (!granted) {
      if (this.syncTimer >= 0) { clearInterval(this.syncTimer); this.syncTimer = -1; }
      this.importingConfig = false;
      this.status = '⚠ 授权未续期，导入已取消（请重新选择配置文件夹）';
      return;
    }
    // Worker writes files/sync_progress.txt ("copy <pct> <new>/<skip>"); poll it to draw the bar.
    const prog: string = this.filesDir + '/sync_progress.txt';
    this.syncTimer = setInterval(() => {
      try {
        if (!fs.accessSync(prog)) return;
        const f = fs.openSync(prog, fs.OpenMode.READ_ONLY);
        const buf = new ArrayBuffer(256);
        const n: number = fs.readSync(f.fd, buf, { offset: 0, length: 256 });
        fs.closeSync(f.fd);
        const vb = new Uint8Array(buf, 0, Math.max(0, n));
        let s = '';
        for (let i = 0; i < vb.length; i++) s += String.fromCharCode(vb[i]);
        if (s.startsWith('copy ')) {
          const parts: string[] = s.trim().split(' ');
          this.syncPct = parseInt(parts[1]);
          this.syncLabel = '复制中 ' + (parts[2] || '');
        } else if (s.startsWith('count')) {
          this.syncPct = 0;
          this.syncLabel = '统计文件数…';
        } else if (s.startsWith('done')) {
          this.syncPct = 100;
          this.syncLabel = '收尾中…';
        }
      } catch (eP) { /* file not written yet */ }
    }, 500);
    try {
      const cp: fileShare.PolicyInfo[] = [{ uri: this.configUri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE }];
      await fileShare.activatePermission(cp);
    } catch (eA) { this.uiLog('config activate failed: ' + this.err(eA)); }
    const ok = await this.syncConfig(true);
    if (this.syncTimer >= 0) { clearInterval(this.syncTimer); this.syncTimer = -1; }
    try { fs.unlinkSync(prog); } catch (eU) { /* already gone */ }
    this.importingConfig = false;
    this.configNeedsPick = !ok;
    if (ok) {
      this.status = '✓ 配置已导入沙箱（新增/更新/删除均已同步）';
      this.uiLog('config import ok');
    } else {
      this.status = '⚠ 配置导入失败：授权已失效，请重新选择配置文件夹';
      this.uiLog('config import failed');
    }
    this.saveLogsToConfig();
  }

  /* How much the runtime has written to files/mhgu.log. Used by the watchdog: a loader failure
     prints nothing, so "no new bytes after 10 s" is a reliable "it never got off the ground". */
  private logLen(): number {
    try {
      if (!this.mhgu) return -1;
      const t: string = this.mhgu.getLog(this.filesDir);
      if (t.indexOf('(no log file)') >= 0) return 0;
      return t.length;
    } catch (e) { return -1; }
  }

  /* A black screen used to leave the player with no way to export anything: the XComponent covers
     the launcher and the log copy only ran every 30 s while inGame. This saves the logs at 2/6/15 s
     and pulls the UI back to the launcher if the runtime never wrote a single byte. */
  private armStartWatchdog(before: number): void {
    const marks: number[] = [2000, 6000, 15000];
    for (let i = 0; i < marks.length; i++) {
      setTimeout(() => { this.saveLogsToConfig(); }, marks[i]);
    }
    setTimeout(() => {
      const now: number = this.logLen();
      this.uiLog('watchdog: log ' + before.toString() + ' -> ' + now.toString());
      if (this.inGame && now <= before) {
        this.saveLogsToConfig();
        this.inGame = false;
        this.page = 'home';
        this.status = '启动后 10 秒运行库没有任何输出（装载失败），已退回首页：点「诊断」看 probe_err.log / stub_dlopen.log 的原文';
      }
    }, 10000);
  }

  private exitGame(): void {
    this.padReleaseAll();
    // Push everything the game wrote (settings, saves, mods, cheats) back to the picked config folder.
    this.syncConfig(false).then(() => {
      this.saveLogsToConfig();
      this.inGame = false;
    });
  }
}
