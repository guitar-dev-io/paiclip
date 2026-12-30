import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'ai.dart';
import 'ff.dart';
import 'models.dart';
import 'render.dart';
import 'store.dart';
import 'thai.dart';

/// สิ่งที่ต้องพึ่งเครื่องจริง
abstract class Host {
  Future<void> deviceSpeak(String text, String voice, String wavPath);
  Future<void> begin();
  void update(String title, double progress);
  Future<void> end(String? doneMessage);
}

class Pipeline {
  final Store db;
  final Media media;
  final Renderer renderer;
  final Ai ai;
  final Host host;
  final Map<String, String> Function() settings;
  final String assets;
  bool _busy = false;
  final _canceled = <String>{};
  Pipeline(this.db, this.media, this.renderer, this.ai, this.host, this.settings, this.assets);
  Thai get th => renderer.th;

  /// เรียกตอนเปิดแอป: งานที่ค้างเพราะแอปถูกปิดจะกลับเข้าคิว
  void resume() {
    for (final j in db.all('job')) {
      if (j['status'] == 'running') db.patch('job', j['id'], {'status': 'queued'});
    }
    for (final d in Directory(db.path('work')).listSync()) {
      d.deleteSync(recursive: true);
    }
    kick();
  }

  J create(J cfg, {List? plan, String stage = 'plan', bool start = true}) {
    final j = db.add('job', {'status': start ? 'queued' : 'hold', 'stage': stage, 'step': 'รอคิว', 'progress': 0.0, 'error': '', 'cfg': cfg, 'plan': plan, 'clips': [], 'notes': []});
    if (start) kick();
    return j;
  }

  void requeue(String id, [Map more = const {}]) {
    _canceled.remove(id);
    db.patch('job', id, {'status': 'queued', 'step': 'รอคิว', 'progress': 0.0, 'error': '', ...more});
    kick();
  }

  void cancel(String id) {
    if (db.get('job', id)?['status'] == 'running') {
      _canceled.add(id);
    } else {
      db.patch('job', id, {'status': 'canceled', 'step': ''});
    }
  }

  Future<void> kick() async {
    if (_busy) return;
    _busy = true;
    String? note;
    try {
      var on = false;
      while (true) {
        final q = db.all('job').where((j) => j['status'] == 'queued');
        if (q.isEmpty) break;
        if (!on) await host.begin();
        on = true;
        note = await _run(q.last['id']);
      }
      if (on) await host.end(note);
    } finally {
      _busy = false;
    }
  }

  Future<String?> _run(String id) async {
    db.patch('job', id, {'status': 'running', 'error': '', 'progress': 0.0, 'step': 'เริ่มงาน'});
    try {
      final s = await _Task(this, id).go();
      if (_canceled.contains(id)) throw Canceled();
      db.patch('job', id, {'status': s, 'progress': s == 'done' ? 1.0 : 0.0, 'step': ''});
      return const {'done': 'คลิปเสร็จแล้ว', 'review': 'บทพร้อมให้ตรวจแล้ว', 'record': 'พร้อมให้อัดเสียงแล้ว'}[s];
    } on Canceled {
      db.patch('job', id, {'status': 'canceled', 'step': ''});
    } on AppError catch (e) {
      db.patch('job', id, {'status': 'error', 'error': e.message, 'step': ''});
      return 'งานหยุดเพราะเกิดปัญหา แตะเพื่อดู';
    } catch (e) {
      db.patch('job', id, {'status': 'error', 'error': 'เกิดข้อผิดพลาดที่ไม่คาดคิด กดลองใหม่ได้ (${cut(e, 120)})', 'step': ''});
      return 'งานหยุดเพราะเกิดปัญหา แตะเพื่อดู';
    } finally {
      _canceled.remove(id);
    }
    return null;
  }

  List<Source> sources(J cfg) {
    final out = <Source>[];
    for (final m in cfg['media'] as List) {
      final d = db.get('media', m['id']);
      if (d != null && File(db.path('media', d['file'])).existsSync()) out.add(Source({...d, 'role': m['role']}, db.path('media', d['file'])));
    }
    if (out.isEmpty) throw AppError('ไม่พบวิดีโอต้นฉบับ อาจถูกลบไปแล้ว');
    return out;
  }

