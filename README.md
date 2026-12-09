# 时光相册（TimeAlbum）

按拍摄日期分组展示照片的 iOS App，效果类似系统相册时间线：每天一段，标题显示「2026年12月7日 周一」，照片不再混在一起。

> 当前版本：**1.0.0（Build 15）**  
> App 图标：八瓣彩色半透明花朵，白色圆角底，已去除外侧灰底与阴影。  
> 装到手机上，桌面显示名是「相册」（`CFBundleDisplayName`），工程名仍是 TimeAlbum。

## 功能

- 自动读取相册全部照片和视频，按**拍摄日期按天分组**，倒序排列（最新在最上）
- 每组显示日期、星期、**照片数 / 总大小**，右侧更多菜单可全选、分享整组、移到最近删除
- **顶部日期胶囊**：不再显示 App 名，改为「2026年12月9日 + 星期」，与右侧搜索 / 刷新 / 选择三颗圆形按钮同为一套原生液态玻璃（`glassEffect` + 细描边 + 淡投影）。顶栏以 `safeAreaInset` 挂在滚动视图上，落在状态栏下方、不压时间与灵动岛，内容从玻璃底下穿过去滚动；背景是与系统底色同色的三段渐隐，不再用 `.ultraThinMaterial`（那块灰白底就是廉价感的来源）
- **底部分类栏**：浮在标签栏上方的「年 / 月 / 日 / 全部」，每一格都是独立的原生液态玻璃并放在同一个 `GlassEffectContainer` 里，选中项着色、切换时玻璃会流动过去，切换即改变分组粒度（年、月会自动聚合，不再一天一段）
- 网格缩略图，单击进大图可左右滑动、双击/捏合缩放
- **长按多选 + 整行滑选**：长按任意缩略图进入多选并勾上这一张（带触感）；多选状态下拖动手指，从起点行到当前行**整行整行**地选中——横着划一下就是选中一整行，竖着划扫过的每一行都整行选中
- **捏合缩放缩略图**：在相册页双指捏合可调整网格密度（默认 5 列，捏合范围 3~8 列，间距 1.5pt），捏开变大、捏拢变小。格子边长按屏宽精确计算（`GridItem(.fixed)`），列数变化时不会拉伸变形；缩略图有内存缓存，切换密度不闪白
- **缩略图角标**：Live Photo 显示 LIVE、收藏显示小心心、视频左下角显示时长（如 0:08）
- **视频播放**：时间线包含视频，点进去用系统 `AVPlayerViewController` 播放，保留系统控件、投屏和音量手势
- **下拉刷新 / 下拉关闭**：相册页下拉刷新；大图上滑分享、下滑关闭
- **缩放转场**：点缩略图从原位放大进入大图、返回时缩回原位（iOS 18+ 原生 Zoom 转场）
- **看图页（iOS 26+ 原生 Liquid Glass 简约风）**：顶部圆形返回 + 胶囊（**第一行拍摄地点**：反地理编码 POI 名；**第二行星期 + 拍摄时间**）+ 圆形更多；大图左右翻页、双击/捏合缩放；底部缩略图胶片条；底部圆形分享 + 胶囊三按钮（**收藏 / 信息 ⓘ / 调整**）+ 圆形删除
- **长按识别文字（系统实况文本）**：长按大图里的文字，由 VisionKit 的 `ImageAnalysisInteraction` 接管——文字被系统框成蓝色高亮，下方浮出「拷贝 / 全选 / 查询 / 翻译 ›」，支持拖选、点按选词、电话/地址识别。这是系统照片 App 的同一套交互，不是自建面板（`ImageAnalysisOverlayView` 是 macOS 13+ 的类，iOS SDK 里不存在）
- **信息面板（ⓘ）**：底部 ⓘ 从下往上盖出——照片、添加说明、日期+「调整」、文件名、相机/镜头/尺寸、添加位置，与系统照片一致
- **上滑分享**：在大图上向上滑动即可拉起系统分享面板
- **图片编辑（系统「照片」同款界面）**：点「编辑」进入与系统照片编辑器一致的布局——深色底、顶部「取消 / 完成」、底部四个入口：
  - **裁剪旋转**：左转 / 右转 / 水平翻转 / 垂直翻转
  - **调整**：曝光、对比度、亮度、饱和度、色温、锐度（每项可单独重置）
  - **滤镜**：原图 / 鲜明 / 鲜暖色 / 鲜冷色 / 反差色 / 单色 / 银色调 / 黑白
  - **标记**：需系统「标记」扩展，当前版本未内置
  - 点「完成」把编辑结果**另存为新照片**到相册（不覆盖原图，随时可还原）
  - 预览用降采样小图实时渲染、导出时才请求全尺寸，拖滑块不卡顿
  > 说明：iOS 未开放第三方 App 直接调起系统原生编辑器编辑指定图片的接口，因此提供「系统同款内置编辑器」+「跳转系统照片」两种方式。跳转用 `photos-redirect://`（兼容性最好）并以 `photos://` 兜底，不再用 `canOpenURL` 预判——那正是之前误报「无法打开系统照片」的原因
> 说明：Liquid Glass 是 iOS 26 起的 SwiftUI 原生材质 API（`glassEffect` / `GlassEffectContainer` / `glassEffectID` / `.buttonStyle(.glass)`），不是 CSS/毛玻璃仿制；本项目部署目标 iOS 26.0，用 Xcode 26.3 起即可编译（macOS 15.6+ 也行）
- **收藏**：收藏状态用 `UserDefaults` 本地持久化（见 `FavoritesStore`）
- **多选**：点右上角「选择」或长按任意缩略图进入多选，可全选、批量分享、批量删除；底部换成液态玻璃药丸工具栏
- **分享**：单张或批量调起系统分享面板。单张分享会把原图导出成临时文件再交给系统，所以面板头部是照片预览、动作是完整的一套（存储图像 / 拷贝照片 / 添加到相簿 / 用作墙纸 / 打印）
- **回收站**：删除采用 App 内逻辑删除（照片只在 App 内隐藏，不动系统照片库），因此「恢复」100% 可用；「彻底删除 / 清空」才真正调用系统删除。底部标签栏点「回收站」**原地切换**，不弹新页面
- **相簿**：读取系统相册里的所有相簿（用户相簿 + 智能相簿，与「照片」App 同步），网格展示封面和照片数，点进去看该相簿照片、大图翻页/双击缩放
- **视觉搜索**：点顶部 🔍 搜索，用苹果 Vision 框架识别图中**物体/场景**（猫、海、食物…）、**图中文字**（OCR，中英文）、**日期/地点**，结果按识别类型标注；首次建立索引较慢，之后走本地缓存搜索很快
- **底部标签栏（系统原生 TabView）**：直接使用系统 `TabView`，底栏由 iOS 自己绘制——真液态玻璃材质、系统选中高亮、与「照片」App 一致；向下滚动时按 iOS 26 的 `tabBarMinimizeBehavior(.onScrollDown)` 自动收起。多选时底栏仍保留，在它上方显示操作栏
- **原生 Liquid Glass（iOS 26/27 API）**：**标签栏用系统 `TabView`（100% 官方，不是自绘）**；其余浮层/按钮走 `glassEffect`（`LiquidGlass.swift`）。`.ultraThinMaterial` 兜底分支仅在把部署目标降到 26.0 以下时才会生效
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
