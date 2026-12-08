# 时光相册（TimeAlbum）

按拍摄日期分组展示照片的 iOS App，效果类似系统相册时间线：每天一段，标题显示「2026年12月7日 周一」，照片不再混在一起。

## 功能

- 自动读取相册全部照片，按**拍摄日期按天分组**，倒序排列（最新在最上）
- 每组显示日期、星期和照片数量
- 网格缩略图，点进大图可左右滑动、双击/捏合缩放
- **大图底部工具栏：分享**（调起系统分享面板，可发微信/微博/存储等）、**删除**（确认后移到「最近删除」，30 天后彻底删除）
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

- 最低支持 **iOS 16**，未使用高版本专属 API
- 权限文案在 `TimeAlbum/Info.plist`，可按需修改
