import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';
import '../core/ff.dart';
import '../core/models.dart';
import '../core/pipeline.dart';
import '../core/thai.dart';
import '../state.dart';
import 'clips.dart';
import 'edit.dart';
import 'kit.dart';

class JobsPage extends StatelessWidget {
  const JobsPage({super.key});
  @override
  Widget build(BuildContext context) {
    AppScope.watch(context);
    final jobs = app.db.all('job').where((j) => j['status'] != 'hold').toList();
    if (jobs.isEmpty) {
      return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const Text('ยังไม่มีงาน'), const SizedBox(height: 12), FilledButton(style: yellow, onPressed: () => app.go(0), child: const Text('สร้างคลิปแรก'))]));
    }
    return ListView.builder(padding: const EdgeInsets.all(12), itemCount: jobs.length, itemBuilder: (c, i) => _card(c, jobs[i]));
  }

  Widget _card(BuildContext context, J j) {
    final st = j['status'], id = j['id'], first = (j['cfg']['media'] as List).firstOrNull, m = first == null ? null : app.db.get('media', first['id']), p = app.db.get('product', j['cfg']['product_id']);
    final live = st == 'running' || st == 'queued', clip = (j['clips'] as List).map((x) => app.db.get('clip', x)).whereType<J>().firstOrNull;
    return Panel(children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(borderRadius: BorderRadius.circular(4), child: m == null ? Container(width: 54, height: 80, color: bg) : Pic(app.file('media', m['thumb']), w: 54, h: 80)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p?['name'] ?? 'ไม่ได้ระบุสินค้า', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(st == 'running' ? j['step'] : st == 'error' ? j['error'] : statusName[st] ?? '', style: TextStyle(color: st == 'error' ? red : st == 'done' ? green : ink)),
          if (st == 'running') Padding(padding: const EdgeInsets.only(top: 6), child: LinearProgressIndicator(value: (j['progress'] as num).toDouble(), minHeight: 8, color: ink, backgroundColor: bg, borderRadius: BorderRadius.circular(4))),
          for (final n in j['notes'] as List) Text('$n', style: small),
        ])),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        if (st == 'review') Expanded(child: FilledButton(style: yellow, onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ReviewPage(id))), child: const Text('ตรวจบท'))),
        if (st == 'record') Expanded(child: FilledButton(style: yellow, onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => RecordPage(id))), child: const Text('อัดเสียง'))),
        if (st == 'done' && clip != null) Expanded(child: FilledButton(onPressed: () => openClip(context, clip['id']), child: const Text('ดูคลิป'))),
        if (st == 'error' || st == 'canceled') Expanded(child: FilledButton(onPressed: () => app.pipe.requeue(id), child: Text(st == 'error' ? 'ลองใหม่' : 'ทำต่อ'))),
        if (live) Expanded(child: OutlinedButton(onPressed: () => app.pipe.cancel(id), child: const Text('หยุด'))),
        if (!live) ...[const SizedBox(width: 8), OutlinedButton(onPressed: () async { if (await confirm(context, 'ลบงานนี้', 'ลบงาน', 'คลิปที่เสร็จแล้วยังอยู่ แต่จะทำใหม่จากบทเดิมไม่ได้')) app.db.remove('job', id); }, child: const Text('ลบ', style: TextStyle(color: red)))],
      ]),
    ]);
  }
}

// ---------- ตรวจบท ----------
class ReviewPage extends StatefulWidget {
  final String id;
  const ReviewPage(this.id, {super.key});
  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  late final J job = app.db.get('job', widget.id)!;
  late final List plan = jsonDecode(jsonEncode(job['plan'])) as List;
  late final J? product = app.db.get('product', job['cfg']['product_id']);
  List get media => job['cfg']['media'] as List;
  bool get own => job['cfg']['voice'] == 'original';

