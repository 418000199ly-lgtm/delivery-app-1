import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_text_editor/bill_fields.dart';
import 'package:image_text_editor/image_ops.dart';
import 'package:image_text_editor/ocr_service.dart';
import 'package:image_text_editor/simulated_bill.dart';

OcrBlock b(String text, double x, double y, double w, double h) =>
    OcrBlock(text: text, rect: Rect.fromLTWH(x, y, w, h));

/// 按用户账单截图（1284×2778）同版式构造 OCR 块，验证字段提取。
/// 只验证提取与脱敏，不改任何证明信息。
List<OcrBlock> billBlocks() => [
      b('全部账单', 980, 180, 240, 60),
      b('艾润物联-停车王', 430, 540, 430, 64),
      b('-3.00', 510, 660, 260, 96),
      b('当前状态', 110, 1050, 170, 56),
      b('支付成功', 360, 1050, 190, 56),
      b('支付时间', 110, 1140, 170, 56),
      b('2026年12月19日 23:02:08', 360, 1140, 560, 56),
      b('商品', 110, 1230, 100, 56),
      b('银川市阅海万家G3区北门停车场-宁', 360, 1230, 720, 56),
      b('AFM7767停车费', 360, 1306, 380, 56),
      b('商户全称', 110, 1400, 170, 56),
      b('西安艾润物联网技术服务有限责任公司', 360, 1400, 760, 56),
      b('收单机构', 110, 1490, 170, 56),
      b('财付通支付科技有限公司', 360, 1490, 480, 56),
      b('支付方式', 110, 1580, 170, 56),
      b('零钱', 360, 1580, 110, 56),
      b('交易单号', 110, 1670, 170, 56),
      b('4500000602202612197773131466', 360, 1670, 700, 56),
      b('商户单号', 110, 1760, 170, 56),
      b('1701004eN733Oohb1797692524035577', 360, 1760, 800, 56),
    ];

void main() {
  test('账单九字段结构化提取', () {
    final fields = extractBillFields(billBlocks());
    final byKey = {for (final f in fields) f.key: f};
    expect(byKey['merchantName']?.value, '艾润物联-停车王');
    expect(byKey['amount']?.value, '-3.00');
    expect(byKey['payTime']?.value, contains('2026年12月19日'));
    expect(byKey['product']?.value, contains('停车场'));
    expect(byKey['product']?.value, contains('AFM7767停车费'));
    expect(byKey['merchantFullName']?.value, contains('西安艾润物联网'));
    expect(byKey['acquirer']?.value, contains('财付通'));
    expect(byKey['payMethod']?.value, '零钱');
    expect(byKey['transactionNo']?.value,
        '4500000602202612197773131466');
    expect(byKey['merchantNo']?.value,
        '1701004eN733Oohb1797692524035577');
    expect(byKey['transactionNo']?.sensitive, isTrue);
    expect(byKey['merchantNo']?.sensitive, isTrue);
    // 值框在标签右侧，可定位高亮。
    expect(byKey['transactionNo']!.valueRect.left, greaterThan(300));
  });

  test('普通海报不误判为账单', () {
    final fields = extractBillFields([
      b('周末特惠活动', 200, 400, 600, 90),
      b('全场商品 8 折', 300, 560, 400, 64),
      b('电话：13800000000', 300, 900, 420, 48),
    ]);
    expect(fields, isEmpty);
  });

  test('打码/模糊/遮挡改变字段区域且不改原图', () {
    final src = img.Image(width: 400, height: 200);
    img.fill(src, color: img.ColorRgb8(255, 255, 255));
    for (var x = 60; x < 340; x += 8) {
      for (var y = 80; y < 120; y++) {
        src.setPixelRgb(x, y, 0, 0, 0);
      }
    }
    const rect = Rect.fromLTWH(60, 80, 280, 40);
    for (final mode in MaskMode.values) {
      final out = maskRegion(src, rect, mode);
      var changed = 0;
      for (var y = 80; y < 120; y++) {
        for (var x = 60; x < 340; x++) {
          final a = src.getPixel(x, y);
          final c = out.getPixel(x, y);
          if (a.r != c.r || a.g != c.g || a.b != c.b) changed++;
        }
      }
      expect(changed, greaterThan(500), reason: '$mode 应改变区域像素');
      // 原图入参不被改动。
      expect(src.getPixel(60, 80).r, 0);
    }
  });

  testWidgets('模拟账单模板明显标注非真实凭证', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SimulatedBillPage()));
    expect(find.textContaining('模拟样例 / 非真实交易凭证'), findsWidgets);
    expect(find.textContaining('不代表任何真实交易'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('导出模拟样例到相册'), findsOneWidget);
  });
}
