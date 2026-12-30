import 'dart:math';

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
  'food': 'colorbalance=rm=.06:bm=-.05,eq=saturation=1.3:contrast=1.06:brightness=0.02,',
  'cool': 'colorbalance=rm=-.05:bm=.07,',
  'teal': 'colorbalance=rs=-.08:bs=.1:rh=.08:bh=-.08,eq=contrast=1.08:saturation=1.08,',
  'film': 'colorbalance=rs=.04:bs=.06:rh=.05:bh=-.06,eq=contrast=0.94:saturation=0.86:brightness=0.02,',
  'vintage': 'colorchannelmixer=rr=.6:rg=.3:rb=.1:gr=.2:gg=.65:gb=.1:br=.15:bg=.25:bb=.45,eq=contrast=0.95:brightness=0.02,',
  'mono': 'hue=s=0,eq=contrast=1.12,',
};
const gradeNames = {'none': 'สีเดิม', 'bright': 'สว่างขึ้น', 'clean': 'สะอาดตา', 'warm': 'อุ่น', 'vivid': 'สีสด', 'food': 'น่ากิน', 'cool': 'เย็น', 'teal': 'ส้มฟ้า', 'film': 'ฟิล์ม', 'vintage': 'เก่าเก็บ', 'mono': 'ขาวดำ'};

// ---------- ลูกเล่นตัดต่อ ----------
/// ชื่อ และชื่อทรานซิชันของ ffmpeg (ว่าง = ไม่ซ้อนสองช็อต)
const transitions = {
  'cut': ('ตัดตรง', ''), 'mix': ('สลับหลายแบบ', ''), 'flash': ('แฟลชขาว', ''), 'dip': ('จางจากดำ', ''), 'fade': ('ละลาย', 'fade'), 'slideleft': ('เลื่อนซ้าย', 'slideleft'), 'slideup': ('เลื่อนขึ้น', 'slideup'),
  'wipeleft': ('ปาดซ้าย', 'wipeleft'), 'circleopen': ('วงกลมเปิด', 'circleopen'), 'zoomin': ('ซูมทะลุ', 'zoomin'), 'pixelize': ('พิกเซล', 'pixelize'), 'hblur': ('เบลอเร็ว', 'hblur'),
};
const mixTrans = ['slideleft', 'zoomin', 'circleopen', 'slideup', 'wipeleft', 'hblur'], mixMotion = ['zoomin', 'left', 'zoomout', 'right'];
const motionNames = {'auto': 'อัตโนมัติ', 'none': 'นิ่ง', 'mix': 'สลับหลายแบบ', 'zoomin': 'ซูมเข้า', 'zoomout': 'ซูมออก', 'left': 'แพนซ้าย', 'right': 'แพนขวา', 'up': 'แพนขึ้น', 'punch': 'กระแทกเข้า', 'pulse': 'เต้นตามจังหวะ', 'shake': 'สั่น', 'swing': 'แกว่ง'};
const fxNames = {'none': 'ไม่มี', 'vignette': 'ขอบมืด', 'glow': 'ฟุ้งละมุน', 'grain': 'เม็ดฟิล์ม', 'glitch': 'กลิตช์', 'vhs': 'เทป VHS', 'cinema': 'แถบหนัง'};
const subNames = {'pop': 'เด้งเข้า', 'karaoke': 'คาราโอเกะ', 'hi': 'เน้นคำที่พูด', 'word': 'ทีละคำ ตัวใหญ่', 'type': 'พิมพ์ทีละคำ', 'box': 'กล่องสี'};
const subPosNames = {'low': 'ล่าง', 'mid': 'กลาง', 'bottom': 'ล่างสุด'}, subY = {'low': 1338, 'mid': 1130, 'bottom': 1520};
const subSizeNames = {'s': 'เล็ก', 'm': 'กลาง', 'l': 'ใหญ่'}, subSize = {'s': 62, 'm': 78, 'l': 98};
const sounds = {'whoosh': 'วูบ', 'pop': 'ป๊อป', 'ding': 'ติ๊ง', 'sparkle': 'วิ้ง'};
const animNames = {'pop': 'เด้งเข้า', 'pulse': 'เต้น', 'wiggle': 'ส่าย', 'spin': 'หมุน', 'slide': 'เลื่อนเข้า', 'none': 'นิ่ง'};
const speeds = [.5, .75, 1.0, 1.25, 1.5, 2.0];
const palette = ['FFFFFF', '14213A', 'FFE100', 'E4002B', 'FF7AC6', '39D0FF', '0A8F5B', 'FF8A00'];

