import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'core/ai.dart';
import 'core/ff.dart';
import 'core/models.dart';
import 'core/net.dart';
import 'core/pipeline.dart';
import 'core/render.dart';
import 'core/store.dart';
import 'core/thai.dart';

class KitFF implements FF {
  @override
  Future<String> run(List<Object> args, {void Function(double)? onTime, bool Function()? stop, bool allowFail = false}) async {
    final done = Completer<FFmpegSession>();
    final s = await FFmpegKit.executeWithArgumentsAsync(
        ['-hide_banner', '-nostdin', '-y', for (final a in args) '$a'], done.complete, null, onTime == null ? null : (x) => onTime(x.getTime() / 1000));
    final t = stop == null
        ? null
        : Timer.periodic(const Duration(milliseconds: 300), (_) {
            if (stop()) FFmpegKit.cancel(s.getSessionId());
          });
    try {
      final r = await done.future, code = await r.getReturnCode(), log = await r.getAllLogsAsString() ?? '';
      if (stop?.call() ?? false) throw Canceled();
      if (!allowFail && !ReturnCode.isSuccess(code)) {
        final l = log.trim().split('\n');
        throw AppError('ประมวลผลวิดีโอไม่สำเร็จ: ${l.skip(l.length > 3 ? l.length - 3 : 0).join(' ')}');
      }
      return log;
    } finally {
      t?.cancel();
    }
  }
}

const native = MethodChannel('paiclip/native');

class PhoneHost implements Host {
  final tts = FlutterTts();
  Future<void>? _last;
  bool _ready = false;

  @override
  Future<void> deviceSpeak(String text, String voice, String path) {
    // เครื่องอ่านในมือถือทำได้ทีละงาน
    final f = (_last ?? Future<void>.value()).catchError((_) {}).then((_) => _speak(text, voice, path));
    _last = f;
    return f;
  }

  Future<void> _speak(String text, String voice, String path) async {
    if (!_ready) {
      if (await tts.isLanguageAvailable('th-TH') != true) throw AppError('มือถือยังไม่มีเสียงภาษาไทย ติดตั้งได้ใน ตั้งค่า > การอ่านออกเสียงข้อความ หรือเลือกเสียง Gemini');
      await tts.setLanguage('th-TH');
      await tts.awaitSynthCompletion(true);
      _ready = true;
    }
    if (voice.isNotEmpty) await tts.setVoice({'name': voice, 'locale': 'th-TH'});
    await tts.synthesizeToFile(text, path, true).timeout(const Duration(seconds: 60), onTimeout: () => throw AppError('เสียงในเครื่องไม่ตอบสนอง ลองใหม่หรือเลือกเสียงอื่น'));
  }

