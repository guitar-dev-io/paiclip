import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// ตัดคำไทย + วัดความกว้างตัวอักษร
class Thai {
  final Set<String> dict;
  final Map<String, FontInfo> fonts;
  Thai(this.dict, this.fonts);

  static Thai load(String dir) => Thai(File('$dir/words_th.txt').readAsLinesSync().toSet(), {
        for (final (n, f) in const [('Kanit SemiBold', 'Kanit-SemiBold'), ('Kanit Medium', 'Kanit-Medium'), ('Mitr SemiBold', 'Mitr-SemiBold')])
          n: FontInfo(File('$dir/fonts/$f.ttf').readAsBytesSync())
      });

  static final _noBefore = RegExp('[ะาำัิีึืฺุู็่้๊๋์ํ๎ๅๆฯ]'), _noAfter = RegExp('[เแโใไ]');
  static final _tok = RegExp(r'[\u0E01-\u0E4E]+|[A-Za-z0-9][A-Za-z0-9.,%+\-/]*|\s+|.', dotAll: true);

  List<String> words(String t) => [
        for (final m in _tok.allMatches(t))
          if (RegExp(r'^[\u0E01-\u0E4E]').hasMatch(m[0]!)) ..._seg(m[0]!) else m[0]!
      ];

  List<String> _seg(String t) {
    final n = t.length, ok = [for (var i = 0; i <= n; i++) i == 0 || i == n || !_noBefore.hasMatch(t[i]) && !_noAfter.hasMatch(t[i - 1])];
    final cost = List.filled(n + 1, double.infinity), from = List.filled(n + 1, 0), known = List.filled(n + 1, false);
    cost[0] = 0;
    for (var i = 0; i < n; i++) {
      if (!ok[i] || cost[i].isInfinite) continue;
      var first = true;
      for (var j = i + 1; j <= min(n, i + 24); j++) {
        if (!ok[j]) continue;
        final k = dict.contains(t.substring(i, j));
        if (!k && !first) continue;
        final c = cost[i] + (k ? 1 : 3);
        // เท่ากันให้เลือกคำหลังที่สั้นกว่า เพื่อให้คำแรกยาว
        if (c < cost[j] || c == cost[j] && i > from[j]) {
          cost[j] = c;
          from[j] = i;
          known[j] = k;
        }
        first = false;
      }
    }
    final out = <String>[], kn = <bool>[];
    for (var j = n; j > 0; j = from[j]) {
      out.add(t.substring(from[j], j));
      kn.add(known[j]);
    }
    final r = <String>[];
    var prev = true;
    for (var i = out.length - 1; i >= 0; i--) {
      if (!kn[i] && !prev) {
        r.last += out[i];
      } else {
        r.add(out[i]);
      }
      prev = kn[i];
    }
    return r;
  }

  double width(String t, String font, num size) => fonts[font]!.width(t) * size;

  List<String> wrap(String text, String font, num size, num maxw) {
    final out = <String>[];
    var cur = '';
    for (final w in words(text.trim().replaceAll(RegExp(r'\s+'), ' '))) {
      if (cur.isNotEmpty && width((cur + w).trimRight(), font, size) > maxw) {
        out.add(cur.trim());
        cur = w.trimLeft();
      } else {
        cur += w;
      }
    }
    if (cur.trim().isNotEmpty) out.add(cur.trim());
    return out;
  }

  /// ย่อฟอนต์จนพอดีจำนวนบรรทัด
  (List<String>, int) fit(String t, String font, int size, num maxw, int maxLines, [int minSize = 40]) {
    while (true) {
      final l = wrap(t, font, size, maxw);
      if (l.length <= maxLines && l.every((x) => width(x, font, size) <= maxw) || size <= minSize) return (l.take(maxLines).toList(), size);
      size -= 4;
    }
  }

  static int len(String t) => t.replaceAll(RegExp(r'[\s\u0e31\u0e34-\u0e3a\u0e47-\u0e4e]'), '').length;

  /// ซับเป็นท่อนสั้น ไม่ตัดกลางคำ ไม่เหลือท่อนจิ๋ว
  List<String> chunks(String t, String font, num size, num maxw) {
    final l = wrap(t, font, size, maxw);
    if (l.length > 1 && len(l.last) < 7) {
      final a = wrap(t, font, size, min(maxw, width(t, font, size) / l.length * 1.08));
      if (a.length <= l.length + 1 && len(a.last) >= 5) return a;
    }
    return l;
  }
}

