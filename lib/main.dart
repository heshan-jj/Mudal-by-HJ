import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';

import 'features/onboarding/onboarding_screen.dart';
import 'features/shell/home_shell.dart';
import 'platform/android_bridge.dart';
import 'src/rust/api.dart' as api;
import 'src/rust/frb_generated.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _BootstrapApp());
}

Future<AppState> _initAppState() async {
  await RustLib.init();
  final bridge = AndroidBridge();
  final dbKeyFuture = bridge.getOrCreateDbKey();
  final dbPathFuture = bridge.getDbPath();
  final dbKey = await dbKeyFuture;
  final dbPath = await dbPathFuture;
  await api.initDb(dbPath: dbPath, key: dbKey);

  final appState = AppState(repository: RustMoneyRepository(bridge: bridge));
  await appState.loadInitial();
  return appState;
}

class _BootstrapApp extends StatefulWidget {
  const _BootstrapApp();

  @override
  State<_BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<_BootstrapApp> {
  late final Future<AppState> _future = _initAppState();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AppState>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return MoneyyyyApp(appState: snapshot.data!);
        }
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(
            brightness: Brightness.light,
            oled: false,
            accent: AccentSeed.cobalt,
          ),
          darkTheme: buildAppTheme(
            brightness: Brightness.dark,
            oled: false,
            accent: AccentSeed.cobalt,
          ),
          home: Scaffold(
            body: Center(
              child: snapshot.hasError
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Failed to start: ${snapshot.error}'),
                    )
                  : const CircularProgressIndicator(),
            ),
          ),
        );
      },
    );
  }
}

/// Root widget wiring Editorial Material 3 themes, dynamic color, and lifecycle drain.
class MoneyyyyApp extends StatefulWidget {
  const MoneyyyyApp({super.key, required this.appState});

  final AppState appState;

  @override
  State<MoneyyyyApp> createState() => _MoneyyyyAppState();
}

class _MoneyyyyAppState extends State<MoneyyyyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.appState.onboardingDone) {
      widget.appState.drainQueuedSmsAndIngest();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      widget.appState.handleAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      widget.appState.handleAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        return ListenableBuilder(
          listenable: widget.appState,
          builder: (context, _) {
            final state = widget.appState;
            final themeMode = switch (state.themeMode) {
              AppThemeMode.system => ThemeMode.system,
              AppThemeMode.light => ThemeMode.light,
              AppThemeMode.dark || AppThemeMode.oled => ThemeMode.dark,
            };

            return MaterialApp(
              title: 'Moneyyyy',
              debugShowCheckedModeBanner: false,
              themeMode: themeMode,
              theme: buildAppTheme(
                brightness: Brightness.light,
                oled: false,
                accent: state.accentSeed,
                dynamicScheme: state.useDynamicColor ? lightDynamic : null,
              ),
              darkTheme: buildAppTheme(
                brightness: Brightness.dark,
                oled: state.themeMode == AppThemeMode.oled,
                accent: state.accentSeed,
                dynamicScheme: state.useDynamicColor ? darkDynamic : null,
              ),
              home: state.onboardingDone
                  ? HomeShell(appState: state)
                  : OnboardingScreen(appState: state),
            );
          },
        );
      },
    );
  }
}
