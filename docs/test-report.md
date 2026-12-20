# 功能测试报告

日期：2026-12-20。环境：Flutter 3.50.3 / Dart 3.14.3 本地 + GitHub Actions（ubuntu/macos）。

## 自动测试（flutter test，8 项全过）
- 纯色修复抹掉模拟文字且不改原图：通过
- 邻域扩散修复抹掉模拟文字：通过
- 纹理修补不崩溃且改变文字区：通过
- 手动画笔改变涂抹区：通过
- 裁剪与旋转尺寸正确：通过
- 采样背景色与文字色：通过
- 文字图层 JSON 往返（工程保存基础）：通过
- 首页渲染（组件测试+金图截图）：通过

## 静态分析
flutter analyze：无错误，仅 info 级提示（弃用提示/风格）。

## 双端构建（GitHub Actions）
- Android APK：构建成功，含 ML Kit 中文 OCR 原生库（arm64/armeabi-v7a/x86_64）。
- iOS IPA：未签名构建成功，MinimumOSVersion 15.0，arm64，适配 iPhone 13 Pro Max / iOS 15.1.1 TrollStore；Frameworks 无静态框架。
- 构建过程修复记录：analyze info 不阻断、无中文字体环境跳过金图、手动画笔中位数取色、iOS 权限文案位置、场景生命周期 OCR 通道注册。

## 未能在此环境验证（需真机）
- 真机 OCR 识别率（ML Kit/Vision 需真机运行）
- 巨魔安装与相册授权弹窗（需父皇 iPhone 实装）
- 低配安卓真机流畅度与大图内存
- 导出到相册的系统授权流程
以上均已按平台规范实现，失败路径有明确提示，不模拟结果。

## 边界
测试样例均为标注模拟数据；不提供支付凭证、银行流水、发票等证明信息篡改功能。
