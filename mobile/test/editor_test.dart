import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paiclip/core/ai.dart';
import 'package:paiclip/core/ff.dart';
import 'package:paiclip/core/models.dart';
import 'package:paiclip/core/net.dart';
import 'package:paiclip/core/pipeline.dart';
import 'package:paiclip/core/render.dart';
import 'package:paiclip/core/store.dart';
import 'package:paiclip/core/thai.dart';
import 'package:paiclip/state.dart';
import 'package:paiclip/ui/edit.dart';
import 'package:paiclip/ui/kit.dart';
import 'package:paiclip/ui/make.dart';

/// ไม่ใช้ ffmpeg จริง: คำสั่งดึงเฟรมได้ภาพจุดเดียว ถ้าตั้ง SHOTS จะใช้ ffmpeg ในเครื่องและเก็บภาพหน้าจอ
final shots = Platform.environment['SHOTS'];

class FakeFF implements FF {
  @override
  Future<String> run(List<Object> args, {void Function(double)? onTime, bool Function()? stop, bool allowFail = false}) async {
    if (shots != null) {
      Process.runSync('ffmpeg', ['-y', '-v', 'error', ...args.map((x) => '$x')]);
    } else {
      File('${args.last}').writeAsBytesSync(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
    }
    return '';
  }
}

late J cfg, plan;
// จำลองคำตอบของบริการ AI
Map<String, String> sentTo = {};
J sent = {};
Object reply = {};
String stop = 'end_turn';
Future<(int, Uint8List, Map<String, String>)> fakeSend(String m, Uri u, Map<String, String> h, List<int>? b) async {
  sentTo = {'url': '$u', ...h};
  sent = jsonDecode(utf8.decode(b!)) as J;
  final t = jsonEncode(reply), ev = [
    {'type': 'message_start', 'message': {}}, {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'thinking', 'thinking': ''}}, {'type': 'ping'},
    for (final x in ['ได้เลย ', t.substring(0, t.length ~/ 2), t.substring(t.length ~/ 2)]) {'type': 'content_block_delta', 'index': 1, 'delta': {'type': 'text_delta', 'text': x}},
    {'type': 'message_delta', 'delta': {'stop_reason': stop}}, {'type': 'message_stop'},
  ];
  return (200, utf8.encode([for (final e in ev) 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n'].join()), <String, String>{});
}

J ln(String text, int clip, double start, [Map more = const {}]) => {'text': text, 'clip': clip, 'start': start, 'label': '', 'number': 0, 'price': false, ...more};

void main() {
  late J got;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final (f, x) in const [('Anuphan', 'Anuphan-Regular'), ('Mitr', 'Mitr-SemiBold'), ('Kanit', 'Kanit-SemiBold')]) {
      await (FontLoader(f)..addFont(Future.value(ByteData.sublistView(File('assets/fonts/$x.ttf').readAsBytesSync())))).load();
    }
    final db = app.db = Store(Directory.systemTemp.createTempSync()), th = Thai.load('assets'), m = Media(FakeFF(), Directory(db.path('work')));
    app.ai = Ai(Net(fakeSend, Duration.zero), () => app.settings);
    app.pipe = Pipeline(db, m, Renderer(m, th, 'assets'), app.ai, app.host, () => app.settings, 'assets');
    J add(String f, int w, int h) => db.add('media', {'file': f, 'thumb': f, 'name': f, 'kind': 'video', 'duration': 12.0, 'w': w, 'h': h, 'audio': true, 'hdr': '', 'scores': [for (var i = 0; i < 24; i++) .5]});
    final a = add('a.mp4', 720, 1280), b = add('b.mp4', 1280, 720);
    for (final x in [a, b]) {
      final f = File(db.path('media', x['file']));
      shots == null ? f.writeAsStringSync('x') : f.writeAsBytesSync(File('$shots/${x['file']}').readAsBytesSync());
    }
    cfg = cleanCfg({'length': 15, 'endcard': false, 'media': [{'id': a['id']}, {'id': b['id']}]});
    plan = {
      'headline': 'พัดลมพกพา ลมแรง', 'theme': 'tag', 'cta': 'กดเลย', 'caption': '', 'hashtags': [], 'angle': '', 'reason': '',
      'lines': [ln('กำลังหาพัดลมพกพาอยู่ใช่ไหม', 0, 1), ln('ปรับแรงลมได้ 3 ระดับ', 1, 2, {'label': 'ปรับ 3 ระดับ', 'number': 1}), {...ln('น้ำหนักเบา พกใส่กระเป๋าได้', 0, 0), 'clip': null}, ln('ราคาเริ่มต้น 199 บาท', 0, 6, {'price': true})],
    };
  });

