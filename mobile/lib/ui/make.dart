import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:speech_to_text/speech_to_text.dart';
import '../core/ai.dart';
import '../core/ff.dart';
import '../core/models.dart';
import '../state.dart';
import 'edit.dart';
import 'kit.dart';

const modes = {'voice': ('รีวิวพากย์เสียง', 'จังหวะกลางๆ'), 'fast': ('ตัดเร็ว', 'เปลี่ยนภาพทุกราว 1 วิ'), 'multi': ('หลายคลิป หลายมุม', 'วิดีโอชุดเดียว'), 'hq': ('ภาพสวย จังหวะช้า', 'ไฟล์คมชัดกว่า')};
const voices = {
  'ai': ('AI พากย์', 'AI เขียนบทแล้วอ่านให้'), 'mix': ('AI พากย์ + เสียงเดิม', 'เสียงในวิดีโอเบาลง'), 'original': ('เสียงพูดในวิดีโอ', 'ตัดช่วงเงียบและช่วงพูดผิด'),
  'read': ('ฉันอ่านตามบท', 'อัดทีละประโยค'), 'dub': ('ฉันพากย์ทับ', 'ดูภาพแล้วพูดรวดเดียว'), 'none': ('ไม่มีเสียงพูด', 'เพลงกับข้อความ'),
};
const roles = {'auto': 'AI เลือก', 'main': 'คลิปหลัก', 'broll': 'ภาพเสริม'};
const sfxNames = {'none': 'ไม่ใส่', 'light': 'เบาๆ', 'full': 'จัดเต็ม'};
const fitNames = {'auto': ('อัตโนมัติ', 'แนวตั้งเต็มจอ แนวนอนเบลอขอบ'), 'cover': ('เต็มจอ', 'ครอปด้านข้าง'), 'blur': ('เห็นครบ', 'เบลอพื้นที่ว่าง')};

String themeName(J c) => c['theme'] == 'auto' ? 'เลือกให้ตามสินค้า' : lookOf(c['theme']).name;
String musicName(J c) => c['music'] == 'auto' ? 'เลือกให้ตามลุค' : c['music'] == 'none' ? 'ไม่มีเพลง' : tracks[c['music']] ?? app.db.get('track', c['music'])?['name'] ?? 'เลือกให้ตามลุค';
String voiceName(J c) {
  if (c['voice'] != 'ai' && c['voice'] != 'mix') return voices[c['voice']]!.$1;
  final v = c['voice_name'] as String, own = app.db.all('voice').where((x) => x['voice'] == v).firstOrNull;
  final who = switch (c['engine']) { 'gemini' => 'Gemini ${own?['name'] ?? (geminiVoices[v] ?? v)}', 'eleven' => 'ElevenLabs', _ => 'เสียงในเครื่อง' };
  return '${voices[c['voice']]!.$1}, $who';
}

class MakePage extends StatelessWidget {
  const MakePage({super.key});
  @override
  Widget build(BuildContext context) {
    AppScope.watch(context);
    final c = app.cfg;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 24), children: [
      const _Sources(),
      const _Product(),
      const _Brief(),
      Panel(title: 'แบบคลิป', children: [
        Wrap(spacing: 8, runSpacing: 8, children: [for (final e in modes.entries) Choice(e.value.$1, c['mode'] == e.key, () => app.set('mode', e.key), hint: e.value.$2)]),
        const SizedBox(height: 14),
        Row(children: [
          const Expanded(child: Text('ความยาวต่อคลิป')),
          _Step(value: c['length'], min: 5, max: 180, step: 5, unit: 'วิ', onChanged: (v) => app.set('length', v)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          const Expanded(child: Text('จำนวนคลิป')),
          _Step(value: c['count'], min: 1, max: c['voice'] == 'original' ? 1 : 8, step: 1, unit: 'คลิป', onChanged: (v) => app.set('count', v)),
        ]),
      ]),
      Panel(title: 'สไตล์ตัดต่อ', children: [PresetRow(c, onPick: (x) { app.cfg.addAll(x); app.save(); }),
        if (app.ai.ready && c['voice'] != 'original') Toggle('ให้ ${app.ai.name} ใส่ลูกเล่นรายฉาก', c['ai_fx'], (v) => app.set('ai_fx', v), hint: 'เลือกทรานซิชัน ซูม และสติกเกอร์ให้เข้ากับแต่ละประโยค'),
      ]),
      Panel(children: [
        _Row('ลุค', themeName(c), () => _look(context)),
        _Row('เสียงพูด', voiceName(c), () => _voice(context)),
        _Row('เพลงและเอฟเฟกต์', '${musicName(c)}, เอฟเฟกต์${sfxNames[c['sfx']]}', () => _music(context)),
        _Row('ข้อความบนคลิป', [for (final (k, n) in const [('head', 'พาดหัว'), ('subs', 'ซับ'), ('labels', 'ป้ายจุดเด่น'), ('price_tag', 'ป้ายราคา')]) if (c[k] == true) n].join(', '), () => _text(context)),
        _Row('ภาพ', '${gradeNames[c['grade']] ?? 'สีเดิม'}, ${transitions[c['transition']]?.$1 ?? 'ตัดตรง'}${c['fx'] == 'none' ? '' : ', ${fxNames[c['fx']]}'}', () => _picture(context)),
        _Row('สูตรที่บันทึกไว้', '${app.db.all('recipe').length} สูตร', () => _recipes(context), last: true),
      ]),
    ]);
  }
}

