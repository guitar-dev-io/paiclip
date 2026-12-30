import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

class AppError implements Exception {
  final String message;
  AppError(this.message);
  @override
  String toString() => message;
}

class Canceled implements Exception {}

/// ตัวรัน ffmpeg: บนมือถือใช้ ffmpeg-kit ตอนทดสอบใช้โปรแกรมในเครื่อง
abstract class FF {
  /// คืน log ทั้งหมด โยน AppError เมื่อไม่สำเร็จ (ยกเว้น allowFail)
  Future<String> run(List<Object> args, {void Function(double seconds)? onTime, bool Function()? stop, bool allowFail = false});
}

const sr = 44100;
const _tone = 'zscale=t=linear:npl=203,format=gbrpf32le,zscale=p=bt709,tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p,';
String tonemap(Map m) => (m['hdr'] ?? '') == '' ? '' : _tone;

Map<String, dynamic> parseProbe(String log) {
  final v = RegExp(r'Stream #.*?Video: (.+)').firstMatch(log)?[1];
  final d = RegExp(r'Duration: (\d+):(\d+):([\d.]+)').firstMatch(log);
  final audio = RegExp(r'Stream #.*?Audio:').hasMatch(log);
  if (v == null && !audio) throw AppError('เปิดไฟล์นี้ไม่ได้ ลองไฟล์ MP4, MOV, JPG หรือ PNG');
  var w = 0, h = 0;
  if (v != null) {
    final m = RegExp(r'(?<![x\d])(\d{2,5})x(\d{2,5})').firstMatch(v.replaceAll(RegExp(r'\b0x[0-9A-Fa-f]+'), ''));
    if (m != null) {
      w = int.parse(m[1]!);
      h = int.parse(m[2]!);
    }
    final r = double.tryParse(RegExp(r'rotation of (-?[\d.]+)').firstMatch(log)?[1] ?? '')?.abs().round();
    if (r == 90 || r == 270) (w, h) = (h, w);
  }
  return {
    'duration': d == null ? 0.0 : int.parse(d[1]!) * 3600 + int.parse(d[2]!) * 60 + double.parse(d[3]!),
    'w': w,
    'h': h,
    'audio': audio,
    'video': v != null,
    'hdr': v == null ? '' : ['arib-std-b67', 'smpte2084'].firstWhere(v.contains, orElse: () => ''),
  };
}

class Media {
  final FF ff;
  final Directory tmp;
  int _n = 0;
  Media(this.ff, this.tmp);

  File temp(String ext) => File('${tmp.path}/t${DateTime.now().microsecondsSinceEpoch}_${_n++}.$ext');

  Future<Map<String, dynamic>> probe(String path) async => parseProbe(await ff.run(['-i', path], allowFail: true));

  Future<void> frame(String src, double t, int w, String dst, Map info) =>
      ff.run([if (t > 0) ...['-ss', t.toStringAsFixed(2)], '-i', src, '-frames:v', 1, '-vf', 'scale=$w:-2,${tonemap(info)}format=yuvj420p', '-q:v', 4, dst]);

  /// คะแนนภาพทุกครึ่งวินาที: คมชัด สว่างพอดี ไม่สั่น
  Future<List<double>> analyze(String src, Map info) async {
    final f = temp('gray');
    try {
      final big = (info['w'] as int) * (info['h'] as int) > 2100000;
      await ff.run([...big ? ['-skip_frame', 'nokey'] : [], '-i', src, '-an', '-vf', 'fps=2,scale=96:160,${tonemap(info)}format=gray', '-f', 'rawvideo', f.path]);
      final p = f.path;
      return await Isolate.run(() => _score(File(p).readAsBytesSync()));
    } finally {
      if (f.existsSync()) f.deleteSync();
    }
  }

  /// ถอดเป็น float32 สเตอริโอ 44.1kHz ลงไฟล์
  Future<String> raw(String src, {double? start, double? dur, double tempo = 1}) async {
    final f = temp('f32');
    await ff.run([
      if (start != null) ...['-ss', start.toStringAsFixed(3)],
      '-i', src, '-vn',
      if (dur != null) ...['-t', dur.toStringAsFixed(3)],
      if ((tempo - 1).abs() > 0.01) ...['-af', 'atempo=${tempo.clamp(0.5, 2.0).toStringAsFixed(3)}'],
      '-ac', 2, '-ar', sr, '-f', 'f32le', f.path,
    ]);
    if (!f.existsSync() || f.lengthSync() < 800) throw AppError('ไม่ได้ยินเสียงในไฟล์นี้');
    return f.path;
  }
}

List<double> _score(Uint8List b) {
  const w = 96, h = 160;
  final n = b.length ~/ (w * h);
  if (n == 0) return [0.5];
  final lap = <double>[], br = <double>[], sh = <double>[];
  for (var f = 0; f < n; f++) {
    final o = f * w * h;
    var l = 0, s = 0, d = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = o + y * w + x;
        s += b[i];
        if (f > 0) d += (b[i] - b[i - w * h]).abs();
        if (y > 0 && x > 0 && y < h - 1 && x < w - 1) l += (4 * b[i] - b[i - 1] - b[i + 1] - b[i - w] - b[i + w]).abs();
      }
    }
    lap.add(l / ((w - 2) * (h - 2)));
    br.add(s / (w * h));
    sh.add(d / (w * h));
  }
  final ref = percentile(lap, 0.9) + 1e-3;
  return [
    for (var i = 0; i < n; i++)
      double.parse((min(1.2, lap[i] / ref) * 0.6 + (1 - pow(min(1, (br[i] - 125).abs() / 125), 2)) * 0.4 - ((sh[i] - 18) / 30).clamp(0, 1) * 0.5).toStringAsFixed(3))
  ];
}

