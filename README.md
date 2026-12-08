# 时光相册（TimeAlbum）

按拍摄日期分组展示照片的 iOS App，效果类似系统相册时间线：每天一段，标题显示「2026年12月7日 周一」，照片不再混在一起。

## 功能

- 自动读取相册全部照片，按**拍摄日期按天分组**，倒序排列（最新在最上）
- 每组显示日期、星期和照片数量
- 网格缩略图，单击进大图可左右滑动、双击/捏合缩放
- **捏合缩放缩略图**：在相册页双指捏合可调整网格密度（2~8 列）——捏开缩略图变大、捏拢缩略图变小，跟系统相册一样的手感
- **缩放转场**：点缩略图从原位放大进入大图、返回时缩回原位（iOS 18+ 原生 Zoom 转场）
- **看图页（iOS 26+ 原生 Liquid Glass 简约风）**：顶部圆形返回 + 胶囊（**第一行拍摄地点**：反地理编码 POI 名，如「山东轻工职业学院 (文昌湖校区)」；**第二行星期 + 拍摄时间**，如「星期二 11:58」，时间跟随系统 12/24 小时制）+ 圆形更多；大图左右翻页、双击/捏合缩放；底部缩略图胶片条；底部圆形分享 + 胶囊三按钮（收藏 / 识别文字 / 编辑）+ 圆形删除
- **长按识别文字**：长按大图 0.5 秒（或点底部 ⓘ）用 Vision OCR 识别图中文字，可逐条复制；OCR 在后台队列执行，不卡界面
- **图片编辑（系统「照片」同款界面）**：点「编辑」进入与系统照片编辑器一致的布局——深色底、顶部「取消 / 完成」、底部四个入口：
  - **裁剪旋转**：左转 / 右转 / 水平翻转 / 垂直翻转
  - **调整**：曝光、对比度、亮度、饱和度、色温、锐度（每项可单独重置）
  - **滤镜**：原图 / 鲜明 / 鲜暖色 / 鲜冷色 / 反差色 / 单色 / 银色调 / 黑白
  - **标记**：需系统「标记」扩展，当前版本未内置
  - 点「完成」把编辑结果**另存为新照片**到相册（不覆盖原图，随时可还原）
  - 预览用降采样小图实时渲染、导出时才请求全尺寸，拖滑块不卡顿
  > 说明：iOS 未开放第三方 App 直接调起系统原生编辑器编辑指定图片的接口，因此提供「系统同款内置编辑器」+「跳转系统照片」两种方式
> 说明：Liquid Glass 是 iOS 26 起的 SwiftUI 原生材质 API（`glassEffect` / `GlassEffectContainer` / `glassEffectID` / `.buttonStyle(.glass)`），不是 CSS/毛玻璃仿制；本项目部署目标 iOS 26.0，用 Xcode 26.3 起即可编译（macOS 15.6+ 也行）
- **收藏**：收藏状态用 `UserDefaults` 本地持久化（见 `FavoritesStore`）
- **多选**：长按任意照片 0.5 秒进入多选（勾选框在此之前不显示），可批量分享、批量删除、全选；底部为液态玻璃药丸工具栏
- **分享**：单张或批量调起系统分享面板（微信/微博/存储等）
- **回收站**：删除采用 App 内逻辑删除（照片只在 App 内隐藏，不动系统照片库），因此「恢复」100% 可用；「彻底删除 / 清空」才真正调用系统删除。底部标签栏点「回收站」**原地切换**，不弹新页面
- **相簿**：读取系统相册里的所有相簿（用户相簿 + 智能相簿，与「照片」App 同步），网格展示封面和照片数，点进去看该相簿照片、大图翻页/双击缩放
- **视觉搜索**：点顶部 🔍 搜索，用苹果 Vision 框架识别图中**物体/场景**（猫、海、食物…）、**图中文字**（OCR，中英文）、**日期/地点**，结果按识别类型标注；首次建立索引较慢，之后走本地缓存搜索很快
- **底部标签栏**：相册 / 相簿 / 回收站三个标签固定在底部液态玻璃胶囊栏上，点击原地切换内容（标签栏始终不动）；选中胶囊会随切换做液态融合/分裂过渡
- **原生 Liquid Glass（iOS 26/27 API）**：所有玻璃控件走系统 `glassEffect` + `GlassEffectContainer` + `glassEffectID`，与控制中心同一套材质——真实背景折射、边缘高光、按下回弹；`.ultraThinMaterial` 兜底分支仅在把部署目标降到 26.0 以下时才会生效（见 `LiquidGlass.swift`）
- 首次打开请求相册权限；照片全部在本机处理，不上传

## 拿到 .ipa（未签名，供你自己签名）

当前环境是 Linux，无法编译 iOS。项目已配好自动构建，两种方式二选一：

### 方式 A：GitHub Actions（推荐）

1. 在 GitHub 新建一个仓库，把本项目所有文件传上去
2. 进入仓库 → **Actions** 标签 → 左侧找到 **Build Unsigned IPA** → 点 **Run workflow**
3. 等构建完成（约几分钟），在本次运行页面底部 **Artifacts** 处下载 `TimeAlbum-unsigned-ipa`
4. 解压得到 `TimeAlbum.ipa`，就是未签名包，用你自己的证书/工具签名即可

> 也可以 `git tag v1.0 && git push --tags` 触发构建。

### 方式 B：自己有 Mac

在 Mac 上终端执行，产出未签名 ipa：

```bash
xcodebuild -project TimeAlbum.xcodeproj -scheme TimeAlbum -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$PWD/build/TimeAlbum.xcarchive" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  PROVISIONING_PROFILE_SPECIFIER="" archive

mkdir -p export/Payload
cp -R build/TimeAlbum.xcarchive/Products/Applications/TimeAlbum.app export/Payload/
cd export && zip -qry TimeAlbum.ipa Payload
```

## 签名安装提示

- 未签名 ipa 里 Bundle ID 是 `com.example.TimeAlbum`。如果你签名工具/证书要求其它 Bundle ID，签名前需改成你自己的 ID（改 `Info.plist` 或 Xcode 里改 `PRODUCT_BUNDLE_IDENTIFIER` 后重新构建）。
- 签名后可用爱思助手 / AltStore / Sideloadly / 企业证书等方式安装到手机。

## 其它备注

- 最低支持 **iOS 26.0**（Liquid Glass 需要 iOS 26；缩放转场是 iOS 18 API）；Xcode 26.3 或 Xcode 27 均可编译（CI 用 `macos-latest`）
- 权限文案在 `TimeAlbum/Info.plist`，可按需修改