class _Row extends StatelessWidget {
  final String a, b;
  final VoidCallback onTap;
  final bool last;
  const _Row(this.a, this.b, this.onTap, {this.last = false});
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: last ? null : const BoxDecoration(border: Border(bottom: BorderSide(color: line))),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(a, style: const TextStyle(fontWeight: FontWeight.w600)), Text(b.isEmpty ? 'ไม่แสดง' : b, style: small)])),
            const Icon(Icons.chevron_right, color: mute),
          ]),
        ),
      );
}

class _Step extends StatelessWidget {
  final int value, min, max, step;
  final String unit;
  final ValueChanged<int> onChanged;
  const _Step({required this.value, required this.min, required this.max, required this.step, required this.unit, required this.onChanged});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton.outlined(onPressed: value <= min ? null : () => onChanged((value - step).clamp(min, max)), icon: const Icon(Icons.remove), tooltip: 'ลด'),
        TextButton(
          onPressed: () async {
            var t = '$value';
            await sheet(context, 'ใส่ตัวเลข $min ถึง $max', (_, _) => [Field('', t, (v) => t = v, number: true)], foot: (c, _) => [
                  Expanded(child: FilledButton(onPressed: () {
                    final n = int.tryParse(t.trim());
                    if (n == null || n < min || n > max) return toast('ใส่ตัวเลข $min ถึง $max');
                    onChanged(n);
                    Navigator.pop(c);
                  }, child: const Text('ใช้ค่านี้'))),
                ]);
          },
          style: TextButton.styleFrom(minimumSize: const Size(84, 48)),
          child: Text('$value $unit', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, decoration: TextDecoration.none)),
        ),
        IconButton.outlined(onPressed: value >= max ? null : () => onChanged((value + step).clamp(min, max)), icon: const Icon(Icons.add), tooltip: 'เพิ่ม'),
      ]);
}

/// ตัวอย่างลุคสดๆ ใช้ภาพและสินค้าจริง
class Preview extends StatelessWidget {
  final double width;
  const Preview({super.key, required this.width});
  @override
  Widget build(BuildContext context) {
    AppScope.watch(context);
    final c = app.cfg, l = lookOf(c['theme'] == 'auto' ? Ai.guessTheme(app.product) : c['theme']), p = app.product, k = width / 1080;
    final m = (c['media'] as List).map((x) => app.db.get('media', x['id'])).whereType<J>().firstOrNull, hl = (p?['highlights'] as List? ?? []).firstOrNull ?? 'จุดเด่นสินค้า';
    const shadow = [Shadow(blurRadius: 3), Shadow(blurRadius: 3)];
    Widget tag(String t, String box, String fg, double size, [double pad = 28]) => Container(
          padding: EdgeInsets.symmetric(horizontal: pad * k, vertical: 10 * k),
          decoration: BoxDecoration(color: hex(box), borderRadius: BorderRadius.circular(l.r * k)),
          child: Text(t, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: l.display, fontSize: size * k, height: 1.35, color: hex(fg), shadows: box.isEmpty ? shadow : null)),
        );
    final head = '${c['headline']}'.isNotEmpty ? c['headline'] : cut('${p?['name'] ?? ''}', 24).isEmpty ? 'พาดหัวของคลิป' : cut(p!['name'], 24);
    return Semantics(
      label: 'ตัวอย่างลุค ${l.name}',
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: width, height: width * 16 / 9,
          child: Stack(children: [
            Positioned.fill(child: m == null ? const ColoredBox(color: Color(0xFF33415C)) : Pic(app.file('media', m['thumb']))),
            if (c['head'] == true) Positioned(top: 250 * k, left: 120 * k, right: 120 * k, child: Center(child: tag(head, l.box, l.head, 74, 44))),
            Positioned(top: 640 * k, left: 72 * k, right: 200 * k, child: Row(children: [
              if (c['numbers'] == true) tag('1', l.box.isEmpty ? l.acc : l.box, l.box.isEmpty ? l.acct : l.head, 46),
              SizedBox(width: 12 * k),
              if (c['labels'] == true) Flexible(child: tag(cut('$hl', 14), l.acc, l.acct, 46)),
            ])),
            if (c['price_tag'] == true && p?['price_min'] != null) Positioned(top: 830 * k, left: 0, right: 0, child: Center(child: tag(money(p!['price_min']), l.acc, l.acct, 92, 55))),
            if (c['subs'] == true) Positioned(top: 1290 * k, left: 60 * k, right: 60 * k, child: Center(child: Container(padding: EdgeInsets.symmetric(horizontal: 28 * k), color: c['backdrop'] == true ? Colors.black54 : null, child: Text('$hl', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: l.display, fontSize: 56 * k, color: Colors.white, shadows: shadow))))),
          ]),
        ),
      ),
    );
  }
}

