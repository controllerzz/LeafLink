import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'i18n.dart';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'battery_page.dart';
import 'ecu_page.dart';
import 'glass.dart';
import 'graphs.dart';
import 'history.dart';
import 'session.dart';
import 'settings.dart';
import 'theme.dart';
import 'vehicle_selector.dart';
import 'trends_page.dart';
import 'vehicle_view.dart';
import 'vin_privacy.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final LeafSession session;
  LocalLog? log;
  try {
    final base = await getApplicationSupportDirectory();
    log = LocalLog(
      await Directory('${base.path}/elm-v1').create(recursive: true),
    );
  } catch (_) {
    // A read can still run when local storage is unavailable.
  }
  await LeafLanguage.restore(log?.directory);
  session = LeafSession(log: log);
  if (log == null) {
    session.storageWarning = 'История недоступна. Проверьте свободное место.';
  }
  await session.restore();
  runApp(LeafApp(session: session));
}

class LeafApp extends StatelessWidget {
  const LeafApp({super.key, required this.session});
  final LeafSession session;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Locale>(
    valueListenable: LeafLanguage.current,
    builder: (context, locale, _) => MaterialApp(
      locale: locale,
      supportedLocales: LeafLanguage.locales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      title: 'LeafLink',
      builder: (_, child) => VinPrivacy(
        hidden: session.vinHidden,
        onToggle: session.toggleVinPrivacy,
        child: child!,
      ),
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: orange,
          primary: orange,
          surface: paper,
          onSurface: ink,
          onPrimary: Colors.white,
        ),
        scaffoldBackgroundColor: paper,
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xafffffff),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0x33000000)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: orange, width: 1.6),
          ),
        ),
        dividerColor: rule,
        appBarTheme: const AppBarTheme(
          backgroundColor: paper,
          systemOverlayStyle: SystemUiOverlayStyle.dark,
        ),
        textSelectionTheme: const TextSelectionThemeData(
          cursorColor: orange,
          selectionColor: Color(0x44f76108),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: paper,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(34)),
          ),
          showDragHandle: true,
        ),
      ),
      home: Monitor(session: session),
    ),
  );
}

class Monitor extends StatefulWidget {
  const Monitor({super.key, required this.session});
  final LeafSession session;
  @override
  State<Monitor> createState() => _MonitorState();
}

class _MonitorState extends State<Monitor> with WidgetsBindingObserver {
  AppTab tab = AppTab.car;
  bool _keepAwake = false;

  Future<void> _display(bool awake) async {
    if (_keepAwake == awake || !(Platform.isIOS || Platform.isAndroid)) return;
    _keepAwake = awake;
    try {
      await const MethodChannel('leaflink/display')
          .invokeMethod<void>('keepAwake', awake);
    } on PlatformException {
      // The trip can still record while the display stays active.
    } on MissingPluginException {
      // No native window on unsupported hosts.
    }
  }

  void _syncDisplay() {
    final session = widget.session;
    unawaited(
      _display(session.onTrip && (!session.tripPaused || session.recovering)),
    );
  }

  final battery = GlobalKey<BatteryPageState>();
  void report(int index) {
    battery.currentState?.select(index);
    setState(() => tab = AppTab.battery);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.session.addListener(_syncDisplay);
    widget.session.setVisible(Platform.isIOS || Platform.isAndroid);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.session.removeListener(_syncDisplay);
    unawaited(_display(false));
    widget.session.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        (Platform.isIOS || Platform.isAndroid)) {
      widget.session.setVisible(true);
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      widget.session.setVisible(false);
      unawaited(widget.session.stop(byUser: false));
    }
  }

  void settings() => unawaited(openAdapterSettings(context, widget.session));

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    // Keep tab state mounted, but never rebuild hidden dashboards at the BLE
    // sampling rate. A pushed chart owns its own listener until it is closed.
    final visible = ModalRoute.isCurrentOf(context) ?? true;
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: pageBounds(context),
                child: IndexedStack(
                  index: tab.index,
                  sizing: StackFit.expand,
                  children: [
                    for (final page in AppTab.values)
                      TickerMode(
                        enabled: visible && page == tab,
                        child: ListenableBuilder(
                          listenable: visible && page == tab
                              ? s
                              : const AlwaysStoppedAnimation(0),
                          builder: (_, _) => switch (page) {
                            AppTab.car => VehicleView(
                              session: s,
                              active: tab == AppTab.car,
                              settings: settings,
                              snapshot: VehicleView.snapshotFor(s),
                            ),
                            AppTab.battery => VehiclePage(
                              session: s,
                              child: BatteryPage(
                                key: battery,
                                session: s,
                                charts: () =>
                                    setState(() => tab = AppTab.graphs),
                              ),
                            ),
                            AppTab.graphs => VehiclePage(
                              session: s,
                              child: GraphsPage(
                                session: s,
                                key: ValueKey(s.selectedVin),
                                histograms: () => report(2),
                                voltage: List.of(s.graphSamples),
                                live: s.reading,
                                measurements: s.runs,
                                trends: s.selectedVin == null
                                    ? null
                                    : () => openTrends(context, s),
                                recordings: s.runs
                                    .where(
                                      (item) =>
                                          item.hasLoadTrace ||
                                          item.socTrace.isNotEmpty ||
                                          item.tempTrace.isNotEmpty,
                                    )
                                    .toList(),
                              ),
                            ),
                            AppTab.history => VehiclePage(
                              session: s,
                              child: HistoryPage(
                                key: ValueKey(s.selectedVin),
                                session: s,
                                records: s.visibleVoltage,
                                onDelete: s.delete,
                                sessions: () => report(3),
                              ),
                            ),
                            AppTab.blocks => EcuPage(
                              session: s,
                              active: tab == AppTab.blocks,
                            ),
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Container(
                height: glassInset(context) + 22,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00fcfaf7), Color(0x79fcfaf7), paper],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: GlassNavigation(
              index: tab.index,
              changed: (value) => setState(() => tab = AppTab.values[value]),
            ),
          ),
        ],
      ),
    );
  }
}