/// ชุดลูกเล่นสำเร็จรูป แตะครั้งเดียวเปลี่ยนทั้งคลิป
const presets = <(String, String, String, Map<String, Object>)>[
  ('plain', 'เรียบ', 'ตัดตรง ไม่มีลูกเล่น', {'transition': 'cut', 'motion': 'auto', 'fx': 'none', 'grade': 'none', 'sub_style': 'pop', 'sub_size': 'm', 'progress_bar': false, 'sfx': 'light'}),
  ('viral', 'ไวรัล', 'เร็ว เน้นคำที่พูด', {'transition': 'mix', 'motion': 'mix', 'fx': 'none', 'grade': 'vivid', 'sub_style': 'hi', 'sub_size': 'l', 'progress_bar': true, 'sfx': 'full'}),
  ('sale', 'ลดราคา', 'แฟลช ภาพเต้น', {'transition': 'flash', 'motion': 'pulse', 'fx': 'none', 'grade': 'vivid', 'sub_style': 'box', 'sub_size': 'l', 'progress_bar': true, 'sfx': 'full'}),
  ('sweet', 'ละมุน', 'ฟุ้ง ละลายช้า', {'transition': 'fade', 'motion': 'zoomin', 'fx': 'glow', 'grade': 'warm', 'sub_style': 'pop', 'sub_size': 'm', 'progress_bar': false, 'sfx': 'light'}),
  ('tech', 'ไอทีล้ำ', 'กลิตช์ พิมพ์ทีละคำ', {'transition': 'pixelize', 'motion': 'punch', 'fx': 'glitch', 'grade': 'teal', 'sub_style': 'type', 'sub_size': 'm', 'progress_bar': true, 'sfx': 'full'}),
  ('cine', 'หนังสั้น', 'แถบดำ สีฟิล์ม', {'transition': 'fade', 'motion': 'zoomin', 'fx': 'cinema', 'grade': 'film', 'sub_style': 'pop', 'sub_size': 's', 'progress_bar': false, 'sfx': 'none'}),
  ('retro', 'ย้อนยุค', 'เทปเก่า คาราโอเกะ', {'transition': 'hblur', 'motion': 'auto', 'fx': 'vhs', 'grade': 'vintage', 'sub_style': 'karaoke', 'sub_size': 'm', 'progress_bar': false, 'sfx': 'light'}),
];

/// สีเน้นของซับและแถบเวลา
String hiColor(Look l, Object? own) => '$own'.length == 6 && int.tryParse('$own', radix: 16) != null ? '$own' : l.id == 'tag' || l.id == 'plain' ? 'FFE100' : l.acc;
String onColor(String h) {
  int c(int i) => int.parse(h.substring(i, i + 2), radix: 16);
  return c(0) * .3 + c(2) * .59 + c(4) * .11 > 150 ? '14213A' : 'FFFFFF';
}

/// ขยาย เลื่อน (สัดส่วนของภาพ) และหมุน (เรเดียน) ของเฟรมที่ [f] จาก [n] เฟรม ตัวอย่างในแอปใช้ค่านี้
(double, double, double, double) motionAt(String id, double f, int n) {
  final p = f / n, t = f / 30;
  return switch (id) {
    'zoomin' => (1 + .14 * p, 0, 0, 0),
    'zoomout' => (1.16 - .14 * p, 0, 0, 0),
    'left' => (1.14, .06 * (2 * p - 1), 0, 0),
    'right' => (1.14, .06 * (1 - 2 * p), 0, 0),
    'up' => (1.14, 0, .06 * (2 * p - 1), 0),
    'punch' => (1 + .35 * pow(max(0, 1 - f / 9), 2), 0, 0, 0),
    'pulse' => (1 + .08 * exp(-7 * (t % .5)), 0, 0, 0),
    'shake' => (1.07, .02 * sin(f * 2.3), .012 * cos(f * 3.1), 0),
    'swing' => (1.12, 0, 0, .035 * sin(4 * t)),
    _ => (1, 0, 0, 0),
  };
}

