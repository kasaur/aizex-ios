# Aizex iOS

Aizex 网页客户端的 iOS 原生版本。它保留原 Android 客户端（`Aizex-0.1.2-debug.apk.1.1`，版本 0.1.2 / 版本代码 3）的入口、站点限制和网页能力，使用 **Swift + UIKit + WKWebView** 重写，界面、权限、下载和弹窗逻辑均针对 iOS 重新实现。

> **重要说明**：本工作区是 Windows 环境，无法运行 Xcode、进行 iOS 签名或真机测试，因此这里交付的是**完整 Xcode 源码工程**，没有附带可直接安装的已签名 IPA。你可以在 macOS 上用 Xcode 构建，或通过仓库里的 GitHub Actions 工作流生成**未签名 IPA**（仍需用 Apple ID 二次签名后安装）。工程文件、Info.plist、Asset Catalog、资源尺寸和 Swift 语法已做静态校验，但尚未在 Xcode 中实际编译或真机运行。

## 功能对照

| 原 Android 客户端 | iOS 实现 |
| --- | --- |
| 入口 `https://aizex.net/`，内嵌域名 `aizex.net`、`leopard-x.memofun.net` | `SitePolicy.swift`，规则保持一致 |
| 顶部返回、当前域名、更多菜单（首页 / 刷新 / 在浏览器中打开 / 清除站点数据 / 关于与版本）、2pt 进度条 | `WebShellViewController.swift` 与 `Theme.swift`，颜色、菜单项和顺序对齐 |
| 内部 HTTPS 页面在 App 内打开；其他 HTTPS 链接交给系统浏览器；非 HTTPS、`blob:`、`data:` 等被拦截 | 相同的 `routeNavigation` 策略；外部 HTTPS 交给 Safari |
| `window.open` / `target="_blank"` 子窗口，最多 4 个页面；子窗口遇到外部链接时打开浏览器并关闭子窗口 | `WKUIDelegate` 创建新页面，页面栈计数和关闭行为一致 |
| 页面加载失败覆盖层（错误提示、重试、在浏览器中打开）；HTTP 状态码 / 网络错误 / 证书错误 / 渲染进程终止恢复 | `WKNavigationDelegate` 中对应实现，行为和主要提示对齐 |
| 系统文件选择器上传文件；MIME 过滤、多选 | 使用 WKWebView 内置系统文件选择器（见下方差异说明） |
| 下载：内页发起、HTTPS GET、最多 5 次重定向、拒绝登录页 HTML、≤ 200 MB、仅向 `aizex.net` 发送 Cookie | `DownloadManager.swift`，规则逐项实现（下载后弹出系统“存储到文件”选择位置） |
| 清除站点数据并回到首页 | 清理 `WKWebsiteDataStore` 全部数据类型，再清空 Cookie 存储 |
| JavaScript `alert` / `confirm` / `prompt` | 自定义 `UIAlertController` 弹窗，按顺序排队显示 |
| 拒绝网页相机、麦克风、定位、设备方向/运动 | 原生拒绝媒体捕获和设备运动权限；通过注入脚本禁用并锁定网页定位 |
| 启动图标（青绿色底 + 白色 A） | 按原图重新生成 iPhone / iPad 全套 AppIcon（不含透明通道） |

界面语言为中文；版本号、构建号与 Android 版对应，关于页文案按 iOS 的实际权限与上传行为做了少量调整；Android 参考包保持原样未修改。

## iOS 与 Android 的差异

这些差异来自 iOS / WebKit 的公开能力限制，已在实现中做了取舍：

