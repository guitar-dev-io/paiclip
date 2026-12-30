import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'ff.dart';
import 'models.dart';
import 'thai.dart';

const vw = 1080, vh = 1920, fps = 30, endSecs = 2.0;

class Line {
  final J l;
  final int f0, f1;
  Line(this.l, this.f0, this.f1);
  double get a => f0 / fps;
  double get b => f1 / fps;
  String get text => l['text'];
}

class Shot {
  final int src, frames;
  final double start;
  final bool punch, head;
  Shot(this.src, this.start, this.frames, this.punch, this.head);
}

class Source {
  final J m;
  final String path;
  Source(this.m, this.path);
  bool get image => m['kind'] == 'image';
  bool get audio => m['audio'] == true;
  double get duration => (m['duration'] as num).toDouble();
  String get role => m['role'] ?? 'auto';
  List<double> get scores => [for (final x in m['scores'] as List? ?? []) (x as num).toDouble()];
}

(List<Line>, int) timeline(List lines, J c, List<double>? voices) {
  final end = c['endcard'] == true ? endSecs : 0.0, room = c['length'] - end;
  late List<double> d;
  if (voices == null) {
    d = [for (final l in lines) (l['dur'] as num?)?.toDouble() ?? max(1.3, Thai.len(l['text']) / 11 + .35)];
    if (!lines.any((l) => l['dur'] != null)) {
      final k = room / d.fold<double>(0, (a, b) => a + b);
      d = [for (final x in d) x * k];
    }
  } else {
    final fast = c['mode'] == 'fast';
    d = [for (final v in voices) v + (fast ? .06 : .16)];
    final spare = room - d.fold<double>(0, (a, b) => a + b);
    if (spare > 0 && !fast) d = [for (final x in d) x + min(.3, spare / d.length)];
  }
  var t = 0;
  final out = <Line>[];
  for (var i = 0; i < lines.length; i++) {
    final n = max(8, (d[i] * fps).round());
    out.add(Line(J.from(lines[i] as Map), t, t + n));
    t += n;
  }
  return (out, t + (end * fps).round());
}

List<Shot> pickShots(List<Line> tl, int total, List<Source> src, J c) {
  final maxLen = {'fast': 1.3, 'hq': 5.0}[c['mode']] ?? 2.8, used = <(int, double, double)>[], shots = <Shot>[], sc = [for (final s in src) s.scores];
  var last = -1;
  double overlap(int i, double a, double b) => used.where((u) => u.$1 == i).fold(0, (t, u) => t + max(0, min(b, u.$3) - max(a, u.$2)));
  (int, double) best(double need, [int? only]) {
    (double, int, double)? top;
    void offer(double v, int i, double a) {
      if (top == null || v > top!.$1) top = (v, i, a);
    }

    for (var i = 0; i < src.length; i++) {
      if (only != null && i != only) continue;
      final s = src[i], pre = s.role == 'main' ? .2 : 0.0;
      if (s.image) {
        offer(.55 - .7 * used.where((u) => u.$1 == i).length - (i == last ? .5 : 0) + pre, i, 0);
        continue;
      }
      final room = max(0.0, s.duration - need);
      for (var k = 0; k <= (room * 2).floor(); k++) {
        final a = min(k / 2, room), seg = sc[i].skip(k).take(max(1, (need * 2).round())).toList();
        final v = seg.isEmpty ? .3 : seg.reduce((x, y) => x + y) / seg.length;
        offer(v - 1.5 * overlap(i, a, a + need) / need - (i == last && src.length > 1 ? .25 : 0) + pre - (s.duration < need ? .4 : 0), i, a);
      }
    }
    return (top!.$2, top!.$3);
  }

  final spans = <(int, int, J?)>[for (final l in tl) (l.f0, l.f1, l.l), if (total > tl.last.f1) (tl.last.f1, total, null)];
  for (final (f0, f1, l) in spans) {
    final fixed = l != null && l['dur'] != null && l['clip'] != null;
    final k = fixed ? 1 : max(1, ((f1 - f0) / fps / maxLen - .15).ceil());
    int at(int j) => f0 + ((f1 - f0) * j / k).round();
    for (var j = 0; j < k; j++) {
      final n = at(j + 1) - at(j), need = n / fps, ci = l?['clip'] as int?;
      late int i;
      late double a;
      if (fixed) {
        (i, a) = (ci!, (l['start'] as num).toDouble());
      } else if (j == 0 && ci != null && ci < src.length) {
        i = ci;
        a = src[i].image ? 0 : min((l!['start'] as num).toDouble(), max(0, src[i].duration - need));
        // ช็อตที่ผู้ใช้เลือกเองไม่ถูกเปลี่ยน
        if (l!['pinned'] != true && overlap(i, a, a + need) > need * .6) (i, a) = best(need, i);
      } else {
        (i, a) = best(need);
      }
      used.add((i, a, a + need));
      shots.add(Shot(i, a, n, shots.isNotEmpty && shots.last.src == i && !shots.last.punch, j == 0 && f0 > 0));
      last = i;
    }
  }
  return shots;
}