/// สูตรเดียวกับ [motionAt] ในภาษาของ ffmpeg
const motionExpr = {
  'zoomin': ('(1+.14*P)', '0', '0', ''), 'zoomout': ('(1.16-.14*P)', '0', '0', ''), 'left': ('1.14', '.06*(2*P-1)', '0', ''), 'right': ('1.14', '.06*(1-2*P)', '0', ''), 'up': ('1.14', '0', '.06*(2*P-1)', ''),
  'punch': ('(1+.35*pow(max(0,1-on/9),2))', '0', '0', ''), 'pulse': ('(1+.08*exp(-7*mod(on/30,.5)))', '0', '0', ''), 'shake': ('1.07', '.02*sin(on*2.3)', '.012*cos(on*3.1)', ''), 'swing': ('1.12', '0', '0', '(.035*sin(on/7.5))'),
};

/// ค่ารายฉากที่ AI ใส่ได้ ค่าที่ตัวตัดต่อไม่รู้จักจะถูกทิ้ง
J cleanFx(Map l) {
  final v = l['speed'];
  return {
    if (transitions.containsKey(l['trans']) && l['trans'] != 'mix') 'trans': l['trans'],
    if (motionNames.containsKey(l['motion']) && l['motion'] != 'mix') 'motion': l['motion'],
    if (fxNames.containsKey(l['fx'])) 'fx': l['fx'],
    if (grades.containsKey(l['grade'])) 'grade': l['grade'],
    if (sounds.containsKey(l['sfx'])) 'sfx': l['sfx'],
    if (v is num) 'speed': speeds.reduce((a, b) => (a - v).abs() <= (b - v).abs() ? a : b),
    if (l['hold'] is num) 'hold': (l['hold'] as num).toDouble().clamp(0.0, 5.0),
    for (final k in const ['flip', 'mute']) if (l[k] is bool) k: l[k],
    if (l['stickers'] is List) 'stickers': [for (final s in (l['stickers'] as List).take(4)) ?_sticker(s)],
  };
}

J? _sticker(Object? s) {
  if (s is! Map) return null;
  final text = s['k'] == 'text', v = '${s['v'] ?? ''}'.trim();
  if (text ? v.isEmpty : !shapeNames.containsKey(v)) return null;
  double n(String k, double d, double lo, double hi) => s[k] is num ? (s[k] as num).toDouble().clamp(lo, hi) : d;
  String color(String k, String d) => palette.contains(s[k]) ? s[k] : d;
  return {
    'k': text ? 'text' : 'shape', 'v': v.length > 40 ? v.substring(0, 40) : v, 'x': n('x', .5, .08, .92), 'y': n('y', .52, .08, .92), 's': n('s', 1, .3, 3), 'r': n('r', 0, -180, 180),
    'a': animNames.containsKey(s['a']) ? s['a'] : 'pop', 'c': color('c', text ? 'FFFFFF' : 'FFE100'), if (text) 'bg': s['bg'] == '' ? '' : color('bg', 'E4002B'),
  };
}

/// ค่าทั้งคลิปที่ AI เปลี่ยนได้
const styleOptions = <String, List<Object>>{
  'transition': ['cut', 'mix', 'flash', 'dip', 'fade', 'slideleft', 'slideup', 'wipeleft', 'circleopen', 'zoomin', 'pixelize', 'hblur'],
  'motion': ['auto', 'none', 'mix', 'zoomin', 'zoomout', 'left', 'right', 'up', 'punch', 'pulse', 'shake', 'swing'],
  'fx': ['none', 'vignette', 'glow', 'grain', 'glitch', 'vhs', 'cinema'],
  'grade': ['none', 'bright', 'clean', 'warm', 'vivid', 'food', 'cool', 'teal', 'film', 'vintage', 'mono'],
  'sub_style': ['pop', 'karaoke', 'hi', 'word', 'type', 'box'], 'sub_pos': ['low', 'mid', 'bottom'], 'sub_size': ['s', 'm', 'l'], 'sub_color': ['', ...palette],
  'sfx': ['none', 'light', 'full'], 'music': ['auto', 'none', 'soft', 'bright', 'drive', 'cool'],
  'subs': [true, false], 'head': [true, false], 'labels': [true, false], 'numbers': [true, false], 'price_tag': [true, false], 'backdrop': [true, false], 'progress_bar': [true, false],
};
J cleanStyle(Object? d) => d is! Map
    ? {}
    : {
        for (final e in styleOptions.entries) if (e.value.contains(d[e.key])) e.key: d[e.key],
        if (d['music_vol'] is num) 'music_vol': (d['music_vol'] as num).toDouble().clamp(.1, 1.5),
      };

