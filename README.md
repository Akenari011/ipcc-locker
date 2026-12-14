# ipcc-locker · IPCC Locker

基于 [hotd0g](https://github.com/lostfnm/hotd0g) 沙盒逃逸的 **Carrier Bundles 文件管理器 + IPCC 锁定工具**。
目标设备：iPhone 14 Pro（iOS 27.0.1）；hotd0g 支持 iOS 15.0 – 27.3 (RC)。无需越狱，以普通 sideload 应用运行（进程身份仍是 `mobile` 501）。

只操作一个目录：`/private/var/mobile/Library/Carrier Bundles`（`/var/mobile/...` 同一位置）。不提供其他目录，也没有回收站。

## 功能

- 浏览 / 进入目录；新建文件、新建文件夹、重命名、复制、粘贴、复制副本、递归删除
- 长按菜单：详情 / 权限 / 锁定、复制、粘贴到此处、重命名、复制副本、分享、删除
- 分享：先把项目复制到 App 自己的 tmp，再调系统分享面板（AirDrop / 存储到文件等）
- 查看 / 编辑文本文件；二进制或大文件十六进制查看（前 32 KB）
- **plist 结构化编辑**：XML 与 binary plist 自动识别、保留原格式保存
  - string / integer / real / bool / date / data 编辑
  - 字典增删改键、数组增删元素、类型互转
- **详情与权限**：大小、Unix 权限（`rwx` + 八进制）、所有者/用户组（名称 + uid/gid）、flags、inode/nlink、mtime；chmod 预设与自定义八进制
- **锁定**：
  - 根目录一键「锁定 IPCC」：递归 **目录 0555 / 文件 0444**（Carrier Helper 的 555 思路）
  - 「解锁」：递归 目录 0755 / 文件 0644，并清除 uchg
  - `chflags uchg` 不可变锁（递归可选），比 0555 更强
  - 单项可设 0555 / 0444 / 0000 等任意八进制，或单文件 uchg

## 能锁到什么程度

hotd0g 给的是**沙盒逃逸 + 指定路径的 sandbox extension**，不是内核提权：整个 App 仍是 `mobile(501)`。所以：

| 操作 | 是否可行 | 说明 |
|---|---|---|
| `chmod 0555 / 0444 / 0000 …` | ✅ mobile 拥有的项目 | 属主仍是 mobile，可随时 chmod 回来 —— **软锁**。目录 0555 禁止在该目录内新建/删除/改名；文件 0444 禁止写入/截断。CommCenter 同样是 mobile，默认写不动 0555 目录 / 0444 文件（除非它主动 chmod 解锁）。 |
| `chflags uchg`（用户不可变） | ✅ mobile 拥有的项目 | 不可写、不可改名、不可删除；要解除需 `chflags nouchg`。同样是属主可清，但不会像 0555 那样被一次 chmod 顺手解开，**更强**。 |
| `chown` | ❌ | 需要 root。 |
| `chflags schg`（系统不可变） | ❌ | 需要 root。 |
| 非 mobile 属主的文件 chmod/chflags | ❌ EPERM | 详情页会显示属主并提示。 |

结论：**0555 可以做，且就是 Carrier Helper 那种锁定方式**；同时提供 0444 文件锁和 uchg 不可变锁作为更强选项。解锁永远可用（属主是 mobile）。

## 构建（GitHub Actions）

仓库内置 `.github/workflows/build.yml`：push / 手动 `workflow_dispatch` 触发，在 `macos-26-intel`（Xcode 26.6）上无签名编译，ad-hoc 签名后打包 `IPCCLocker.ipa`，作为 artifact **IPCCLocker-ipa** 上传。

```bash
gh workflow run build.yml
gh run watch
gh run download -n IPCCLocker-ipa
```

本地 Xcode：打开 `IPCCLocker.xcodeproj`，改 Bundle ID / Team 后直接真机运行即可。
IPA 需用你自己的证书签名安装（Sideloadly / AltStore / ESign / 免费 Apple ID 7 天证书均可）。

## 使用

1. 打开 App，等待「重新授权」完成（首次扫描 inode + LocalStorage `fid=` 解析，约 10–30 秒；日志可查）。
2. 进入 Carrier Bundles，长按项目使用菜单；点击 `.plist` 直接进入结构化编辑器。
3. 根目录点「锁定 IPCC」→ 递归 0555/0444；要彻底挡住系统改写，可再在工具菜单（右上角 `…`）或详情页添加 **uchg**。
4. 需要改文件前先「解锁」（或详情页解除锁定）。

## 实现概要

- `Hotd0gShim.{h,m}`：上游 hotd0g PoC 原样引入（GPL-3.0）。通过 `siriactionsd` 的 `com.apple.siri.VoiceShortcuts.xpc` XPC 接口 `resolveBookmarkData:completion:`（缺少 `allowFileBookmarksAccess` 检查）伪造 `fp:` identifier，让 `LocalStorage` provider 以 `fid=<inode>` 解析出目标路径并签发 `com.apple.app-sandbox.read-write` extension token。
- `HDManager.{h,m}`：`hd_bootstrap()` 先 `hd_fid_grant(Carrier Bundles)`，失败则回退 grant `/private/var/mobile/Library` 整棵子树；拿到 token 后 `sandbox_extension_consume`，之后全部用普通 POSIX 调用完成（list/stat/mkdir/open/write/rename/unlink/chmod/chflags/readlink），并提供递归 chmod / chflags / 复制 / 删除。
- SwiftUI：`ContentView`（浏览、长按菜单、操作）、`PlistEditor`（plist 树编辑）、`PermissionView`（详情/权限/锁定）、`FileViewers`（文本/Hex/分享）。

## 注意

- hotd0g 是 0-day（按上游 README，iOS 15.0–27.3 RC 受影响，Apple 尚未修复）；系统升级后可能失效。
- 只对 Carrier Bundles 根目录授权和导航；路径由 UI 拼出，符号链接不跟随（递归 chmod/chflags 跳过符号链接）。
- 修复/解锁后建议重启 `CommCenter` 使新的 Carrier Bundle 生效（不在本 App 范围内）。

## License

GPL-3.0（继承自 hotd0g）。
hotd0g © 2026 Simon Münch (lostfnm) — https://github.com/lostfnm/hotd0g
