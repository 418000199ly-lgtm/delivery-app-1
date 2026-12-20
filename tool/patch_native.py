#!/usr/bin/env python3
"""flutter create 生成 android/ios 后，注入原生 OCR 通道与权限配置。
幂等：可重复运行。"""
import pathlib
import re
import shutil
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def patch_android() -> None:
    # MainActivity（Kotlin，ML Kit 中文 OCR 通道）
    kotlin_dirs = list((ROOT / "android/app/src/main/kotlin").rglob("MainActivity.kt"))
    if not kotlin_dirs:
        sys.exit("未找到 MainActivity.kt，请先 flutter create")
    shutil.copy(ROOT / "tool/native/MainActivity.kt", kotlin_dirs[0])

    # build.gradle / build.gradle.kts：minSdk 26 + ML Kit 中文识别依赖
    for name in ("build.gradle.kts", "build.gradle"):
        gradle = ROOT / "android/app" / name
        if not gradle.exists():
            continue
        text = gradle.read_text()
        text = re.sub(r"minSdk\s*=?\s*flutter\.minSdkVersion", "minSdk = 26", text)
        text = re.sub(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 26", text)
        if "text-recognition-chinese" not in text:
            dep = 'implementation("com.google.mlkit:text-recognition-chinese:16.0.1")'
            if "dependencies {" in text:
                text = text.replace("dependencies {", "dependencies {\n    " + dep, 1)
            else:
                text += f"\ndependencies {{\n    {dep}\n}}\n"
        gradle.write_text(text)
        break

    # AndroidManifest：应用名 + 旧系统存相册权限
    manifest = ROOT / "android/app/src/main/AndroidManifest.xml"
    text = manifest.read_text()
    text = text.replace('android:label="image_text_editor"',
                        'android:label="图片文字编辑器"')
    if "WRITE_EXTERNAL_STORAGE" not in text:
        text = text.replace(
            "<application",
            '<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" '
            'android:maxSdkVersion="29" />\n    <application', 1)
    manifest.write_text(text)


def patch_ios() -> None:
    # AppDelegate（Vision OCR 通道）
    shutil.copy(ROOT / "tool/native/AppDelegate.swift",
                ROOT / "ios/Runner/AppDelegate.swift")
    shutil.copy(ROOT / "tool/native/SceneDelegate.swift",
                ROOT / "ios/Runner/SceneDelegate.swift")

    # Info.plist：相册/相机权限文案 + 应用名
    plist = ROOT / "ios/Runner/Info.plist"
    text = plist.read_text()
    additions = {
        "NSPhotoLibraryUsageDescription": "用于导入要编辑的图片",
        "NSPhotoLibraryAddUsageDescription": "用于把导出图片保存到相册",
        "NSCameraUsageDescription": "用于拍照导入要编辑的图片",
    }
    for key, value in additions.items():
        if key not in text:
            text = text.replace(
                "</dict>\n</plist>",
                f"\t<key>{key}</key>\n\t<string>{value}</string>\n</dict>\n</plist>", 1)
    text = text.replace("<string>Image Text Editor</string>",
                        "<string>图片文字编辑器</string>")
    plist.write_text(text)

    # Podfile：部署目标 15.0，兼容 iOS 15.1.1 巨魔设备
    podfile = ROOT / "ios/Podfile"
    if podfile.exists():
        text = podfile.read_text()
        text = re.sub(r"#?\s*platform :ios, '[\d.]+'",
                      "platform :ios, '15.0'", text)
        podfile.write_text(text)

    # Xcode 工程部署目标同步 13.0
    pbx = ROOT / "ios/Runner.xcodeproj/project.pbxproj"
    if pbx.exists():
        text = pbx.read_text()
        text = re.sub(r"IPHONEOS_DEPLOYMENT_TARGET = [\d.]+;",
                      "IPHONEOS_DEPLOYMENT_TARGET = 15.0;", text)
        pbx.write_text(text)


if __name__ == "__main__":
    patch_android()
    patch_ios()
    print("native patch ok")
