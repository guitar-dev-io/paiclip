import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:video_player/video_player.dart';
import '../core/ff.dart';
import '../core/models.dart';
import '../core/render.dart';
import '../core/thai.dart';
import '../state.dart';
import 'jobs.dart';
import 'kit.dart';

const _bg = Color(0xFF0D1524), _card = Color(0xFF1C2840), _soft = Color(0xFFC5CEE0);
// ขนาดฟอนต์ของ libass นับรวมหัวท้ายตัวอักษร
const _em = .669;

/// สีภาพแบบใกล้เคียงกับ [grades]
final Map<String, ColorFilter> _filters = {
  'bright': _mat(con: 1.04, sat: 1.08, bri: .04), 'clean': _mat(con: 1.06, bri: .03, b: .015), 'warm': _mat(sat: 1.05, r: .035, b: -.04), 'vivid': _mat(con: 1.1, sat: 1.25), 'food': _mat(con: 1.06, sat: 1.3, bri: .02, r: .03, b: -.03),
  'cool': _mat(r: -.03, b: .04), 'teal': _mat(con: 1.08, sat: 1.08, r: .01, b: .02), 'film': _mat(con: .94, sat: .86, bri: .02, r: .03), 'vintage': _mat(con: .95, sat: .45, bri: .02, r: .06, b: -.07), 'mono': _mat(con: 1.12, sat: 0),
};
ColorFilter _mat({double con = 1, double sat = 1, double bri = 0, double r = 0, double b = 0}) {
  const l = [.299, .587, .114];
  List<double> row(int c, double tint) => [for (var i = 0; i < 3; i++) con * ((i == c ? sat : 0) + (1 - sat) * l[i]), 0, 127.5 * (1 - con) + (bri + tint) * 255];
  return ColorFilter.matrix([...row(0, r), ...row(1, 0), ...row(2, b), 0, 0, 0, 1, 0]);
}

Widget graded(String id, Widget child) => _filters[id] == null ? child : ColorFiltered(colorFilter: _filters[id]!, child: child);

Path toPath(String d) {
  final t = d.split(' '), p = Path();
  var i = 0, op = '';
  double n() => double.parse(t[i++]);
  while (i < t.length) {
    if (RegExp('[mlb]').hasMatch(t[i])) op = t[i++];
    switch (op) {
      case 'm':
        p.moveTo(n(), n());
      case 'l':
        p.lineTo(n(), n());
      default:
        p.cubicTo(n(), n(), n(), n(), n(), n());
    }
  }
  return p..close();
}

class ShapeIcon extends StatelessWidget {
  final String id;
  final Color color, edge;
  final double size, stroke;
  const ShapeIcon(this.id, this.color, this.size, {super.key, this.edge = Colors.transparent, this.stroke = 0});
  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _ShapePainter(this));
}

class _ShapePainter extends CustomPainter {
  final ShapeIcon w;
  _ShapePainter(this.w);
  @override
  void paint(Canvas c, Size s) {
    var p = toPath(shapePath(w.id, 1000)).transform((Matrix4.identity()..scaleByDouble(s.width / 1000, s.width / 1000, 1, 1)).storage);
    p = p.shift(s.center(Offset.zero) - p.getBounds().center);
    if (w.stroke > 0) c.drawPath(p, Paint()..color = w.edge..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round..strokeWidth = w.stroke * 2);
    c.drawPath(p, Paint()..color = w.color);
  }

  @override
  bool shouldRepaint(_ShapePainter o) => o.w.id != w.id || o.w.color != w.color || o.w.size != w.size;
}

/// หน้าตัดต่อ: แก้บทหนึ่งคลิปแล้วส่งกลับทาง [onDone]
class EditorPage extends StatefulWidget {
  final J plan, cfg;
  final J? product;

