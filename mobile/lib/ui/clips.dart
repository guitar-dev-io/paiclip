import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';
import '../core/models.dart';
import '../core/ff.dart';
import '../state.dart';
import 'edit.dart';
import 'kit.dart';

const _days = ['จันทร์', 'อังคาร', 'พุธ', 'พฤหัสบดี', 'ศุกร์', 'เสาร์', 'อาทิตย์'], _months = ['มกราคม', 'กุมภาพันธ์', 'มีนาคม', 'เมษายน', 'พฤษภาคม', 'มิถุนายน', 'กรกฎาคม', 'สิงหาคม', 'กันยายน', 'ตุลาคม', 'พฤศจิกายน', 'ธันวาคม'];
String dayName(DateTime d) {
  final n = DateTime.now(), diff = DateTime(n.year, n.month, n.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  return diff == 0 ? 'วันนี้' : diff == 1 ? 'เมื่อวาน' : 'วัน${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
}

DateTime made(J c) => DateTime.fromMillisecondsSinceEpoch(c['created']);

class ClipsPage extends StatefulWidget {
  const ClipsPage({super.key});
  @override
  State<ClipsPage> createState() => _ClipsPageState();
}

class _ClipsPageState extends State<ClipsPage> {
  String q = '', f = 'all';
  DateTime? day;
  @override
  Widget build(BuildContext context) {
    AppScope.watch(context);
    final all = app.db.all('clip'), list = all.where((c) {
      final d = made(c);
      return (f == 'all' || (c['posted'] == true) == (f == 'posted')) && (day == null || DateUtils.isSameDay(d, day)) && (q.isEmpty || '${c['product_name']} ${c['headline']} ${c['caption']}'.toLowerCase().contains(q.toLowerCase()));
    }).toList();
    final groups = <String, List<J>>{};
    for (final c in list) {
      (groups[dayName(made(c))] ??= []).add(c);
    }
    return CustomScrollView(slivers: [
      SliverPadding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 0), sliver: SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: TextField(onChanged: (v) => setState(() => q = v), decoration: const InputDecoration(hintText: 'ค้นหาสินค้าหรือพาดหัว', prefixIcon: Icon(Icons.search)))),
          const SizedBox(width: 8),
          IconButton.outlined(tooltip: 'เลือกวัน', onPressed: () async {
            final d = await showDatePicker(context: context, initialDate: day ?? DateTime.now(), firstDate: DateTime(2026), lastDate: DateTime.now());
            if (d != null) setState(() => day = d);
          }, icon: const Icon(Icons.calendar_month)),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (k, n) in const [('all', 'ทั้งหมด'), ('new', 'ยังไม่โพสต์'), ('posted', 'โพสต์แล้ว')]) Choice(n, f == k, () => setState(() => f = k)),
          if (day != null) Choice('${dayName(day!)} ×', true, () => setState(() => day = null)),
        ]),
      ]))),
      if (list.isEmpty) SliverFillRemaining(hasScrollBody: false, child: Center(child: Text(all.isEmpty ? 'คลิปที่ตัดเสร็จจะอยู่ที่นี่' : 'ไม่พบคลิปที่ตรงกับที่เลือก'))),
      for (final g in groups.entries) ...[
        SliverPadding(padding: const EdgeInsets.fromLTRB(12, 18, 12, 8), sliver: SliverToBoxAdapter(child: Text('${g.key} (${g.value.length})', style: h2))),
        SliverPadding(padding: const EdgeInsets.symmetric(horizontal: 12), sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 200, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 9 / 16), itemCount: g.value.length,
          itemBuilder: (c, i) => _tile(c, g.value[i]),
        )),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ]);
  }

  Widget _tile(BuildContext context, J c) => ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: InkWell(onTap: () => openClip(context, c['id']), child: Stack(fit: StackFit.expand, children: [
          Pic(app.file('clips', c['thumb'])),
          Positioned(top: 8, left: 8, child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1), decoration: BoxDecoration(color: c['posted'] == true ? green : tagY, borderRadius: BorderRadius.circular(3)), child: Text(c['posted'] == true ? 'โพสต์แล้ว' : 'ยังไม่โพสต์', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c['posted'] == true ? Colors.white : ink)))),
          Align(alignment: Alignment.bottomCenter, child: Container(width: double.infinity, color: ink.withValues(alpha: .9), padding: const EdgeInsets.all(8), child: Text('${c['headline']}'.isEmpty ? '${c['product_name']}' : c['headline'], maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.35)))),
        ])),
      );
}

void openClip(BuildContext context, String id) => Navigator.push(context, MaterialPageRoute(builder: (_) => ClipPage(id)));

class ClipPage extends StatefulWidget {
  final String id;
  const ClipPage(this.id, {super.key});
  @override
  State<ClipPage> createState() => _ClipPageState();
}

class _ClipPageState extends State<ClipPage> {
  late J c = app.db.get('clip', widget.id)!;
  late String caption = '${c['caption']}${(c['hashtags'] as List).isEmpty ? '' : '\n\n${(c['hashtags'] as List).map((x) => '#$x').join(' ')}'}';
  void patch(Map m) => setState(() => c = app.db.patch('clip', widget.id, m) ?? c);
  String get path => app.file('clips', c['file']);
  void copy(String t) {
    Clipboard.setData(ClipboardData(text: t));
    toast('คัดลอกแล้ว');
  }

