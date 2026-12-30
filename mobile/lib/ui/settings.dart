import 'dart:io';
import 'package:flutter/material.dart';
import 'package:record/record.dart';
import '../core/ai.dart';
import '../core/ff.dart';
import '../state.dart';
import 'kit.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final d = <String, String>{};
  int? _size;
  Widget f(String k, String n, {bool secret = false, int lines = 1}) => Field(n, secret ? '' : app.settings[k]!, (v) => d[k] = v, key: ValueKey('$k${app.settings[k]!.length}'), secret: secret, lines: lines, hint: secret && app.settings[k]!.isNotEmpty ? 'บันทึกไว้แล้ว' : null);

  static const _names = {'gemini': 'Gemini', 'shopee': 'Shopee Affiliate', 'eleven': 'ElevenLabs'};
  bool _has(String w) => {'gemini': app.settings['gemini_key'] != '', 'shopee': app.settings['shopee_app_id'] != '' && app.settings['shopee_secret'] != '', 'eleven': app.settings['eleven_key'] != '' && app.settings['eleven_voice'] != ''}[w]!;
  Widget _chip(bool on, [String off = 'ยังไม่ได้ใส่ key']) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        decoration: BoxDecoration(color: on ? const Color(0xFFD9F0E5) : const Color(0xFFE3E8F1), borderRadius: BorderRadius.circular(3)),
        child: Text(on ? 'พร้อมใช้' : off, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: on ? const Color(0xFF07593A) : mute)),
      );
  Widget _need(String name, String detail, [String? key]) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name), Text(key == null ? '$detail ไม่ต้องใช้ key' : '$detail ใช้ key ของ ${_names[key]}', style: small)])),
          const SizedBox(width: 10),
          _chip(key == null || _has(key)),
        ]),
      );
  Widget _test(String w) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Busy('บันทึกแล้วทดสอบ', () async {
          await _save();
          await app.ai.check(w);
          toast('${_names[w]} ใช้ได้');
        }, doing: 'กำลังทดสอบ'),
      );

  Future<void> _save() async {
    d.removeWhere((k, v) => const ['gemini_key', 'eleven_key', 'shopee_secret'].contains(k) && v.trim().isEmpty);
    await app.setSettings(Map.of(d));
    d.clear();
    if (mounted) FocusScope.of(context).unfocus();
    toast('บันทึกการตั้งค่าแล้ว');
  }

  Future<void> _clear() async {
    if (!await confirm(context, 'ลบ API key ทั้งหมด', 'ลบ key')) return;
    await app.setSettings({'gemini_key': '', 'eleven_key': '', 'shopee_secret': ''});
    toast('ลบ key แล้ว');
  }

  @override
  Widget build(BuildContext context) {
    AppScope.watch(context);
    if (app.tab != 3) _size = null;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
        Panel(title: 'อะไรต้องใช้ API key', children: [
          const Text('ไม่ใส่ key เลยก็ตัดคลิปได้ โดยกรอกชื่อ ราคา และจุดเด่นสินค้าเอง', style: small),
          _need('ตัดต่อ ซับ ป้าย เพลง', 'ทำในมือถือ'),
          _need('เสียงในเครื่อง อัดเสียงเอง', 'ไม่ใช้เน็ต'),
          _need('AI เขียนบทและเลือกช็อต', 'รวมอ่านภาพสินค้าและถอดเสียง', 'gemini'),
          _need('เสียง Gemini และเสียงจำลอง', 'เป็นธรรมชาติกว่า', 'gemini'),
          _need('ราคาและค่าคอมอัตโนมัติ', 'ดึงจากลิงก์ Shopee', 'shopee'),
          _need('เสียง ElevenLabs', 'ไม่จำเป็นถ้าใช้ Gemini', 'eleven'),
        ]),
        Panel(title: 'Gemini', action: _chip(_has('gemini')), children: [
          const Text('ใช้เขียนบท เลือกช็อต อ่านภาพสินค้า ถอดเสียง และพากย์ สร้าง key ได้ที่ aistudio.google.com ค่าใช้จ่ายคิดตามบัญชี Google ของคุณ', style: small),
          f('gemini_key', 'API key', secret: true),
          f('gemini_model', 'โมเดลเขียนบท'),
          f('gemini_tts_model', 'โมเดลเสียง'),
          _test('gemini'),
        ]),
        Panel(title: 'เสียงจำลองของฉัน', children: [
          const Text('อัดเสียงตัวเองแล้วให้ Gemini พากย์แทน ใช้ได้เฉพาะเสียงของคุณเอง เสียงที่อัดจะส่งไปเก็บที่ Google', style: small),
          for (final v in app.db.all('voice')) ListTile(contentPadding: EdgeInsets.zero, title: Text(v['name']), trailing: IconButton(tooltip: 'ลบจากแอป', icon: const Icon(Icons.delete_outline), onPressed: () async { if (await confirm(context, 'ลบเสียงนี้จากแอป', 'ลบ', 'เสียงที่เก็บกับ Google ลบได้ใน Google AI Studio')) app.db.remove('voice', v['id']); })),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: app.ai.ready ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ClonePage())) : null, child: Text(app.ai.ready ? 'สร้างเสียงของฉัน' : 'ใส่ Gemini API key ก่อน')),
        ]),
        Panel(title: 'Shopee Affiliate', action: _chip(_has('shopee')), children: [
          const Text('ใช้ดึงราคา ค่าคอม ยอดขาย และลิงก์ Affiliate ขอ App ID กับ Secret ได้ในเมนู Open API ของบัญชี Shopee Affiliate', style: small),
          f('shopee_app_id', 'App ID'),
          f('shopee_secret', 'Secret', secret: true),
          _test('shopee'),
        ]),
        Panel(title: 'ElevenLabs', action: _chip(_has('eleven'), 'ไม่บังคับ'), children: [const Text('ใช้เมื่ออยากได้เสียงจากคลัง ElevenLabs', style: small), f('eleven_key', 'API key', secret: true), f('eleven_voice', 'Voice ID'), f('eleven_model', 'โมเดล'), _test('eleven')]),
        Panel(title: 'คำที่ไม่ให้ใช้ในคลิป', children: [f('extra_banned', 'เพิ่มจากรายการในแอป คั่นด้วยจุลภาค', lines: 2)]),
        Busy('บันทึกการตั้งค่า', _save, filled: true, style: yellow),
        const SizedBox(height: 10),
        Toggle('หยุดให้ตรวจบทก่อน', app.cfg['review'], (v) => app.set('review', v)),
        Toggle('ถามก่อนตัดทุกครั้ง', app.settings['ask'] == '1', (v) => app.setSettings({'ask': v ? '1' : '0'})),
        TextButton(onPressed: _clear, child: const Text('ลบ API key ทั้งหมดจากเครื่องนี้')),
        Text('ใช้พื้นที่ ${((app.tab == 3 ? _size ??= app.db.size() : 0) / 1048576).round()} MB ลบวิดีโอต้นฉบับได้จาก "ไฟล์ที่เคยใช้" ในหน้าสร้าง', style: small),
      ]);
  }
}