  /// อัดเสียงไปแล้ว: พากย์ทับแก้ลำดับไม่ได้ ส่วนอ่านตามบทแบ่งประโยคไม่ได้
  final bool recorded;
  final String action;
  final Future<void> Function(J plan) onDone;
  const EditorPage({super.key, required this.plan, required this.cfg, this.product, this.recorded = false, required this.action, required this.onDone});
  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> with SingleTickerProviderStateMixin {
  late J plan = J.from(jsonDecode(jsonEncode(widget.plan)) as Map);
  final undo = <String>[], redo = <String>[];
  final t = ValueNotifier<double>(0);
  late final Ticker ticker = createTicker(_tick);
  final players = <String, VideoPlayerController>{};
  final dead = <String>{};
  Duration? _last;

  /// กำลังลองดูลูกเล่นของฉากเดียว: หยุดที่เวลานี้ และไม่เปลี่ยนฉากที่เลือกอยู่
  double? _until;
  List<Source> src = [];
  List<Line> tl = [];
  List<Shot> shots = [];
  List<int> begin = [];
  int total = 1, at = 0, _shown = -1;
  bool playing = false, all = false, _hit = false, _saved = false;
  String tool = 'cut', error = '', _order = '', _said = '';
  bool _asking = false;
  Map? sel;
  double _s0 = 1, _r0 = 0;

  List get lines => plan['lines'] as List;
  Map get line => lines[at] as Map;
  Map get style => plan['style'] as Map;
  J get c => {...widget.cfg, ...style};
  Thai get th => app.pipe.th;
  Look get look => lookOf(plan['theme']);
  String get voice => widget.cfg['voice'];
  bool get dub => widget.recorded && voice == 'dub';
  bool get read => widget.recorded && voice == 'read';
  bool get own => voice == 'original';
  Shot get shot => shots[_index()];

  @override
  void initState() {
    super.initState();
    plan['style'] ??= <String, dynamic>{};
    plan['stickers'] ??= [];
    for (final (i, l) in lines.indexed) {
      l['stickers'] ??= [];
      if (widget.recorded) l['take'] = i;
    }
    try {
      src = app.pipe.sources(widget.cfg);
      if (src.length != (widget.cfg['media'] as List).length) throw AppError('วิดีโอต้นฉบับบางไฟล์ถูกลบไปแล้ว จึงเปิดหน้าตัดต่อไม่ได้');
      _layout();
      // ตรึงช็อตที่ระบบเลือกไว้ เพื่อให้เห็นและแก้ได้
      for (final (i, l) in lines.indexed) {
        final s = shots.firstWhere((s) => s.line == i);
        if (l['dur'] == null) l.addAll({'clip': s.src, 'start': s.start});
      }
      _layout();
      _show(0);
    } on AppError catch (e) {
      error = e.message;
    }
  }

  @override
  void dispose() {
    ticker.dispose();
    for (final p in players.values) {
      p.dispose();
    }
    stopSound();
    t.dispose();
    super.dispose();
  }

  // ---------- ไทม์ไลน์และการเล่น ----------
  void _layout() {
    final (a, n) = timeline(lines, c, null);
    tl = a;
    total = n;
    shots = pickShots(tl, total, src, c);
    begin = [];
    var f = 0;
    for (final s in shots) {
      begin.add(f);
      f += s.frames;
    }
    at = at.clamp(0, lines.length - 1);
    t.value = min(t.value, total / fps - .01);
  }

  int _index() {
    final f = t.value * fps;
    var i = begin.lastIndexWhere((b) => b <= f + .001);
    return i < 0 ? 0 : i;
  }

  void _tick(Duration d) {
    final dt = _last == null ? 0.0 : (d - _last!).inMicroseconds / 1e6;
    _last = d;
    final n = t.value + dt;
    if (n >= total / fps) {
      _pause();
      return _seek(0);
    }
    if (_until case final u? when n >= u) {
      _pause();
      return _seek(tl[at].a + .01, pick: false);
    }
    t.value = n;
    final l = shot.line;
    if (_until == null && l >= 0 && l != at) setState(() => at = l);
    if (_index() != _shown) _show(_index());
  }

  void _play([double? until]) {
    if (error.isNotEmpty) return;
    _last = null;
    _until = until;
    setState(() => playing = true);
    if (!ticker.isActive) ticker.start();
    _show(_index());
  }

  void _pause() {
    _until = null;
    ticker.stop();
    for (final p in players.values) {
      p.pause();
    }
    if (mounted) setState(() => playing = false);
  }

  void _seek(double v, {bool pick = true}) {
    t.value = v.clamp(0, total / fps - .01);
    setState(() {
      if (pick && shot.line >= 0) at = shot.line;
    });
    _show(_index());
  }

  /// เตรียมวิดีโอของช็อตที่ [i] ให้ตรงตำแหน่ง
  Future<void> _show(int i) async {
    _shown = i;
    final s = shots[i], m = src[s.src];
    if (m.image || dead.contains(m.path)) return;
    var p = players.remove(m.path);
    try {
      if (p == null) {
        p = VideoPlayerController.file(File(m.path), videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
        players[m.path] = p;
        // เปิดพร้อมกันแค่สองไฟล์ มือถือรุ่นเล็กจะได้ไม่ค้าง
        while (players.length > 2) {
          players.remove(players.keys.first)!.dispose();
        }
        await p.initialize();
        await p.setVolume(own || voice == 'mix' ? (s.mute ? 0 : own ? 1 : .3) : 0);
      } else {
        players[m.path] = p;
      }
      if (!mounted || _shown != i || !p.value.isInitialized) return;
      for (final x in players.values) {
        if (x != p) x.pause();
      }
      final r = rateOf(s, m), v = s.start + (t.value - begin[i] / fps) * r;
      await p.setVolume(own || voice == 'mix' ? (s.mute ? 0 : own ? 1 : .3) : 0);
      await p.setPlaybackSpeed(r);
      await p.seekTo(Duration(milliseconds: (v * 1000).round()));
      playing ? await p.play() : await p.pause();
      if (mounted) setState(() {});
    } catch (_) {
      // เล่นไม่ได้ก็ยังตัดต่อด้วยภาพนิ่งได้
      dead.add(m.path);
      players.remove(m.path);
    }
  }

  // ---------- แก้ไข ----------
  void _mark() {
    undo.add(jsonEncode(plan));
    if (undo.length > 60) undo.removeAt(0);
    redo.clear();
  }

  void _do(void Function() f, {bool mark = true, bool play = false}) {
    if (mark) _mark();
    setState(() {
      f();
      _layout();
    });
    if (play) {
      t.value = max(0, tl[at].a - .4);
      _play(tl[at].b - .02);
    } else {
      _show(_index());
    }
  }

  void _back(List<String> from, List<String> to) {
    if (from.isEmpty) return;
    _pause();
    to.add(jsonEncode(plan));
    setState(() {
      plan = J.from(jsonDecode(from.removeLast()) as Map);
      sel = null;
      _layout();
    });
    _show(_index());
  }

  void _pick(int i) {
    _pause();
    setState(() => at = i);
    _seek(tl[i].a, pick: false);
  }

  static const _key = {'transition': 'trans'};
  String _val(String k) => '${(all ? null : line[_key[k] ?? k]) ?? c[k]}';
  void _put(String k, String v) => _do(() {
        if (all) {
          style[k] = v;
          for (final l in lines) {
            l.remove(_key[k] ?? k);
          }
        } else {
          line[_key[k] ?? k] = v;
        }
      }, play: true);
  void _set(String k, Object v) => _do(() => style[k] = v);

  void _split() {
    if (dub || read) return toast('อัดเสียงไปแล้ว จึงแบ่งประโยคไม่ได้');
    final l = line, a = J.from(jsonDecode(jsonEncode(l)) as Map), b = J.from(jsonDecode(jsonEncode(l)) as Map), w = th.words('${l['text']}');
    if (w.length < 2 && l['dur'] == null && l['quiet'] != true) return toast('ประโยคนี้สั้นเกินกว่าจะแบ่ง');
    var k = 0, n = 0;
    final half = Thai.len('${l['text']}') / 2;
    while (k < w.length - 1 && n < half) {
      n += Thai.len(w[k++]);
    }
    a['text'] = w.take(k).join().trim();
    b.addAll({'text': w.skip(k).join().trim(), 'label': '', 'number': 0, 'price': false, 'stickers': [], 'pinned': true});
    if (l['price'] == true) {
      a['price'] = false;
      b['price'] = true;
    }
    final d = l['dur'] as num?;
    if (d != null) {
      if (d < .6) return toast('ฉากนี้สั้นเกินกว่าจะแบ่ง');
      a['dur'] = d / 2;
      b.addAll({'dur': d / 2, 'start': (l['start'] as num) + d / 2});
    } else if (!src[l['clip']].image) {
      final next = (l['start'] as num) + (tl[at].b - tl[at].a) / 2 * speedOf(l);
      if (next < src[l['clip']].duration - .5) b['start'] = next;
    }
    _do(() => lines.replaceRange(at, at + 1, [a, b]));
  }

  Future<(int, double)?> _frames() {
    final list = [for (final (i, s) in src.indexed) for (var k = 0, n = s.image ? 1 : s.duration.ceil().clamp(1, 24); k < n; k++) (i, s.duration * k / n)];
    return sheet<(int, double)>(context, 'เลือกภาพ', (c, _) => [
          GridView.count(crossAxisCount: 4, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: .6, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), children: [
            for (final (i, v) in list) InkWell(onTap: () => Navigator.pop(c, (i, v)), child: Frame('${src[i].m['id']}', v)),
          ]),
        ], tall: true);
  }

  Future<void> _swap() async {
    if (own) return toast('คลิปนี้ใช้เสียงพูดจากวิดีโอ จึงเปลี่ยนภาพไม่ได้ เลื่อนจุดเริ่มแทนได้');
    _pause();
    final x = await _frames();
    if (x != null) _do(() => line.addAll({'clip': x.$1, 'start': x.$2, 'pinned': true}));
  }

  Future<void> _addScene() async {
    if (dub) return toast('พากย์ทับไปแล้ว จึงเพิ่มฉากไม่ได้');
    _pause();
    final x = await _frames();
    if (x == null) return;
    _do(() {
      lines.insert(at + 1, <String, dynamic>{'text': '', 'label': '', 'clip': x.$1, 'start': x.$2, 'pinned': true, 'number': 0, 'price': false, 'quiet': true, 'stickers': [], if (own) 'dur': min(2.0, max(.5, src[x.$1].duration - x.$2))});
      at++;
    });
    _pick(at);
  }

  void _move(int from, int to) {
    if (dub) return toast('พากย์ทับไปแล้ว จึงสลับฉากไม่ได้');
    if (to < 0 || to >= lines.length || from == to) return;
    _do(() {
      lines.insert(to, lines.removeAt(from));
      at = to;
    });
    _pick(at);
  }

  void _addSticker(Map k) {
    _pause();
    _do(() {
      line['stickers'].add(sel = {'x': .5, 'y': .52, 's': 1.0, 'r': 0.0, 'a': 'pop', ...k});
      if (t.value < tl[at].a || t.value > tl[at].b) t.value = tl[at].a;
      t.value = min(tl[at].b - .05, max(t.value, tl[at].a + .3));
    });
  }

  Future<void> _words([Map? k]) async {
    var v = '${k?['v'] ?? ''}';
    _pause();
    final ok = await sheet<bool>(context, k == null ? 'เพิ่มข้อความ' : 'แก้ข้อความ', (_, _) => [Field('', v, (x) => v = x, lines: 2, max: 80, hint: 'พิมพ์ข้อความ')], foot: (c, _) => [Expanded(child: FilledButton(style: yellow, onPressed: () => Navigator.pop(c, true), child: const Text('ใช้ข้อความนี้')))]);
    if (ok != true || v.trim().isEmpty) return;
    k == null ? _addSticker({'k': 'text', 'v': v.trim(), 'c': 'FFFFFF', 'bg': 'E4002B'}) : _do(() => k['v'] = v.trim());
  }

  /// ให้ AI แก้คลิปตามที่พิมพ์ ย้อนกลับได้เหมือนการแก้อื่น
  Future<void> _askAi() async {
    final text = _order.trim();
    if (text.isEmpty) return toast('พิมพ์สิ่งที่อยากให้แก้ก่อน');
    _pause();
    setState(() => _asking = true);
    try {
      final (p, say) = await app.ai.edit(plan, c, widget.product, text, await app.pipe.frames(src), [for (final s in src) s.duration], recorded: widget.recorded);
      if (!mounted) return;
      _mark();
      setState(() {
        plan = p;
        sel = null;
        _order = '';
        _said = say;
        _layout();
        // ฉากที่เปลี่ยนเป็นวิดีโออื่นต้องมีจุดเริ่มเสมอ
        for (final (i, l) in lines.indexed) {
          l['stickers'] ??= [];
          if (l['clip'] == null || l['start'] == null) {
            final s = shots.firstWhere((s) => s.line == i);
            l.addAll({'clip': s.src, 'start': s.start});
          }
        }
        _layout();
      });
      _seek(0);
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  List<Widget> _aiPanel() => app.ai.ready
      ? [
          if (_said.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 4), child: Semantics(liveRegion: true, child: Text('$_said\nไม่ถูกใจกดย้อนกลับด้านบนได้', style: const TextStyle(color: _soft, fontSize: 14)))),
          Theme(data: theme(), child: DefaultTextStyle.merge(style: const TextStyle(color: Colors.white), child: Field('บอก ${app.ai.name} ว่าอยากให้แก้อะไร', _order, (v) => _order = v, lines: 2, max: 1000, hint: 'เช่น ทำให้เร็วขึ้น ซูมตอนพูดราคา ตัดฉากที่ 3 ออก'))),
          const SizedBox(height: 10),
          Busy('ให้ AI แก้', _askAi, filled: true, style: yellow, icon: Icons.auto_fix_high, doing: '${app.ai.name} กำลังแก้ อาจใช้เวลา 1-2 นาที'),
        ]
      : [const Text('ใส่ API key ของ Claude หรือ Gemini ในหน้าตั้งค่าก่อน แล้วพิมพ์สั่งให้ AI ตัดต่อได้เลย', style: TextStyle(color: _soft))];

  Future<void> _done() async {
    _pause();
    if (lines.every((l) => '${l['text']}'.trim().isEmpty && l['dur'] == null && l['quiet'] != true)) throw AppError('คลิปต้องมีอย่างน้อย 1 ฉากที่มีคำพูด');
    _saved = true;
    await widget.onDone(plan);
  }

  // ---------- หน้าจอ ----------
  @override
  Widget build(BuildContext context) {
    if (error.isNotEmpty) return Scaffold(appBar: AppBar(title: const Text('ตัดต่อ')), body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(error, textAlign: TextAlign.center))));
    return PopScope(
      canPop: undo.isEmpty || _saved,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        if (await confirm(context, 'ออกโดยไม่เก็บการแก้ไข', 'ออก', null, 'แก้ต่อ') && context.mounted) {
          setState(() => _saved = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) Navigator.pop(context);
          });
        }
      },
      child: Scaffold(
        backgroundColor: _bg,
        resizeToAvoidBottomInset: true,
        appBar: AppBar(title: const Text('ตัดต่อ'), actions: [
          IconButton(tooltip: 'ย้อนกลับ', onPressed: undo.isEmpty || _asking ? null : () => _back(undo, redo), icon: const Icon(Icons.undo), disabledColor: const Color(0xFF5B6B88)),
          IconButton(tooltip: 'ทำซ้ำที่ย้อน', onPressed: redo.isEmpty || _asking ? null : () => _back(redo, undo), icon: const Icon(Icons.redo), disabledColor: const Color(0xFF5B6B88)),
          Padding(padding: const EdgeInsets.only(right: 8, left: 4), child: Busy(widget.action, _asking ? null : _done, filled: true, style: yellow)),
        ]),
        // ระหว่างรอ AI ห้ามแก้ เพราะคำตอบอิงจากคลิปตอนที่สั่ง
        body: SafeArea(child: AbsorbPointer(absorbing: _asking, child: Column(children: [
          Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 4), child: Center(child: AspectRatio(aspectRatio: 9 / 16, child: LayoutBuilder(builder: (_, b) => _stage(b.maxWidth)))))),
          _transport(),
          SizedBox(height: 78, child: _strip()),
          SizedBox(height: 190, child: _panel()),
          _tools(),
        ]))),
      ),
    );
  }

  Widget _transport() => Row(children: [
        IconButton(tooltip: playing ? 'หยุด' : 'เล่น', onPressed: playing ? _pause : _play, icon: Icon(playing ? Icons.pause : Icons.play_arrow, color: Colors.white, size: 30)),
        Expanded(child: ValueListenableBuilder(valueListenable: t, builder: (_, v, _) => SliderTheme(
              data: const SliderThemeData(activeTrackColor: tagY, thumbColor: tagY, inactiveTrackColor: _card, trackHeight: 3),
              child: Slider(value: v.clamp(0, total / fps), max: total / fps, onChangeStart: (_) => _pause(), onChanged: _seek),
            ))),
        ValueListenableBuilder(valueListenable: t, builder: (_, v, _) => Text('${v.toStringAsFixed(1)} / ${(total / fps).toStringAsFixed(1)} วิ', style: const TextStyle(color: _soft, fontSize: 13))),
        const SizedBox(width: 14),
      ]);

  Widget _strip() => ReorderableListView.builder(
        scrollDirection: Axis.horizontal, buildDefaultDragHandles: false, padding: const EdgeInsets.symmetric(horizontal: 12), itemCount: lines.length, onReorderItem: _move,
        proxyDecorator: (w, _, _) => Material(color: Colors.transparent, child: w),
        footer: Padding(padding: const EdgeInsets.only(left: 6), child: Material(color: _card, borderRadius: BorderRadius.circular(6), child: InkWell(onTap: _addScene, borderRadius: BorderRadius.circular(6), child: const SizedBox(width: 60, child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.add, color: Colors.white), Text('เพิ่มฉาก', style: TextStyle(color: _soft, fontSize: 12))]))))),
        itemBuilder: (_, i) {
          final l = lines[i] as Map, on = i == at, secs = tl[i].b - tl[i].a, tr = '${l['trans'] ?? c['transition']}';
          return ReorderableDelayedDragStartListener(
            key: ObjectKey(l), index: i, enabled: !dub,
            child: Semantics(
              button: true, selected: on, label: 'ฉากที่ ${i + 1}',
              child: GestureDetector(
                onTap: () => _pick(i),
                child: Container(
                  width: (secs * 26).clamp(58, 170).toDouble(), margin: const EdgeInsets.only(right: 3), clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), color: _card), foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: on ? tagY : Colors.transparent, width: 3)),
                  child: Stack(fit: StackFit.expand, children: [
                    graded('${l['grade'] ?? c['grade']}', Frame('${src[l['clip']].m['id']}', (l['start'] as num).toDouble())),
                    Align(alignment: Alignment.bottomCenter, child: Container(color: Colors.black54, width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 6), child: Text('${secs.toStringAsFixed(1)} วิ${speedOf(l) == 1 ? '' : ' ${speedOf(l)}×'}', maxLines: 1, style: const TextStyle(color: Colors.white, fontSize: 11)))),
                    Align(alignment: Alignment.topRight, child: Padding(padding: const EdgeInsets.all(5), child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if ((l['stickers'] as List).isNotEmpty) const Icon(Icons.star, size: 14, color: tagY),
                      if (l['mute'] == true) const Icon(Icons.volume_off, size: 14, color: Colors.white),
                    ]))),
                    if (i > 0 && tr != 'cut') const Align(alignment: Alignment.centerLeft, child: Padding(padding: EdgeInsets.only(left: 3), child: Icon(Icons.compare_arrows, size: 16, color: Colors.white, shadows: [Shadow(blurRadius: 4)]))),
                  ]),
                ),
              ),
            ),
          );
        },
      );

  Widget _tools() => Container(
        height: 62, color: ink,
        child: SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 6), child: Row(children: [
          for (final (id, icon, name) in const [
            ('cut', Icons.content_cut, 'ฉาก'), ('ai', Icons.auto_fix_high, 'สั่ง AI'), ('preset', Icons.auto_awesome, 'สไตล์'), ('transition', Icons.compare_arrows, 'เปลี่ยนฉาก'), ('motion', Icons.zoom_in, 'เคลื่อนไหว'), ('grade', Icons.palette_outlined, 'ฟิลเตอร์'),
            ('fx', Icons.blur_on, 'เอฟเฟกต์'), ('sticker', Icons.star_outline, 'สติกเกอร์'), ('text', Icons.subtitles_outlined, 'ซับ'), ('sound', Icons.music_note, 'เสียง'),
          ])
            Semantics(selected: tool == id, button: true, child: InkWell(
              onTap: () => setState(() => tool = id),
              child: SizedBox(width: 70, child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(icon, size: 22, color: tool == id ? tagY : Colors.white), Text(name, maxLines: 1, style: TextStyle(fontSize: 12, color: tool == id ? tagY : _soft))])),
            )),
        ])),
      );

  // ---------- แผงเครื่องมือ ----------
  Widget _chip(String label, bool on, VoidCallback tap, {IconData? icon}) => Semantics(
        button: true, selected: on,
        child: Material(color: on ? tagY : _card, borderRadius: BorderRadius.circular(6), child: InkWell(
          onTap: tap, borderRadius: BorderRadius.circular(6),
          child: Container(constraints: const BoxConstraints(minHeight: 42), padding: const EdgeInsets.symmetric(horizontal: 13), child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 18, color: on ? ink : Colors.white), const SizedBox(width: 6)],
            Text(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: on ? ink : Colors.white)),
          ])),
        )),
      );
  Widget _wrap(List<Widget> w) => Wrap(spacing: 7, runSpacing: 7, children: w);
  Widget _head(String s) => Padding(padding: const EdgeInsets.only(top: 12, bottom: 7), child: Text(s, style: const TextStyle(color: _soft, fontSize: 13)));
  Widget _scope() => Padding(padding: const EdgeInsets.only(bottom: 10), child: _wrap([_chip('ฉากที่ ${at + 1}', !all, () => setState(() => all = false)), _chip('ทุกฉาก', all, () => setState(() => all = true))]));
  Widget _names(String k, Map<String, String> m) => _wrap([for (final e in m.entries) _chip(e.value, _val(k) == e.key, () => _put(k, e.key))]);
  Widget _global(String k, Map<String, String> m) => _wrap([for (final e in m.entries) _chip(e.value, '${c[k]}' == e.key, () => _set(k, e.key))]);
  Widget _colors(String now, void Function(String) pick, {String? none}) => _wrap([
        if (none != null) _chip(none, now.isEmpty, () => pick('')),
        for (final x in palette)
          Semantics(button: true, selected: now == x, label: 'สี $x', child: InkWell(onTap: () => pick(x), child: Container(width: 42, height: 42, decoration: BoxDecoration(color: hex(x), borderRadius: BorderRadius.circular(6), border: Border.all(color: now == x ? tagY : const Color(0xFF42506B), width: now == x ? 4 : 1.5))))),
      ]);
  Widget _slide(String label, double v, double lo, double hi, void Function(double) set) => _Drag(label: label, value: v.clamp(lo, hi), min: lo, max: hi, start: _pause, end: set);
  Widget _input(String label, String v, void Function(String) set, {String? hint, int lines = 1, int? max}) => Theme(data: theme(), child: Focus(
        key: ValueKey('$label$at'),
        canRequestFocus: false, skipTraversal: true,
        onFocusChange: (f) => f ? _mark() : null,
        child: DefaultTextStyle.merge(style: const TextStyle(color: Colors.white), child: Field(label, v, (x) => _do(() => set(x), mark: false), hint: hint, lines: lines, max: max)),
      ));

  Widget _panel() => Theme(
        data: Theme.of(context).copyWith(sliderTheme: const SliderThemeData(activeTrackColor: tagY, thumbColor: tagY, inactiveTrackColor: _card)),
        child: SingleChildScrollView(key: ValueKey(tool), padding: const EdgeInsets.fromLTRB(12, 10, 12, 12), child: SizedBox(width: double.infinity, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: switch (tool) {
          'preset' => [
              const Text('แตะครั้งเดียวเปลี่ยนทั้งคลิป', style: TextStyle(color: _soft, fontSize: 13)),
              const SizedBox(height: 8),
              PresetRow(c, dark: true, onPick: (x) => _do(() {
                    style.addAll(x);
                    for (final l in lines) {
                      const ['trans', 'motion', 'fx', 'grade'].forEach(l.remove);
                    }
                    at = min(at, 1);
                  }, play: true)),
              _head('ลุคของป้ายและพาดหัว'),
              _wrap([for (final l in looks) _chip(l.name, plan['theme'] == l.id, () => _do(() => plan['theme'] = l.id))]),
            ],
          'ai' => _aiPanel(),
          'transition' => [_scope(), if (!all && at == 0) const Text('ฉากแรกไม่มีฉากก่อนหน้า เลือกฉากอื่นหรือทุกฉาก', style: TextStyle(color: _soft)) else _names('transition', {for (final e in transitions.entries) e.key: e.value.$1})],
          'motion' => [_scope(), _names('motion', motionNames)],
          'fx' => [_scope(), _names('fx', fxNames)],
          'grade' => [
              _scope(),
              SizedBox(height: 108, child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final e in gradeNames.entries)
                  Padding(padding: const EdgeInsets.only(right: 7), child: Semantics(button: true, selected: _val('grade') == e.key, child: InkWell(onTap: () => _put('grade', e.key), child: Column(children: [
                    Container(width: 62, height: 82, clipBehavior: Clip.antiAlias, decoration: BoxDecoration(borderRadius: BorderRadius.circular(6)), foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: _val('grade') == e.key ? tagY : Colors.transparent, width: 3)), child: graded(e.key, Frame('${src[line['clip']].m['id']}', (line['start'] as num).toDouble()))),
                    Text(e.value, style: TextStyle(color: _val('grade') == e.key ? tagY : _soft, fontSize: 12)),
                  ])))),
              ]))),
            ],
          'sticker' => _stickerPanel(),
          'text' => [
              if (!dub) _input('คำพูดของฉากที่ ${at + 1}${read ? ' (เปลี่ยนเฉพาะซับ เสียงเดิม)' : ''}', line['text'], (v) => line['text'] = v, lines: 2),
              _input('ป้ายบนภาพ', line['label'], (v) => line['label'] = v, max: 30, hint: 'ไม่ใส่ก็ได้'),
              _input('พาดหัว', plan['headline'], (v) => plan['headline'] = v, max: 60),
              _head('แบบซับ'), _global('sub_style', subNames),
              _head('สีเน้น'), _colors('${c['sub_color']}', (v) => _set('sub_color', v), none: 'ตามลุค'),
              _head('ตำแหน่ง'), _global('sub_pos', subPosNames),
              _head('ขนาด'), _global('sub_size', subSizeNames),
              _head('แสดงบนคลิป'),
              _wrap([for (final (k, n) in const [('subs', 'ซับ'), ('head', 'พาดหัว'), ('labels', 'ป้ายจุดเด่น'), ('numbers', 'เลขลำดับ'), ('price_tag', 'ป้ายราคา'), ('backdrop', 'พื้นหลังซับ'), ('progress_bar', 'แถบเวลา')]) _chip(n, c[k] == true, () => _set(k, c[k] != true))]),
            ],
          'sound' => [
              _head('เสียงเอฟเฟกต์ตอนเริ่มฉากที่ ${at + 1}'),
              _wrap([
                _chip('ไม่ใส่', line['sfx'] == null, () => _do(() => line.remove('sfx'))),
                for (final e in sounds.entries) _chip(e.value, line['sfx'] == e.key, () { _do(() => line['sfx'] = e.key); tryDo(() => playSound('${app.pipe.assets}/sfx/${e.key}.wav')); }),
              ]),
              if (own || voice == 'mix') ...[_head('เสียงในวิดีโอ'), _chip(line['mute'] == true ? 'ปิดเสียงฉากนี้อยู่' : 'ปิดเสียงฉากนี้', line['mute'] == true, () => _do(() => line['mute'] = line['mute'] != true), icon: Icons.volume_off)],
              _head('เพลง'),
              _global('music', {'auto': 'ตามลุค', 'none': 'ไม่มีเพลง', ...tracks, for (final x in app.db.all('track')) x['id']: '${x['name']}'}),
              _slide('ความดังเพลง', (c['music_vol'] as num).toDouble(), .1, 1.5, (v) => _set('music_vol', v)),
              _head('เอฟเฟกต์เสียงอัตโนมัติ'), _global('sfx', const {'none': 'ไม่ใส่', 'light': 'เบาๆ', 'full': 'จัดเต็ม'}),
            ],
          _ => _cutPanel(),
        }))),
      );

  List<Widget> _cutPanel() {
    final m = src[line['clip']], d = line['dur'] as num?, start = (line['start'] as num).toDouble();
    return [
      _wrap([
        _chip('แบ่งครึ่ง', false, _split, icon: Icons.content_cut),
        _chip('ทำซ้ำ', false, () => dub ? toast('พากย์ทับไปแล้ว จึงเพิ่มฉากไม่ได้') : _do(() => lines.insert(at + 1, jsonDecode(jsonEncode(line)))), icon: Icons.copy),
        _chip('เปลี่ยนภาพ', false, _swap, icon: Icons.image_outlined),
        _chip('ลบ', false, () {
          if (dub) return toast('พากย์ทับไปแล้ว จึงลบฉากไม่ได้');
          if (lines.length < 2) return toast('ต้องเหลืออย่างน้อย 1 ฉาก');
          _do(() => lines.removeAt(at));
          _pick(at);
        }, icon: Icons.delete_outline),
        _chip('กลับซ้ายขวา', line['flip'] == true, () => _do(() => line['flip'] = line['flip'] != true), icon: Icons.flip),
        _chip('ไปก่อนหน้า', false, () => _move(at, at - 1), icon: Icons.arrow_back),
        _chip('ไปถัดไป', false, () => _move(at, at + 1), icon: Icons.arrow_forward),
      ]),
      if (!m.image) ...[
        _head('ความเร็วภาพ'),
        _wrap([for (final x in speeds) _chip('$x×', speedOf(line) == x, () => _do(() => line['speed'] = x, play: true))]),
        const SizedBox(height: 6),
        _slide('จุดเริ่มในวิดีโอ', start, 0, max(.1, m.duration - (d ?? .5)), (v) => _do(() => line.addAll({'start': v, 'pinned': true}))),
      ],
      if (d != null) _slide('ความยาวที่ใช้', d.toDouble(), .3, max(.4, min(15, m.duration - start)), (v) => _do(() => line['dur'] = v))
      else if (!dub) _slide('ค้างภาพต่อหลังพูดจบ', (line['hold'] as num? ?? 0).toDouble(), 0, 5, (v) => _do(() => line['hold'] = v)),
      if (!own) const Text('เวลาจริงยึดตามเสียงพากย์', style: TextStyle(color: _soft, fontSize: 12)),
    ];
  }

  List<Widget> _stickerPanel() {
    final k = sel, wide = k != null && (plan['stickers'] as List).contains(k);
    if (k == null) {
      return [
        _wrap([_chip('พิมพ์ข้อความ', false, _words, icon: Icons.title), for (final x in const ['ลดแรง!', 'ของมันต้องมี', 'ดูตรงนี้', 'กดตะกร้าเลย', 'ก่อนใช้', 'หลังใช้']) _chip(x, false, () => _addSticker({'k': 'text', 'v': x, 'c': 'FFFFFF', 'bg': 'E4002B'}))]),
        const SizedBox(height: 8),
        _wrap([
          for (final e in shapeNames.entries)
            Semantics(button: true, label: e.value, child: Material(color: _card, borderRadius: BorderRadius.circular(6), child: InkWell(onTap: () => _addSticker({'k': 'shape', 'v': e.key, 'c': 'FFE100', 'a': 'pulse'}), child: SizedBox(width: 52, height: 52, child: Center(child: ShapeIcon(e.key, tagY, 32)))))),
        ]),
        const Padding(padding: EdgeInsets.only(top: 8), child: Text('ลากเพื่อย้าย ใช้สองนิ้วย่อขยายและหมุน', style: TextStyle(color: _soft, fontSize: 13))),
      ];
    }
    return [
      _wrap([
        _chip('เสร็จ', true, () => setState(() => sel = null), icon: Icons.check),
        if (k['k'] == 'text') _chip('แก้ข้อความ', false, () => _words(k), icon: Icons.edit),
        _chip('ลบ', false, () => _do(() {
              for (final s in [plan['stickers'], for (final l in lines) l['stickers']]) {
                (s as List).removeWhere((x) => identical(x, k));
              }
              sel = null;
            }), icon: Icons.delete_outline),
        _chip('แสดงทั้งคลิป', wide, () => _do(() {
              final from = wide ? plan['stickers'] : lines.firstWhere((l) => (l['stickers'] as List).contains(k))['stickers'];
              (from as List).remove(k);
              (wide ? line['stickers'] : plan['stickers'] as List).add(k);
            })),
      ]),
      _slide('ขนาด', (k['s'] as num).toDouble(), .3, 3, (v) => _do(() => k['s'] = v)),
      _slide('หมุน', (k['r'] as num).toDouble(), -180, 180, (v) => _do(() => k['r'] = v)),
      _head('การเคลื่อนไหว'),
      _wrap([for (final e in animNames.entries) _chip(e.value, k['a'] == e.key, () => _do(() => k['a'] = e.key))]),
      _head('สี'), _colors(k['c'], (v) => _do(() => k['c'] = v)),
      if (k['k'] == 'text') ...[_head('สีกล่อง'), _colors('${k['bg'] ?? ''}', (v) => _do(() => k['bg'] = v), none: 'ไม่มีกล่อง')],
    ];
  }

  // ---------- จอตัวอย่าง ----------
  Widget _stage(double w) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (!_hit) sel != null ? setState(() => sel = null) : playing ? _pause() : _play();
          _hit = false;
        },
        onScaleStart: (_) {
          final k = sel;
          if (k == null) return;
          _mark();
          _s0 = (k['s'] as num).toDouble();
          _r0 = (k['r'] as num).toDouble();
        },
        onScaleUpdate: (d) {
          final k = sel;
          if (k == null) return;
          setState(() {
            k['x'] = ((k['x'] as num) + d.focalPointDelta.dx / w).clamp(0.0, 1.0);
            k['y'] = ((k['y'] as num) + d.focalPointDelta.dy / (w * 16 / 9)).clamp(0.0, 1.0);
            if (d.pointerCount > 1) {
              k['s'] = (_s0 * d.scale).clamp(.3, 3.0);
              k['r'] = (_r0 + d.rotation * 180 / pi + 180) % 360 - 180;
            }
          });
        },
        onScaleEnd: (_) => _hit = false,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: ColoredBox(color: Colors.black, child: ValueListenableBuilder(valueListenable: t, builder: (_, v, _) => Stack(fit: StackFit.expand, children: [..._pictures(v, w), ..._overlay(v, w / vw)]))),
        ),
      );

  List<Widget> _pictures(double v, double w) {
    final i = _index(), s = shots[i], f = v * fps - begin[i], h = w * 16 / 9;
    Widget moved(Shot s, double f, Widget child) {
      final (z, dx, dy, r) = motionAt(s.motion, f, s.frames);
      final body = Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()..rotateZ(-r)..scaleByDouble(z, z, 1, 1)..translateByDouble(-dx * w, -dy * h, 0, 1),
        child: s.flip ? Transform.flip(flipX: true, child: child) : child,
      );
      return ClipRect(child: Stack(fit: StackFit.expand, children: [graded(s.grade, body), ..._effect(s.fx, f, w)]));
    }

    final now = moved(s, f, _media(s, true)), n = s.trans == 'flash' ? 5 : s.trans == 'dip' ? 6 : s.overlap, p = n == 0 ? 1.0 : f / n;
    if (p >= 1 || s.trans.isEmpty || s.trans == 'cut' || i == 0) return [now];
    if (s.trans == 'flash') return [now, ColoredBox(color: Colors.white.withValues(alpha: 1 - p))];
    if (s.trans == 'dip') return [Opacity(opacity: p, child: now)];
    final q = shots[i - 1], old = moved(q, q.frames + f, _media(q, false));
    return switch (s.trans) {
      'slideleft' => [Transform.translate(offset: Offset(-w * p, 0), child: old), Transform.translate(offset: Offset(w * (1 - p), 0), child: now)],
      'slideup' => [Transform.translate(offset: Offset(0, -h * p), child: old), Transform.translate(offset: Offset(0, h * (1 - p)), child: now)],
      'wipeleft' => [old, ClipPath(clipper: _Clip((z) => Path()..addRect(Rect.fromLTRB(z.width * (1 - p), 0, z.width, z.height))), child: now)],
      'circleopen' => [old, ClipPath(clipper: _Clip((z) => Path()..addOval(Rect.fromCircle(center: z.center(Offset.zero), radius: z.longestSide * .6 * p))), child: now)],
      'zoomin' => [now, Opacity(opacity: 1 - p, child: Transform.scale(scale: 1 + 5 * p, child: old))],
      _ => [old, Opacity(opacity: p, child: now)],
    };
  }

  Widget _media(Shot s, bool live) {
    final m = src[s.src], info = m.m, p = live ? players[m.path] : null, ready = p != null && p.value.isInitialized;
    final portrait = info['h'] > 0 && info['w'] / info['h'] < .8, blur = c['fit'] == 'blur' || c['fit'] == 'auto' && !portrait;
    // ภาพนิ่งรองไว้ใต้วิดีโอ กันจอดำตอนกำลังเปิดไฟล์
    final still = m.image ? Pic(m.path) : Frame('${info['id']}', live ? s.start : max(0, s.start + s.frames / fps * s.speed - .1));
    final body = Stack(fit: StackFit.expand, children: [still, if (ready) FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: SizedBox(width: p.value.size.width, height: p.value.size.height, child: VideoPlayer(p)))]);
    if (!blur || info['h'] == 0) return body;
    return Stack(fit: StackFit.expand, children: [ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: still), const ColoredBox(color: Colors.black26), Center(child: AspectRatio(aspectRatio: info['w'] / info['h'], child: body))]);
  }

  List<Widget> _effect(String id, double f, double w) {
    const dark = DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(radius: 1.1, colors: [Colors.transparent, Colors.black87], stops: [.45, 1])));
    final noise = CustomPaint(painter: _Noise(f ~/ 2));
    return switch (id) {
      'vignette' => const [dark],
      'glow' => [ColoredBox(color: Colors.white.withValues(alpha: .14))],
      'grain' => [noise],
      'vhs' => [noise, dark],
      'glitch' => [if (f / fps % .9 < .15) const Row(children: [Expanded(child: ColoredBox(color: Color(0x30FF0040))), Expanded(child: ColoredBox(color: Color(0x3000C8FF)))])],
      'cinema' => [for (final a in [Alignment.topCenter, Alignment.bottomCenter]) Align(alignment: a, child: Container(height: w * 170 / vw, color: Colors.black))],
      _ => const [],
    };
  }

  static const _shadow = [Shadow(blurRadius: 3), Shadow(blurRadius: 3), Shadow(blurRadius: 2)];
  TextStyle _font(num size, String color, double k, {bool edge = false}) => TextStyle(fontFamily: look.display, fontSize: size * k * _em, height: 1 / _em, color: hex(color), shadows: edge ? _shadow : null, decoration: TextDecoration.none);
  Widget _tag(String s, String box, String fg, num size, double k, [num pad = 28]) => Container(padding: EdgeInsets.symmetric(horizontal: pad * k, vertical: 12 * k), decoration: BoxDecoration(color: hex(box), borderRadius: BorderRadius.circular(look.r * k)), child: Text(s, textAlign: TextAlign.center, style: _font(size, fg, k, edge: box.isEmpty)));

  List<Widget> _overlay(double v, double k) {
    final talk = tl.last.b, l = look, c = this.c, q = tl.where((x) => v >= x.a && v < x.b).firstOrNull, m = q?.l, price = widget.product?['price_min'] as num?;
    if (v >= talk) return [const ColoredBox(color: Colors.black45), Center(child: _tag('${plan['cta']}', l.box.isEmpty ? l.acc : l.box, l.box.isEmpty ? l.acct : l.head, 100, k, 50))];
    Widget top(num y, Widget w, {bool left = false}) => Positioned(top: y * k, left: (left ? 72 : 90) * k, right: 90 * k, child: left ? Align(alignment: Alignment.centerLeft, child: w) : Center(child: w));
    return [
      if (c['head'] == true && '${plan['headline']}'.isNotEmpty && v < min(talk, max(3.2, talk * .45))) top(250, _tag(plan['headline'], l.box, l.head, 104, k, 44)),
      if (q != null && m != null) ...[
        top(640, Row(mainAxisSize: MainAxisSize.min, children: [
          if (c['numbers'] == true && m['number'] > 0) Padding(padding: EdgeInsets.only(right: 12 * k), child: _tag('${m['number']}', l.box.isEmpty ? l.acc : l.box, l.box.isEmpty ? l.acct : l.head, 62, k)),
          if (c['labels'] == true && '${m['label']}'.isNotEmpty) Flexible(child: _tag(m['label'], l.acc, l.acct, 62, k)),
        ]), left: true),
        if (c['price_tag'] == true && m['price'] == true && price != null) top(820, _tag(money(price), l.acc, l.acct, 128, k, 55)),
        if (c['subs'] == true && q.text.isNotEmpty) _sub(q, v, k),
      ],
      for (final (x, a) in [for (final x in plan['stickers'] as List) (x as Map, 0.0), if (q != null) for (final x in lines[tl.indexOf(q)]['stickers'] as List) (x as Map, q.a)]) _sticker(x, v - a, k),
      if (c['progress_bar'] == true) Align(alignment: Alignment.topLeft, child: Container(width: vw * k * v / talk, height: 14 * k, color: hex(hiColor(l, c['sub_color'])))),
    ];
  }

  Widget _sub(Line q, double v, double k) {
    final c = this.c, size = subSizeOf(c), hi = hiColor(look, c['sub_color']), y = (subY[c['sub_pos']] ?? 1338) * k, h = size * 1.38 * k, id = c['sub_style'];
    final list = subsOf(th, q.text, look.font, c, q.a, q.b), x = list.lastWhere((s) => s.a <= v + .001, orElse: () => list.first);
    final w = x.words.lastIndexWhere((s) => s.$2 <= v + .001).clamp(0, x.words.length - 1), base = _font(size, id == 'box' ? onColor(hi) : look.sub, k, edge: id != 'box');
    final Widget text = switch (id) {
      'word' => Text(x.words[w].$1.trim(), style: base.copyWith(color: w.isOdd ? hex(hi) : null)),
      'karaoke' || 'hi' => Text.rich(TextSpan(children: [for (final (i, (s, _, _)) in x.words.indexed) TextSpan(text: s, style: (id == 'hi' ? i == w : i <= w) ? TextStyle(color: hex(hi)) : null)]), style: base, maxLines: 1, softWrap: false),
      'type' => Text.rich(TextSpan(children: [for (final (i, (s, _, _)) in x.words.indexed) TextSpan(text: s, style: i <= w ? null : const TextStyle(color: Colors.transparent, shadows: []))]), style: base, maxLines: 1, softWrap: false),
      _ => Text(x.text, style: base, maxLines: 1, softWrap: false),
    };
    final back = id == 'box' ? hex(hi) : c['backdrop'] == true && id != 'word' ? Colors.black54 : null;
    return Positioned(top: y - h / 2, left: 0, right: 0, height: h, child: Center(child: Container(height: h, alignment: Alignment.center, padding: EdgeInsets.symmetric(horizontal: 28 * k), decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(18 * k)), child: text)).fitted());
  }

  Widget _sticker(Map s, double a, double k) {
    final size = (s['s'] as num).toDouble(), col = '${s['c']}', bg = '${s['bg'] ?? ''}', still = !playing;
    late Widget body;
    if (s['k'] == 'shape') {
      body = ShapeIcon('${s['v']}', hex(col), stickerShape * size * k, edge: hex(onColor(col)), stroke: 6 * k);
    } else {
      final (ls, fs, w, h) = stickerBox(th, s, look.font);
      body = Container(width: w * k, height: h * k, alignment: Alignment.center, decoration: bg.isEmpty ? null : BoxDecoration(color: hex(bg), borderRadius: BorderRadius.circular(fs * .22 * k)),
          child: OverflowBox(maxWidth: double.infinity, maxHeight: double.infinity, child: Text(ls.join('\n'), textAlign: TextAlign.center, softWrap: false, style: _font(fs, col, k).copyWith(shadows: bg.isEmpty ? [for (final _ in [0, 1, 2]) Shadow(blurRadius: 3, color: hex(onColor(col)))] : null))));
    }
    final wave = still ? 0.0 : sin(a * pi / .3 - pi / 2) / 2 + .5;
    final z = still ? 1.0 : s['a'] == 'pop' ? (a < .15 ? .1 + 1.08 * a / .15 : max(1.0, 1.18 - (a - .15) * 2)) : s['a'] == 'pulse' ? 1 + .14 * wave : 1.0;
    final r = (s['r'] as num) + (still ? 0 : s['a'] == 'wiggle' ? 9 * sin(a * pi / .22) : s['a'] == 'spin' ? a * 120 : 0), dx = still || s['a'] != 'slide' ? 0.0 : -vw * k * max(0, 1 - a / .26);
    return Positioned(
      left: (s['x'] as num) * vw * k + dx, top: (s['y'] as num) * vh * k,
      child: FractionalTranslation(
        translation: const Offset(-.5, -.5),
        child: Transform.rotate(angle: r * pi / 180, child: Transform.scale(scale: z, child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) {
            _hit = true;
            if (identical(sel, s)) return;
            _pause();
            setState(() { sel = s; tool = 'sticker'; });
          },
          child: Container(foregroundDecoration: identical(sel, s) ? BoxDecoration(border: Border.all(color: tagY, width: 1.5)) : null, child: body),
        ))),
      ),
    );
  }
}