  Future<void> _remake() async {
    var th = c['theme'] as String, sp = 0.0, end = '${c['cta'] ?? ''}';
    final go = await sheet<bool>(context, 'ทำใหม่จากบทเดิม', (_, set) => [
          const Text('เสียงที่สร้างไว้ใช้ซ้ำได้ ไม่เสียโควตาเพิ่ม', style: small),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final l in looks) Choice(l.name, th == l.id, () => set(() => th = l.id))]),
          const SizedBox(height: 16),
          const Text('ความเร็วเสียง'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [Choice('เท่าเดิม', sp == 0, () => set(() => sp = 0)), for (final s in const [.9, 1.0, 1.1, 1.2, 1.3, 1.4]) Choice('$s×', sp == s, () => set(() => sp = s))]),
          Field('ข้อความชวนซื้อตอนจบ', end, (v) => end = v, max: 30),
        ], foot: (c, _) => [Expanded(child: FilledButton(style: yellow, onPressed: () => Navigator.pop(c, true), child: const Text('ทำคลิปใหม่')))]);
    if (go != true || !mounted) return;
    await tryDo(() async {
      app.pipe.remake(c, {'theme': th, 'closing': end.trim(), if (sp > 0) 'speed': sp});
      Navigator.popUntil(context, (r) => r.isFirst);
      app.go(1);
    });
  }

  void _edit() {
    final j = app.db.get('job', c['job']);
    if (j == null) return toast('บทของคลิปนี้ถูกลบไปแล้ว จึงตัดต่อใหม่ไม่ได้');
    Navigator.push(context, MaterialPageRoute(builder: (_) => EditorPage(plan: J.from(j['plan'][c['n']] as Map), cfg: cleanCfg(j['cfg']), product: app.db.get('product', j['cfg']['product_id']), recorded: true, action: 'ตัดคลิปใหม่', onDone: (p) async {
          app.pipe.remake(c, const {}, edited: p);
          Navigator.popUntil(context, (r) => r.isFirst);
          app.go(1);
          toast('คลิปเดิมยังอยู่ คลิปที่แก้จะเป็นคลิปใหม่');
        })));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('${c['headline']}'.isEmpty ? 'คลิป' : c['headline']), actions: [
          IconButton(tooltip: 'ลบคลิป', icon: const Icon(Icons.delete_outline), onPressed: () async {
            if (!await confirm(context, 'ลบคลิปนี้', 'ลบคลิป', 'คลิปที่บันทึกลงอัลบั้มแล้วยังอยู่') || !context.mounted) return;
            Navigator.pop(context);
            app.db.remove('clip', widget.id);
          }),
        ]),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          Center(child: SizedBox(width: MediaQuery.sizeOf(context).width.clamp(0, 420) * .66, child: Player(path))),
          const SizedBox(height: 10),
          if ((c['warnings'] as List).isNotEmpty) Panel(title: 'ควรตรวจก่อนโพสต์', children: [Text((c['warnings'] as List).join('\n'), style: const TextStyle(color: red))]),
          Panel(children: [
            Row(children: [
              Expanded(child: Busy('แชร์ไปโพสต์', () async {
                await Clipboard.setData(ClipboardData(text: caption));
                toast('คัดลอกแคปชั่นไว้แล้ว วางในแอปที่โพสต์ได้เลย');
                await SharePlus.instance.share(ShareParams(files: [XFile(path, mimeType: 'video/mp4')], text: caption));
              }, icon: Icons.ios_share, filled: true, style: yellow)),
              const SizedBox(width: 8),
              Expanded(child: Busy('ลงอัลบั้ม', () async {
                try {
                  await Gal.putVideo(path, album: 'PaiClip');
                } on GalException catch (_) {
                  throw AppError('บันทึกไม่ได้ ตรวจสิทธิ์อัลบั้มและพื้นที่ว่าง');
                }
                toast('บันทึกลงอัลบั้ม PaiClip แล้ว');
              }, icon: Icons.download, doing: 'กำลังบันทึก')),
            ]),
            Toggle('โพสต์แล้ว', c['posted'] == true, (v) => patch({'posted': v})),
            Row(children: [
              Expanded(child: Field('ยอดวิว', '${c['views'] ?? ''}', (v) => patch({'views': num.tryParse(v.replaceAll(',', ''))}), number: true)),
              const SizedBox(width: 10),
              Expanded(child: Field('ค่าคอมที่ได้ (บาท)', '${c['commission'] ?? ''}', (v) => patch({'commission': num.tryParse(v.replaceAll(',', ''))}), number: true)),
            ]),
          ]),
          Panel(title: 'แคปชั่น', children: [
            Field('', caption, (v) => caption = v, lines: 5),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [OutlinedButton(onPressed: () => copy(caption), child: const Text('คัดลอกแคปชั่น')), if ('${c['link']}'.isNotEmpty) OutlinedButton(onPressed: () => copy(c['link']), child: const Text('คัดลอกลิงก์สินค้า'))]),
          ]),
          FilledButton.icon(onPressed: _edit, icon: const Icon(Icons.movie_edit), label: const Text('ตัดต่อคลิปนี้')),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _remake, child: const Text('ทำใหม่จากบทเดิม')),
          const SizedBox(height: 8),
          Text('${c['duration']} วินาที, 1080×1920', style: small, textAlign: TextAlign.center),
        ]),
      );
}
