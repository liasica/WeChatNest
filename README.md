# WeChatNest · 微信分身

在 macOS 上创建和管理多个微信应用。每个分身有独立的应用标识、账号容器、Dock 图标、菜单栏图标和聊天记录目录。

[下载最新版本](https://github.com/liasica/WeChatNest/releases/latest) · [查看构建记录](https://github.com/liasica/WeChatNest/actions/workflows/release.yml) · [反馈问题](https://github.com/liasica/WeChatNest/issues)

![微信分身管理窗口](docs/manager.png)

## 安装

需要 macOS 14 或以上版本、Apple Silicon 或 Intel 处理器，以及「应用程序」文件夹的写入权限。已在 Apple Silicon 上验证分身从微信 4.2.1（270692）同步到 4.2.2（270857）。

1. 将官方微信安装到 `/Applications/WeChat.app`，先确认主微信可以正常使用。
2. 从 [Releases](https://github.com/liasica/WeChatNest/releases/latest) 下载 ZIP 和同名的 `.sha256` 文件。在下载目录执行 `shasum -a 256 -c WeChatNest_1.0.8.zip.sha256`，文件名以实际下载的校验文件为准。
3. 解压后把「微信分身」拖到「应用程序」文件夹，再打开它。发布包采用本地签名，未经 Apple 公证。若系统阻止打开，可按下文从源码构建。

## 更新管理器

「微信分身」启动时自动检查 GitHub Releases 上的最新正式版，持续在前台运行时每 6 小时检查一次。也可以在菜单栏选择「微信分身」→「检查微信分身更新…」。

选择「微信分身」→「更新日志」可从 GitHub 加载当前及历史正式版的中文更新内容。日志按版本从新到旧排列，点击发布日期旁的箭头可打开对应的发布页。

发现新版时，弹窗显示当前版本、新版本和中文更新日志。可滚动阅读更新内容，或点击「查看发布页」打开对应版本的 GitHub Release。

选择「立即更新」才会下载。管理器校验安装包的大小、SHA-256、应用标识、版本和代码签名后，自动替换自身并重新打开。选择「稍后」会在 24 小时内暂停同一版本的自动提醒，期间仍可手动检查。

## 新建分身

点击「我的分身」右侧的加号或按 `⌘N`。用加减按钮设置新增数量，依次填写每个分身的中文名和英文名。比如中文名「工作微信」、英文名 `WorkChat` 对应以下配置。

| 项目 | 示例 |
| --- | --- |
| 应用路径 | `/Applications/WorkChat.app` |
| 包名 | `com.tencent.WorkChat` |
| 默认聊天记录 | `~/Library/Containers/com.tencent.WorkChat/Data/Documents/xwechat_files` |
| 选择父目录 `/Volumes/Data/Chats` 后 | `/Volumes/Data/Chats/WorkChat/xwechat_files` |

英文名以英文字母开头，可包含英文字母、数字和连字符，创建后固定。中文名可在分身详情顶部编辑。批量新建时按顺序轮换图标，每个分身使用单独的文件夹。

![批量填写分身名称并选择聊天记录位置](docs/create.png)

- **启动**。点击「打开分身」并扫码登录。也可以在「更多操作」中选择「在访达中显示」，将分身应用拖到 Dock，之后可直接启动。
- **图标**。Dock 和通知共用分身的应用图标，菜单栏图标可单独设置。可选青柠、海盐、蜜桃、星芒、橘猫或松石，也可导入 PNG、JPEG、SVG、ICNS、TIFF。菜单栏使用单色模板，建议使用透明背景、轮廓清晰的图片。
- **存储**。在「聊天记录位置」中选择父文件夹或恢复默认，点击「保存设置」，核对原路径和目标路径后确认。迁移只处理该分身的 `xwechat_files`，应用配置 `app_data` 留在沙盒内。已有目标目录不会被覆盖。
- **移除**。「移除分身」将对应的应用移到废纸篓，保留账号容器和聊天记录。通过本应用移除的分身可以用相同英文名和原存储位置重新创建。

使用外置盘时，请在启动分身前连接磁盘，保持卷名和路径不变。先退出分身再弹出磁盘。通过 Dock 直接启动会跳过管理器的目录检查。迁移期间不要断开磁盘或强制退出。系统询问文件夹访问权限时，请核对所选路径。

## 自动同步分身版本

在左下角开启「自动同步版本」。如系统要求批准，在「系统设置」的登录项与后台活动中允许「微信分身」。关闭管理窗口后，macOS 仍会在登录、主微信应用或版本文件变化时以及每隔 5 分钟调用应用内的检查程序。点击「检查分身更新」可立即检查，点击上次检查时间可查看结果。

分身停用内置自动更新，版本跟随本机的主微信。主微信的版本号或构建号更高时，管理器会重建已退出的分身。同版本分身如果仍启用内置更新，也会在检查时重建。运行中的分身留到退出后的下次检查。重建保留名称、图标、包名和存储位置。可在「更多操作」中手动重新创建同版本的分身。

同步任务由 [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice) 注册。命令行也可调用同一个可执行文件。

```bash
app='/Applications/微信分身.app/Contents/MacOS/微信分身'
"$app" --status
"$app" --check
"$app" --enable
"$app" --disable
"$app" --validate
```

`--validate` 校验内置图标并在临时目录验证已有分身能否重建，保留当前安装。

## 实现与限制

应用使用 Swift、SwiftUI 和 AppKit。创建和重建时在同卷临时目录复制主微信，验证官方签名后设置独立的应用标识和沙盒权限，按资源表定位菜单栏图片，使用本地签名并校验后再替换目标应用。自定义聊天记录位置通过容器内的符号链接和仅指向该目录的[文件访问授权](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/AppSandboxTemporaryExceptionEntitlements.html)实现。

这是独立的非官方工具。发行包不含微信客户端。分身使用本机重签的客户端，登录、更新、系统授权和菜单栏图标兼容性可能随微信或 macOS 版本变化。无法识别资源布局时，本次安装会停止。请自行评估账号使用和数据迁移风险。

## 构建和发布

安装 Xcode 或含 Swift 编译器的命令行工具，在仓库根目录运行以下命令。

```bash
scripts/build.sh
```

通用应用位于 `.build/微信分身.app`。预生成图标已随源码提供。修改管理应用图标 `Artwork/main.png` 或分身图标的 SVG 后，安装 `librsvg` 和 `imagemagick`，运行 `scripts/icons.sh` 再构建。

将 `Resources/Info.plist` 中的 `CFBundleShortVersionString` 更新为新版本号并推送到 `master` 后，[GitHub Actions](.github/workflows/release.yml) 自动创建对应的版本标签并发布。也可以直接推送 `v主版本.次版本.修订号` 格式的标签。已发布的版本会跳过构建。

工作流在 macOS 上编译两种架构，验证签名和内置图标后发布 ZIP 与 SHA-256 校验文件。Release 标题只使用版本标签，如 `v1.0.8`。对应的附件为 `WeChatNest_1.0.8.zip` 和 `WeChatNest_1.0.8.zip.sha256`。

[发布脚本](scripts/release-notes.py) 从上一正式版以来的中文提交标题自动生成更新日志。`feat`、`fix`、`perf` 分别归入「新功能」「问题修复」「性能优化」，其他有效标题归入「其他改进」。合并提交、重复标题及 `build`、`chore`、`ci`、`docs`、`style`、`test` 类型的提交不列入摘要。发布页附有完整变更链接。

## 许可

源代码采用 [MIT 许可证](LICENSE)。微信、WeChat 及相关商标归各自权利人所有。「青柠」的 Dock 图形来自项目提供的 SVG，原图及其导出资源的权利归原作者所有，代码许可证不授予第三方图形或商标的使用权。