- **文件上传**：在 iOS 18.4 之前，WebKit 没有公开接口可以自定义 `<input type="file">` 的选择面板。本工程使用 WKWebView 默认实现：系统会按网页的 `accept` / `capture` 显示“拍照”“照片图库”“浏览文件”等入口，然后由系统把结果回传给网页。因此 `Info.plist` 声明了相机、麦克风和相册用途说明。与 Android 不同，App 没有额外限制可选文件数量（Android 会把结果截断到 64 个），也无法在调用选择器前再次校验页面来源和 `isClearing` 状态；内嵌页面打开的 `about:blank` 子窗口在 Android 版会被拒绝文件选择，而 iOS 默认选择器仍会弹出。由于外部站点不能作为顶层页面加载，这个差异主要影响这种空白子窗口和跨域 iframe。网页里的 `getUserMedia` 相机 / 麦克风接口仍然由原生代理拒绝。
- **定位与设备权限**：iOS 15–26 没有公开的按站点拒绝定位权限的回调（Apple 在 iOS 27 SDK 才新增原生定位权限回调）；本工程在页面脚本执行前注入脚本，替换 `navigator.geolocation` 并尝试将原型访问器锁定为不可配置，使定位请求返回 `PERMISSION_DENIED`，同时阻止页面通过 `delete navigator.geolocation` 取回原生实现。网页相机、麦克风通过 `WKUIDelegate` 原生拒绝，设备方向 / 运动权限同样拒绝。为保持“不使用定位”，`Info.plist` 没有声明定位用途说明；如果未来 WebKit 改变用户脚本注入行为，需要补充原生回调或用途说明。
- **下载流程**：Android 是“先选保存位置，再下载到该位置”；iOS 先下载到 App 临时目录，再弹出系统文件选择器让用户选择“存储到文件”的位置。下载完成后才会弹出保存位置，取消保存时会丢弃临时文件。下载器仍会拒绝 HTML / XHTML 响应（包括 HTML 附件，这一点与 Android 原实现一致）、超过 200 MB 和超过 5 次重定向；`blob:` / `data:` 下载、POST 表单下载以及依赖额外 Token 请求头的下载仍不支持。
- **下载目标域名**：只要来源页面是内嵌域名，主框架响应中的下载类内容——包括经 HTTPS 重定向到外部 CDN 的 PDF、压缩包、Office 文档等——会交给 App 内下载器，下载器不会向外部域名发送 Cookie。直接点击指向外部的链接（包括带 `download` 属性的外部链接）仍按外链策略在系统浏览器中打开。也就是说，“外部地址交给 Safari”适用于页面导航；下载是 Android 原实现中也允许访问外部 HTTPS 目标的独立通道。
- **文件类型判定**：为贴近 Android WebView 会把不能内嵌的文件交给下载器的行为，iOS 会主动把 PDF、压缩包、Office 文档等非网页 / 图片 / 音视频 / 纯文本类型的主框架响应交给下载管理器，而不是在 WKWebView 里直接预览。普通网页、图片、音视频和文本仍内嵌显示。
- **第三方 Cookie 与混合内容**：Android 版显式禁止第三方 Cookie，并用 `MIXED_CONTENT_NEVER_ALLOW` 禁止混合内容。WKWebView 没有公开的等效 Cookie 开关，这里依赖 WebKit 默认策略（ITP 等），不同系统版本在嵌入式第三方登录 / 支付场景中的表现可能不同。混合内容方面 iOS 依赖 WebKit 默认策略，App 不能像 Android 那样显式配置，但也不会主动放行 HTTPS 页面中的 HTTP 子资源。第三方登录、OAuth 等跨站流程仍会像 Android 版一样打开系统浏览器，App 与浏览器的登录状态互相独立。
- **其他细节**：Android 会在 `onCreateWindow` 中显式判断用户手势，非点击触发的弹窗会给出 Toast；iOS 通过 `javaScriptCanOpenWindowsAutomatically = false` 让 WebKit 直接拒绝无手势弹窗，可能不会出现同样的 Toast。Android 在主页面调用 `window.close()` 时可能关闭子窗口，iOS 会忽略主页面的 `window.close()`；Android 会在子资源证书异常时弹出 Toast，iOS 没有对应的公开回调；`blob:` / `data:` 导航被拦截时 iOS 不会像 Android 那样保留一个空白子窗口。这些边界情况不影响主要使用流程。
- **安全浏览**：已开启 WebKit 的欺诈网站警告（`isFraudulentWebsiteWarningEnabled`），但 WKWebView 不会把命中事件回调给 App，因此没有 Android 版里“系统安全浏览已阻止此页面”的错误面板。
- **返回键**：iOS 不允许 App 主动“结束自己”。在单页且没有网页历史时，左上角返回按钮会被禁用；有网页历史时返回上一页，有子窗口时优先关闭当前子窗口。只有在单个页面（无子窗口）时才启用边缘滑动前进/后退手势。
- **状态恢复**：iOS 旋转屏幕不会销毁 WKWebView；冷启动总是回到首页。Android 版在系统重建 Activity 时保存/恢复 WebView 状态的逻辑没有对应移植。
- **页面数量**：主页面 + 子窗口总共最多 4 个，与 Android 的 `pages.size() < 4` 一致。
- **界面栈**：iOS 使用系统原生按钮样式和 SF Symbols，布局适配刘海屏、灵动岛和横屏安全区域；强制浅色模式以匹配 Android 固定颜色。

