import { UIAbility, AbilityConstant, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

import { fileIo as fs } from '@kit.CoreFileKit';

function probe(dir: string, line: string): void {
  try {
    const path = dir + '/ark_probe.log';
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
    fs.writeSync(f.fd, line + '\n');
    fs.closeSync(f);
  } catch (e) { /* the file is the probe: a failure here is itself information */ }
}

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x4D4755, 'MHGUShell', 'PROBE EntryAbility onCreate');
    probe(this.context.filesDir, 'onCreate');
  }
  onWindowStageCreate(windowStage: window.WindowStage): void {
    // loading 页 = startWindow（module.json5 的 startWindowIcon / startWindowBackground），
    // 原生核心起来之前屏幕上就是它，这里不另做 ArkTS loading 页面。
    probe(this.context.filesDir, 'onWindowStageCreate');
    windowStage.loadContent('pages/Index', (err) => {
      probe(this.context.filesDir, 'loadContent err=' + err.code);
      if (err.code) hilog.error(0x4D4755, 'MHGUShell', 'loadContent failed: %{public}d', err.code);
      // 沉浸式全屏：画面铺到状态栏/导航栏底下，横屏时底部不留白条。
      try {
        const win: window.Window = windowStage.getMainWindowSync();
        win.setWindowLayoutFullScreen(true);
        win.setWindowSystemBarEnable([]);
        win.setWindowKeepScreenOn(true);
      } catch (e) {
        hilog.warn(0x4D4755, 'MHGUShell', 'fullscreen setup failed: %{public}s', JSON.stringify(e));
      }
    });
  }
}