  Future<void> _shot(Map l) async {
    final all = [
      for (var i = 0; i < media.length; i++)
        if (app.db.get('media', media[i]['id']) case final J m)
          for (var k = 0, n = m['kind'] == 'image' ? 1 : ((m['duration'] as num) / 2).ceil().clamp(1, 12); k < n; k++) (i, '${m['id']}', (m['duration'] as num) * k / n + .0)
    ];
    final x = await sheet<(int, double)>(context, 'เลือกภาพของประโยคนี้', (c, _) => [
          GridView.count(crossAxisCount: 4, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: .6, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), children: [
            for (final (i, id, t) in all) InkWell(onTap: () => Navigator.pop(c, (i, t.toDouble())), child: Frame(id, t.toDouble())),
          ]),
        ], tall: true);
    if (x != null) setState(() => l.addAll({'clip': x.$1, 'start': x.$2, 'pinned': true}));
  }

  void _save(String stage) {
    if (plan.any((c) => (c['lines'] as List).every((l) => '${l['text']}'.trim().isEmpty && l['dur'] == null))) return toast('แต่ละคลิปต้องมีอย่างน้อย 1 ประโยค');
    for (final c in plan) {
      (c['lines'] as List).removeWhere((l) => '${l['text']}'.trim().isEmpty && l['dur'] == null && l['quiet'] != true);
    }
    app.pipe.requeue(widget.id, stage == 'plan' ? {'stage': 'plan'} : {'plan': plan});
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final extra = app.settings['extra_banned'] ?? '', v = job['cfg']['voice'];
    Widget warn(String t) {
      final w = checkText(t, product, extra);
      return w.isEmpty ? const SizedBox() : Padding(padding: const EdgeInsets.only(top: 4), child: Text(w.join('\n'), style: small.copyWith(color: red)));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('ตรวจบทก่อนตัด')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        for (final (n, c) in plan.indexed) ...[
          Panel(title: plan.length > 1 ? 'คลิปที่ ${n + 1}: ${c['angle']}' : 'บนคลิป', children: [
            Field('พาดหัว', c['headline'], (t) => setState(() => c['headline'] = t), max: 60),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final l in looks) Choice(l.name, c['theme'] == l.id, () => setState(() => c['theme'] = l.id))]),
            if ('${c['reason']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(c['reason'], style: small)),
            if (job['cfg']['endcard'] == true) Field('ข้อความชวนซื้อตอนจบ', c['cta'], (t) => setState(() => c['cta'] = t), max: 30),
            warn('${c['headline']} ${c['cta']}'),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EditorPage(plan: J.from(c as Map), cfg: job['cfg'], product: product, action: 'ใช้แบบนี้', onDone: (p) async {
                    setState(() => plan[n] = p);
                    Navigator.pop(context);
                  }))),
              icon: const Icon(Icons.movie_edit), label: const Text('เปิดหน้าตัดต่อ'),
            ),
            const Text('ตัด สลับฉาก ใส่ทรานซิชัน ฟิลเตอร์ สติกเกอร์ และซับ', style: small),
          ]),
          Panel(title: 'บทพูด', children: [
            for (final (i, l) in (c['lines'] as List).indexed)
              Padding(
                key: ObjectKey(l),
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  InkWell(
                    onTap: own ? null : () => _shot(l),
                    child: ClipRRect(borderRadius: BorderRadius.circular(4), child: SizedBox(width: 62, height: 104, child: Stack(fit: StackFit.expand, children: [
                      l['clip'] == null || l['clip'] >= media.length ? Container(color: bg, alignment: Alignment.center, child: const Text('AI เลือกภาพ', style: TextStyle(fontSize: 12, height: 1.3), textAlign: TextAlign.center)) : Frame(media[l['clip']]['id'], (l['start'] as num).toDouble()),
                      if (!own) Align(alignment: Alignment.bottomCenter, child: Container(width: double.infinity, color: ink.withValues(alpha: .85), padding: const EdgeInsets.symmetric(vertical: 2), child: const Text('เปลี่ยน', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 12)))),
                    ]))),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Field('', l['text'], (t) => setState(() => l['text'] = t), lines: 2, hint: 'ประโยคที่ ${i + 1}'),
                    Field('', l['label'], (t) => l['label'] = t, max: 30, hint: 'ป้ายบนภาพ (ไม่ใส่ก็ได้)'),
                    warn('${l['text']} ${l['label']}'),
                  ])),
                  IconButton(tooltip: 'ลบประโยค', onPressed: (c['lines'] as List).length < 2 ? null : () => setState(() => (c['lines'] as List).remove(l)), icon: const Icon(Icons.close)),
                ]),
              ),
            if (!own) OutlinedButton(onPressed: () => setState(() => (c['lines'] as List).add({'text': '', 'label': '', 'clip': null, 'start': 0.0, 'number': 0, 'price': false})), child: const Text('เพิ่มประโยค')),
          ]),
          Panel(title: 'ตอนโพสต์', children: [
            Field('แคปชั่น', c['caption'], (t) => setState(() => c['caption'] = t), lines: 3),
            Field('แฮชแท็ก คั่นด้วยเว้นวรรค', (c['hashtags'] as List).map((x) => '#$x').join(' '), (t) => c['hashtags'] = t.split(RegExp(r'[\s,]+')).map((x) => x.replaceAll('#', '')).where((x) => x.isNotEmpty).toList(), lines: 2),
            warn(c['caption']),
          ]),
        ],
      ]),
      bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
        OutlinedButton(onPressed: () => _save('plan'), child: const Text('เขียนใหม่')),
        const SizedBox(width: 10),
        Expanded(child: FilledButton(style: yellow, onPressed: () => _save('ok'), child: Text(const {'read': 'ใช้บทนี้ แล้วไปอัดเสียง', 'dub': 'ใช้บทนี้ แล้วไปพากย์'}[v] ?? 'ใช้บทนี้ ตัดเลย'))),
      ]))),
    );
  }
}

