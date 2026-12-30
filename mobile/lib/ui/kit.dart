import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../core/ff.dart';

const ink = Color(0xFF14213A), mute = Color(0xFF55627B), line = Color(0xFFD3DAE6), bg = Color(0xFFE9EDF4), tagY = Color(0xFFFFE100), red = Color(0xFFD40028), green = Color(0xFF0A7A4D);
Color hex(String h) => h.isEmpty ? Colors.transparent : Color(int.parse('FF$h', radix: 16));
const h1 = TextStyle(fontFamily: 'Mitr', fontSize: 24, height: 1.35, color: ink), h2 = TextStyle(fontFamily: 'Mitr', fontSize: 18, height: 1.4, color: ink), small = TextStyle(fontSize: 14, height: 1.5, color: mute);

ThemeData theme() {
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(6));
  OutlineInputBorder b(Color c, [double w = 1.5]) => OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: c, width: w));
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Anuphan',
    scaffoldBackgroundColor: bg,
    colorScheme: const ColorScheme.light(primary: ink, onPrimary: Colors.white, secondary: tagY, onSecondary: ink, surface: Colors.white, onSurface: ink, error: red, outline: line),
    textTheme: const TextTheme(bodyMedium: TextStyle(fontSize: 16, height: 1.55, color: ink), bodyLarge: TextStyle(fontSize: 16, height: 1.55, color: ink)),
    appBarTheme: const AppBarTheme(backgroundColor: ink, foregroundColor: Colors.white, titleTextStyle: TextStyle(fontFamily: 'Mitr', fontSize: 20, color: Colors.white), elevation: 0, scrolledUnderElevation: 0),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(48, 48), shape: shape, textStyle: const TextStyle(fontFamily: 'Anuphan', fontSize: 16, fontWeight: FontWeight.w600))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 14), foregroundColor: ink, backgroundColor: Colors.white, side: const BorderSide(color: line, width: 1.5), shape: shape, textStyle: const TextStyle(fontFamily: 'Anuphan', fontSize: 15, fontWeight: FontWeight.w500))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(minimumSize: const Size(48, 44), foregroundColor: ink, textStyle: const TextStyle(fontFamily: 'Anuphan', fontSize: 15, decoration: TextDecoration.underline))),
    inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: Colors.white, contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12), hintStyle: const TextStyle(color: mute), border: b(const Color(0xFFAAB5C8)), enabledBorder: b(const Color(0xFFAAB5C8)), focusedBorder: b(ink, 2)),
    switchTheme: SwitchThemeData(trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? green : const Color(0xFF94A1B8)), thumbColor: const WidgetStatePropertyAll(Colors.white), trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent)),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: Colors.white, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(10)))),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: ink, indicatorColor: tagY, height: 64, surfaceTintColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? ink : const Color(0xFFC5CEE0))),
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(fontFamily: 'Anuphan', fontSize: 13, color: s.contains(WidgetState.selected) ? Colors.white : const Color(0xFFC5CEE0)))),
    snackBarTheme: const SnackBarThemeData(backgroundColor: ink, contentTextStyle: TextStyle(fontFamily: 'Anuphan', fontSize: 15, color: Colors.white), behavior: SnackBarBehavior.floating),
    sliderTheme: const SliderThemeData(activeTrackColor: ink, thumbColor: ink, inactiveTrackColor: line),
  );
}

final yellow = FilledButton.styleFrom(backgroundColor: tagY, foregroundColor: ink, disabledBackgroundColor: const Color(0xFFCBD3E0));
final messenger = GlobalKey<ScaffoldMessengerState>();
void toast(String t) => messenger.currentState
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(t)));

/// รันงานแล้วบอกปัญหาเป็นภาษาคน
Future<T?> tryDo<T>(Future<T> Function() f) async {
  try {
    return await f();
  } on AppError catch (e) {
    toast(e.message);
  } catch (e) {
    toast('ทำรายการไม่สำเร็จ ลองใหม่อีกครั้ง');
    debugPrint('$e');
  }
  return null;
}