## 构建与安装

目标配置：iOS 15.0+，Xcode 15 或更新版本（推荐 Xcode 16+），支持 iPhone 和 iPad。工程没有集成任何第三方依赖。

### 方式 A：在 Mac 上用 Xcode 运行（推荐）

1. 用 Xcode 打开 `Aizex.xcodeproj`。
2. 选中项目 `Aizex` → TARGET `Aizex` → **Signing & Capabilities**：
   - 勾选 **Automatically manage signing**；
   - 在 **Team** 中选择你的 Apple ID / 开发团队；没有团队时，先在 Xcode → Settings → Accounts 登录 Apple ID；
   - 如果提示 Bundle Identifier 已被占用，把 `net.aizex.personal` 改成全局唯一的值（例如 `com.yourname.aizex`）。`Info.plist` 使用的是 `$(PRODUCT_BUNDLE_IDENTIFIER)`，无需手动改其他文件。
3. 用数据线连接 iPhone（或选择模拟器），在 Xcode 顶部选择对应设备，点击 **Run**。
4. 在 iPhone 上首次运行第三方开发者签名的 App 时，需要：
   - iOS 16 及以上：在“设置 → 隐私与安全性 → 开发者模式”中打开开发者模式并重启；
   - 在“设置 → 通用 → VPN 与设备管理”中信任你的开发者证书。
5. 免费 Apple ID 签名的 App 有效期为 7 天（且同时最多 3 个），到期后需要重新用 Xcode 安装；付费 Apple Developer Program 账号签名的 App 有效期为 1 年。上架 App Store / TestFlight 需要付费开发者账号并在 Xcode 中 Archive 后提交。

修改代码后直接从 Xcode 运行即可；如选择模拟器，不需要开发者账号和签名。

### 方式 B：没有 Mac —— GitHub Actions 生成未签名 IPA

仓库包含 [`.github/workflows/ios-unsigned.yml`](.github/workflows/ios-unsigned.yml)，会在 GitHub 提供的 macOS 机器上执行 [scripts/build-unsigned-ipa.sh](scripts/build-unsigned-ipa.sh)：

1. 把这个目录推送到 GitHub 仓库（私有仓库也可以）。
2. 在仓库的 **Actions** 页面选择 **Build unsigned iOS IPA**，点击 **Run workflow**（推送到 `main` / `master` 也会自动触发）。
3. 构建结束后下载 Artifact：`Aizex-unsigned-ipa`，得到 `Aizex-unsigned.ipa`。
4. 未签名 IPA **不能直接安装**。可以在 Windows 上使用 Sideloadly、AltStore 等自签工具，用你自己的 Apple ID 对 IPA 重新签名后安装到 iPhone；具体登录、双重认证和信任证书步骤以工具提示为准。免费 Apple ID 同样受 7 天有效期限制。

CI 只负责编译和打包，不包含任何 Apple 证书或描述文件；如果要发布到 App Store / TestFlight，仍需在 Mac 上用你的付费开发者账号签名归档。如果 `macos-15` runner 将来不可用，把工作流中的 `runs-on` 改成 `macos-14` 或 `macos-latest` 即可。

本地 macOS 也可以直接执行：

```bash
bash scripts/build-unsigned-ipa.sh
# 输出：Aizex-unsigned.ipa（未签名）
```

## 项目结构