  /// ภาพนิ่งจากทุกวิดีโอ ให้ AI ดูว่าช็อตไหนมีอะไร
  Future<List<(int, double, List<int>)>> frames(List<Source> src, [void Function(double)? progress]) async {
    final out = <(int, double, List<int>)>[], per = (24 ~/ src.length).clamp(2, 6);
    for (var i = 0; i < min(12, src.length); i++) {
      final n = src[i].image ? 1 : per;
      for (var k = 0; k < n; k++) {
        final t = src[i].duration * (k + .5) / n, f = media.temp('jpg');
        await media.frame(src[i].path, t, 384, f.path, src[i].m);
        if (f.existsSync()) {
          out.add((i, t, f.readAsBytesSync()));
          f.deleteSync();
        }
      }
      progress?.call((i + 1) / src.length);
    }
    return out;
  }

  // ---------- นำเข้าไฟล์ ----------
  Future<J> importMedia(String from, String name, {required bool image}) async {
    final id = Store.newId(), i = from.lastIndexOf('.'), ext = i > from.lastIndexOf('/') ? from.substring(i).toLowerCase() : '';
    var path = db.path('media', '$id${image ? '.jpg' : ext.isEmpty ? '.mp4' : ext}');
    try {
      if (image) {
        await media.ff.run(['-i', from, '-frames:v', 1, '-vf', "scale='min(2400,iw)':-2", '-q:v', 2, path]);
      } else {
        await File(from).copy(path);
      }
      final info = await media.probe(path);
      if (info['video'] != true) throw AppError('ไฟล์นี้ไม่มีภาพ');
      if (image) {
        info.addAll({'duration': 0.0, 'audio': false});
      } else if (info['duration'] < .5) {
        throw AppError('วิดีโอสั้นเกินไป');
      }
      await media.frame(path, image ? 0 : min(1.0, info['duration'] / 2), 320, db.path('media', '${id}_t.jpg'), info);
      return db.add('media', {
        ...info, 'kind': image ? 'image' : 'video', 'file': path.split('/').last, 'thumb': '${id}_t.jpg', 'name': cut(name, 100),
        'scores': image ? [] : await media.analyze(path, info),
      }, id: id);
    } catch (_) {
      if (File(path).existsSync()) File(path).deleteSync();
      rethrow;
    }
  }

  Future<J> importTrack(String from, String name) async {
    final id = Store.newId(), f = '$id.m4a';
    await media.ff.run(['-i', from, '-vn', '-c:a', 'aac', '-b:a', '160k', db.path('music', f)]);
    return db.add('track', {'name': cut(name.replaceAll(RegExp(r'\.\w+$'), ''), 50), 'file': f}, id: id);
  }

  Future<String> importPicture(String from) async {
    final f = '${Store.newId()}p.jpg';
    await media.ff.run(['-i', from, '-frames:v', 1, '-vf', "scale='min(1600,iw)':-2", '-q:v', 2, db.path('media', f)]);
    return f;
  }

  Future<List<int>?> smallPicture(Map? p, [int w = 768]) async {
    final f = p?['image'];
    if (f == null || f == '' || !File(db.path('media', f)).existsSync()) return null;
    return small(db.path('media', f), w);
  }

  Future<List<int>> small(String path, [int w = 1080]) async {
    final t = media.temp('jpg');
    await media.frame(path, 0, w, t.path, const {});
    final b = t.readAsBytesSync();
    t.deleteSync();
    return b;
  }

  /// บันทึกเสียงที่อัด (แปลงและตรวจว่ามีเสียงจริง)
  Future<void> saveTake(String job, String name, String from) async {
    final d = Directory(db.path('rec', job))..createSync(recursive: true);
    final r = await media.raw(from);
    try {
      final p = r;
      final dur = await Isolate.run(() {
        final (_, v) = voiced(readRaw(p), sr ~/ 100);
        return v.where((x) => x).length / 100;
      });
      if (dur < .2) throw AppError('ไม่ได้ยินเสียงในไฟล์ อัดใหม่อีกครั้ง');
      await media.ff.run(['-i', from, '-vn', '-c:a', 'aac', '-b:a', '160k', '${d.path}/$name.m4a']);
    } finally {
      File(r).deleteSync();
    }
    db.onChange?.call();
  }

  bool hasTake(String job, String name) => File('${db.path('rec', job)}/$name.m4a').existsSync();

  static bool _mute(Map l) => '${l['text']}'.trim().isEmpty;

  /// เสียงเงียบสำหรับฉากที่ไม่มีคำพูด
  String silence() => (media.temp('f32')..writeAsBytesSync(Uint8List((sr * 1.4).round() * 8))).path;

  static List<String> takes(J job) => job['cfg']['voice'] == 'dub'
      ? [for (var n = 0; n < (job['plan'] as List).length; n++) '${n}_dub']
      : [for (var n = 0; n < (job['plan'] as List).length; n++) for (var i = 0; i < (job['plan'][n]['lines'] as List).length; i++) if (!_mute(job['plan'][n]['lines'][i])) '${n}_$i'];