List<Object> shotArgs(Shot s, Source src, String dst, J c) {
  final n = s.frames, need = n / fps, m = src.m, grade = grades[c['grade']] ?? '';
  final portrait = (m['w'] as int) > 0 && m['w'] / max(1, m['h'] as int) < .8;
  final blur = c['fit'] == 'blur' || c['fit'] == 'auto' && !portrait;
  final z = s.punch && c['mode'] != 'hq' ? 1.12 : 1.0;
  int even(num x) => (x / 2).round() * 2;
  // ย่อก่อนปรับ HDR เพื่อให้มือถือประมวลผลไหว
  final frame = blur
      ? 'scale=$vw:$vh:force_original_aspect_ratio=decrease:force_divisible_by=2,${tonemap(m)}split[a][b];[a]scale=270:480:force_original_aspect_ratio=increase,crop=270:480,gblur=sigma=14,eq=brightness=-0.12,scale=$vw:$vh[bg];[bg][b]overlay=(W-w)/2:(H-h)/2'
      : 'scale=${even(vw * z)}:${even(vh * z)}:force_original_aspect_ratio=increase,crop=$vw:$vh${m['hdr'] == '' || m['hdr'] == null ? '' : ',${tonemap(m)}null'}';
  final fx = s.head ? {'flash': 'fade=t=in:d=0.16:color=white,', 'dip': 'fade=t=in:d=0.2,'}[c['transition']] ?? '' : '';
  final enc = ['-an', '-frames:v', n, '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', 16, '-pix_fmt', 'yuv420p', '-video_track_timescale', 15360, '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', dst];
  if (src.image) {
    return ['-loop', 1, '-t', (1 / fps).toStringAsFixed(4), '-i', src.path, '-vf',
      "$frame,scale=${vw * 2}:${vh * 2},zoompan=z='1+0.10*on/$n':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=$n:s=${vw}x$vh:fps=$fps,$grade${fx}setsar=1,format=yuv420p", ...enc];
  }
  final avail = max(.05, src.duration - s.start), slow = (need / avail).clamp(1.0, 1.6);
  return [
    if (avail * slow < need - .05) ...['-stream_loop', -1],
    '-ss', s.start.toStringAsFixed(3), '-t', (need / slow + .3).toStringAsFixed(3), '-i', src.path, '-vf',
    'setpts=(PTS-STARTPTS)*${slow.toStringAsFixed(4)},fps=$fps,$frame,$grade${fx}setsar=1,tpad=stop_mode=clone:stop_duration=${need.toStringAsFixed(2)},format=yuv420p', ...enc,
  ];
}

// ---------- ข้อความ ----------
class Ass {
  final ev = <String>[];
  static String _ts(double t) {
    final c = max(0, (t * 100).round());
    String p(int x) => x.toString().padLeft(2, '0');
    return '${c ~/ 360000}:${p(c ~/ 6000 % 60)}:${p(c ~/ 100 % 60)}.${p(c % 100)}';
  }

  static String col(String h) => '&H00${h.substring(4)}${h.substring(2, 4)}${h.substring(0, 2)}&';
  static String esc(String t) => t.replaceAll('\\', '').replaceAll('{', '(').replaceAll('}', ')').replaceAll('\n', ' ');
  static String rrect(num w, num h, num rr) {
    final r = min(rr, min(w / 2, h / 2)), k = r * .45;
    String p(List<num> v) => v.map((x) => x.round()).join(' ');
    return 'm ${p([r, 0])} l ${p([w - r, 0])} b ${p([w - k, 0, w, k, w, r])} l ${p([w, h - r])} b ${p([w, h - k, w - k, h, w - r, h])} l ${p([r, h])} b ${p([k, h, 0, h - k, 0, h - r])} l ${p([0, r])} b ${p([0, k, k, 0, r, 0])}';
  }

