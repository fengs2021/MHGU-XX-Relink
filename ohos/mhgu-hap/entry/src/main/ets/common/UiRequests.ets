// Android 的 ImportActivity 对应物：native 设置面板的导入/导出/文件夹选择请求（ui_request_import 1..9）经
// mhgu.takeUiRequest() 传成 "what|from|to|running"，这里用 picker + fileIo 完成，把结果写回 native 的
// mhgu_finish_ui_request(what, result)。
//
// what（见 runtime/app_actions.h）：
//   1 导入游戏文件（exefs/romfs 拷进 app data）  2 导入存档  3 导出存档  4 选存档文件夹
//   5 从 zip 导入 mod  6 从文件夹导入 mod  7 选游戏文件夹  8 选配置文件夹  9 用回 app 自带文件夹
// result： 1 完成  2 取消  3 失败
// 由于这版 OHOS 上 native 写不了玩家选的 Download 目录（READ_WRITE_DOWNLOAD_DIRECTORY 不可授予），
// 游戏文件走「直读」（MHGU_GAME_DIR 指过去，只读），这里只实现真正需要的：存档导入导出 + mod + 文件夹选择。
import { common } from '@kit.AbilityKit';
import { picker, fileIo as fs, fileUri, fileShare } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

export interface RequestResult {
  result: number;
  status: string;
}

export interface UiRequest {
  what: number;
  from: string;
  to: string;
  running: boolean;
}

export function parseUiRequest(raw: string): UiRequest | null {
  if (raw.length === 0) return null;
  const parts: string[] = raw.split('|');
  if (parts.length < 4) return null;
  return {
    what: Number.parseInt(parts[0]),
    from: parts[1],
    to: parts[2],
    running: parts[3] === '1',
  };
}

function copyDir(src: string, dst: string): number {
  let files: number = 0;
  fs.mkdirSync(dst, true);
  const entries: string[] = fs.listFileSync(src);
  for (const name of entries) {
    const s: string = src + '/' + name;
    const d: string = dst + '/' + name;
    const st: fs.Stat = fs.statSync(s);
    if (st.isDirectory()) {
      files += copyDir(s, d);
    } else {
      const si: fs.File = fs.openSync(s, fs.OpenMode.READ_ONLY);
      const di: fs.File = fs.openSync(d, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        const buf: ArrayBuffer = new ArrayBuffer(1 << 20);
        for (;;) {
          const n: number = fs.readSync(si.fd, buf);
          if (n <= 0) break;
          fs.writeSync(di.fd, buf, { length: n });
        }
        files++;
      } finally {
        fs.closeSync(si.fd);
        fs.closeSync(di.fd);
      }
    }
  }
  return files;
}

async function pickFolder(ctx: common.UIAbilityContext): Promise<string> {
  const options = new picker.DocumentSelectOptions();
  options.selectMode = picker.DocumentSelectMode.FOLDER;
  const uris: string[] = await new picker.DocumentViewPicker(ctx).select(options);
  if (uris.length === 0) return '';
  const pol: fileShare.PolicyInfo[] = [{
    uri: uris[0],
    operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE,
  }];
  try {
    await fileShare.persistPermission(pol);
    await fileShare.activatePermission(pol);
  } catch (e) {
    try { await fileShare.activatePermission(pol); } catch (e2) { /* best effort */ }
  }
  try { return new fileUri.FileUri(uris[0]).path; } catch (e) { return ''; }
}

// 处理一条请求，返回 '1' 完成 / '2' 取消 / '3' 失败，并给出给玩家看的状态文案。
export async function executeUiRequest(
  req: UiRequest, ctx: common.UIAbilityContext, home: string
): Promise<RequestResult> {
  try {
    switch (req.what) {
      case 1: {  // 导入游戏文件：从选中的文件夹拷 <files>/data（Android 同款）
        const from: string = await pickFolder(ctx);
        if (!from) return { result: 2, status: '已取消导入游戏文件' };
        if (!fs.accessSync(from + '/exefs/main')) return { result: 3, status: '所选文件夹缺 exefs/main' };
        const n: number = copyDir(from, home + '/data');
        return { result: 1, status: '游戏文件已导入（' + n + ' 个文件），请重启游戏' };
      }
      case 2: {  // 导入存档：选 zip 里的 system / 或直接选 save_0 文件夹
        const options = new picker.DocumentSelectOptions();
        const uris: string[] = await new picker.DocumentViewPicker(ctx).select(options);
        if (uris.length === 0) return { result: 2, status: '已取消导入存档' };
        const pol: fileShare.PolicyInfo[] = [{ uri: uris[0], operationMode: fileShare.OperationMode.READ_MODE }];
        try { await fileShare.activatePermission(pol); } catch (e) { /* best effort */ }
        const path: string = new fileUri.FileUri(uris[0]).path;
        const dst: string = home + '/saves/save_0/system';
        const si: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
        const di: fs.File = fs.openSync(dst, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        try {
          const buf: ArrayBuffer = new ArrayBuffer(1 << 20);
          for (;;) {
            const n: number = fs.readSync(si.fd, buf);
            if (n <= 0) break;
            fs.writeSync(di.fd, buf, { length: n });
          }
        } finally {
          fs.closeSync(si.fd);
          fs.closeSync(di.fd);
        }
        return { result: 1, status: '存档已导入，请回标题界面 Continue' };
      }
      case 3: {  // 导出存档：<files>/export/system（玩家可用文件管理器取走）
        const src: string = home + '/saves/save_0/system';
        if (!fs.accessSync(src)) return { result: 3, status: '没有可导出的存档' };
        const dir: string = home + '/export';
        fs.mkdirSync(dir, true);
        const n: number = copyDir(home + '/saves/save_0', dir);
        return { result: 1, status: '存档已导出到 ' + dir + '（' + n + ' 个文件）' };
      }
      case 4: {  // 选存档文件夹：这版 native 写不了外部目录，提示走云面板
        return { result: 3, status: '此系统不支持把存档直接写到外部文件夹，请用「设置 / 云存档」备份' };
      }
      case 5: case 6: {  // 导入 mod：选文件夹/zips 拷进 <home>/mods
        const from: string = await pickFolder(ctx);
        if (!from) return { result: 2, status: '已取消导入 mod' };
        const n: number = copyDir(from, home + '/mods');
        return { result: 1, status: 'mod 已导入（' + n + ' 个文件），请重启游戏' };
      }
      case 7: {  // 选游戏文件夹：启动器已经做过，提示重新选择
        return { result: 3, status: '请在启动器点「重新选择游戏文件夹」' };
      }
      case 8: {  // 选配置文件夹：同 4
        return { result: 3, status: '配置目录固定为应用沙箱，请用启动器的「选择配置文件夹」' };
      }
      case 9: {
        return { result: 1, status: '已使用应用自带目录' };
      }
      case 13: {
        return { result: 3, status: '此系统不支持外部驱动目录' };
      }
      default:
        return { result: 3, status: '不支持的操作 ' + req.what };
    }
  } catch (e) {
    return { result: 3, status: '操作失败: ' + JSON.stringify(e) };
  }
}
