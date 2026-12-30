// ทดสอบตัวตัดต่อบนคอมพิวเตอร์: dart run tool/engine_test.dart /path/to/ffmpeg [โฟลเดอร์ผลลัพธ์]
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:paiclip/core/ai.dart';
import 'package:paiclip/core/ff.dart';
import 'package:paiclip/core/models.dart';
import 'package:paiclip/core/net.dart';
import 'package:paiclip/core/pipeline.dart';
import 'package:paiclip/core/render.dart';
import 'package:paiclip/core/store.dart';
import 'package:paiclip/core/thai.dart';

class CliFF implements FF {
  final String exe;
  CliFF(this.exe);
  @override
  Future<String> run(List<Object> args, {void Function(double)? onTime, bool Function()? stop, bool allowFail = false}) async {
    final p = await Process.start(exe, ['-hide_banner', '-nostdin', '-y', ...args.map((x) => '$x')]), b = StringBuffer();
    final d = p.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen((t) {
      b.write(t);
      final m = RegExp(r'time=(\d+):(\d+):([\d.]+)').firstMatch(t);
      if (m != null) onTime?.call(int.parse(m[1]!) * 3600 + int.parse(m[2]!) * 60 + double.parse(m[3]!));
      if (stop?.call() ?? false) p.kill();
    }).asFuture();
    p.stdout.drain();
    final c = await p.exitCode;
    await d;
    if (stop?.call() ?? false) throw Canceled();
    if (c != 0 && !allowFail) throw AppError('ffmpeg: ${b.toString().split('\n').reversed.take(6).toList().reversed.join('\n')}\n${args.join(' ')}');
    return '$b';
  }
}

void tone(String path, double secs, [double gap = 0]) {
  final n = (secs * sr).round(), x = Int16List(n * 2);
  for (var i = 0; i < n; i++) {
    final t = i / sr, on = gap == 0 || t % 2 < gap;
    x[i * 2] = x[i * 2 + 1] = on ? (sin(2 * pi * 180 * t) * 9000).round() : 0;
  }
  File(path).writeAsBytesSync(wav(x, sr, 2));
}

class FakeHost implements Host {
  @override
  Future<void> begin() async {}
  @override
  Future<void> end(String? m) async {}
  @override
  void update(String t, double p) {}
  @override
  Future<void> deviceSpeak(String text, String voice, String path) async => tone(path, Thai.len(text) / 9);
}

void check(bool ok, Object? why) {
  if (!ok) {
    stderr.writeln('FAIL $why');
    exit(1);
  }
}