class _Sources extends StatelessWidget {
  const _Sources();
  Future<void> _album() async {
    final x = await ImagePicker().pickMultipleMedia(maxWidth: 2400, maxHeight: 2400, imageQuality: 92);
    if (x.isNotEmpty) await app.addMedia([for (final f in x) (f.path, f.name)]);
  }

  Future<void> _shoot() async {
    final x = await ImagePicker().pickVideo(source: ImageSource.camera, maxDuration: const Duration(minutes: 10));
    if (x != null) await app.addMedia([(x.path, x.name)]);
  }

  @override
  Widget build(BuildContext context) {
    AppScope.watch(context);
    final list = app.cfg['media'] as List;
    void role(Map x) {
      final k = roles.keys.toList();
      x['role'] = k[(k.indexOf(x['role'] ?? 'auto') + 1) % 3];
      app.save();
    }

    return Panel(title: 'วิดีโอหรือรูปสินค้า', children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        LayoutBuilder(builder: (c, _) => Preview(width: MediaQuery.sizeOf(c).width.clamp(300, 520) * .38)),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Busy('จากอัลบั้ม', _album, icon: Icons.photo_library_outlined, filled: true, doing: 'กำลังเพิ่ม'),
          const SizedBox(height: 8),
          Busy('ถ่ายวิดีโอ', _shoot, icon: Icons.videocam_outlined, doing: 'กำลังเพิ่ม'),
          const SizedBox(height: 8),
          if (app.db.all('media').isNotEmpty) OutlinedButton(onPressed: () => _library(context), child: const Text('ไฟล์ที่เคยใช้')),
          const SizedBox(height: 10),
          Text(app.importing > 0 ? 'กำลังดูภาพ ${app.importing} ไฟล์' : 'ซ้ายมือคือตัวอย่างลุค', style: small),
        ])),
      ]),
      if (list.isNotEmpty) ...[
        const SizedBox(height: 14),
        SizedBox(
          height: 150,
          child: ListView.separated(
            scrollDirection: Axis.horizontal, itemCount: list.length, separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final x = list[i] as Map, m = app.db.get('media', x['id']);
              if (m == null) return const SizedBox();
              return ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(width: 92, child: Stack(fit: StackFit.expand, children: [
                  Pic(app.file('media', m['thumb'])),
                  Align(alignment: Alignment.topRight, child: IconButton(onPressed: () { list.remove(x); app.save(); }, icon: const Icon(Icons.cancel, color: Colors.white, shadows: [Shadow(blurRadius: 6)]), tooltip: 'เอาออก')),
                  Align(alignment: Alignment.bottomCenter, child: Material(color: ink.withValues(alpha: .88), child: InkWell(onTap: () => role(x), child: SizedBox(height: 40, width: double.infinity, child: Center(child: Text(roles[x['role'] ?? 'auto']!, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600))))))),
                ])),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        const Text('แตะป้ายใต้ภาพเพื่อเปลี่ยนบทบาท ภาพเสริมจะไม่ใช้เสียง', style: small),
      ],
    ]);
  }
}

Future<void> _library(BuildContext context) => sheet(context, 'ไฟล์ที่เคยใช้', (c, set) {
      final list = app.cfg['media'] as List;
      return [
        const Text('แตะเพื่อเลือก กดค้างเพื่อลบไฟล์', style: small),
        const SizedBox(height: 10),
        GridView.count(crossAxisCount: 4, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: .62, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), children: [
          for (final m in app.db.all('media'))
            Builder(builder: (_) {
              final at = list.indexWhere((x) => x['id'] == m['id']);
              return InkWell(
                onTap: () => set(() {
                  at < 0 ? list.add({'id': m['id'], 'role': 'auto'}) : list.removeAt(at);
                  app.save();
                }),
                onLongPress: () async {
                  final busy = app.db.all('job').any((j) => !const ['done', 'error', 'canceled'].contains(j['status']) && (j['cfg']['media'] as List).any((x) => x['id'] == m['id']));
                  if (busy) return toast('ไฟล์นี้ยังถูกใช้ในงานที่กำลังทำ');
                  if (!await confirm(c, 'ลบไฟล์นี้จากแอป', 'ลบไฟล์', 'ต้นฉบับในอัลบั้มยังอยู่ แต่คลิปที่ใช้ไฟล์นี้จะทำใหม่ไม่ได้')) return;
                  set(() {
                    list.removeWhere((x) => x['id'] == m['id']);
                    app.db.remove('media', m['id']);
                    app.save();
                  });
                },
                child: Stack(fit: StackFit.expand, children: [
                  Pic(app.file('media', m['thumb'])),
                  if (at >= 0) Container(alignment: Alignment.topRight, padding: const EdgeInsets.all(4), decoration: BoxDecoration(border: Border.all(color: tagY, width: 4)), child: const Icon(Icons.check_circle, color: tagY)),
                ]),
              );
            }),
        ]),
      ];
    }, foot: (c, _) => [Expanded(child: FilledButton(onPressed: () => Navigator.pop(c), child: const Text('เสร็จแล้ว')))]);