  Future<List<String>> voices() async {
    try {
      final v = await tts.getVoices as List? ?? [];
      return [for (final x in v) if (x is Map && '${x['locale']}'.replaceAll('_', '-').startsWith('th')) '${x['name']}']..sort();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> begin() => _call('begin');
  @override
  Future<void> end(String? m) => _call('end', {'message': m});
  @override
  void update(String title, double p) => _call('update', {'title': title, 'progress': (p * 100).round().clamp(0, 100)});
  static Future<void> _call(String m, [Map? a]) async {
    try {
      await native.invokeMethod(m, a);
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
  }
}

const _secret = {'claude_key', 'gemini_key', 'eleven_key', 'shopee_secret'};
const settingDefaults = {
  'gemini_key': '', 'gemini_model': 'gemini-3.8-flash', 'gemini_tts_model': 'gemini-3.8-flash-tts', 'eleven_key': '', 'eleven_model': 'eleven_v3', 'eleven_voice': '',
  'shopee_app_id': '', 'shopee_secret': '', 'extra_banned': '', 'ask': '1', 'writer': 'auto', 'claude_key': '', 'claude_model': 'claude-opus-5-6',
};

class AppState extends ChangeNotifier {
  late final Store db;
  late final Pipeline pipe;
  late final Ai ai;
  final host = PhoneHost();
  final _safe = const FlutterSecureStorage();
  final settings = {...settingDefaults};
  List<String> deviceVoices = [];
  J cfg = cleanCfg(null);
  int tab = 0, importing = 0;
  List<String> notes = [];
  bool ready = false;

  J? get product => db.get('product', cfg['product_id']);
  Media get media => pipe.media;
  String file(String dir, String name) => db.path(dir, name);

  Future<void> init() async {
    final base = await getApplicationSupportDirectory(), root = Directory('${base.path}/paiclip'), assets = '${base.path}/assets';
    db = Store(root);
    await _copyAssets(assets);
    await FFmpegKitConfig.setFontDirectoryList(['$assets/fonts'], {});
    final th = Thai.load(assets), m = Media(KitFF(), Directory(db.path('work')));
    ai = Ai(Net(), () => settings);
    pipe = Pipeline(db, m, Renderer(m, th, assets), ai, host, () => settings, assets);
    try {
      final d = jsonDecode(File('${root.path}/settings.json').readAsStringSync()) as Map;
      settings.addAll({for (final e in (d['settings'] as Map).entries) if (settingDefaults.containsKey(e.key)) '${e.key}': '${e.value}'});
      cfg = cleanCfg(d['cfg'] as Map);
    } catch (_) {}
    for (final k in _secret) {
      try {
        settings[k] = await _safe.read(key: k) ?? '';
      } catch (_) {}
    }
    (cfg['media'] as List).removeWhere((x) => db.get('media', x['id']) == null);
    db.onChange = notifyListeners;
    deviceVoices = await host.voices();
    ready = true;
    notifyListeners();
    pipe.resume();
    if (Platform.isAndroid) {
      // Android อาจปิดแอประหว่างเปิดกล้อง
      final lost = (await ImagePicker().retrieveLostData()).files;
      if (lost != null) await addMedia([for (final f in lost) (f.path, f.name)]);
    }
  }

  Future<void> _copyAssets(String dir) async {
    const version = '2';
    final mark = File('$dir/version');
    if (mark.existsSync() && mark.readAsStringSync() == version) return;
    final all = (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets().where((a) => RegExp(r'^assets/(words|fonts|music|sfx)').hasMatch(a));
    for (final a in all) {
      final d = await rootBundle.load(a), f = File('$dir/${a.substring(7)}')..parent.createSync(recursive: true);
      f.writeAsBytesSync(d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes));
    }
    mark.writeAsStringSync(version);
  }

  void save() {
    File('${db.root.path}/settings.json').writeAsStringSync(jsonEncode({'settings': {for (final e in settings.entries) if (!_secret.contains(e.key)) e.key: e.value}, 'cfg': cfg}));
    notifyListeners();
  }

  void set(String k, Object v) {
    cfg[k] = v;
    if (k == 'mode') cfg['count'] = v == 'multi' ? 3 : 1;
    if (k == 'engine') cfg['voice_name'] = v == 'gemini' ? geminiVoices.keys.first : v == 'eleven' ? settings['eleven_voice']! : '';
    cfg = cleanCfg(cfg);
    save();
  }

  Future<void> setSettings(Map<String, String> d) async {
    for (final e in d.entries) {
      settings[e.key] = e.value.trim();
      if (_secret.contains(e.key)) await _safe.write(key: e.key, value: e.value.trim());
    }
    save();
  }

  void go(int t) {
    tab = t;
    notifyListeners();
  }

  void useProduct(J? p, [List<String> n = const []]) {
    cfg['product_id'] = p?['id'] ?? '';
    notes = n;
    save();
  }

  /// ดึงสินค้าจากลิงก์ พร้อมรูปและจุดเด่น
  Future<void> addLink(String text) async {
    final (p, n) = await ai.net.product(text, app: settings['shopee_app_id']!, secret: settings['shopee_secret']!);
    final u = p['image_url'];
    if (u is String && u.isNotEmpty) {
      final t = pipe.media.temp('img');
      try {
        final (_, b) = await ai.net.fetch(u, image: true);
        t.writeAsBytesSync(b);
        p['image'] = await pipe.importPicture(t.path);
      } catch (_) {
        n.add('โหลดรูปสินค้าไม่ได้ เลือกรูปเองได้');
      }
      if (t.existsSync()) t.deleteSync();
    }
    if (p['name'] != '' && ai.ready) {
      try {
        p['highlights'] = await ai.highlights(p, await pipe.smallPicture(p));
      } on AppError catch (e) {
        n.add(e.message);
      }
    }
    useProduct(db.add('product', p), n);
  }

  Future<void> addMedia(List<(String, String)> files) async {
    importing += files.length;
    notifyListeners();
    final bad = <String>[];
    for (final (path, name) in files) {
      try {
        final l = name.toLowerCase(), image = RegExp(r'\.(jpe?g|png|webp|heic|heif|gif|bmp)$').hasMatch(l);
        final m = await pipe.importMedia(path, name, image: image);
        (cfg['media'] as List).add({'id': m['id'], 'role': 'auto'});
      } on AppError catch (e) {
        bad.add(e.message);
      } catch (_) {
        bad.add('เปิดไฟล์ $name ไม่ได้');
      } finally {
        importing--;
        save();
      }
    }
    if (bad.isNotEmpty) throw AppError(bad.first);
  }

  Future<File> frameAt(String id, double t) async {
    final m = db.get('media', id)!, f = File(db.path('cache', 'f_${id}_${(t * 10).round()}.jpg'));
    if (!f.existsSync()) await media.frame(db.path('media', m['file']), t, 240, f.path, m);
    return f;
  }

  String cut() {
    final c = cleanCfg(jsonDecode(jsonEncode(cfg)));
    cfg['headline'] = '';
    save();
    return pipe.create(c)['id'];
  }
}

final app = AppState();

/// ให้หน้าจอสร้างใหม่ทุกครั้งที่ข้อมูลเปลี่ยน แม้ถูกประกาศเป็น const
class AppScope extends InheritedNotifier<AppState> {
  AppScope({super.key, required super.child}) : super(notifier: app);
  static void watch(BuildContext c) => c.dependOnInheritedWidgetOfExactType<AppScope>();
}
