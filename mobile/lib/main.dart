import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'state.dart';
import 'ui/clips.dart';
import 'ui/jobs.dart';
import 'ui/kit.dart';
import 'ui/make.dart';
import 'ui/settings.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PaiClip());
}

class PaiClip extends StatelessWidget {
  final bool boot;
  const PaiClip({super.key, this.boot = true});
  @override
  Widget build(BuildContext context) => AppScope(
          child: MaterialApp(
        title: 'ป้ายคลิป',
        debugShowCheckedModeBanner: false,
        theme: theme(),
        scaffoldMessengerKey: messenger,
        locale: const Locale('th'),
        supportedLocales: const [Locale('th'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Home(boot: boot),
      ));
}

class Home extends StatefulWidget {
  final bool boot;
  const Home({super.key, required this.boot});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String? error;
  @override
  void initState() {
    super.initState();
    if (widget.boot) _start();
  }

  Future<void> _start() async {
    try {
      await app.init();
      native.setMethodCallHandler((c) async {
        if (c.method == 'shared') _shared('${c.arguments}');
      });
      final s = await native.invokeMethod<String>('takeShared').catchError((_) => null);
      if (s != null) _shared(s);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  /// แชร์ลิงก์สินค้าจาก Shopee / Lazada เข้ามา
  void _shared(String text) {
    app.go(0);
    toast('กำลังดึงข้อมูลสินค้า');
    tryDo(() => app.addLink(text));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          if (!app.ready) {
            return Scaffold(
              backgroundColor: ink,
              body: Center(child: error == null ? const Text('ป้ายคลิป', style: TextStyle(fontFamily: 'Mitr', fontSize: 34, color: tagY)) : Padding(padding: const EdgeInsets.all(24), child: Text('เปิดแอปไม่สำเร็จ ปิดแล้วเปิดใหม่\n$error', style: const TextStyle(color: Colors.white)))),
            );
          }
          final live = app.db.all('job').where((j) => const ['queued', 'running', 'review', 'record'].contains(j['status'])).length;
          final fresh = app.db.all('clip').where((c) => c['posted'] != true).length;
          Widget icon(IconData i, [int n = 0]) => Badge(isLabelVisible: n > 0, label: Text('$n'), backgroundColor: red, child: Icon(i));
          final cutting = app.db.all('job').any((j) => const ['queued', 'running'].contains(j['status']));
          // ปิดหน้าจอหลักจะหยุด Dart ไปด้วย ระหว่างตัดจึงย่อแอปแทน
          return PopScope(
            canPop: !cutting,
            onPopInvokedWithResult: (did, _) {
              if (!did) native.invokeMethod('background');
            },
            child: Scaffold(
              appBar: AppBar(title: Text(const ['ป้ายคลิป', 'งาน', 'คลิป', 'ตั้งค่า'][app.tab])),
              body: IndexedStack(index: app.tab, children: const [MakePage(), JobsPage(), ClipsPage(), SettingsPage()]),
              bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
                if (app.tab == 0) const CutBar(),
                NavigationBar(selectedIndex: app.tab, onDestinationSelected: app.go, destinations: [
                  NavigationDestination(icon: icon(Icons.add_box_outlined), label: 'สร้าง'),
                  NavigationDestination(icon: icon(Icons.content_cut, live), label: 'งาน'),
                  NavigationDestination(icon: icon(Icons.video_library_outlined, fresh), label: 'คลิป'),
                  NavigationDestination(icon: icon(Icons.tune), label: 'ตั้งค่า'),
                ]),
              ]),
            ),
          );
        },
      );
}
