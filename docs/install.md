# 双端安装说明

## Android（APK）
1. 把 `app-release.apk` 传到安卓手机。
2. 点开安装，系统提示未知来源时允许本次安装。
3. 首次导入图片时按提示授权相册；导出时授权保存到相册。
4. 最低 Android 8.0。中文 OCR 模型随包离线，无需联网。

## iOS（IPA，TrollStore 巨魔）
1. 设备须已安装 TrollStore，本包适配 iPhone 13 Pro Max / iOS 15.1.1。
2. 把 `image-text-editor-trollstore.ipa` 传到 iPhone，用 TrollStore 打开安装（或在巨魔里点 + 选择 IPA）。
3. 首次导入/导出时按提示授权相册，拍照授权相机。
4. 未装巨魔的普通 iPhone 无法直接安装未签名 IPA，需 App Store 或付费开发者签名，本项目不走该路线。

## 使用
导入图片 → 点「识别文字」→ 点选识别框修改/删除（自动修复背景）→ 或「添加文字」→ 调字体字号颜色旋转对齐 → 裁剪/旋转/翻转 → 导出 PNG/JPG 到相册。工程自动保存，关闭 App 后在首页可继续编辑。原图只读，不被覆盖。