  void add(int layer, double a, double b, String tags, String body) {
    if (b - a > .02) ev.add('Dialogue: $layer,${_ts(a)},${_ts(b)},D,,0,0,0,,{$tags}$body');
  }

  void text(int layer, double a, double b, num x, num y, String t, String font, num size, String color, {String fx = '', int an = 5}) =>
      add(layer, a, b, '\\an$an\\pos(${x.round()},${y.round()})\\fn$font\\fs$size\\1c${col(color)}\\bord0\\shad0$fx', esc(t));
  void box(int layer, double a, double b, num x, num y, num w, num h, num r, String color, {String fx = '', int alpha = 0}) =>
      add(layer, a, b, '\\an7\\pos(${x.round()},${y.round()})\\bord0\\shad0\\1c${col(color)}\\1a&H${alpha.toRadixString(16).padLeft(2, '0')}&$fx\\p1', rrect(w, h, r));

  String build() => '''[Script Info]
ScriptType: v4.00+
PlayResX: $vw
PlayResY: $vh
WrapStyle: 2
ScaledBorderAndShadow: yes
YCbCr Matrix: TV.709

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: D,Kanit SemiBold,60,&H00FFFFFF,&H00FFFFFF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,0,0,5,0,0,0,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
${ev.join('\n')}
''';
}

typedef Cue = (double, String);