  Future<void> open(WidgetTester t, {bool recorded = false, Map more = const {}}) async {
    t.view.physicalSize = const Size(1080, 2280);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(AppScope(child: MaterialApp(theme: theme(), scaffoldMessengerKey: messenger, home: EditorPage(plan: plan, cfg: J.from({...cfg, ...more}), product: const {'price_min': 199}, recorded: recorded, action: 'ใช้แบบนี้', onDone: (p) async => got = p))));
    await t.pump();
  }

  Future<void> tap(WidgetTester t, String label) async {
    final f = find.text(label).hitTestable().evaluate().isEmpty ? find.text(label) : find.text(label).hitTestable();
    await t.ensureVisible(f.last);
    await t.pump();
    await t.tap(f.last);
    await t.pump(const Duration(milliseconds: 50));
  }

  Future<void> shot(WidgetTester t, String name) async {
    if (shots == null) return;
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
      await t.pump();
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('$shots/$name.png'));
  }

  Future<List> done(WidgetTester t) async {
    await t.tap(find.text('ใช้แบบนี้'));
    await t.pump(const Duration(milliseconds: 50));
    return got['lines'] as List;
  }

  testWidgets('แบ่ง ทำซ้ำ ลบ เร่งความเร็ว และย้อนกลับ', (t) async {
    await open(t);
    await shot(t, '1-cut');
    await tap(t, 'แบ่งครึ่ง');
    expect((await done(t)).length, 5);
    expect('${got['lines'][0]['text']}${got['lines'][1]['text']}', 'กำลังหาพัดลมพกพาอยู่ใช่ไหม');
    expect(got['lines'][1]['start'], greaterThan(1));
    await t.tap(find.byTooltip('ย้อนกลับ'));
    await t.pump();
    expect((await done(t)).length, 4);
    await tap(t, 'ทำซ้ำ');
    await tap(t, 'ลบ');
    await tap(t, '1.5×');
    final l = await done(t);
    expect([l.length, l[0]['speed'], l[2]['clip'] != null], [4, 1.5, true]);
    expect(find.byTooltip('เล่น'), findsOneWidget);
  });

  testWidgets('ใส่ลูกเล่นทีละฉากและทุกฉาก', (t) async {
    await open(t);
    await t.tap(find.bySemanticsLabel(RegExp('^ฉากที่ 2')).first);
    await t.pump();
    await tap(t, 'เปลี่ยนฉาก');
    await tap(t, 'ละลาย');
    // ลองเล่นแล้วต้องยังเลือกฉากเดิมอยู่
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    await tap(t, 'ฟิลเตอร์');
    expect(find.text('ฉากที่ 2'), findsOneWidget);
    await shot(t, '2-grade');
    await tap(t, 'ทุกฉาก');
    await tap(t, 'ขาวดำ');
    final l = await done(t);
    expect([l[0]['trans'], l[1]['trans'], l[1]['grade'], got['style']['grade']], [null, 'fade', null, 'mono']);
    await tap(t, 'สไตล์');
    await tap(t, 'ไวรัล');
    // เล่นไปจนจบคลิป ต้องไม่มีข้อผิดพลาดและหยุดเอง
    await t.pump(const Duration(seconds: 1));
    await done(t);
    await t.tap(find.byTooltip('เล่น'));
    for (var i = 0; i < 200; i++) {
      await t.pump(const Duration(milliseconds: 100));
      if (i == 9) await shot(t, '3-viral');
    }
    expect(find.byTooltip('เล่น'), findsOneWidget);
    await done(t);
    expect([got['style']['sub_style'], got['lines'][1]['trans']], ['hi', null]);
  });

  testWidgets('สติกเกอร์: เพิ่ม ลาก และย้ายไปทั้งคลิป', (t) async {
    await open(t);
    await tap(t, 'สติกเกอร์');
    await shot(t, '4-stickers');
    await tap(t, 'ลดแรง!');
    final c = t.getCenter(find.text('ลดแรง!').first);
    await t.dragFrom(c, const Offset(0, -60));
    await t.pump();
    await shot(t, '5-sticker');
    var l = await done(t);
    expect([l[0]['stickers'].length, (l[0]['stickers'][0]['y'] as double) < .5], [1, true]);
    await tap(t, 'แสดงทั้งคลิป');
    l = await done(t);
    expect([l[0]['stickers'].length, got['stickers'].length], [0, 1]);
    await tap(t, 'ซับ');
    await shot(t, '6-text');
    for (final x in ['คาราโอเกะ', 'ทีละคำ ตัวใหญ่', 'พิมพ์ทีละคำ', 'กล่องสี']) {
      await tap(t, x);
    }
    await tap(t, 'เสียง');
    await tap(t, 'ติ๊ง');
    await done(t);
    expect([got['style']['sub_style'], got['lines'][0]['sfx']], ['box', 'ding']);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('สั่ง AI ตัดต่อด้วย Claude แล้วย้อนกลับ', (t) async {
    addTearDown(() => app.settings.addAll({'claude_key': '', 'writer': 'auto'}));
    await open(t);
    await tap(t, 'สั่ง AI');
    expect(find.textContaining('ใส่ API key'), findsOneWidget);
    app.settings['claude_key'] = 'k';
    await open(t);
    await tap(t, 'ฉาก');
    await tap(t, 'สั่ง AI');
    await t.enterText(find.byType(TextField).first, 'เร็วขึ้น ซูมตอนพูดราคา ตัดฉากที่ 3');
    await shot(t, '8-ai');
    reply = {
      'say': 'ตัดฉากที่ 3 และซูมตอนพูดราคาแล้ว', 'headline': 'พาดหัวใหม่', 'theme': 'zzz', 'style': {'transition': 'mix', 'sub_size': 'xxl', 'music_vol': 9, 'speed': 5},
      'lines': [{'from': 0, 'speed': 1.4, 'fx': 'boom'}, {'from': 1, 'trans': 'fade'}, {'from': 3, 'motion': 'punch', 'stickers': [{'k': 'shape', 'v': 'arrow', 'x': 7}, {'k': 'shape', 'v': 'cat'}]}, {'from': null, 'clip': 1, 'start': 99}, 5],
    };
    await tap(t, 'ให้ AI แก้');
    for (var i = 0; i < 60 && find.textContaining('ตัดฉากที่ 3 และ').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 50));
    }
    await shot(t, '9-ai-done');
    final l = await done(t);
    expect([l.length, l[0]['speed'], l[0]['fx'], l[1]['trans'], l[2]['motion'], l[2]['price'], l[3]['quiet'], l[3]['start']], [4, 1.5, null, 'fade', 'punch', true, true, 11.5]);
    expect([l[2]['stickers'].length, l[2]['stickers'][0]['x'], got['headline'], got['theme'], got['style']], [1, .92, 'พาดหัวใหม่', 'tag', {'transition': 'mix', 'music_vol': 1.5}]);
    // รูปแบบคำขอ
    expect([sentTo['url'], sentTo['x-api-key'], sent['model'], sent['stream'], sent['fallbacks'], sent.containsKey('temperature')], ['https://api.anthropic.com/v1/messages', 'k', 'claude-opus-5-6', true, 'default', false]);
    expect((sent['messages'][0]['content'] as List).where((x) => x['type'] == 'image').length, 12);
    await t.tap(find.byTooltip('ย้อนกลับ'));
    await t.pump();
    expect([(await done(t)).length, got['headline']], [4, 'พัดลมพกพา ลมแรง']);
    expect(got['lines'][2]['text'], 'น้ำหนักเบา พกใส่กระเป๋าได้');
  });

  test('เลือกตัวเขียนบท และคำตอบที่ใช้ไม่ได้', () async {
    addTearDown(() => app.settings.addAll({'claude_key': '', 'gemini_key': '', 'writer': 'auto'}));
    String who(String c, String g, String w) => (app.settings..addAll({'claude_key': c, 'gemini_key': g, 'writer': w})).isEmpty ? '' : app.ai.writer;
    expect([who('', '', 'auto'), who('c', 'g', 'auto'), who('c', 'g', 'gemini'), who('', 'g', 'auto'), who('c', '', 'gemini')], ['', 'claude', 'gemini', 'gemini', '']);
    app.settings['writer'] = 'auto';
    for (final (s, word) in [('refusal', 'ไม่ตอบ'), ('max_tokens', 'ไม่ครบ')]) {
      stop = s;
      await expectLater(app.ai.ask(['x']), throwsA(isA<AppError>().having((e) => e.message, 'message', contains(word))));
    }
    stop = 'end_turn';
    await expectLater(app.ai.transcribe([Uint8List(4)]), throwsA(isA<AppError>().having((e) => e.message, 'message', contains('Gemini'))));
  });

  test('AI แก้คลิปที่อัดเสียงแล้ว และค่าที่ให้ AI ใช้ตรงกับตัวตัดต่อ', () {
    final p = {...plan, 'lines': [for (final (i, l) in (plan['lines'] as List).indexed) {...l as Map, 'take': i}]};
    List<Object?> run(String v, List lines) => [for (final l in Ai.applyEdit(p, {'lines': lines}, v, [12, 12], recorded: true)['lines']) (l['take'], l['text'])];
    final all = [for (final (i, l) in (plan['lines'] as List).indexed) (i, l['text'])];
    expect(run('dub', [{'from': 1}, {'from': 0}]), all);
    expect(run('read', [{'from': 3}, {'from': null, 'text': 'พูดใหม่', 'clip': 0}]), [(3, 'ราคาเริ่มต้น 199 บาท'), (null, '')]);
    expect(run('original', [{'from': 2}, {'from': null, 'text': 'ใหม่'}]), [all[2]]);
    expect(() => run('ai', [{'from': null, 'x': 1}, 5]), returnsNormally);
    expect(styleOptions['transition'], unorderedEquals(transitions.keys));
    expect(styleOptions['motion'], unorderedEquals(motionNames.keys));
    expect(styleOptions['fx'], unorderedEquals(fxNames.keys));
    expect(styleOptions['grade'], unorderedEquals(grades.keys));
    expect(styleOptions['sub_style'], unorderedEquals(subNames.keys));
    expect(styleOptions['music'], unorderedEquals(['auto', 'none', ...tracks.keys]));
    expect([for (final k in styleOptions.keys) if (!defaults.containsKey(k)) k], isEmpty);
  });

  testWidgets('เลือกสไตล์ตัดต่อจากหน้าสร้าง', (t) async {
    t.view.physicalSize = const Size(1080, 4600);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(AppScope(child: MaterialApp(theme: theme(), home: const Scaffold(body: MakePage()))));
    await t.pump();
    await tap(t, 'ละมุน');
    expect([app.cfg['fx'], app.cfg['transition'], app.cfg['motion']], ['glow', 'fade', 'zoomin']);
    await shot(t, '7-make');
  });

  testWidgets('คลิปที่พากย์ทับแล้วแก้ลำดับไม่ได้', (t) async {
    await open(t, recorded: true, more: {'voice': 'dub'});
    await tap(t, 'แบ่งครึ่ง');
    await tap(t, 'ลบ');
    await tap(t, 'ไปถัดไป');
    final l = await done(t);
    expect([l.length, for (final x in l) x['take']], [4, 0, 1, 2, 3]);
    await t.pump(const Duration(seconds: 5));
  });
}