/// อ่านความกว้างตัวอักษรจากไฟล์ TTF ในหน่วยเดียวกับที่ libass ใช้
class FontInfo {
  final ByteData d;
  final _t = <String, int>{};
  late final double _scale;
  late final int _hm, _cmap;
  final _c = <int, int>{};
  FontInfo(Uint8List b) : d = ByteData.sublistView(b) {
    for (var i = 0; i < d.getUint16(4); i++) {
      final o = 12 + i * 16;
      _t[String.fromCharCodes(b.sublist(o, o + 4))] = d.getUint32(o + 8);
    }
    final os2 = _t['OS/2']!;
    _scale = 1 / (d.getUint16(os2 + 74) + d.getUint16(os2 + 76));
    _hm = d.getUint16(_t['hhea']! + 34);
    final c = _t['cmap']!;
    var f4 = 0;
    for (var i = 0; i < d.getUint16(c + 2); i++) {
      final o = c + d.getUint32(c + 8 + i * 8);
      if (d.getUint16(o) == 4) f4 = o;
    }
    _cmap = f4;
  }

  int _glyph(int ch) {
    if (ch > 0xffff) return 0;
    final n = d.getUint16(_cmap + 6) ~/ 2, e = _cmap + 14;
    for (var i = 0; i < n; i++) {
      if (ch > d.getUint16(e + i * 2)) continue;
      final st = d.getUint16(e + 2 + n * 2 + i * 2);
      if (ch < st) return 0;
      final delta = d.getUint16(e + 2 + n * 4 + i * 2), ro = e + 2 + n * 6 + i * 2, r = d.getUint16(ro);
      if (r == 0) return (ch + delta) & 0xffff;
      final g = d.getUint16(ro + r + (ch - st) * 2);
      return g == 0 ? 0 : (g + delta) & 0xffff;
    }
    return 0;
  }

  double width(String s) {
    var w = 0;
    for (final r in s.runes) {
      w += _c[r] ??= d.getUint16(_t['hmtx']! + min(_glyph(r), _hm - 1) * 4);
    }
    return w * _scale;
  }
}

// ---------- คำเสี่ยง ----------
const risky = {
  'อ้างผลทางการแพทย์': ['รักษา', 'หายขาด', 'บำบัดโรค', 'ป้องกันโรค', 'ต้านมะเร็ง', 'แทนยา', 'ลดความดัน', 'ลดเบาหวาน'],
  'การันตีผล': ['การันตี', 'รับประกันผล', 'เห็นผล 100', 'เห็นผลทันที', 'ได้ผลจริง 100', 'ปลอดภัย 100', 'ไม่มีผลข้างเคียง'],
  'เปรียบเทียบสูงสุด': ['ดีที่สุด', 'ถูกที่สุด', 'อันดับ 1', 'อันดับหนึ่ง', 'เบอร์ 1', 'ที่สุดในโลก', 'เจ้าเดียว'],
  'รูปร่างและผิว': ['ขาวขึ้น', 'ผิวขาว', 'ลดน้ำหนัก', 'ผอม', 'สลายไขมัน', 'ลดพุง', 'กระชับสัดส่วน'],
  'สินค้าต้องห้าม': ['เกรดมิลเลอร์', 'งานก็อป', 'พนัน', 'บุหรี่ไฟฟ้า'],
};

/// คืน 'คำ: เหตุผล'
List<String> checkText(String t, Map? product, [String extra = '']) {
  final out = <String>[];
  final own = extra.split(RegExp(r'[,\n]')).map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
  ({...risky, 'คำที่คุณกันไว้': own}).forEach((why, ws) => out.addAll(ws.where(t.contains).map((w) => '$w: $why')));
  final ok = [product?['price_min'], product?['price_max']].whereType<num>();
  for (final m in RegExp(r'฿\s*([\d,]+(?:\.\d+)?)|([\d,]+(?:\.\d+)?)\s*บาท').allMatches(t)) {
    final n = double.tryParse((m[1] ?? m[2]!).replaceAll(',', '')) ?? 0;
    if (!ok.any((p) => (p - n).abs() < 1)) out.add('${m[0]!.trim()}: ราคาไม่ตรงกับข้อมูลสินค้า');
  }
  return out;
}
