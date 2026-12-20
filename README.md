# 图片文字编辑器

通用型 AI 图片文字编辑 App，Flutter 一套代码支持 Android 与 iOS。
适用于普通照片、海报、宣传图、个人设计素材和合法授权图片。
不提供支付凭证、银行流水、发票等证明文件的证明信息篡改功能。

## 功能

- 相册/拍照导入、工程列表管理、模拟海报（标注测试数据）
- 中文 OCR：Android ML Kit 中文端侧模型（随包离线）、iOS Vision；识别失败如实提示，可手动加字
- 识别文字点选、拖动、修改、删除；新增文字
- 字体（黑体/宋体/等宽）、字号、颜色、粗细、斜体、对齐、旋转
- 背景修复三档：纯色填充、邻域扩散、纹理修补；手动仿制画笔
- 裁剪（自由/比例）、90° 旋转、水平翻转、画布缩放平移
- 撤销/恢复（命令历史+局部快照）、原图滑动对比
- 高清导出：原图尺寸离屏渲染，PNG/JPG 保存到相册，原图不被覆盖
- 工程自动保存，关闭 App/重启后恢复编辑状态

## 构建

```bash
flutter create . --platforms=android,ios --project-name image_text_editor --org com.example  # 仅首次缺平台目录时
python3 tool/patch_native.py   # 注入原生 OCR 通道与权限配置（幂等）
flutter pub get
flutter analyze && flutter test
flutter build apk --release
flutter build ios --release --no-codesign   # macOS
```

GitHub Actions（`.github/workflows/build.yml`）自动构建 APK 与未签名 IPA（TrollStore）。

## 安装

- Android：直接安装 APK（允许未知来源安装）。
- iOS：IPA 为未签名包，仅供已安装 TrollStore 的设备安装（适配 iPhone 13 Pro Max / iOS 15.1.1）；普通未装巨魔的 iPhone 无法直接安装，需 App Store 或付费开发者签名，本项目不走该路线。

## 已知限制

- 艺术字、极小字、复杂背景 OCR 识别率有限，可手动添加/修正文字。
- 复杂照片背景修复无法保证无痕，可切换修复档位或用手动画笔。
- 原字体无法确知，提供黑体/宋体/等宽近似与手动切换。
- Android 无 Google 服务机型：ML Kit 中文包随包离线，一般可用；若模型加载失败会明确提示并保留手动编辑全功能。

## v1.2.0
- 上传图片后自动 OCR（不用手动点识别），失败才提示手动处理。
- 支付账单自动提取商户名称/金额/时间/商品/商户全称/收单机构/支付方式/交易单号/商户单号，字段列表点选在原图高亮定位。
- 真实账单可打码/模糊/遮挡、一键隐藏隐私字段、加说明水印，脱敏版标注「脱敏处理版本」，原图保留；证明信息不可改值。
- 独立模拟账单模板：自定义字段，明显标注「模拟样例 / 非真实交易凭证」，版式与真实支付平台账单不同。