/// ปุ่มที่กันกดซ้ำระหว่างทำงาน
class Busy extends StatefulWidget {
  final String label;
  final String? doing;
  final IconData? icon;
  final Future<void> Function()? onTap;
  final ButtonStyle? style;
  final bool filled;
  const Busy(this.label, this.onTap, {super.key, this.doing, this.icon, this.style, this.filled = false});
  @override
  State<Busy> createState() => _BusyState();
}

class _BusyState extends State<Busy> {
  bool on = false;
  Future<void> _go() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => on = true);
    await tryDo(widget.onTap!);
    if (mounted) setState(() => on = false);
  }

  @override
  Widget build(BuildContext context) {
    final tap = on || widget.onTap == null ? null : _go;
    final child = Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      if (on) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: ink)) else if (widget.icon != null) Icon(widget.icon, size: 20),
      if (on || widget.icon != null) const SizedBox(width: 8),
      Flexible(child: Text(on ? widget.doing ?? widget.label : widget.label, textAlign: TextAlign.center)),
    ]);
    return widget.filled ? FilledButton(onPressed: tap, style: widget.style, child: child) : OutlinedButton(onPressed: tap, style: widget.style, child: child);
  }
}

class Panel extends StatelessWidget {
  final String? title;
  final List<Widget> children;
  final Widget? action;
  const Panel({super.key, this.title, required this.children, this.action});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(children: [Expanded(child: Text(title!, style: h2)), ?action])),
          ...children,
        ]),
      );
}

class Choice extends StatelessWidget {
  final String label;
  final String? hint;
  final bool on;
  final VoidCallback onTap;
  const Choice(this.label, this.on, this.onTap, {super.key, this.hint});
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: on,
        child: Material(
          color: on ? ink : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: BorderSide(color: on ? ink : line, width: 1.5)),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 46),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: TextStyle(color: on ? Colors.white : ink, fontWeight: FontWeight.w500, height: 1.4)),
                  if (hint != null) Text(hint!, style: TextStyle(fontSize: 13, height: 1.4, color: on ? const Color(0xFFC5CEE0) : mute)),
                ]),
              ),
            ),
          ),
        ),
      );
}

class Toggle extends StatelessWidget {
  final String label;
  final String? hint;
  final bool value;
  final ValueChanged<bool> onChanged;
  const Toggle(this.label, this.value, this.onChanged, {super.key, this.hint});
  @override
  Widget build(BuildContext context) => SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(label), subtitle: hint == null ? null : Text(hint!, style: small), value: value, onChanged: onChanged);
}

class Field extends StatefulWidget {
  final String label, value;
  final String? hint;
  final int lines;
  final int? max;
  final bool secret, number;
  final ValueChanged<String> onChanged;
  const Field(this.label, this.value, this.onChanged, {super.key, this.hint, this.lines = 1, this.max, this.secret = false, this.number = false});
  @override
  State<Field> createState() => _FieldState();
}

class _FieldState extends State<Field> {
  late final c = TextEditingController(text: widget.value);
  final focus = FocusNode();
  @override
  void didUpdateWidget(Field old) {
    super.didUpdateWidget(old);
    // รับค่าจากข้างนอก (เช่น AI เติมให้) เฉพาะตอนไม่ได้พิมพ์อยู่
    if (!focus.hasFocus && widget.value != old.value && widget.value != c.text) c.text = widget.value;
  }

  @override
  void dispose() {
    c.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (widget.label.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(widget.label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500))),
          TextField(
            controller: c, focusNode: focus, onChanged: widget.onChanged, minLines: widget.lines, maxLines: widget.secret ? 1 : widget.lines == 1 ? 1 : widget.lines + 4, maxLength: widget.max,
            obscureText: widget.secret, autocorrect: !widget.secret, enableSuggestions: !widget.secret, keyboardType: widget.number ? const TextInputType.numberWithOptions(decimal: true) : null,
            decoration: InputDecoration(hintText: widget.hint, counterText: ''),
          ),
        ]),
      );
}