  /// ทำคลิปใหม่จากบทเดิม
  /// [edited] คือบทจากหน้าตัดต่อ แต่ละประโยคมี take บอกลำดับเสียงอัดเดิม
  void remake(J clip, Map change, {Map? edited}) {
    final j = db.get('job', clip['job']);
    if (j == null) throw AppError('บทของคลิปนี้ถูกลบไปแล้ว สร้างงานใหม่แทน');
    final cfg = cleanCfg({...j['cfg'], ...change, 'count': 1}), plan = jsonDecode(jsonEncode(edited ?? j['plan'][clip['n']]));
    final takes = <int, List<int>>{};
    for (final (i, l) in (plan['lines'] as List).indexed) {
      final t = l.remove('take') ?? (edited == null ? i : null);
      if (t != null) (takes[t] ??= []).add(i);
    }
    if (change['theme'] != null) plan['theme'] = change['theme'];
    if ('${change['closing'] ?? ''}'.isNotEmpty) plan['cta'] = change['closing'];
    final n = create(cfg, plan: [plan], stage: 'render', start: false), from = Directory(db.path('rec', j['id']));
    if (from.existsSync()) {
      final to = Directory(db.path('rec', n['id']))..createSync();
      for (final f in from.listSync().whereType<File>()) {
        final m = RegExp('^${clip['n']}_(\\d+|dub)\\.m4a\$').firstMatch(f.uri.pathSegments.last);
        if (m == null) continue;
        for (final k in m[1] == 'dub' ? ['dub'] : takes[int.parse(m[1]!)] ?? const []) {
          f.copySync('${to.path}/0_$k.m4a');
        }
      }
    }
    requeue(n['id']);
  }

  Future<String> speakFile(String text, String engine, String voice) async {
    final model = engine == 'gemini' ? settings()['gemini_tts_model'] : engine == 'eleven' ? settings()['eleven_model'] : '';
    final f = File(db.path('cache', 'tts_${sha256.convert(utf8.encode('$engine|$model|$voice|$text')).toString().substring(0, 32)}.${engine == 'eleven' ? 'mp3' : 'wav'}'));
    if (!f.existsSync()) {
      final t = File('${f.path}.tmp.wav');
      engine == 'device' ? await host.deviceSpeak(text, voice, t.path) : t.writeAsBytesSync(await ai.speak(text, engine, voice));
      if (!t.existsSync() || t.lengthSync() < 200) throw AppError('ได้ไฟล์เสียงว่าง ลองใหม่หรือเปลี่ยนเสียง');
      t.renameSync(f.path);
    }
    return f.path;
  }
}

class _Task {
  final Pipeline p;
  final String id;
  late final J j = p.db.get('job', id)!, cfg = j['cfg'];
  late final J? product = cfg['product_id'] == '' ? null : p.db.get('product', cfg['product_id']);
  double _last = -1;
  String _step = '';
  _Task(this.p, this.id);

  bool stop() => p._canceled.contains(id);

  void say(String step, double v) {
    if (stop()) throw Canceled();
    if (step == _step && (v - _last).abs() < .01) return;
    _step = step;
    _last = v;
    p.db.patch('job', id, {'step': step, 'progress': v}, save: false);
    p.host.update(step, v);
  }

  void note(String t) {
    final n = List.of(j['notes'] as List);
    if (!n.contains(t)) p.db.patch('job', id, {'notes': [...n, t]});
  }

  List<Source> sources() => p.sources(cfg);

  Future<List<J>> plan() async {
    final src = sources(), durs = [for (final s in src) s.duration], guess = Ai.guessTheme(product);
    say('กำลังดูวิดีโอ', .05);
    if (cfg['voice'] == 'original') return _original(src, durs, guess);
    if (!p.ai.ready) {
      if (product == null) throw AppError('ใส่สินค้าก่อน หรือใส่ API key ของ Claude หรือ Gemini ในหน้าตั้งค่าเพื่อให้ AI เขียนบทจากภาพ');
      note('บทนี้ประกอบจากข้อมูลสินค้า ใส่ API key ของ Claude หรือ Gemini ในหน้าตั้งค่า เพื่อให้ AI เขียนบทและเลือกช็อต');
      return Ai.normalize(Ai.template(cfg, product!, p.th), cfg, durs, guess);
    }
    final frames = await p.frames(src, (v) => say('กำลังดูวิดีโอ', .05 + .3 * v));
    say('AI กำลังเขียนบทและเลือกช็อต', .4);
    return Ai.normalize(await p.ai.writePlan(cfg, product, frames, durs, cfg['learn'] == true ? _winners() : const [], p.settings()['extra_banned'] ?? ''), cfg, durs, guess);
  }