/// คืน (ASS, เวลาเอฟเฟกต์เสียง, y ของรูปในฉากปิดท้าย)
(String, List<Cue>, int) drawText(Thai th, J plan, List<Line> tl, int total, J c, J? product, bool picture) {
  final look = lookOf(plan['theme']), a = Ass(), cues = <Cue>[], font = look.font, talk = tl.last.b, soft = look.id == 'soft' || look.id == 'plain';
  const line = r'\bord5\blur0.6\3c&H1A1A1A&\shad2\4c&H000000&\4a&H70&';
  final head = plan['headline'] as String;
  if (c['head'] == true && head.isNotEmpty) {
    final (ls, size) = th.fit(head, font, look.box.isEmpty ? 120 : 104, 800, 2, 60);
    final lh = size * .98, w = ls.map((x) => th.width(x, font, size)).reduce(max) + 88, h = lh * ls.length + 40, x = (vw - w) / 2, b = min(talk, max(3.2, talk * .45));
    const y = 250;
    final fx = soft ? r'\fad(350,350)' : r'\fad(0,180)';
    if (look.box.isNotEmpty) {
      if (soft) {
        a.box(4, 0, b, x, y, w, h, look.r, look.box, fx: fx, alpha: 0x14);
      } else {
        a.box(4, 0, .06, x - 70, y, w, h, look.r, look.box, alpha: 0x90);
        a.box(4, .06, .12, x + 18, y, w, h, look.r, look.box, alpha: 0x30);
        a.box(4, .12, b, x, y, w, h, look.r, look.box, fx: fx);
      }
    }
    for (var i = 0; i < ls.length; i++) {
      a.text(5, soft ? 0 : .12, b, vw / 2, y + 20 + lh * (i + .5), ls[i], font, size, look.head, fx: '${look.box.isEmpty ? line : ''}$fx');
    }
    cues.add((.05, soft ? 'sparkle' : 'whoosh'));
  }
  for (final l in tl) {
    final s = l.a, e = l.b;
    if (c['subs'] == true && l.text.isNotEmpty) {
      const size = 78;
      final cs = th.chunks(l.text, font, size, 820), tot = cs.fold<int>(0, (t, x) => t + Thai.len(x) + 1);
      var t = s;
      for (final x in cs) {
        final d = (e - s) * (Thai.len(x) + 1) / tot;
        if (c['backdrop'] == true) {
          final w = th.width(x, font, size) + 56;
          a.box(1, t, t + d, (vw - w) / 2, 1284, w, 108, 18, '000000', alpha: 0x66);
        }
        a.text(3, t, t + d, vw / 2, 1338, x, font, size, look.sub, fx: '${soft ? r'\fad(70,0)' : r'\fscx92\fscy92\t(0,90,\fscx100\fscy100)'}$line');
        t += d;
      }
    }
    final num0 = c['numbers'] == true ? l.l['number'] as int : 0, lab0 = c['labels'] == true ? l.l['label'] as String : '';
    if (num0 > 0 || lab0.isNotEmpty) {
      var x = 72.0;
      const y = 640.0;
      final st = s + .1, e2 = min(e, s + 4);
      String mv(num px, num py) => '\\move(${(px - 60).round()},${py.round()},${px.round()},${py.round()},0,160)\\fad(120,150)';
      void box(num px, num w, num r, String col) => a.add(6, st, e2, '\\an7${mv(px, y)}\\bord0\\shad0\\1c${Ass.col(col)}\\p1', Ass.rrect(w, 96, r));
      void txt(num px, String t, num size, String col) => a.add(7, st, e2, '\\an5${mv(px, y + 48)}\\fn$font\\fs$size\\1c${Ass.col(col)}\\bord0\\shad0', Ass.esc(t));
      if (num0 > 0) {
        box(x, 96, look.r > 20 ? 48 : look.r, look.box.isEmpty ? look.acc : look.box);
        txt(x + 48, '$num0', 62, look.box.isEmpty ? look.acct : look.head);
        x += 108;
      }
      if (lab0.isNotEmpty) {
        final (ls, size) = th.fit(lab0, font, 62, vw - x - 230, 1);
        final w = th.width(ls.first, font, size) + 56;
        box(x, w, look.r, look.acc);
        txt(x + w / 2, ls.first, size, look.acct);
      }
      cues.add((st, 'pop'));
    }
    final p = product?['price_min'] as num?;
    if (l.l['price'] == true && c['price_tag'] == true && p != null) {
      const size = 128, y = 820.0, steps = 10;
      final st = s + .15, w = th.width(money(p.round()), font, size) + 110;
      a.box(6, st, e, (vw - w) / 2, y, w, 170, look.r, look.acc, fx: r'\fad(120,150)');
      if ((product?['price_max'] as num? ?? 0) > p) a.text(7, st, e, vw / 2, y - 44, 'เริ่มต้น', font, 60, 'FFFFFF', fx: r'\fad(120,150)\bord4\3c&H1A1A1A&');
      for (var i = 0; i < steps; i++) {
        final v = p * (1 - pow(1 - (i + 1) / steps, 3)), t0 = st + i * .06, fin = i == steps - 1;
        a.text(7, t0, fin ? e : min(e, t0 + .06), vw / 2, y + 85, money(v.round()), font, size, look.acct, fx: fin ? r'\fad(0,150)' : '');
      }
      cues.add((st + .6, 'ding'));
    }
  }
  var py = 0;
  if (total / fps > talk) {
    final t1 = total / fps + 1, name = '${product?['name'] ?? ''}'.isEmpty ? head : '${product!['name']}', p = product?['price_min'] as num?, q = product?['price_max'] as num?;
    const f = r'\fad(250,0)';
    final ls = th.wrap(name, font, 76, 680).take(2).toList();
    final ch = (picture ? 740 : 40) + ls.length * 78 + (p != null ? 120 : 24), y = picture ? max(260, 1360 - ch - 186) : 640;
    a.box(10, talk, t1, 0, 0, vw, vh, 0, '000000', fx: f, alpha: 0x86);
    a.box(11, talk, t1, 160, y, 760, ch, max(8, look.r), 'FFFFFF', fx: f);
    py = y + 40;
    var yy = py + (picture ? 700 : 0);
    for (final x in ls) {
      a.text(12, talk, t1, 200, yy + 36, x, font, 76, '1A202C', fx: f, an: 4);
      yy += 78;
    }
    if (p != null) a.text(12, talk, t1, 200, yy + 48, '${money(p)}${q != null && q > p ? ' - ${money(q).substring(1)}' : ''}', font, 104, 'D60028', fx: f, an: 4);
    final (cta, size) = th.fit(plan['cta'], font, 100, 660, 1, 60);
    final bare = look.box.isEmpty;
    a.box(11, talk, t1, 160, y + ch + 36, 760, 150, max(8, look.r), bare ? look.acc : look.box, fx: f);
    a.text(12, talk, t1, vw / 2, y + ch + 111, cta.first, font, size, bare ? look.acct : look.head, fx: f);
    cues.addAll([(talk, 'whoosh'), (talk + .35, 'ding')]);
  }
  return (a.build(), cues, py);
}