class _Product extends StatefulWidget {
  const _Product();
  @override
  State<_Product> createState() => _ProductState();
}

class _ProductState extends State<_Product> {
  final link = TextEditingController();
  @override
  void dispose() {
    link.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    var t = link.text;
    if (t.trim().isEmpty) t = (await Clipboard.getData('text/plain'))?.text ?? '';
    if (t.trim().isEmpty) throw AppError('คัดลอกลิงก์สินค้ามาก่อน');
    await app.addLink(t);
    link.clear();
    if (mounted && app.product?['name'] == '') editProduct(context);
  }

  Future<void> _scan() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 90);
    if (x == null) return;
    final d = await app.ai.scan(await app.pipe.small(x.path));
    app.useProduct(app.db.add('product', {'name': '', 'link': '', 'highlights': <String>[], ...d}..removeWhere((_, v) => v == null)));
    if (mounted) editProduct(context);
  }

  @override
  Widget build(BuildContext context) {
    AppScope.watch(context);
    final p = app.product;
    if (p == null) {
      return Panel(title: 'สินค้า', children: [
        Row(children: [
          Expanded(child: TextField(controller: link, decoration: const InputDecoration(hintText: 'วางลิงก์ Shopee หรือ Lazada'), onSubmitted: (_) => tryDo(_fetch))),
          const SizedBox(width: 8),
          Busy('ดึงข้อมูล', _fetch, filled: true, doing: 'กำลังดึง'),
        ]),
        Wrap(spacing: 4, children: [
          TextButton(onPressed: () { app.useProduct(app.db.add('product', {'name': '', 'link': '', 'highlights': <String>[]})); editProduct(context); }, child: const Text('กรอกเอง')),
          if (app.ai.ready) TextButton(onPressed: () { toast('AI กำลังอ่านภาพหลังเลือกรูป'); tryDo(_scan); }, child: const Text('ให้ AI อ่านจากภาพหน้าจอ')),
          if (app.db.all('product').any((x) => x['name'] != '')) TextButton(onPressed: () => _history(context), child: const Text('สินค้าที่เคยใช้')),
        ]),
        const Text('แชร์สินค้าจากแอป Shopee หรือ Lazada มาที่ป้ายคลิปได้เลย', style: small),
      ]);
    }
    final hi = p['price_max'] as num?, lo = p['price_min'] as num?, img = '${p['image'] ?? ''}';
    final facts = [p['platform'], if (p['sold'] != null) 'ขายแล้ว ${p['sold']}', if (p['rating'] != null) 'คะแนน ${p['rating']}', if (p['commission_rate'] != null) 'ค่าคอม ${p['commission_rate']}%${p['commission'] == null ? '' : ' (${money(p['commission'])})'}'].where((x) => x != null && x != '').join(', ');
    return Panel(title: 'สินค้า', action: TextButton(onPressed: () => app.useProduct(null), child: const Text('เปลี่ยน')), children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: () => tryDo(() async {
            final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 92);
            if (x != null) app.db.patch('product', p['id'], {'image': await app.pipe.importPicture(x.path)});
          }),
          child: ClipRRect(borderRadius: BorderRadius.circular(6), child: img.isEmpty ? Container(width: 92, height: 92, color: bg, alignment: Alignment.center, child: const Text('เพิ่มรูป', style: small)) : Pic(app.file('media', img), w: 92, h: 92)),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p['name'] == '' ? 'ยังไม่มีชื่อสินค้า' : p['name'], maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (lo != null) Text('${money(lo)}${hi != null && hi > lo ? ' – ${money(hi)}' : ''}', style: const TextStyle(fontFamily: 'Mitr', fontSize: 20, color: red)),
          if (facts.isNotEmpty) Text(facts, style: small),
        ])),
      ]),
      for (final n in app.notes) Padding(padding: const EdgeInsets.only(top: 8), child: Text(n, style: small.copyWith(color: red))),
      Field('จุดเด่น บรรทัดละข้อ', (p['highlights'] as List? ?? []).join('\n'), (v) => app.db.patch('product', p['id'], {'highlights': v.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList()}), key: ValueKey(p['id']), lines: 3, hint: 'เช่น ปรับแรงลมได้ 3 ระดับ'),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton(onPressed: () => editProduct(context), child: const Text('แก้ข้อมูลและราคา')),
        if (app.ai.ready) ...[
          Busy('ให้ AI หาจุดเด่น', () async => app.db.patch('product', p['id'], {'highlights': await app.ai.highlights(p, await app.pipe.smallPicture(p))}), doing: 'กำลังอ่าน'),
          Busy('สร้างวิดีโอเพิ่มด้วย AI', () => _prompts(context, p), doing: 'กำลังคิด'),
        ],
      ]),
    ]);
  }
}

