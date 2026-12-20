import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';

class OcrBlock {
  OcrBlock({required this.text, required this.rect, this.confidence});
  final String text;
  final Rect rect;
  final double? confidence;
}

class OcrResult {
  OcrResult({required this.blocks, required this.engine});
  final List<OcrBlock> blocks;
  final String engine;
}

class OcrUnavailable implements Exception {
  OcrUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 真实 OCR：Android 走 ML Kit 中文端侧模型（原生通道，模型随包离线），
/// iOS 走 Vision 原生通道。失败抛 [OcrUnavailable]，绝不返回模拟结果。
class OcrService {
  static const _channel = MethodChannel('image_text_editor/ocr');

  Future<OcrResult> recognize(String imagePath,
      {required int imageWidth, required int imageHeight}) async {
    if (!Platform.isAndroid && !Platform.isIOS) {
      throw OcrUnavailable('当前平台不支持文字识别，可手动添加文字编辑。');
    }
    try {
      final raw =
          await _channel.invokeListMethod<dynamic>('recognize', {'path': imagePath});
      if (raw == null) {
        throw OcrUnavailable('文字识别暂不可用，可手动添加文字编辑。');
      }
      final blocks = <OcrBlock>[];
      for (final item in raw) {
        final m = Map<String, dynamic>.from(item as Map);
        final text = (m['text'] as String? ?? '').trim();
        if (text.isEmpty) continue;
        blocks.add(OcrBlock(
          text: text,
          rect: Rect.fromLTWH(
            (m['x'] as num).toDouble() * imageWidth,
            (m['y'] as num).toDouble() * imageHeight,
            (m['w'] as num).toDouble() * imageWidth,
            (m['h'] as num).toDouble() * imageHeight,
          ),
          confidence: (m['confidence'] as num?)?.toDouble(),
        ));
      }
      return OcrResult(
        blocks: blocks,
        engine: Platform.isIOS ? 'iOS Vision 中文识别' : 'ML Kit 中文端侧识别',
      );
    } on PlatformException catch (e) {
      throw OcrUnavailable(
          '文字识别暂不可用（${e.message ?? e.code}），可手动添加文字编辑。');
    } on MissingPluginException {
      throw OcrUnavailable('文字识别暂不可用，可手动添加文字编辑。');
    }
  }
}