const shapeNames = {'arrow': 'ลูกศร', 'ring': 'วงเน้น', 'star': 'ดาว', 'heart': 'หัวใจ', 'burst': 'ระเบิด', 'check': 'ถูก', 'cross': 'ผิด', 'bolt': 'สายฟ้า'};

/// เส้นของสติกเกอร์ (คำสั่ง m l b แบบ ASS) ในกรอบกว้าง [size]
String shapePath(String id, num size) {
  String poly(List<num> v) => 'm ${v[0]} ${v[1]} l ${v.skip(2).join(' ')}';
  String spikes(int n, double inner) => poly([
        for (var i = 0; i < n * 2; i++) ...[50 + (i.isEven ? 50 : inner) * sin(pi * i / n), 50 - (i.isEven ? 50 : inner) * cos(pi * i / n)]
      ]);
  // วงในวาดย้อนทางเพื่อให้เป็นรู
  const ring = 'm 50 0 b 78 0 100 22 100 50 b 100 78 78 100 50 100 b 22 100 0 78 0 50 b 0 22 22 0 50 0 m 50 10 b 28 10 10 28 10 50 b 10 72 28 90 50 90 b 72 90 90 72 90 50 b 90 28 72 10 50 10';
  final p = switch (id) {
    'ring' => ring,
    'star' => spikes(5, 21),
    'burst' => spikes(14, 37),
    'heart' => 'm 50 95 b 20 70 0 52 0 29 b 0 10 14 2 26 2 b 37 2 46 9 50 19 b 54 9 63 2 74 2 b 86 2 100 10 100 29 b 100 52 80 70 50 95',
    'check' => poly([0, 55, 14, 40, 37, 63, 86, 10, 100, 24, 37, 92]),
    'cross' => poly([15, 0, 50, 35, 85, 0, 100, 15, 65, 50, 100, 85, 85, 100, 50, 65, 15, 100, 0, 85, 35, 50, 0, 15]),
    'bolt' => poly([58, 0, 15, 56, 44, 56, 34, 100, 85, 38, 54, 38]),
    _ => poly([34, 0, 66, 0, 66, 52, 95, 52, 50, 100, 5, 52, 34, 52]),
  };
  return p.replaceAllMapped(RegExp(r'-?[\d.]+(e-?\d+)?'), (m) => '${(double.parse(m[0]!) * size / 100).round()}');
}
const tracks = {'soft': 'นุ่มๆ อบอุ่น', 'bright': 'สดใส เดินเพลิน', 'drive': 'เร็ว กระฉับกระเฉง', 'cool': 'เท่ ไอที'};

const defaults = <String, Object>{
  'brief': '', 'mode': 'voice', 'voice': 'ai', 'engine': 'device', 'voice_name': '', 'speed': 1.1, 'count': 1, 'length': 20,
  'theme': 'auto', 'headline': '', 'closing': '', 'head': true, 'subs': true, 'labels': true, 'numbers': true, 'price_tag': true, 'endcard': true, 'backdrop': false,
  'music': 'auto', 'music_vol': 0.7, 'sfx': 'light', 'review': true, 'fit': 'auto', 'grade': 'none', 'learn': false, 'cut_flubs': true, 'transition': 'cut',
  'motion': 'auto', 'fx': 'none', 'sub_style': 'pop', 'sub_pos': 'low', 'sub_size': 'm', 'sub_color': '', 'progress_bar': false, 'ai_fx': true,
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