// ---------- ผสมเสียง (รันใน isolate) ----------
class MixJob {
  final int samples;
  final List<(String, double, double)> voice, bed; // path, เวลาเริ่ม, ความดัง (0 = ปรับอัตโนมัติ)
  final bool levelVoice;
  final String? music;
  final double musicVol, sfxVol;
  final List<(String, double)> sfx;
  final String out;
  MixJob(this.samples, this.voice, this.bed, this.levelVoice, this.music, this.musicVol, this.sfx, this.sfxVol, this.out);
}

/// คืนค่าความดังสูงสุด
double mixAudio(MixJob j) {
  final n = j.samples, out = Float32List(n * 2), voice = Float32List(n * 2);
  void put(Float32List buf, Float32List x, double at, double g, [bool ramp = false]) {
    final o = (at * sr).round() * 2, len = min(x.length, buf.length - o), k = ramp ? min(len ~/ 4, sr * 15 ~/ 1000) : 0;
    for (var i = 0; i < len; i++) {
      final f = i ~/ 2, r = k == 0 ? 1.0 : min(1.0, min(f / k, (len / 2 - f) / k));
      buf[o + i] += x[i] * g * r;
    }
  }

  for (final (p, at, g) in j.voice) {
    final x = readRaw(p);
    put(voice, x, at, g == 0 ? loud(x) : g, g != 0);
  }
  final lv = j.levelVoice ? loud(voice) : 1.0;
  for (final (p, at, g) in j.bed) {
    put(out, readRaw(p), at, g, true);
  }
  const hop = sr ~/ 50;
  final k = (n / hop).ceil(), hot = List.filled(k, false);
  for (var i = 0; i < n * 2; i++) {
    final v = voice[i] * lv;
    out[i] += v;
    if (v.abs() > .02) hot[i ~/ 2 ~/ hop] = true;
  }
  if (j.music != null) {
    final m = readRaw(j.music!);
    var e = 0.0;
    for (final v in m) {
      e += v * v;
    }
    final base = .12 / max(1e-4, sqrt(e / m.length)) * j.musicVol;
    final wide = [for (var i = 0; i < k; i++) hot.sublist(max(0, i - 9), min(k, i + 9)).contains(true) ? 1.0 : 0.0];
    final g = [for (var i = 0; i < k; i++) () {
      final w = wide.sublist(max(0, i - 12), min(k, i + 13));
      return 1 - w.reduce((a, b) => a + b) / w.length * .72;
    }()];
    for (var i = 0; i < n; i++) {
      final q = i / hop, a = q.floor(), b = min(k - 1, a + 1), gg = (g[a] + (g[b] - g[a]) * (q - a)) * base * min(1, (n - i) / (.8 * sr));
      out[i * 2] += m[i * 2 % m.length] * gg;
      out[i * 2 + 1] += m[(i * 2 + 1) % m.length] * gg;
    }
  }
  final cache = <String, Float32List>{};
  for (final (p, at) in j.sfx) {
    put(out, cache[p] ??= readRaw(p), at, j.sfxVol);
  }
  var pk = 0.0;
  for (final v in out) {
    if (v.abs() > pk) pk = v.abs();
  }
  final g = pk > .95 ? .95 / pk : 1.0, pcm = Int16List(n * 2);
  for (var i = 0; i < pcm.length; i++) {
    pcm[i] = (out[i] * g * 32767).round();
  }
  File(j.out).writeAsBytesSync(wav(pcm, sr, 2));
  return pk;
}

class Voices {
  final List<(String, double)>? lines; // ไฟล์ raw และความยาว
  final String? dub;
  const Voices([this.lines, this.dub]);
}

// อยู่นอกคลาสเพื่อไม่ให้ closure พ่วง stop และ progress ไปด้วย
Future<double> _mix(MixJob job) => Isolate.run(() => mixAudio(job));

class Renderer {
  final Media media;
  final Thai th;
  final String assets;
  Renderer(this.media, this.th, this.assets);

