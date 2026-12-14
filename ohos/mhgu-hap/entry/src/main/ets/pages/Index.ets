import { hilog } from '@kit.PerformanceAnalysisKit';
import mhgu from 'libmhgu.so';

const DOMAIN: number = 0x4D4755;
const TAG: string = 'MHGUShell';

@Entry
@Component
struct Index {
  // XComponent 的 native 节点 id：同一个字符串交给 libmhgu.so / libmhgucore.so 去取 OH_NativeXComponent。
  // API 21+ 的 SDK 只保留 XComponent(options) 这一种签名（旧的 XComponent(id, type, params) 已被删掉），
  // 'node' 类型用 XComponentType.NODE 表达，语义与 type: "node" 一致。
  private xcomponentId: string = 'mhguSurface';

  aboutToDisappear(): void {
    try { mhgu.stop(); } catch (e) { hilog.warn(DOMAIN, TAG, 'mhgu.stop failed: %{public}s', JSON.stringify(e)); }
  }

  build() {
    // @Entry 的 build 必须有容器做根节点，Stack 只是给 XComponent 当壳，不带任何 UI。
    Stack() {
      XComponent({ id: this.xcomponentId, type: XComponentType.NODE })
        .width('100%')
        .height('100%')
        .onLoad(() => {
          // 壳只做一件事：把组件 id 交给原生核心，画面由 libmhgucore.so 自己往这个 native 节点上渲染。
          try {
            const rc: number = mhgu.start(this.xcomponentId);
            hilog.info(DOMAIN, TAG, 'mhgu.start(%{public}s) rc=%{public}d', this.xcomponentId, rc);
          } catch (e) {
            hilog.error(DOMAIN, TAG, 'mhgu.start failed: %{public}s', JSON.stringify(e));
          }
        })
    }
    .width('100%')
    .height('100%')
  }
}
