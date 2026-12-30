import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'models.dart';

/// ที่เก็บข้อมูลแบบไฟล์ JSON ต่อชนิด เขียนแบบสลับไฟล์เพื่อไม่ให้พังเมื่อแอปถูกปิดกลางคัน
class Store {
  final Directory root;
  final _d = <String, Map<String, J>>{};
  void Function()? onChange;
  static const kinds = ['media', 'product', 'job', 'clip', 'recipe', 'track', 'voice'];

  Store(this.root) {
    for (final x in ['db', 'media', 'clips', 'work', 'cache', 'music', 'rec']) {
      Directory('${root.path}/$x').createSync(recursive: true);
    }
    for (final k in kinds) {
      _d[k] = {};
      for (final f in [File('${root.path}/db/$k.json'), File('${root.path}/db/$k.bak')]) {
        try {
          if (!f.existsSync()) continue;
          _d[k] = {for (final x in jsonDecode(f.readAsStringSync()) as List) x['id'] as String: J.from(x as Map)};
          break;
        } catch (_) {}
      }
    }
  }

  String path(String dir, [String? name]) => name == null ? '${root.path}/$dir' : '${root.path}/$dir/$name';
  static String newId() => '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 30).toRadixString(36)}';

  void _save(String k) {
    final f = File('${root.path}/db/$k.json'), t = File('${root.path}/db/$k.tmp')..writeAsStringSync(jsonEncode(_d[k]!.values.toList()), flush: true);
    if (f.existsSync()) f.copySync('${root.path}/db/$k.bak');
    t.renameSync(f.path);
    onChange?.call();
  }

  J add(String k, Map body, {String? id}) {
    final x = <String, dynamic>{...body, 'id': id ?? newId(), 'created': DateTime.now().millisecondsSinceEpoch};
    _d[k]![x['id']] = x;
    _save(k);
    return x;
  }

  J? get(String k, String? id) => _d[k]![id];
  List<J> all(String k) => _d[k]!.values.toList()..sort((a, b) => (b['created'] as int).compareTo(a['created'] as int));

  J? patch(String k, String id, Map change, {bool save = true}) {
    final x = _d[k]![id];
    if (x == null) return null;
    x.addAll(change.cast());
    save ? _save(k) : onChange?.call();
    return x;
  }

  void remove(String k, String id) {
    final x = _d[k]!.remove(id);
    if (x == null) return;
    final dir = {'media': 'media', 'clip': 'clips', 'track': 'music'}[k];
    if (dir != null) {
      for (final f in ['file', 'thumb']) {
        if (x[f] != null) _rm(File(path(dir, x[f])));
      }
    }
    if (k == 'job') _rm(Directory(path('rec', id)));
    _save(k);
  }

  static void _rm(FileSystemEntity f) {
    if (f.existsSync()) f.deleteSync(recursive: true);
  }

  int size() => root.listSync(recursive: true).whereType<File>().fold(0, (a, f) => a + f.lengthSync());
}