Future<void> _history(BuildContext context) => sheet(context, 'สินค้าที่เคยใช้', (c, set) => [
      for (final p in app.db.all('product').where((x) => x['name'] != ''))
        ListTile(
          contentPadding: EdgeInsets.zero, title: Text(p['name'], maxLines: 2, overflow: TextOverflow.ellipsis), subtitle: p['price_min'] == null ? null : Text(money(p['price_min']), style: small),
          onTap: () { app.useProduct(p); Navigator.pop(c); },
          trailing: IconButton(tooltip: 'ลบสินค้า', icon: const Icon(Icons.delete_outline), onPressed: () async { if (await confirm(c, 'ลบสินค้านี้', 'ลบ')) set(() => app.db.remove('product', p['id'])); }),
        ),
    ]);

Future<void> _prompts(BuildContext context, J p) async {
  final list = await app.ai.videoPrompts(p, await app.pipe.smallPicture(p)), img = '${p['image'] ?? ''}';
  if (!context.mounted) return;
  await sheet(context, 'สร้างวิดีโอเพิ่มด้วย AI', (_, _) => [
        const Text('ส่ง prompt พร้อมรูปสินค้าไปแอปสร้างวิดีโอ เช่น Meta AI หรือ Grok แล้วนำคลิปที่ได้กลับมาเพิ่มที่นี่', style: small),
        for (final x in list) ...[
          const SizedBox(height: 16),
          Text(x['title'], style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(x['prompt'], style: small),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            Busy('ส่งไปแอปอื่น', () async {
              // บางแอปรับเฉพาะรูป จึงคัดลอกข้อความไว้ให้วางด้วย
              await Clipboard.setData(ClipboardData(text: x['prompt']));
              await SharePlus.instance.share(ShareParams(text: x['prompt'], files: img.isEmpty ? null : [XFile(app.file('media', img), mimeType: 'image/jpeg')]));
            }, icon: Icons.ios_share),
            OutlinedButton(onPressed: () { Clipboard.setData(ClipboardData(text: x['prompt'])); toast('คัดลอกแล้ว'); }, child: const Text('คัดลอก')),
          ]),
        ],
      ]);
}

Future<void> editProduct(BuildContext context) {
  final p = app.product!, d = <String, String>{};
  Widget f(String k, String n, {int lines = 1, bool number = false}) => Field(n, '${p[k] ?? ''}', (v) => d[k] = v, lines: lines, number: number);
  return sheet(context, 'ข้อมูลสินค้า', (_, _) => [
        f('name', 'ชื่อสินค้า', lines: 2),
        Row(children: [Expanded(child: f('price_min', 'ราคาต่ำสุด (บาท)', number: true)), const SizedBox(width: 10), Expanded(child: f('price_max', 'ราคาสูงสุด (บาท)', number: true))]),
        Row(children: [Expanded(child: f('commission_rate', 'ค่าคอม (%)', number: true)), const SizedBox(width: 10), Expanded(child: f('commission', 'ค่าคอมต่อชิ้น (บาท)', number: true))]),
        f('link', 'ลิงก์ Affiliate'),
        f('description', 'รายละเอียดจากหน้าร้าน', lines: 4),
      ], foot: (c, _) => [
        Expanded(child: FilledButton(onPressed: () {
          final name = (d['name'] ?? p['name'] ?? '').trim();
          if (name.isEmpty) return toast('ใส่ชื่อสินค้าก่อน');
          app.db.patch('product', p['id'], {for (final e in d.entries) e.key: const ['price_min', 'price_max', 'commission_rate', 'commission'].contains(e.key) ? num.tryParse(e.value.replaceAll(RegExp(r'[^\d.]'), '')) : e.value.trim()});
          app.notes = [];
          Navigator.pop(c);
        }, child: const Text('บันทึกสินค้า'))),
      ]);
}

class _Brief extends StatefulWidget {
  const _Brief();
  @override
  State<_Brief> createState() => _BriefState();
}

class _BriefState extends State<_Brief> {
  final stt = SpeechToText();
  bool on = false;
  Future<void> _talk() async {
    if (on) return stt.stop();
    FocusScope.of(context).unfocus();
    final ok = await stt.initialize(onStatus: (s) {
      if (s != 'listening' && mounted) setState(() => on = false);
    }, onError: (_) {
      if (mounted) setState(() => on = false);
      toast('ฟังไม่ชัด ลองพูดใหม่');
    });
    if (!ok) throw AppError('อนุญาตให้ใช้ไมค์และการรู้จำเสียงในตั้งค่าของมือถือก่อน');
    final before = '${app.cfg['brief']}'.trim();
    setState(() => on = true);
    await stt.listen(listenOptions: SpeechListenOptions(localeId: 'th_TH', pauseFor: const Duration(seconds: 4), listenFor: const Duration(minutes: 1)), onResult: (r) => app.set('brief', cut('$before ${r.recognizedWords}', 500)));
  }