double percentile(List<double> v, double p) {
  if (v.isEmpty) return 0;
  final s = [...v]..sort();
  return s[((s.length - 1) * p).round()];
}

// ---------- เสียง (สเตอริโอสลับช่อง) ทำงานใน isolate ----------
Float32List readRaw(String p) {
  final b = File(p).readAsBytesSync();
  return b.buffer.asFloat32List(b.offsetInBytes, b.length ~/ 8 * 2);
}

void writeRaw(String p, Float32List x) => File(p).writeAsBytesSync(x.buffer.asUint8List(x.offsetInBytes, x.lengthInBytes));

(List<double>, List<bool>) voiced(Float32List x, int hop, [double rel = 0.04]) {
  final n = x.length ~/ 2 ~/ hop, r = List.filled(n, 0.0);
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    for (var k = i * hop * 2; k < (i + 1) * hop * 2; k += 2) {
      final m = (x[k] + x[k + 1]) / 2;
      s += m * m;
    }
    r[i] = sqrt(s / hop);
  }
  final th = max(percentile(r, 0.95) * rel, 0.003);
  return (r, [for (final v in r) v > th]);
}

/// ตัดเงียบหัวท้าย เขียนทับไฟล์เดิม คืนความยาววินาที
double trimRaw(String p, [double pad = 0.04]) {
  final x = readRaw(p);
  const hop = sr ~/ 100;
  final (_, v) = voiced(x, hop);
  final a = v.indexOf(true), b = v.lastIndexOf(true);
  if (a < 0) return x.length / 2 / sr;
  final q = (pad * sr).round(), s = max(0, a * hop - q), e = min(x.length ~/ 2, (b + 1) * hop + q);
  final y = Float32List.fromList(Float32List.sublistView(x, s * 2, e * 2));
  writeRaw(p, y);
  return y.length / 2 / sr;
}

/// ช่วงที่มีเสียงพูด เป็นวินาที
List<(double, double)> speechSegments(Float32List x, {double minGap = .35, double minLen = .35, double maxLen = 7, double pad = .08}) {
  final (_, v) = voiced(x, sr ~/ 50, 0.12);
  final segs = <(int, int)>[];
  int? s;
  var gap = 0;
  for (var i = 0; i < v.length; i++) {
    if (v[i]) {
      s ??= i;
      gap = 0;
    } else if (s != null && ++gap * 0.02 >= minGap) {
      segs.add((s, i - gap + 1));
      s = null;
      gap = 0;
    }
  }
  if (s != null) segs.add((s, v.length));
  final total = x.length / 2 / sr, out = <(double, double)>[];
  for (final (i, j) in segs) {
    final a = max(0.0, i * .02 - pad), b = min(total, j * .02 + pad);
    if (b - a < minLen) continue;
    final k = max(1, ((b - a) / maxLen).ceil());
    for (var q = 0; q < k; q++) {
      out.add((a + (b - a) * q / k, a + (b - a) * (q + 1) / k));
    }
  }
  return out;
}

Uint8List wav(Int16List pcm, int rate, int ch) {
  final n = pcm.length * 2, h = ByteData(44);
  void tag(int o, String t) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(o + i, t.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + n, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, ch, Endian.little);
  h.setUint32(24, rate, Endian.little);
  h.setUint32(28, rate * ch * 2, Endian.little);
  h.setUint16(32, ch * 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  h.setUint32(40, n, Endian.little);
  return (BytesBuilder(copy: false)
        ..add(h.buffer.asUint8List())
        ..add(pcm.buffer.asUint8List(pcm.offsetInBytes, n)))
      .toBytes();
}

/// โมโน 14.7kHz สำหรับส่งถอดเสียง
Uint8List smallWav(Float32List x, double a, double b) {
  final s = (a * sr).round(), n = (min(b * sr, x.length / 2) - s) ~/ 3, y = Int16List(max(0, n));
  for (var i = 0; i < n; i++) {
    var v = 0.0;
    for (var k = 0; k < 6; k++) {
      v += x[(s + i * 3) * 2 + k];
    }
    y[i] = (v / 6 * 32767).clamp(-32768, 32767).round();
  }
  return wav(y, sr ~/ 3, 1);
}

double loud(Float32List x, [double target = .11]) {
  const hop = sr ~/ 50;
  final (r, v) = voiced(x, hop);
  var s = 0.0, n = 0;
  for (var i = 0; i < r.length; i++) {
    if (v[i]) {
      s += r[i] * r[i];
      n++;
    }
  }
  return n == 0 ? 1 : min(8, target / max(sqrt(s / n), 1e-4));
}