Future<T?> sheet<T>(BuildContext context, String title, List<Widget> Function(BuildContext, StateSetter) body, {List<Widget> Function(BuildContext, StateSetter)? foot, bool tall = false}) => showModalBottomSheet<T>(
      context: context, isScrollControlled: true, useSafeArea: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * (tall ? .94 : .84)),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.fromLTRB(16, 10, 4, 4), child: Row(children: [Expanded(child: Text(title, style: h2)), IconButton(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close), tooltip: 'ปิด')])),
              Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body(c, set)))),
              if (foot != null) SafeArea(top: false, child: Container(padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), decoration: const BoxDecoration(border: Border(top: BorderSide(color: line))), child: Row(children: foot(c, set)))),
            ]),
          ),
        ),
      ),
    );

Future<bool> confirm(BuildContext context, String title, String ok, [String? detail, String no = 'ไม่ลบ']) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        title: Text(title, style: h2),
        content: detail == null ? null : Text(detail),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(no)),
          FilledButton(onPressed: () => Navigator.pop(c, true), style: FilledButton.styleFrom(backgroundColor: red), child: Text(ok)),
        ],
      ),
    ) ??
    false;

class Pic extends StatelessWidget {
  final String path;
  final double? w, h;
  final BoxFit fit;
  const Pic(this.path, {super.key, this.w, this.h, this.fit = BoxFit.cover});
  @override
  Widget build(BuildContext context) => Image.file(File(path), width: w, height: h, fit: fit, gaplessPlayback: true, errorBuilder: (_, _, _) => Container(width: w, height: h, color: bg));
}

/// เล่นวิดีโอหรือเสียงจากไฟล์
class Player extends StatefulWidget {
  final String path;
  final bool muted;
  final void Function(VideoPlayerController)? onReady;
  const Player(this.path, {super.key, this.muted = false, this.onReady});
  @override
  State<Player> createState() => _PlayerState();
}

class _PlayerState extends State<Player> {
  late final c = VideoPlayerController.file(File(widget.path));
  String? error;
  @override
  void initState() {
    super.initState();
    c.initialize().then((_) {
      if (!mounted) return;
      if (widget.muted) c.setVolume(0);
      widget.onReady?.call(c);
      setState(() {});
    }, onError: (_) {
      if (mounted) setState(() => error = 'เปิดวิดีโอไม่ได้');
    });
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 9 / 16,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: ColoredBox(
            color: Colors.black,
            child: error != null
                ? Center(child: Text(error!, style: const TextStyle(color: Colors.white)))
                : !c.value.isInitialized
                    ? const Center(child: CircularProgressIndicator(color: Colors.white))
                    : ValueListenableBuilder(
                        valueListenable: c,
                        builder: (_, v, _) => GestureDetector(
                          onTap: () => v.isPlaying ? c.pause() : c.play(),
                          child: Stack(fit: StackFit.expand, children: [
                            VideoPlayer(c),
                            if (!v.isPlaying) const Center(child: Icon(Icons.play_circle_fill, size: 64, color: Colors.white, semanticLabel: 'เล่น')),
                            Align(alignment: Alignment.bottomCenter, child: VideoProgressIndicator(c, allowScrubbing: true, padding: const EdgeInsets.fromLTRB(8, 16, 8, 8), colors: const VideoProgressColors(playedColor: tagY))),
                          ]),
                        ),
                      ),
          ),
        ),
      );
}

VideoPlayerController? _sound;
Future<void> playSound(String path) async {
  final old = _sound;
  _sound = null;
  await old?.dispose();
  final c = _sound = VideoPlayerController.file(File(path));
  await c.initialize();
  await c.play();
}

Future<void> stopSound() async {
  final old = _sound;
  _sound = null;
  await old?.dispose();
}