  @override
  Widget build(BuildContext context) {
    AppScope.watch(context);
    return Panel(title: 'บรีฟ', children: [
        Field('', app.cfg['brief'], (v) { app.cfg['brief'] = v; app.save(); }, lines: 2, max: 500, hint: 'อยากให้เล่าอะไร น้ำเสียงแบบไหน จบยังไง'),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(onPressed: () => tryDo(_talk), style: on ? FilledButton.styleFrom(backgroundColor: red) : null, icon: Icon(on ? Icons.stop : Icons.mic), label: Text(on ? 'หยุดฟัง' : 'พูดบรีฟ')),
          for (final t in const ['เน้นสินค้า', 'กระชับ เร็ว', 'เหมือนเพื่อนบอกเพื่อน', 'จบด้วยชวนซื้อ']) OutlinedButton(onPressed: () { FocusScope.of(context).unfocus(); app.set('brief', '${app.cfg['brief']} $t'.trim()); }, child: Text(t)),
        ]),
      ]);
  }
}

// ---------- แผ่นตั้งค่าย่อย ----------
Widget _wrap(List<Widget> c) => Wrap(spacing: 8, runSpacing: 8, children: c);
Widget _t(String s) => Padding(padding: const EdgeInsets.only(top: 18, bottom: 8), child: Text(s, style: const TextStyle(fontWeight: FontWeight.w600)));
Widget _tog(StateSetter set, String k, String n, [String? d]) => Toggle(n, app.cfg[k], (v) => set(() => app.set(k, v)), hint: d);

Future<void> _look(BuildContext context) => sheet(context, 'ลุค', (c, set) => [
      Center(child: Preview(width: MediaQuery.sizeOf(c).width * .42)),
      const SizedBox(height: 14),
      _wrap([Choice('เลือกให้ตามสินค้า', app.cfg['theme'] == 'auto', () => set(() => app.set('theme', 'auto'))), for (final l in looks) Choice(l.name, app.cfg['theme'] == l.id, () => set(() => app.set('theme', l.id)))]),
      _tog(set, 'learn', 'เรียนรู้จากผลงาน', 'ใช้สไตล์ของคลิปที่ยอดวิวหรือค่าคอมดี กรอกยอดได้ในหน้าคลิป'),
      _tog(set, 'endcard', 'ฉากปิดท้าย 2 วินาที', 'รูปสินค้า ราคา และข้อความชวนซื้อ'),
      if (app.cfg['endcard'] == true) Field('ข้อความชวนซื้อตอนจบ', app.cfg['closing'], (v) { app.cfg['closing'] = v; app.save(); }, max: 24, hint: 'เว้นว่างให้ AI คิด เช่น อย่าช้า รีบเลย'),
    ]);

Future<void> _voice(BuildContext context) => sheet(context, 'เสียงพูด', (c, set) {
      final e = app.cfg['engine'], name = app.cfg['voice_name'];
      void pick(String v) => set(() => app.set('voice_name', v));
      return [
        _wrap([for (final x in voices.entries) Choice(x.value.$1, app.cfg['voice'] == x.key, () => set(() => app.set('voice', x.key)), hint: x.value.$2)]),
        if (app.cfg['voice'] == 'original') _tog(set, 'cut_flubs', 'ตัดช่วงที่พูดผิด', 'ต้องมี Gemini API key'),
        if (const ['ai', 'mix'].contains(app.cfg['voice'])) ...[
          _t('ใช้เสียงจาก'),
          _wrap([
            Choice('เสียงในเครื่อง', e == 'device', () => set(() => app.set('engine', 'device')), hint: 'ฟรี ไม่ใช้เน็ต'),
            Choice('Gemini', e == 'gemini', () => set(() => app.set('engine', 'gemini')), hint: app.ai.gemini ? 'เป็นธรรมชาติกว่า' : 'ใส่ key ในหน้าตั้งค่า'),
            Choice('ElevenLabs', e == 'eleven', () => set(() => app.set('engine', 'eleven')), hint: app.settings['eleven_voice'] == '' ? 'ใส่ key ในหน้าตั้งค่า' : 'เสียงจากหน้าตั้งค่า'),
          ]),
          if (e == 'gemini') ...[
            _t('เสียง'),
            _wrap([for (final v in app.db.all('voice')) Choice(v['name'], name == v['voice'], () => pick(v['voice']), hint: 'เสียงของคุณ'), for (final v in geminiVoices.entries) Choice(v.value, name == v.key, () => pick(v.key))]),
            const SizedBox(height: 4),
            const Text('สร้างเสียงจำลองของตัวเองได้ในหน้าตั้งค่า', style: small),
          ],
          if (e == 'device' && app.deviceVoices.length > 1) ...[
            _t('เสียง'),
            _wrap([for (var i = 0; i < app.deviceVoices.length; i++) Choice('เสียง ${i + 1}', name == app.deviceVoices[i], () => pick(app.deviceVoices[i]))]),
          ],
          const SizedBox(height: 12),
          Busy('ฟังตัวอย่าง', () async => playSound(await app.pipe.speakFile('วันนี้พามาดูของน่าใช้กัน', app.cfg['engine'], app.cfg['voice_name'])), icon: Icons.volume_up_outlined, doing: 'กำลังสร้างเสียง'),
          _t('ความเร็วเสียง ${(app.cfg['speed'] as double).toStringAsFixed(2)}×'),
          Slider(value: app.cfg['speed'], min: .8, max: 1.5, divisions: 14, onChanged: (v) => set(() => app.set('speed', (v * 100).round() / 100))),
        ],
      ];
    });

