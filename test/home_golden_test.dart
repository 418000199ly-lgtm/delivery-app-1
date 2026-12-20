import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_text_editor/main.dart';

void main() {
  testWidgets('首页渲染', (tester) async {
    // 本地截图用：加载系统中文字体（真机自带中文字体）。
    const fontPath = '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc';
    if (File(fontPath).existsSync()) {
      final loader = FontLoader('Roboto')
        ..addFont(Future.value(
            ByteData.sublistView(File(fontPath).readAsBytesSync())));
      await loader.load();
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '/tmp',
    );
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ImageTextEditorApp());
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('图片文字编辑器'), findsWidgets);
    expect(find.text('从相册导入'), findsOneWidget);
    if (File(fontPath).existsSync()) {
      await expectLater(
          find.byType(MaterialApp), matchesGoldenFile('goldens/home.png'));
    }
  });
}
