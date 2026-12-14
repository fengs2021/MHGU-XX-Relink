import { UIAbility, AbilityConstant, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x4D4755, 'MHGUShell', 'EntryAbility onCreate');
  }
  onWindowStageCreate(windowStage: window.WindowStage): void {
    // loading 页 = startWindow（module.json5 的 startWindowIcon / startWindowBackground），
    // 原生核心起来之前屏幕上就是它，这里不另做 ArkTS loading 页面。
    windowStage.loadContent('pages/Index', (err) => {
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