class Frame extends StatefulWidget {
  final String id;
  final double t;
  const Frame(this.id, this.t, {super.key});
  @override
  State<Frame> createState() => _FrameState();
}

class _FrameState extends State<Frame> {
  late Future<File> f = app.frameAt(widget.id, widget.t);
  @override
  void didUpdateWidget(Frame o) {
    super.didUpdateWidget(o);
    if (o.id != widget.id || o.t != widget.t) f = app.frameAt(widget.id, widget.t);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(future: f, builder: (_, s) => s.data == null ? Container(color: bg) : Pic(s.data!.path));
}

// ---------- อัดเสียง ----------
class RecordPage extends StatefulWidget {
  final String id;
  const RecordPage(this.id, {super.key});
  @override
  State<RecordPage> createState() => _RecordPageState();
}

class _RecordPageState extends State<RecordPage> {
  final rec = AudioRecorder();
  late final J job = app.db.get('job', widget.id)!;
  late final takes = Pipeline.takes(job);
  late int at = takes.indexWhere((t) => !app.pipe.hasTake(widget.id, t)).clamp(0, takes.length - 1);
  bool on = false, saving = false;
  VideoPlayerController? video;
  bool get dub => job['cfg']['voice'] == 'dub';

  String get text {
    final p = takes[at].split('_'), c = job['plan'][int.parse(p[0])];
    return dub ? (c['lines'] as List).map((l) => l['text']).join('\n') : c['lines'][int.parse(p[1])]['text'];
  }

  @override
  void dispose() {
    rec.dispose();
    stopSound();
    super.dispose();
  }

  void _tick() {
    final v = video?.value;
    if (on && v != null && v.isCompleted) tryDo(_mic);
  }

  Future<void> _mic() async {
    if (saving) return;
    if (!on) {
      if (!await rec.hasPermission()) throw AppError('อนุญาตให้ใช้ไมค์ก่อน แล้วกดเริ่มอัดอีกครั้ง');
      await stopSound();
      if (dub) {
        await video?.setVolume(0);
        await video?.seekTo(Duration.zero);
      }
      await rec.start(const RecordConfig(encoder: AudioEncoder.wav, numChannels: 1, noiseSuppress: true), path: app.media.temp('wav').path);
      if (dub) await video?.play();
      setState(() => on = true);
      return;
    }
    setState(() { on = false; saving = true; });
    try {
      final f = await rec.stop();
      await video?.pause();
      if (f == null) throw AppError('อัดเสียงไม่สำเร็จ ลองใหม่อีกครั้ง');
      await app.pipe.saveTake(widget.id, takes[at], f);
      File(f).deleteSync();
      if (!dub && at < takes.length - 1) at++;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final has = app.pipe.hasTake(widget.id, takes[at]), left = takes.where((t) => !app.pipe.hasTake(widget.id, t)).length, busy = on || saving;
    return Scaffold(
      appBar: AppBar(title: Text(dub ? 'พากย์ทับคลิป ${at + 1}/${takes.length}' : 'อ่านประโยคที่ ${at + 1}/${takes.length}')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (dub) Center(child: SizedBox(width: MediaQuery.sizeOf(context).width * .5, child: Player('${app.db.path('rec', widget.id)}/${takes[at].split('_').first}_preview.mp4', key: ValueKey(at), muted: true, onReady: (c) { video = c; c.addListener(_tick); }))),
        const SizedBox(height: 12),
        Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(6)), child: Text(text, style: TextStyle(color: Colors.white, fontSize: dub ? 19 : 26, height: 1.6, fontWeight: FontWeight.w500))),
        const SizedBox(height: 20),
        FilledButton.icon(onPressed: saving ? null : () => tryDo(_mic), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64), backgroundColor: on ? red : ink), icon: Icon(on ? Icons.stop : Icons.mic), label: Text(saving ? 'กำลังบันทึก' : on ? 'หยุดอัด' : has ? 'อัดใหม่' : 'เริ่มอัด', style: const TextStyle(fontSize: 18))),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: at == 0 || busy ? null : () => setState(() => at--), child: const Text('ก่อนหน้า'))),
          const SizedBox(width: 8),
          Expanded(child: OutlinedButton(onPressed: !has || busy ? null : () => tryDo(() => playSound('${app.db.path('rec', widget.id)}/${takes[at]}.m4a')), child: const Text('ฟัง'))),
          const SizedBox(width: 8),
          Expanded(child: OutlinedButton(onPressed: at == takes.length - 1 || busy ? null : () => setState(() => at++), child: const Text('ถัดไป'))),
        ]),
        const SizedBox(height: 12),
        Text(left == 0 ? 'อัดครบแล้ว' : 'เหลืออีก $left ท่อน', style: small),
      ]),
      bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: FilledButton(style: yellow, onPressed: left > 0 || busy ? null : () { app.pipe.requeue(widget.id); Navigator.pop(context); }, child: const Text('ใช้เสียงนี้ ตัดคลิป')))),
    );
  }
}