  Future<double> make({
    required J plan, required J cfg, required List<Source> src, J? product, String? picture, Voices voices = const Voices(),
    String? music, required String work, required String dst, required bool Function() stop, required void Function(double) progress,
  }) async {
    final dir = Directory(work);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final tmp = <String>[];
    try {
      final (tl, total) = timeline(plan['lines'], cfg, voices.lines?.map((x) => x.$2).toList());
      final shots = pickShots(tl, total, src, cfg), dur = total / fps;
      for (var i = 0; i < shots.length; i++) {
        await media.ff.run(shotArgs(shots[i], src[shots[i].src], '$work/s$i.mp4', cfg), stop: stop);
        progress((i + 1) / shots.length * .55);
      }
      File('$work/list.txt').writeAsStringSync([for (var i = 0; i < shots.length; i++) "file 's$i.mp4'"].join('\n'));
      final pic = cfg['endcard'] == true && picture != null && File(picture).existsSync();
      final (ass, cues, py) = drawText(th, plan, tl, total, cfg, product, pic);
      File('$work/text.ass').writeAsStringSync(ass);

      // เสียง
      final voice = <(String, double, double)>[], bed = <(String, double, double)>[], mode = cfg['voice'];
      if (voices.lines != null) {
        for (var i = 0; i < tl.length; i++) {
          voice.add((voices.lines![i].$1, tl[i].a + .04, 0));
        }
      }
      if (voices.dub != null) voice.add((voices.dub!, 0, 0));
      if (mode == 'mix' || mode == 'original') {
        var t = 0.0;
        for (final s in shots) {
          final m = src[s.src], d = s.frames / fps;
          if (m.audio && m.role != 'broll' && s.start < m.duration - .1) {
            final p = await media.raw(m.path, start: s.start, dur: d);
            tmp.add(p);
            (mode == 'original' ? voice : bed).add((p, t, mode == 'original' ? 1 : .22));
          }
          t += d;
        }
      }
      String? mus;
      if (music != null) tmp.add(mus = await media.raw(music));
      final vol = {'light': .14, 'full': .26}[cfg['sfx']] ?? 0.0, fx = <(String, double)>[], made = <String, String>{};
      if (vol > 0) {
        for (final (t, n) in cues) {
          if (cfg['sfx'] == 'light' && n == 'pop') continue;
          if (made[n] == null) tmp.add(made[n] = await media.raw('$assets/sfx/$n.wav'));
          fx.add((made[n]!, t));
        }
      }
      final job = MixJob((dur * sr).round(), voice, bed, mode == 'original', mus, (cfg['music_vol'] as num).toDouble(), fx, vol, '$work/mix.wav');
      final peak = await _mix(job);
      if (stop()) throw Canceled();

      final hq = cfg['mode'] == 'hq', at = (dur - endSecs).toStringAsFixed(3), pre = pic ? '[v0]' : '';
      var vf = '[0:v]ass=${_q('$work/text.ass')}:fontsdir=${_q('$assets/fonts')}$pre';
      if (pic) {
        vf += ';[2:v]scale=680:680:force_original_aspect_ratio=increase,crop=680:680,setsar=1,format=rgba,fade=t=in:d=0.25:alpha=1,setpts=PTS+$at/TB[p];[v0][p]overlay=200:$py:eof_action=pass';
      }
      if (plan['theme'] == 'soft') vf += ',fade=t=in:d=0.3,fade=t=out:st=${(dur - .35).toStringAsFixed(2)}:d=0.35';
      await media.ff.run([
        '-f', 'concat', '-safe', 0, '-i', '$work/list.txt', '-i', '$work/mix.wav',
        if (pic) ...['-loop', 1, '-framerate', fps, '-t', endSecs, '-i', picture],
        '-filter_complex', '$vf,format=yuv420p[v];[1:a]${peak > 1e-3 ? 'loudnorm=I=-14:TP=-1.5:LRA=11,' : ''}aresample=$sr[a]',
        '-map', '[v]', '-map', '[a]', '-t', dur.toStringAsFixed(3), '-c:v', 'libx264', '-preset', hq ? 'fast' : 'veryfast', '-crf', hq ? 18 : 20, '-profile:v', 'high',
        '-pix_fmt', 'yuv420p', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart', '$work/out.mp4',
      ], stop: stop, onTime: (t) => progress(.55 + .45 * min(1, t / dur)));
      File('$work/out.mp4').renameSync(dst);
      return dur;
    } finally {
      for (final p in tmp) {
        final f = File(p);
        if (f.existsSync()) f.deleteSync();
      }
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  }

  static String _q(String p) => p.replaceAllMapped(RegExp(r"[\\:',\[\] ;]"), (m) => '\\${m[0]}');
}