  List<Map> _winners() {
    num score(J c) => (c['commission'] ?? 0) * 100 + (c['views'] ?? 0);
    final c = p.db.all('clip').where((c) => c['posted'] == true && score(c) > 0).toList()..sort((a, b) => score(b).compareTo(score(a)));
    return [for (final x in c.take(3)) {for (final k in ['headline', 'angle', 'theme', 'views', 'commission']) k: x[k]}];
  }

  Future<List<J>> _original(List<Source> src, List<double> durs, String guess) async {
    final segs = <(int, double, double)>[], wavs = <Uint8List>[];
    for (var i = 0; i < src.length; i++) {
      final s = src[i];
      if (s.image || !s.audio || s.role == 'broll') continue;
      final f = await p.media.raw(s.path);
      final (a, w) = await Isolate.run(() {
        final x = readRaw(f), g = speechSegments(x);
        return (g, [for (final (a, b) in g) smallWav(x, a, b)]);
      });
      File(f).deleteSync();
      segs.addAll([for (final (x, y) in a) (i, x, y)]);
      wavs.addAll(w);
    }
    if (segs.isEmpty) throw AppError('ไม่พบเสียงพูดในวิดีโอ เลือกแบบเสียงอื่นได้ที่หัวข้อเสียงพูด');
    var text = [for (final _ in segs) <String, dynamic>{'text': '', 'flub': false}];
    if (p.ai.gemini) {
      say('กำลังถอดเสียงพูด', .3);
      text = await p.ai.transcribe(wavs);
    } else {
      note('ไม่มี Gemini key จึงตัดช่วงเงียบให้ แต่ยังไม่มีซับจากเสียงพูด');
    }
    final lines = <J>[], room = Ai.talkSecs(cfg);
    var total = 0.0;
    for (var i = 0; i < segs.length; i++) {
      final (c, a, b) = segs[i];
      if (text[i]['flub'] == true && cfg['cut_flubs'] == true) continue;
      if (lines.isNotEmpty && total + b - a > room) break;
      lines.add({'text': text[i]['text'], 'clip': c, 'start': a, 'dur': b - a});
      total += b - a;
    }
    if (lines.isEmpty) throw AppError('ทุกช่วงถูกมองว่าพูดผิด ปิดตัวเลือกตัดช่วงพูดผิดแล้วลองใหม่');
    final meta = p.ai.ready && lines.any((l) => l['text'] != '') ? await p.ai.metaFor([for (final l in lines) l['text']], product, cfg) : <String, dynamic>{};
    return Ai.normalize({'clips': [{'headline': product?['name'], ...meta, 'lines': lines}]}, cfg, durs, guess);
  }

  Future<Voices> voices(int n, J plan) async {
    final v = cfg['voice'], rec = p.db.path('rec', id), lines = plan['lines'] as List;
    if (v == 'dub') return Voices(null, await p.media.raw('$rec/${n}_dub.m4a'));
    if (v == 'read') {
      final out = <(String, double)>[];
      for (var i = 0; i < lines.length; i++) {
        if (!p.hasTake(id, '${n}_$i')) {
          if (!Pipeline._mute(lines[i])) throw AppError('ยังไม่มีเสียงของประโยคที่ ${i + 1}');
          out.add((p.silence(), 1.4));
          continue;
        }
        final f = await p.media.raw('$rec/${n}_$i.m4a');
        out.add((f, await Isolate.run(() => trimRaw(f))));
      }
      return Voices(out);
    }
    if (v != 'ai' && v != 'mix') return const Voices();
    var eng = cfg['engine'] as String;
    Future<List<String>> speak(String e, String voice) async {
      final out = List.filled(lines.length, '');
      // เสียงในเครื่องทำทีละประโยค ส่วนออนไลน์ทำพร้อมกันได้ 3
      final step = e == 'device' ? 1 : 3;
      for (var i = 0; i < lines.length; i += step) {
        await Future.wait([for (var k = i; k < min(lines.length, i + step); k++) if (!Pipeline._mute(lines[k])) p.speakFile(lines[k]['text'], e, voice).then((f) => out[k] = f)]);
        if (stop()) throw Canceled();
      }
      return out;
    }

    late List<String> files;
    try {
      files = await speak(eng, cfg['voice_name']);
    } on AppError catch (e) {
      if (eng == 'device') rethrow;
      note('ใช้เสียงในเครื่องแทน เพราะ: ${e.message}');
      files = await speak('device', '');
    }
    Future<List<(String, double)>> load(double tempo) async => [
          for (final f in files)
            await () async {
              if (f.isEmpty) return (p.silence(), 1.4);
              final r = await p.media.raw(f, tempo: tempo);
              return (r, await Isolate.run(() => trimRaw(r)));
            }()
        ];
    final speed = (cfg['speed'] as num).toDouble();
    var out = await load(speed);
    final k = out.fold<double>(0, (a, x) => a + x.$2) / Ai.talkSecs(cfg);
    if (k > 1.08) {
      for (final x in out) {
        File(x.$1).deleteSync();
      }
      out = await load(speed * min(1.25, k));
      if (k > 1.4) note('บทยาวกว่าเวลาที่ตั้งไว้ คลิปจึงยาวกว่าเดิม');
    }
    return Voices(out);
  }

