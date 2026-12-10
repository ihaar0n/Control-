import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'link.dart';
import 'native.dart';
import 'pc_sound.dart';
import 'screens/home_screen.dart';
import 'screens/launcher_screen.dart';
import 'screens/pair_screen.dart';
import 'screens/files_screen.dart';
import 'screens/screen_screen.dart';
import 'screens/tasks_screen.dart';
import 'screens/volume_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: C.bg,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  Native.init();
  await Link.instance.load();
  runApp(const ControlApp());
}

class ControlApp extends StatelessWidget {
  const ControlApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'control',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: ListenableBuilder(
        listenable: Link.instance,
        builder: (_, _) => AnimatedSwitcher(
          duration: M.slow,
          switchInCurve: M.ease,
          child: Link.instance.paired ? const Shell(key: ValueKey('shell')) : const PairScreen(key: ValueKey('pair')),
        ),
      ),
    );
  }
}

/// Texto o archivo compartido desde otra app, pendiente de enviar.
final ValueNotifier<Map<String, String>?> sharedItem = ValueNotifier(null);

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _tab = 0;

  static const _items = [
    (Icons.space_dashboard_rounded, 'Inicio'),
    (Icons.desktop_windows_rounded, 'Pantalla'),
    (Icons.graphic_eq_rounded, 'Volumen'),
    (Icons.apps_rounded, 'Lanzador'),
    (Icons.folder_copy_rounded, 'Archivos'),
    (Icons.downloading_rounded, 'Tareas'),
  ];
  bool _sendFirst = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Link.instance.connect();
    Link.instance.syncService();
    // Con la app abierta, los avisos del PC salen dentro de la app (sin servicio en segundo plano).
    _notifySub = Link.instance.events.listen((e) {
      if (e.$1 != 'notify' || e.$2 is! Map || !mounted) return;
      final a = e.$2 as Map;
      final body = (a['body'] as String?) ?? '';
      toast(context, body.isEmpty ? '${a['title']}' : '${a['title']} · $body', error: a['kind'] == 'error');
    });
    Native.onShared = _onShared;
    Native.takeShared().then((s) {
      if (s != null) _onShared(s);
    });
  }

  void _onShared(Map<String, String> s) {
    sharedItem.value = s;
    setState(() {
      _sendFirst = true;
      _tab = 4;
    });
  }

  StreamSubscription? _notifySub;

  @override
  void dispose() {
    _notifySub?.cancel();
    _sleepTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Timer? _sleepTimer;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _sleepTimer?.cancel();
      Link.instance.refresh();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      // Al salir de la app se desconecta todo (salvo que estés escuchando el sonido del PC):
      // así no gasta batería en segundo plano. Se espera un poco por si solo cambias de app un momento.
      _sleepTimer?.cancel();
      _sleepTimer = Timer(const Duration(seconds: 15), () {
        if (!PcSound.instance.playing) Link.instance.sleep();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      const HomeScreen(),
      const ScreenScreen(),
      const VolumeScreen(),
      const LauncherScreen(),
      FilesScreen(startOnSend: _sendFirst),
      const TasksScreen(),
    ];
    return Scaffold(
      extendBody: true,
      body: GlowBackground(
        child: AnimatedSwitcher(
          duration: M.medium,
          switchInCurve: M.ease,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(position: Tween(begin: const Offset(0, 0.015), end: Offset.zero).animate(a), child: child),
          ),
          child: KeyedSubtree(key: ValueKey(_tab), child: pages[_tab]),
        ),
      ),
      bottomNavigationBar: _NavBar(
        index: _tab,
        items: _items,
        onTap: (i) {
          HapticFeedback.selectionClick();
          setState(() {
            _tab = i;
            _sendFirst = false;
          });
        },
      ),
    );
  }
}

class _NavBar extends StatelessWidget {
  const _NavBar({required this.index, required this.items, required this.onTap});
  final int index;
  final List<(IconData, String)> items;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(10, 0, 10, bottom + 10),
      child: Glass(
        radius: 26,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth / items.length;
          return SizedBox(
            height: 60,
            child: Stack(children: [
              AnimatedPositioned(
                duration: M.medium,
                curve: M.ease,
                left: w * index + 4,
                top: 0,
                bottom: 0,
                width: w - 8,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: const LinearGradient(colors: [Color(0x332F7BFF), Color(0x1AFF3B4E)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                    border: Border.all(color: const Color(0x552F7BFF)),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onTap(i),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          AnimatedScale(
                            scale: i == index ? 1.1 : 1,
                            duration: M.medium,
                            curve: M.ease,
                            child: Icon(items[i].$1, size: 22, color: i == index ? Colors.white : C.muted),
                          ),
                          const SizedBox(height: 3),
                          AnimatedDefaultTextStyle(
                            duration: M.medium,
                            style: TextStyle(
                              fontFamily: T.body,
                              fontSize: 9.5,
                              fontWeight: i == index ? FontWeight.w800 : FontWeight.w600,
                              color: i == index ? C.text : C.muted,
                            ),
                            child: Text(items[i].$2),
                          ),
                        ]),
                      ),
                    ),
                ],
              ),
            ]),
          );
        }),
      ),
    );
  }
}
