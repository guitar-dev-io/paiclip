typedef J = Map<String, dynamic>;

class Look {
  final String id, name, font, head, box, sub, acc, acct, music, display;
  final int r;
  const Look(this.id, this.name, this.font, this.head, this.box, this.sub, this.acc, this.acct, this.r, this.music, this.display);
}

const looks = [
  Look('tag', 'ป้ายเหลือง', 'Kanit SemiBold', '14213A', 'FFE100', 'FFFFFF', 'E4002B', 'FFFFFF', 10, 'bright', 'Kanit'),
  Look('soft', 'การ์ดขาวนุ่ม', 'Mitr SemiBold', '4A3340', 'FFFFFF', 'FFFFFF', 'F7D9DF', '4A3340', 36, 'soft', 'Mitr'),
  Look('tech', 'ไอทีเข้ม', 'Kanit Medium', 'FFFFFF', '101B2D', 'FFFFFF', '39D0FF', '08121F', 4, 'cool', 'Kanit'),
  Look('fresh', 'สดใส', 'Mitr SemiBold', 'FFFFFF', '0A8F5B', 'FFFFFF', 'FFC93C', '173A2A', 28, 'drive', 'Mitr'),
  Look('night', 'ม่วงกลางคืน', 'Mitr SemiBold', 'FFFFFF', '4B2BD6', 'FFFFFF', 'FF7AC6', '2A0F3D', 40, 'cool', 'Mitr'),
  Look('plain', 'เรียบ ไม่มีกล่อง', 'Kanit SemiBold', 'FFFFFF', '', 'FFFFFF', 'FFFFFF', '14213A', 8, 'soft', 'Kanit'),
];
Look lookOf(String? id) => looks.firstWhere((l) => l.id == id, orElse: () => looks.first);

const grades = {
  'none': '',
  'bright': 'eq=brightness=0.04:contrast=1.04:saturation=1.08,',
  'clean': 'colorbalance=rs=-.02:bs=.03,eq=brightness=0.03:contrast=1.06,',
  'warm': 'colorbalance=rs=.05:gs=.01:bs=-.06:rm=.03:bm=-.03,eq=saturation=1.05,',
  'vivid': 'eq=contrast=1.1:saturation=1.25,',
};
const tracks = {'soft': 'นุ่มๆ อบอุ่น', 'bright': 'สดใส เดินเพลิน', 'drive': 'เร็ว กระฉับกระเฉง', 'cool': 'เท่ ไอที'};

const defaults = <String, Object>{
  'brief': '', 'mode': 'voice', 'voice': 'ai', 'engine': 'device', 'voice_name': '', 'speed': 1.1, 'count': 1, 'length': 20,
  'theme': 'auto', 'headline': '', 'closing': '', 'head': true, 'subs': true, 'labels': true, 'numbers': true, 'price_tag': true, 'endcard': true, 'backdrop': false,
  'music': 'auto', 'music_vol': 0.7, 'sfx': 'light', 'review': true, 'fit': 'auto', 'grade': 'none', 'learn': false, 'cut_flubs': true, 'transition': 'cut',
};

/// ค่าที่บันทึกไว้อาจมาจากเวอร์ชันเก่า: ชนิดผิดให้กลับเป็นค่าเริ่มต้น
J cleanCfg(Map? c) {
  final o = <String, dynamic>{};
  defaults.forEach((k, d) {
    final v = c?[k];
    o[k] = switch (d) { bool _ => v is bool ? v : d, int _ => v is num ? v.round() : d, double _ => v is num ? v.toDouble() : d, _ => v is String ? v : d };
  });
  o['speed'] = (o['speed'] as double).clamp(.7, 1.6);
  o['length'] = (o['length'] as int).clamp(5, 180);
  o['count'] = o['voice'] == 'original' ? 1 : (o['count'] as int).clamp(1, 8);
  o['media'] = [for (final m in (c?['media'] as List? ?? [])) {'id': '${m['id']}', 'role': m['role'] ?? 'auto'}];
  o['product_id'] = '${c?['product_id'] ?? ''}';
  return o;
}

String money(num n) {
  final s = n.toStringAsFixed(n == n.roundToDouble() ? 0 : 2).split('.');
  return '฿${s[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}${s.length > 1 ? '.${s[1]}' : ''}';
}

const statusName = {'queued': 'รอคิว', 'running': 'กำลังทำ', 'review': 'รอคุณตรวจบท', 'record': 'รอเสียงของคุณ', 'done': 'เสร็จแล้ว', 'error': 'ไม่สำเร็จ', 'canceled': 'หยุดแล้ว'};