class ClonePage extends StatefulWidget {
  const ClonePage({super.key});
  @override
  State<ClonePage> createState() => _ClonePageState();
}

class _ClonePageState extends State<ClonePage> {
  final rec = AudioRecorder(), files = <String, String>{};
  String? on;
  String name = 'เสียงของฉัน';
  final sw = Stopwatch();
  @override
  void dispose() {
    rec.dispose();
    stopSound();
    for (final f in files.values) {
      if (File(f).existsSync()) File(f).deleteSync();
    }
    super.dispose();
  }

  Future<void> _mic(String k) async {
    if (on != null) {
      final f = await rec.stop(), secs = sw.elapsed.inSeconds;
      setState(() => on = null);
      if (f == null) throw AppError('อัดเสียงไม่สำเร็จ ลองใหม่');
      if (k == 'sample' && (secs < 10 || secs > 31)) throw AppError('ตัวอย่างเสียงต้องยาว 10 ถึง 30 วินาที รอบนี้ได้ $secs วินาที');
      setState(() => files[k] = f);
      return;
    }
    if (!await rec.hasPermission()) throw AppError('อนุญาตให้ใช้ไมค์ก่อน');
    await rec.start(const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 24000, numChannels: 1), path: app.media.temp('wav').path);
    sw..reset()..start();
    setState(() => on = k);
  }

  Widget _part(String k, String title, String text) => Panel(title: title, children: [
        Text(text, style: const TextStyle(fontSize: 18, height: 1.7)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: FilledButton.icon(onPressed: on != null && on != k ? null : () => tryDo(() => _mic(k)), style: on == k ? FilledButton.styleFrom(backgroundColor: red) : null, icon: Icon(on == k ? Icons.stop : Icons.mic), label: Text(on == k ? 'หยุดอัด' : files[k] == null ? 'เริ่มอัด' : 'อัดใหม่'))),
          if (files[k] != null) ...[const SizedBox(width: 8), OutlinedButton(onPressed: on != null ? null : () => tryDo(() => playSound(files[k]!)), child: const Text('ฟัง'))],
        ]),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('สร้างเสียงของฉัน')),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          const Text('อัดในห้องเงียบ ใช้ไมค์และที่เดิมทั้งสองช่วง ต้องเป็นเจ้าของเสียงและอายุ 18 ปีขึ้นไป', style: small),
          const SizedBox(height: 10),
          _part('sample', 'ตัวอย่างเสียง 10 ถึง 30 วินาที', 'สวัสดี วันนี้มีของน่าใช้มาให้ดูกันอีกแล้ว ชิ้นนี้หยิบจับถนัดมือ น้ำหนักเบา พกไปไหนก็สะดวก ลองดูรายละเอียดใกล้ๆ กัน แล้วจะรู้ว่าทำไมถึงอยากมีติดบ้านไว้สักชิ้น ใครกำลังหาของขวัญให้คนพิเศษ ชิ้นนี้ก็น่ารักไม่แพ้ใครเลย'),
          _part('consent', 'คำยินยอมที่ Google กำหนด', consentText),
          Panel(children: [Field('ชื่อเสียง', name, (v) => name = v, max: 30)]),
        ]),
        bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: Busy('ส่งให้ Google สร้างเสียง', files.length < 2 || on != null ? null : () async {
          final n = name.trim().isEmpty ? 'เสียงของฉัน' : name.trim(), id = await app.ai.cloneVoice(n, File(files['sample']!), File(files['consent']!));
          app.db.add('voice', {'name': n, 'voice': id});
          app.set('engine', 'gemini');
          app.set('voice_name', id);
          if (context.mounted) Navigator.pop(context);
          toast('ใช้เสียงของคุณพากย์ได้แล้ว');
        }, filled: true, style: yellow, doing: 'กำลังสร้างเสียง'))),
      );
}
