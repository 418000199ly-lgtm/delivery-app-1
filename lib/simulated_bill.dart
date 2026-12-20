import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:gal/gal.dart';

/// 独立模拟账单模板：自定义字段，版式与真实支付平台账单界面完全不同，
/// 明显标注「模拟样例 / 非真实交易凭证」，导出图同样带标注与水印。
class SimulatedBillPage extends StatefulWidget {
  const SimulatedBillPage({super.key});
  @override
  State<SimulatedBillPage> createState() => _SimulatedBillPageState();
}

class _SimulatedBillPageState extends State<SimulatedBillPage> {
  final _boundaryKey = GlobalKey();
  bool _busy = false;

  final _merchant = TextEditingController(text: '示例商户（模拟）');
  final _amount = TextEditingController(text: '88.00');
  final _time = TextEditingController(text: '2026-01-01 12:00:00');
  final _product = TextEditingController(text: '模拟商品说明');
  final _merchantFull = TextEditingController(text: '示例科技有限公司（模拟）');
  final _acquirer = TextEditingController(text: '示例收单机构（模拟）');
  final _payMethod = TextEditingController(text: '模拟支付方式');
  final _txnNo = TextEditingController(text: 'SIM0000000000000001');
  final _merchantNo = TextEditingController(text: 'SIM-MERCHANT-0001');

  @override
  void dispose() {
    for (final c in [
      _merchant, _amount, _time, _product, _merchantFull,
      _acquirer, _payMethod, _txnNo, _merchantNo,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _field(String label, TextEditingController c) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: c,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
      );

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final boundary = _boundaryKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final bytes = data!.buffer.asUint8List();
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) await Gal.requestAccess(toAlbum: true);
      await Gal.putImageBytes(Uint8List.fromList(bytes),
          name: '模拟账单样例_${DateTime.now().millisecondsSinceEpoch}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('模拟样例已导出到相册（含「模拟样例 / 非真实交易凭证」标注）。')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String)>[
      ('商户名称', _merchant.text),
      ('支付金额', '¥ ${_amount.text}'),
      ('支付时间', _time.text),
      ('商品描述', _product.text),
      ('商户全称', _merchantFull.text),
      ('收单机构', _acquirer.text),
      ('支付方式', _payMethod.text),
      ('交易单号', _txnNo.text),
      ('商户单号', _merchantNo.text),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('模拟账单模板')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            '独立模拟模板，版式与真实支付平台账单不同。所有字段可自定义，导出图明显标注模拟样例，不能作为真实交易凭证。',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(height: 12),
          RepaintBoundary(
            key: _boundaryKey,
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFF3EFFF),
                border: Border.all(color: const Color(0xFF7C4DFF), width: 3),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Stack(children: [
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF7C4DFF),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          '模拟样例 / 非真实交易凭证',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text('模拟账单（教学演示模板）',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      const Divider(height: 24),
                      for (final (label, value) in rows)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 84,
                                child: Text(label,
                                    style: const TextStyle(
                                        color: Color(0xFF5E35B1),
                                        fontWeight: FontWeight.bold)),
                              ),
                              Expanded(child: Text(value)),
                            ],
                          ),
                        ),
                      const Divider(height: 24),
                      const Text(
                        '模拟样例 / 非真实交易凭证\n本图由模拟模板生成，不代表任何真实交易。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: Color(0xFFD32F2F),
                            fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                // 斜向水印，覆盖全图，导出保留。
                Positioned.fill(
                  child: IgnorePointer(
                    child: Center(
                      child: Transform.rotate(
                        angle: -0.5,
                        child: Text(
                          '模拟样例\n非真实交易凭证',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 44,
                            fontWeight: FontWeight.bold,
                            color: const Color(0xFFD32F2F)
                                .withValues(alpha: 0.16),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          _field('商户名称', _merchant),
          _field('支付金额', _amount),
          _field('支付时间', _time),
          _field('商品描述', _product),
          _field('商户全称', _merchantFull),
          _field('收单机构', _acquirer),
          _field('支付方式', _payMethod),
          _field('交易单号（模拟编号）', _txnNo),
          _field('商户单号（模拟编号）', _merchantNo),
          FilledButton.icon(
            onPressed: _busy ? null : _export,
            icon: const Icon(Icons.download),
            label: const Text('导出模拟样例到相册'),
          ),
        ],
      ),
    );
  }
}