Future<void> _music(BuildContext context) => sheet(context, 'เพลงและเอฟเฟกต์', (c, set) {
      final own = app.db.all('track'), now = app.cfg['music'];
      void pick(String k) => set(() => app.set('music', k));
      return [
        _wrap([Choice('เลือกให้ตามลุค', now == 'auto', () => pick('auto')), Choice('ไม่ใส่เพลง', now == 'none', () => pick('none')), for (final t in tracks.entries) Choice(t.value, now == t.key, () => pick(t.key)), for (final t in own) Choice(t['name'], now == t['id'], () => pick(t['id']), hint: 'เพลงของคุณ')]),
        const SizedBox(height: 10),
        _wrap([
          if (tracks.containsKey(now) || own.any((t) => t['id'] == now)) Busy('ฟังเพลงนี้', () => playSound(tracks.containsKey(now) ? '${app.pipe.assets}/music/$now.m4a' : app.file('music', own.firstWhere((t) => t['id'] == now)['file'])), icon: Icons.play_arrow),
          Busy('ใช้เสียงจากวิดีโอในเครื่อง', () async {
            final x = await ImagePicker().pickVideo(source: ImageSource.gallery);
            if (x == null) return;
            final t = await app.pipe.importTrack(x.path, x.name);
            pick(t['id']);
          }, icon: Icons.add, doing: 'กำลังเพิ่ม'),
          if (own.any((t) => t['id'] == now)) OutlinedButton(onPressed: () { app.db.remove('track', now); pick('auto'); }, child: const Text('ลบเพลงนี้', style: TextStyle(color: red))),
        ]),
        const SizedBox(height: 8),
        const Text('เพลงในแอปสังเคราะห์ขึ้นเอง ส่วนเพลงที่คุณเพิ่มต้องมีสิทธิ์ใช้', style: small),
        _t('ความดังเพลง'),
        Slider(value: (app.cfg['music_vol'] as double).clamp(.1, 1.5), min: .1, max: 1.5, divisions: 14, onChanged: (v) => set(() => app.set('music_vol', v))),
        _t('เอฟเฟกต์เสียง'),
        _wrap([for (final x in sfxNames.entries) Choice(x.value, app.cfg['sfx'] == x.key, () => set(() => app.set('sfx', x.key)))]),
      ];
    }).whenComplete(stopSound);

Future<void> _text(BuildContext context) => sheet(context, 'ข้อความบนคลิป', (c, set) => [
      Field('พาดหัว', app.cfg['headline'], (v) { app.cfg['headline'] = v; app.save(); }, max: 60, hint: 'เว้นว่างให้ AI คิด'),
      _tog(set, 'head', 'แสดงพาดหัว'),
      _tog(set, 'subs', 'ซับไตเติล'),
      if (app.cfg['subs'] == true) ...[
        _t('แบบซับ'),
        _wrap([for (final x in subNames.entries) Choice(x.value, app.cfg['sub_style'] == x.key, () => set(() => app.set('sub_style', x.key)))]),
        _t('ตำแหน่งและขนาดซับ'),
        _wrap([for (final x in subPosNames.entries) Choice(x.value, app.cfg['sub_pos'] == x.key, () => set(() => app.set('sub_pos', x.key)))]),
        const SizedBox(height: 8),
        _wrap([for (final x in subSizeNames.entries) Choice(x.value, app.cfg['sub_size'] == x.key, () => set(() => app.set('sub_size', x.key)))]),
      ],
      _tog(set, 'labels', 'ป้ายจุดเด่น', 'ขึ้นตอนพูดถึงจุดเด่น'),
      _tog(set, 'numbers', 'เลขลำดับ', 'ขึ้นตอนไล่เป็นข้อ'),
      _tog(set, 'price_tag', 'ป้ายราคา', 'ใช้ราคาจากข้อมูลสินค้าเท่านั้น'),
      _tog(set, 'backdrop', 'พื้นหลังซับ', 'ช่วยให้อ่านชัดเมื่อภาพสว่าง'),
      _tog(set, 'progress_bar', 'แถบเวลา', 'แถบสีวิ่งด้านบนคลิป'),
    ]);

Future<void> _picture(BuildContext context) => sheet(context, 'ภาพ', (c, set) => [
      _t('วิดีโอแนวนอน'),
      _wrap([for (final x in fitNames.entries) Choice(x.value.$1, app.cfg['fit'] == x.key, () => set(() => app.set('fit', x.key)), hint: x.value.$2)]),
      _t('สีภาพ'),
      _wrap([for (final x in gradeNames.entries) Choice(x.value, app.cfg['grade'] == x.key, () => set(() => app.set('grade', x.key)))]),
      _t('ตอนเปลี่ยนประโยค'),
      _wrap([for (final x in transitions.entries) Choice(x.value.$1, app.cfg['transition'] == x.key, () => set(() => app.set('transition', x.key)))]),
      _t('การเคลื่อนไหวของภาพ'),
      _wrap([for (final x in motionNames.entries) Choice(x.value, app.cfg['motion'] == x.key, () => set(() => app.set('motion', x.key)))]),
      _t('เอฟเฟกต์ภาพ'),
      _wrap([for (final x in fxNames.entries) Choice(x.value, app.cfg['fx'] == x.key, () => set(() => app.set('fx', x.key)))]),
    ]);

