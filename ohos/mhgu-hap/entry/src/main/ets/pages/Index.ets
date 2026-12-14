import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import mhgu from 'libmhgu.so';
import { fileIo as fs } from '@kit.CoreFileKit';

function probe(ctx: Object, line: string): void {
  try {
    const path = (ctx as common.UIAbilityContext).filesDir + '/ark_probe.log';
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
    fs.writeSync(f.fd, line + '\n');
    fs.closeSync(f);
  } catch (e) { /* no-op */ }
}

const DOMAIN: number = 0x4D4755;
const TAG: string = 'MHGUShell';

@Entry
@Component
struct Index {
  // SURFACE 才有 surfaceId（getXComponentSurfaceId works only on SURFACE/TEXTURE）。NODE 是给自绘画布用的，
  // 核心侧要用 OH_NativeWindow_CreateNativeWindowFromSurfaceId，所以必须是 SURFACE。
  private xc: XComponentController = new XComponentController();
  private filesDir: string = '';

  aboutToAppear(): void {
    probe(getContext(this), 'Index.aboutToAppear');
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      this.filesDir = ctx.filesDir;
      mhgu.setHome(this.filesDir);
      // 调试：把设备上的 exefs 指给 runtime 先验证 gamelib 装载（正式版本改为 picker 选择）
      mhgu.setEnv('MHGU_GAME_DIR', '/data/local/tmp/mhgu');
      mhgu.setEnv('MHGU_ROMFS_ANY', '1');
      hilog.info(DOMAIN, TAG, 'filesDir=%{public}s', this.filesDir);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'aboutToAppear: %{public}s', JSON.stringify(e));
    }
  }

  aboutToDisappear(): void {
    try { mhgu.stop(); } catch (e) { hilog.warn(DOMAIN, TAG, 'mhgu.stop failed: %{public}s', JSON.stringify(e)); }
  }

  private onSurface(why: string): void {
    probe(getContext(this), 'Index.onSurface ' + why);
    try {
      const sid = this.xc.getXComponentSurfaceId();
      const rect = this.xc.getXComponentSurfaceRect();
      const rc: number = mhgu.start(sid, rect.surfaceWidth, rect.surfaceHeight);
      hilog.info(DOMAIN, TAG, '%{public}s sid=%{public}s %{public}dx%{public}d rc=%{public}d',
        why, sid, rect.surfaceWidth, rect.surfaceHeight, rc);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'onSurface %{public}s failed: %{public}s', why, JSON.stringify(e));
    }
  }

  build() {
    Stack() {
      XComponent({ id: 'mhguSurface', type: XComponentType.SURFACE, controller: this.xc })
        .width('100%')
        .height('100%')
        .onLoad(() => this.onSurface('load'))
        .onAreaChange(() => this.onSurface('area'))
    }
    .width('100%')
    .height('100%')
  }
}