extension on Widget {
  Widget fitted() => ClipRect(child: OverflowBox(maxWidth: double.infinity, child: this));
}

class _Clip extends CustomClipper<Path> {
  final Path Function(Size) f;
  _Clip(this.f);
  @override
  Path getClip(Size s) => f(s);
  @override
  bool shouldReclip(_Clip o) => true;
}

class _Noise extends CustomPainter {
  final int seed;
  _Noise(this.seed);
  @override
  void paint(Canvas c, Size s) {
    final r = Random(seed), a = Paint()..color = const Color(0x30FFFFFF), b = Paint()..color = const Color(0x30000000);
    for (var i = 0; i < 700; i++) {
      c.drawRect(Rect.fromLTWH(r.nextDouble() * s.width, r.nextDouble() * s.height, 1.4, 1.4), i.isEven ? a : b);
    }
  }

  @override
  bool shouldRepaint(_Noise o) => o.seed != seed;
}

/// แถบเลื่อนที่บันทึกค่าเมื่อปล่อยนิ้ว
class _Drag extends StatefulWidget {
  final String label;
  final double value, min, max;
  final VoidCallback start;
  final void Function(double) end;
  const _Drag({required this.label, required this.value, required this.min, required this.max, required this.start, required this.end});
  @override
  State<_Drag> createState() => _DragState();
}