Future<void> main(List<String> a) async {
  final root = Directory(a.length > 1 ? a[1] : Directory.systemTemp.createTempSync().path)..createSync(recursive: true), t = Directory.systemTemp.createTempSync().path;
  final ff = CliFF(a[0]), db = Store(root), th = Thai.load('assets'), media = Media(ff, Directory(db.path('work')));
  check(th.words('ของขวัญน่ารักให้เพื่อนร่วมงาน').join('|') == 'ของขวัญ|น่ารัก|ให้|เพื่อนร่วมงาน', th.words('ของขวัญน่ารักให้เพื่อนร่วมงาน'));
  stdout.writeln(th.words('มีร่มกันแดด พัดลมพกพา แท่นวางโทรศัพท์ USB-C ซื้อที่ Shopee ลด 50% ฟหกด่าสว').join('|'));
  final seen = <(String, Object?)>[];
  final cfgS = {'gemini_model': 'g', 'gemini_tts_model': 't', 'eleven_model': 'e'};
  Future<(int, Uint8List, Map<String, String>)> net(String m, Uri u, Map<String, String> h, List<int>? b) async {
    seen.add(('$u', b == null ? null : jsonDecode(utf8.decode(b))));
    (int, Uint8List, Map<String, String>) ok(Object x) => (200, utf8.encode(x is String ? x : jsonEncode(x)), {});
    if (u.host == 's.shopee.co.th') return (302, Uint8List(0), {'location': 'https://shopee.co.th/x-i.11.22?a=1'});
    if (u.host == 'evil.shopee.co.th') return (302, Uint8List(0), {'location': 'http://192.168.1.1/'});
    if (u.host == 'shopee.co.th') return ok('<html>');
    if (u.path == '/graphql') return ok({'data': {'productOfferV2': {'nodes': [{'productName': 'พัดลมพกพา รุ่นมินิ', 'priceMin': '199', 'priceMax': '259', 'commissionRate': '0.12', 'commission': '23.9', 'sales': 107, 'ratingStar': '4.6', 'imageUrl': 'https://cf.susercontent.com/a', 'offerLink': 'https://s.shopee.co.th/z'}]}}});
    if (u.path.endsWith('/voices')) return ok({'id': 'voice_1'});
    if (u.path.endsWith('/interactions')) return ok({'steps': [{'type': 'model_output', 'content': [{'type': 'audio', 'data': base64Encode(File('$t/v.wav').readAsBytesSync())}]}]});
    return ok({'candidates': [{'content': {'parts': [{'text': jsonEncode({'clips': [{'theme': 'night', 'headline': 'ลมแรง พกง่าย', 'cta': 'รีบเลย', 'caption': 'ก', 'hashtags': ['#พัดลม'], 'lines': [{'text': 'พัดลมตัวนี้ปรับได้ 3 ระดับ', 'clip': 0, 'start': 1, 'label': 'ปรับ 3 ระดับ'}, {'text': 'ราคาเริ่มต้น 199 บาท', 'clip': 'x', 'price': true}, 5]}]})}]}}]});
  }

  tone('$t/v.wav', 1.5);
  final ai = Ai(Net(net, Duration.zero), () => cfgS), pipe = Pipeline(db, media, Renderer(media, th, 'assets'), ai, FakeHost(), () => cfgS, 'assets');
  // สินค้าและการรองรับลิงก์
  check(Net.shopeeSign('1', 's', 2, '{}').length == 64, 'sign');
  final (p0, _) = await ai.net.product('ดูสิ https://s.shopee.co.th/abc', app: '1', secret: 's');
  check(p0['price_min'] == 199 && p0['commission_rate'] == 12 && p0['platform'] == 'Shopee', p0);
  for (final bad in ['https://evil.com/shopee.co.th', 'https://evil.shopee.co.th/x', 'ไม่มีลิงก์']) {
    try {
      await ai.net.product(bad);
      check(false, bad);
    } on AppError catch (_) {}
  }
  final pg = Net.parsePage('<meta property="og:title" content="พัดลมพกพา &amp; ที่ชาร์จ | Shopee Thailand"><script type="application/ld+json">{"@type":"Product","offers":{"lowPrice":"99","highPrice":"199"}}</script>');
  check(pg['name'] == 'พัดลมพกพา & ที่ชาร์จ' && pg['price_min'] == 99, pg);
  await ff.run(['-f', 'lavfi', '-i', 'gradients=s=900x900:c0=0x9cc5d9:c1=0xffffff', '-frames:v', 1, '$t/p.png']);
  final p = db.add('product', {...p0, 'highlights': ['ปรับแรงลมได้ 3 ระดับ', 'ชาร์จผ่าน USB-C', 'น้ำหนักเบา พกใส่กระเป๋าได้', 'ตั้งโต๊ะก็ได้ ถือก็ดี'], 'image': await pipe.importPicture('$t/p.png')});
  check(checkText('ราคา 99 บาท การันตี', p).length == 2 && checkText('ราคาเริ่มต้น 199 บาท', p).isEmpty, 'check');
  // วิดีโอหลายชนิด
  Future<J> clip(String n, String src, List<Object> more, [int s = 6]) async {
    await ff.run(['-f', 'lavfi', '-t', s, '-i', src, ...more, '-pix_fmt', 'yuv420p', '$t/$n']);
    return pipe.importMedia('$t/$n', n, image: false);
  }

  final A = await clip('a.mp4', 'gradients=s=720x1280:r=30:c0=0xE8C9A0:c1=0x8A5A33:c2=0x3E6B4F:n=3', []);
  final B = await clip('b.mov', 'mandelbrot=s=1280x720:r=25', [], 4);
  tone('$t/talk.wav', 8, 1.3);
  final T = await clip('talk.mp4', 'gradients=s=720x1280:r=30:c0=orange:c1=teal', ['-i', '$t/talk.wav', '-shortest'], 8);
  final H = await clip('hdr.mp4', 'testsrc2=s=2160x3840:r=30', ['-c:v', 'libx264', '-preset', 'ultrafast', '-color_trc', 'arib-std-b67', '-colorspace', 'bt2020nc', '-color_primaries', 'bt2020'], 2);
  final I = await pipe.importMedia('$t/p.png', 'p.png', image: true);
  for (final m in [A, B, T, H, I]) {
    check(File(db.path('media', m['thumb'])).existsSync(), 'thumb ${m['name']}');
  }
  check((await pipe.smallPicture(p))!.length > 1000, 'picture');
  check(H['hdr'] != '' && T['audio'] == true && I['kind'] == 'image' && A['w'] == 720, [H, T, I]);
  Future<J> wait(String id) async {
    while (const ['queued', 'running'].contains(db.get('job', id)!['status'])) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    return db.get('job', id)!;
  }

  Future<J> go(List<J> ms, Map c) async {
    final j = await wait(pipe.create(cleanCfg({'length': 12, 'product_id': p['id'], 'media': [for (final m in ms) {'id': m['id']}], ...c}))['id']);
    if (j['status'] != 'review') return j;
    pipe.requeue(j['id']);
    return wait(j['id']);
  }

  Future<J> done(String n, J j, [int count = 1]) async {
    check(j['status'] == 'done' && j['clips'].length == count, [n, j['status'], j['error']]);
    for (final id in j['clips']) {
      final c = db.get('clip', id)!, f = db.path('clips', c['file']), q = await media.probe(f);
      check(q['w'] == 1080 && q['h'] == 1920 && ((q['duration'] as double) - c['duration']).abs() < .15 && q['audio'] == true, [n, q, c]);
      stdout.writeln('${n.padRight(9)} ${q['duration']}s ${c['theme']} $f');
    }
    return j;
  }

  // ลูกเล่นตัดต่อ: รันเฉพาะส่วนนี้ด้วยอาร์กิวเมนต์ที่สาม fx
  Future<void> effects() async {
    for (final (id, _, _, x) in presets) {
      await done(id, await go([A, B, I], {'review': false, 'length': 8, ...x}));
    }
    // ทุกทรานซิชัน การเคลื่อนไหว เอฟเฟกต์ สี และซับ ต้องผ่าน ffmpeg และได้จำนวนเฟรมเท่าเดิม
    final names = [transitions.keys.toList(), motionNames.keys.toList(), fxNames.keys.toList(), grades.keys.toList()];
    J line(int i, Map more) => {'text': 'ประโยคทดสอบที่ $i', 'clip': i % 3, 'start': .5, 'label': '', 'number': 0, 'price': false, 'pinned': true, ...more};
    final lines = [
      for (var i = 0; i < names[1].length; i++)
        line(i, {'trans': names[0][i % names[0].length], 'motion': names[1][i], 'fx': names[2][i % names[2].length], 'grade': names[3][i % names[3].length], 'speed': speeds[i % speeds.length], 'flip': i.isEven,
          'stickers': [{'k': 'shape', 'v': shapeNames.keys.elementAt(i % shapeNames.length), 'x': .3, 'y': .5, 's': 1.0, 'r': 20, 'c': 'FFE100', 'a': animNames.keys.elementAt(i % animNames.length)}]}),
    ];
    final plan = {'headline': 'รวมลูกเล่น', 'theme': 'fresh', 'cta': 'กดเลย', 'caption': '', 'hashtags': [], 'angle': '', 'reason': '', 'lines': lines,
      'stickers': [{'k': 'text', 'v': 'ลดแรง!', 'x': .7, 'y': .42, 's': 1.2, 'r': -8.0, 'c': 'FFFFFF', 'bg': 'E4002B', 'a': 'pulse'}], 'style': {'sub_style': 'karaoke', 'endcard': false, 'sfx': 'none'}};
    Future<J> cut(Map plan, Map c) => wait(pipe.create(cleanCfg({'length': 20, 'product_id': p['id'], 'voice': 'none', 'media': [for (final m in [A, B, I]) {'id': m['id']}], ...c}), plan: [plan], stage: 'render')['id']);
    final x = await done('everything', await cut(plan, {})), c = db.get('clip', x['clips'][0])!;
    check((c['duration'] - 20).abs() < .3, c);
    // ฉากไม่มีคำพูดต้องเงียบ ไม่ส่งข้อความว่างไปพากย์
    await done('quiet', await cut({...plan, 'lines': [line(0, {}), line(1, {'text': '', 'quiet': true}), line(2, {})]}, {'voice': 'ai', 'length': 8}));
    // ค้างภาพต่อ และเสียงเดิมที่เร่งความเร็ว
    final h = await done('hold', await cut({...plan, 'lines': [line(0, {'hold': 2.0}), line(1, {'sfx': 'ding'})]}, {'length': 6}));
    check((db.get('clip', h['clips'][0])!['duration'] - 8).abs() < .2, 'hold');
    final f = await done('speed', await wait(pipe.create(cleanCfg({'voice': 'original', 'endcard': false, 'media': [{'id': T['id']}]}), plan: [{...plan, 'stickers': [], 'lines': [{...line(0, {'dur': 2.0, 'speed': 2.0, 'clip': 0})}, {...line(3, {'dur': 2.0, 'speed': .5, 'clip': 0})}]}], stage: 'render')['id']));
    check((db.get('clip', f['clips'][0])!['duration'] - 5).abs() < .2, 'speed');
  }

  if (a.length > 2) {
    await effects();
    stdout.writeln('PASS fx');
    exit(0);
  }

  final all = [A, B, H, I], sw = Stopwatch()..start();
  await done('device', await go(all, {}));
  await done('multi', await go(all, {'mode': 'multi', 'count': 2, 'theme': 'soft', 'review': false, 'sfx': 'full', 'transition': 'flash'}), 2);
  await done('none', await go(all, {'voice': 'none', 'theme': 'plain', 'backdrop': true, 'grade': 'vivid', 'closing': 'อย่าช้า รีบเลย', 'transition': 'dip'}));
  await done('original', await go([T], {'voice': 'original', 'theme': 'fresh'}));
  await done('mix', await go([T], {'voice': 'mix', 'mode': 'fast', 'theme': 'tech'}));
  var j = await go([A], {'voice': 'read'});
  check(j['status'] == 'record', j);
  for (final k in Pipeline.takes(j)) {
    await pipe.saveTake(j['id'], k, '$t/v.wav');
  }
  pipe.requeue(j['id']);
  final rd = await done('read', await wait(j['id']));
  j = await go([A], {'voice': 'dub'});
  check(j['status'] == 'record' && File('${db.path('rec', j['id'])}/0_preview.mp4').existsSync(), j);
  await pipe.saveTake(j['id'], '0_dub', '$t/v.wav');
  pipe.requeue(j['id']);
  await done('dub', await wait(j['id']));
  tone('$t/quiet.wav', 1, .000001);
  try {
    await pipe.saveTake(j['id'], 'x', '$t/quiet.wav');
    check(false, 'quiet');
  } on AppError catch (_) {}
  pipe.remake(db.get('clip', rd['clips'][0])!, {'theme': 'soft', 'closing': 'กดเลย'});
  await done('remake', await wait(db.all('job').first['id']));
  // สลับและลบฉากหลังอัดเสียงแล้ว เสียงต้องตามฉากไป
  final old = jsonDecode(jsonEncode(rd['plan'][0])) as Map, n0 = (old['lines'] as List).length;
  tone('$t/long.wav', 3);
  await pipe.saveTake(rd['id'], '${n0 - 1}', '$t/long.wav');
  File('${db.path('rec', rd['id'])}/${n0 - 1}.m4a').renameSync('${db.path('rec', rd['id'])}/0_${n0 - 1}.m4a');
  pipe.remake(db.get('clip', rd['clips'][0])!, const {}, edited: {...old, 'lines': [{...old['lines'][n0 - 1], 'take': n0 - 1}, {...old['lines'][0], 'take': 0}]});
  final ed = await wait(db.all('job').first['id']), rec = db.path('rec', ed['id']);
  await done('edited', ed);
  check(ed['plan'][0]['lines'].length == 2 && ((await media.probe('$rec/0_0.m4a'))['duration'] as double) > 2.5 && ((await media.probe('$rec/0_1.m4a'))['duration'] as double) < 2, 'takes');
  j = pipe.create(cleanCfg({'length': 60, 'review': false, 'product_id': p['id'], 'media': [{'id': A['id']}]}));
  await Future.delayed(const Duration(seconds: 2));
  pipe.cancel(j['id']);
  check((await wait(j['id']))['status'] == 'canceled', 'cancel');
  cfgS.addAll({'gemini_key': 'k'});
  j = await done('gemini', await go([A, B], {'engine': 'gemini', 'voice_name': await ai.cloneVoice('ฉัน', File('$t/v.wav'), File('$t/v.wav'))}));
  check(j['plan'][0]['theme'] == 'night' && j['plan'][0]['lines'].length == 2 && j['plan'][0]['cta'] == 'รีบเลย', j['plan']);
  check(seen.any((x) => jsonEncode(x.$2).contains('voice_1')) && seen.any((x) => jsonEncode(x.$2).contains('inline_data')), 'requests');
  // ปิดแล้วเปิดใหม่ ข้อมูลต้องอยู่ แม้ไฟล์หลักเสีย
  File(db.path('db', 'clip.json')).writeAsStringSync('{พัง');
  check(Store(root).all('clip').length >= db.all('clip').length - 1 && Directory(db.path('work')).listSync().isEmpty, 'store');
  stdout.writeln('PASS ${sw.elapsed.inSeconds}s');
  exit(0);
}