  String? music(J plan, J c) {
    final m = c['music'];
    if (m == 'none') return null;
    final own = p.db.get('track', m);
    if (own != null && File(p.db.path('music', own['file'])).existsSync()) return p.db.path('music', own['file']);
    return '${p.assets}/music/${tracks.containsKey(m) ? m : lookOf(plan['theme']).music}.m4a';
  }

  Future<void> render({bool preview = false}) async {
    final src = sources(), plans = [for (final x in j['plan'] as List) J.from(x as Map)], done = List<String>.from(j['clips'] as List);
    final img = '${product?['image'] ?? ''}';
    for (var n = 0; n < plans.length; n++) {
      if (!preview && n < done.length) continue;
      final tag = plans.length > 1 ? ' ${n + 1}/${plans.length}' : '', plan = plans[n], c = J.from({...cfg, ...?plan['style'] as Map?});
      if (!preview && (cfg['voice'] == 'ai' || cfg['voice'] == 'mix')) say('กำลังพากย์เสียง$tag', .02 + n / plans.length);
      final v = preview ? const Voices() : await voices(n, plan);
      final step = '${preview ? 'กำลังทำภาพให้คุณดูตอนพากย์' : 'กำลังตัดคลิป'}$tag', dst = preview ? '${p.db.path('rec', id)}/${n}_preview.mp4' : p.db.path('clips', '${id}_$n.mp4');
      File(dst).parent.createSync(recursive: true);
      try {
        final dur = await p.renderer.make(
          plan: plan, cfg: preview ? {...c, 'sfx': 'none'} : c, src: src, product: product, picture: img.isEmpty ? null : p.db.path('media', img), voices: v,
          music: preview ? null : music(plan, c), work: p.db.path('work', '${id}_$n'), dst: dst, stop: stop, progress: (q) => say(step, .05 + .95 * (n + q) / plans.length),
        );
        if (preview) continue;
        final thumb = '${id}_$n.jpg';
        await p.media.frame(dst, min(1.2, dur / 2), 480, p.db.path('clips', thumb), const {});
        final all = [plan['headline'], plan['cta'], plan['caption'], for (final l in plan['lines']) '${l['text']} ${l['label']}',
          for (final k in [...?plan['stickers'] as List?, for (final l in plan['lines']) ...?l['stickers'] as List?]) if (k['k'] == 'text') k['v']].join(' ');
        done.add(p.db.add('clip', {
          'job': id, 'n': n, for (final k in ['headline', 'angle', 'theme', 'reason', 'caption', 'hashtags', 'cta']) k: plan[k], 'duration': (dur * 10).round() / 10, 'file': '${id}_$n.mp4', 'thumb': thumb,
          'posted': false, 'views': null, 'commission': null, 'product_name': product?['name'] ?? '', 'link': product?['link'] ?? '', 'warnings': checkText(all, product, p.settings()['extra_banned'] ?? ''),
        })['id']);
        p.db.patch('job', id, {'clips': done});
      } finally {
        for (final f in [...?v.lines?.map((x) => x.$1), if (v.dub != null) v.dub!]) {
          if (File(f).existsSync()) File(f).deleteSync();
        }
      }
    }
  }

  Future<String> go() async {
    final own = cfg['voice'] == 'read' || cfg['voice'] == 'dub';
    if (j['stage'] == 'plan') {
      final x = await plan();
      p.db.patch('job', id, {'plan': x, 'stage': 'voice'});
      if (cfg['review'] == true || own) return 'review';
    }
    if (j['stage'] == 'voice') {
      if (cfg['voice'] == 'dub') await render(preview: true);
      p.db.patch('job', id, {'stage': 'render'});
      if (own) return 'record';
    }
    await render();
    return 'done';
  }
}