class _DragState extends State<_Drag> {
  double? v;
  @override
  Widget build(BuildContext context) {
    final x = (v ?? widget.value).clamp(widget.min, widget.max);
    return Row(children: [
      SizedBox(width: 118, child: Text(widget.label, style: const TextStyle(color: _soft, fontSize: 13))),
      Expanded(child: Slider(value: x, min: widget.min, max: widget.max, label: widget.label, onChangeStart: (_) => widget.start(), onChanged: (n) => setState(() => v = n), onChangeEnd: (n) { widget.end(n); setState(() => v = null); })),
      SizedBox(width: 40, child: Text(x.toStringAsFixed(x.abs() >= 20 ? 0 : 1), textAlign: TextAlign.right, style: const TextStyle(color: Colors.white, fontSize: 13))),
    ]);
  }
}

/// แถวสไตล์สำเร็จรูป ใช้ทั้งหน้าสร้างและหน้าตัดต่อ
class PresetRow extends StatelessWidget {
  final Map cfg;
  final bool dark;
  final void Function(Map<String, Object>) onPick;
  const PresetRow(this.cfg, {super.key, this.dark = false, required this.onPick});
  static const icons = {'plain': Icons.crop_portrait, 'viral': Icons.bolt, 'sale': Icons.sell_outlined, 'sweet': Icons.favorite_border, 'tech': Icons.memory, 'cine': Icons.movie_outlined, 'retro': Icons.videocam_outlined};
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 86,
        child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (id, name, hint, x) in presets)
            Builder(builder: (_) {
              final on = x.entries.every((e) => cfg[e.key] == e.value), fg = dark ? (on ? ink : Colors.white) : (on ? Colors.white : ink);
              return Padding(padding: const EdgeInsets.only(right: 8), child: Semantics(button: true, selected: on, child: Material(
                color: dark ? (on ? tagY : _card) : (on ? ink : Colors.white),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: dark ? BorderSide.none : BorderSide(color: on ? ink : const Color(0xFFD3DAE6), width: 1.5)),
                child: InkWell(borderRadius: BorderRadius.circular(6), onTap: () => onPick(x), child: SizedBox(width: 118, child: Padding(padding: const EdgeInsets.all(9), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [Icon(icons[id], size: 19, color: fg), const SizedBox(width: 6), Expanded(child: Text(name, maxLines: 1, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, height: 1.4, color: fg)))]),
                  const SizedBox(height: 3),
                  Expanded(child: Text(hint, style: TextStyle(fontSize: 12.5, height: 1.4, color: fg.withValues(alpha: .8)))),
                ])))),
              )));
            }),
        ])),
      );
}