```text
Aizex.xcodeproj/                  Xcode 工程与共享 Scheme
Aizex/
  AppDelegate.swift              应用入口
  SceneDelegate.swift            窗口与根控制器
  WebShellViewController.swift   顶部栏、页面栈、导航策略、弹窗、错误面板、清除数据
  SitePolicy.swift               内嵌域名、HTTPS 校验、下载 Cookie 规则、定位禁用脚本
  WebPage.swift                  单个 WKWebView 页面的状态模型
  DownloadManager.swift          原生下载器（Cookie、重定向、200 MB 限制、文件名解析）
  DownloadProgressOverlay.swift  下载中的“正在保存文件”覆盖层
  ToastView.swift                轻量提示
  Theme.swift                    颜色与 2pt 进度条
  Info.plist                     场景、方向、ATS、文件上传权限说明
  Assets.xcassets/               AppIcon、品牌色、启动背景色
scripts/build-unsigned-ipa.sh    本地 / CI 无签名 IPA 构建脚本
.github/workflows/ios-unsigned.yml
Aizex-0.1.2-debug.apk.1.1        原 Android 参考包（未改动）
```

## 安全与行为说明

- 严格区分“内嵌域名”和“外部链接”：只有 `aizex.net`、`leopard-x.memofun.net` 能在 App 内渲染为页面；其他地址只允许标准 HTTPS 并交给系统浏览器，`http://`、自定义 scheme、`blob:`、`data:` 等一律拦截。下载器是独立通道：只接受内嵌页面发起的有效 HTTPS 目标（可跟随 HTTPS 重定向到外部 CDN），不会渲染外部页面。
- 下载的 Cookie 只在“来源页面是内嵌域名 + 目标域名严格等于 `aizex.net`”时附加，并会在每次重定向时重新判断目标域名；不向其他域名发送 Cookie。
- 下载只使用临时目录，文件名会做非法字符清理与 120 字符截断，完成后由系统文件选择器导出；App 启动时会清理上一次遗留的临时下载目录。
- 没有统计、埋点、广告或第三方 SDK；网页数据保存在 App 自己的 `WKWebsiteDataStore` 中，与 Safari 隔离。
- 主页面的加载和 App 自身的下载请求只允许 HTTPS；ATS 未放开明文 HTTP。工程还关闭了 WebKit 的已知域名自动升级（`upgradeKnownHostsToHTTPS = false`），尽量减少 `http://` 链接在进入页面策略前被静默升级的情况。
- 如果站点更换域名，需要同步修改 [`SitePolicy.swift`](Aizex/SitePolicy.swift) 中的 `homeURLString`、`internalHosts`；如新增域名，请确认你确实信任该站点，再将它加入内嵌列表。

## 验证清单

由于当前环境无法运行 Xcode，下面这些项目需要在 Mac / 真机上完成最终验证：

- [ ] Xcode 构建通过，App 能启动并加载 `https://aizex.net/`。
- [ ] 顶部栏域名、菜单五项、进度条和错误面板显示正常。
- [ ] 点击外部 HTTPS 链接会用 Safari 打开；`http://`、`blob:`、`data:` 链接被拦截并给出提示。
- [ ] `window.open` / 新窗口链接可打开子窗口（总数不超过 4），返回键能关闭子窗口。
- [ ] 登录状态在 App 重启后保留；清除站点数据后会退出登录并回到首页。
- [ ] 文件上传能唤起系统选择器并成功回传文件；`about:blank` 子窗口里的文件输入也按 iOS 行为弹出选择器（与 Android 的差异见上文）。
- [ ] HTTPS GET 下载可保存到“文件”；超过 200 MB、重定向超过 5 次、HTML / XHTML 响应和 `blob:` 下载会被拒绝。
- [ ] 内页经 HTTPS 重定向到外部 CDN 的 PDF / 压缩包可以进入 App 内下载并保存；直接点击外部文件链接则在 Safari 中打开。
- [ ] 主页面 HTTP 4xx / 5xx 显示 HTTP 错误面板，不会误入下载流程。
- [ ] JavaScript `alert` / `confirm` / `prompt` 正常弹出且不卡死页面（包括连续弹窗和多个子窗口同时触发）。
- [ ] 相机 / 麦克风 / 定位请求被拒绝；文件上传时系统选择器可用；页面脚本无法通过 `delete navigator.geolocation` 取回原生定位对象。
- [ ] 下载完成时恰好有弹窗 / 保存位置选择器在显示，导出选择器仍会随后出现；下载中切到后台再回来，下载可能因系统挂起而失败，但界面不会卡死且可以重新下载。