Future<void> _recipes(BuildContext context) {
  var name = '';
  return sheet(context, 'สูตรที่บันทึกไว้', (c, set) => [
        for (final r in app.db.all('recipe'))
          ListTile(
            contentPadding: EdgeInsets.zero, title: Text(r['name']), subtitle: Text('${modes[r['cfg']['mode']]?.$1}, ${r['cfg']['length']} วิ, ${themeName(J.from(r['cfg']))}', style: small),
            onTap: () { app.cfg = cleanCfg({...r['cfg'], 'media': app.cfg['media'], 'product_id': app.cfg['product_id']}); app.save(); Navigator.pop(c); toast('ใช้สูตร ${r['name']}'); },
            trailing: IconButton(tooltip: 'ลบสูตร', icon: const Icon(Icons.delete_outline), onPressed: () async { if (await confirm(c, 'ลบสูตรนี้', 'ลบ')) set(() => app.db.remove('recipe', r['id'])); }),
          ),
        Field('บันทึกการตั้งค่าตอนนี้เป็นสูตร', name, (v) => name = v, max: 30, hint: 'ชื่อสูตร'),
      ], foot: (c, set) => [
        Expanded(child: FilledButton(onPressed: () {
          if (name.trim().isEmpty) return toast('ตั้งชื่อสูตรก่อน');
          app.db.add('recipe', {'name': name.trim(), 'cfg': {...app.cfg, 'media': [], 'product_id': '', 'headline': ''}});
          Navigator.pop(c);
          toast('บันทึกสูตรแล้ว');
        }, child: const Text('บันทึกสูตร'))),
      ]);
}

// ---------- ปุ่มตัด ----------
class CutBar extends StatelessWidget {
  const CutBar({super.key});
  @override
  Widget build(BuildContext context) {
    AppScope.watch(context);
    final c = app.cfg, ok = (c['media'] as List).isNotEmpty && app.importing == 0, own = c['voice'] == 'read' || c['voice'] == 'dub';
    final hint = app.importing > 0 ? 'รอเพิ่มไฟล์ให้เสร็จ' : !ok ? 'เลือกวิดีโอก่อน' : c['review'] == true || own ? 'ให้ตรวจบทก่อน แล้วค่อยตัด' : 'ตัดรวดเดียวจนเสร็จ';
    return Material(
      color: ok ? tagY : const Color(0xFFCBD3E0),
      child: InkWell(
        onTap: ok ? () => _confirm(context) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('ตัดคลิป', style: TextStyle(fontFamily: 'Mitr', fontSize: 23, height: 1.3)), Text(hint, style: const TextStyle(fontSize: 14, height: 1.4))])),
            Text('${c['count'] > 1 ? '${c['count']}×' : ''}${c['length']}', style: TextStyle(fontFamily: 'Mitr', fontSize: 32, height: 1.2, color: ok ? red : mute)),
            const Padding(padding: EdgeInsets.only(left: 4, bottom: 5), child: Text('วิ')),
          ]),
        ),
      ),
    );
  }

  Future<void> _confirm(BuildContext context) async {
    if (app.settings['ask'] != '1') return _start();
    final c = app.cfg, n = (c['media'] as List).length;
    Widget r(String a, String b) => Container(padding: const EdgeInsets.symmetric(vertical: 10), decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: line))), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 104, child: Text(a, style: const TextStyle(color: mute))), Expanded(child: Text(b, textAlign: TextAlign.right))]));
    final go = await sheet<bool>(context, 'ตรวจตั้งค่าก่อนตัด', (_, set) => [
          r('วิดีโอ', '$n ไฟล์'),
          r('จะได้', '${c['count']} คลิป, ราว ${c['length']} วินาที, 9:16'),
          r('แบบคลิป', modes[c['mode']]!.$1),
          r('สินค้า', app.product?['name'] ?? 'ไม่ได้ระบุ'),
          r('ลุค', themeName(c)),
          r('เสียงพูด', voiceName(c)),
          r('เพลง', '${musicName(c)}, เอฟเฟกต์${sfxNames[c['sfx']]}'),
          r('ปิดท้าย', c['endcard'] != true ? 'ไม่มี' : '${c['closing']}'.isEmpty ? 'ให้ AI คิดข้อความ' : c['closing']),
          Toggle('หยุดให้ตรวจบทก่อน', c['review'], (v) => set(() => app.set('review', v))),
          Toggle('ถามก่อนตัดทุกครั้ง', app.settings['ask'] == '1', (v) => set(() => app.setSettings({'ask': v ? '1' : '0'}))),
        ], foot: (c, _) => [
          Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(c), child: const Text('แก้ตั้งค่า'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton(style: yellow, onPressed: () => Navigator.pop(c, true), child: const Text('ตัดคลิป'))),
        ]);
    if (go == true) _start();
  }

  void _start() {
    app.cut();
    app.go(1);
  }
}
