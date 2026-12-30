import 'package:flutter_test/flutter_test.dart';
import 'package:paiclip/core/models.dart';
import 'package:paiclip/core/net.dart';
import 'package:paiclip/core/thai.dart';

void main() {
  test('ค่าที่บันทึกไว้ผิดชนิดต้องกลับเป็นค่าเริ่มต้น', () {
    final c = cleanCfg({'length': 'x', 'count': 99, 'speed': 1, 'voice': 'original'});
    expect([c['length'], c['count'], c['speed']], [20, 1, 1.0]);
  });
  test('ราคาในบทต้องตรงกับสินค้า', () {
    expect(checkText('ราคาเริ่มต้น 1,299 บาท', {'price_min': 1299}), isEmpty);
    expect(checkText('เหลือ 99 บาท', {'price_min': 1299}), hasLength(1));
  });
  test('รหัสสินค้าจากลิงก์', () => expect(Net.itemId(Uri.parse('https://shopee.co.th/abc-i.123.456')), '456'));
  // ทดสอบตัดคลิปจริงบนคอมพิวเตอร์: dart run tool/engine_test.dart /path/to/ffmpeg
}
