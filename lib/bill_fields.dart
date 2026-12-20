import 'dart:ui';

import 'ocr_service.dart';

/// 账单结构化字段（仅用于查看、定位与脱敏处理，不提供改值功能）。
class BillField {
  BillField({
    required this.key,
    required this.label,
    required this.value,
    required this.valueRect,
    this.labelRect,
    this.sensitive = false,
  });
  final String key;
  final String label;
  final String value;
  final Rect valueRect;
  final Rect? labelRect;
  final bool sensitive;
}

const _labels = <String, String>{
  '支付时间': 'payTime',
  '商品': 'product',
  '商户全称': 'merchantFullName',
  '收单机构': 'acquirer',
  '支付方式': 'payMethod',
  '交易单号': 'transactionNo',
  '商户单号': 'merchantNo',
  '当前状态': 'status',
};

const _sensitiveKeys = {'transactionNo', 'merchantNo', 'payTime'};

String _norm(String s) => s.replaceAll(RegExp(r'[\s:：]'), '');

bool _sameRow(Rect a, Rect b) {
  final overlap =
      (a.bottom < b.bottom ? a.bottom : b.bottom) - (a.top > b.top ? a.top : b.top);
  return overlap > 0.4 * (a.height < b.height ? a.height : b.height);
}

/// 从 OCR 文字块中提取支付账单字段。识别不到返回空列表（普通图片）。
/// 只做提取与定位，不修改任何证明信息。
List<BillField> extractBillFields(List<OcrBlock> blocks) {
  final fields = <BillField>[];
  final used = <OcrBlock>{};

  // 标签-值配对：值在标签右侧同行；商品等长值可续行合并。
  for (final entry in _labels.entries) {
    OcrBlock? labelBlock;
    for (final b in blocks) {
      if (_norm(b.text) == entry.key) {
        labelBlock = b;
        break;
      }
    }
    if (labelBlock == null) continue;
    final candidates = blocks
        .where((b) =>
            b != labelBlock &&
            b.rect.left > labelBlock!.rect.right - 4 &&
            _sameRow(b.rect, labelBlock.rect))
        .toList()
      ..sort((a, b) => a.rect.left.compareTo(b.rect.left));
    if (candidates.isEmpty) continue;
    var value = candidates.first.text.trim();
    var rect = candidates.first.rect;
    used.add(candidates.first);
    // 续行：值正下方、左对齐、非标签的块（如商品描述换行）。
    if (entry.value == 'product') {
      final cont = blocks
          .where((b) =>
              !used.contains(b) &&
              !_labels.containsKey(_norm(b.text)) &&
              b.rect.top >= rect.bottom - 4 &&
              b.rect.top < rect.bottom + rect.height * 1.2 &&
              (b.rect.left - rect.left).abs() < rect.height)
          .toList()
        ..sort((a, b) => a.rect.top.compareTo(b.rect.top));
      for (final c in cont) {
        value += c.text.trim();
        rect = rect.expandToInclude(c.rect);
        used.add(c);
      }
    }
    fields.add(BillField(
      key: entry.value,
      label: entry.key,
      value: value,
      valueRect: rect,
      labelRect: labelBlock.rect,
      sensitive: _sensitiveKeys.contains(entry.value),
    ));
  }

  // 金额：形如 -3.00 / ¥128.50，取字高最大者。
  final amountRe = RegExp(r'^[-−–]?\s*[¥￥]?\s*\d{1,7}\.\d{2}$');
  OcrBlock? amount;
  for (final b in blocks) {
    if (amountRe.hasMatch(b.text.trim()) &&
        (amount == null || b.rect.height > amount.rect.height)) {
      amount = b;
    }
  }
  if (amount != null) {
    fields.add(BillField(
      key: 'amount',
      label: '支付金额',
      value: amount.text.trim(),
      valueRect: amount.rect,
    ));
    used.add(amount);

    // 商户名称：金额正上方最近的非标签文字块。
    final above = blocks
        .where((b) =>
            !used.contains(b) &&
            !_labels.containsKey(_norm(b.text)) &&
            b.rect.bottom <= amount!.rect.top + 4 &&
            b.rect.bottom > amount.rect.top - amount.rect.height * 3.2)
        .toList()
      ..sort((a, b) => b.rect.bottom.compareTo(a.rect.bottom));
    if (above.isNotEmpty) {
      fields.add(BillField(
        key: 'merchantName',
        label: '商户名称',
        value: above.first.text.trim(),
        valueRect: above.first.rect,
      ));
    }
  }

  // 判定为账单：至少命中交易单号，或支付时间+商户全称，或金额+3 个标签字段。
  final keys = fields.map((f) => f.key).toSet();
  final isBill = keys.contains('transactionNo') ||
      (keys.contains('payTime') && keys.contains('merchantFullName')) ||
      (keys.contains('amount') && fields.length >= 4);
  if (!isBill) return [];

  const order = [
    'merchantName',
    'amount',
    'status',
    'payTime',
    'product',
    'merchantFullName',
    'acquirer',
    'payMethod',
    'transactionNo',
    'merchantNo',
  ];
  fields.sort((a, b) => order.indexOf(a.key).compareTo(order.indexOf(b.key)));
  return fields;
}
