// Kevin Texts: a household texting app, with Kevin.
//
// It does plain, picture and group texts, and Kevin helps when the person
// taps a Kevin button. Secure chat comes in a later step.
import 'dart:async';

import 'package:kevin_shared_login/kevin_shared_login.dart';
import 'package:material_ui/material_ui.dart';

import 'bubble.dart';
import 'chat_list.dart';
import 'debug_log.dart';
import 'kevin.dart';
import 'kevin_api.dart';
import 'kevin_demo.dart';
import 'kevin_memory.dart';
import 'look.dart';
import 'secure.dart';
import 'server_ca.dart';
import 'setup.dart';
import 'shared_login.dart';
import 'spam.dart';
import 'texts.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final texts = Texts();
  recordErrors(texts);
  final otherApps = SharedLogin();
  final kevin = await _homeKevin(otherApps);
  unawaited(startLendingLogin(otherApps, kevin));
  await _loadTheme(texts);
  // While the app is open, Android asks this engine to check a new text
  // for spam, and to give Kevin what he may remember (one Kevin login in
  // use, not two).
  answerSpamCalls(texts, kevin);
  // Only the screens get the demo. Every spam check asks the home server
  // (kevinForSpam), so made-up answers never judge real texts.
  runApp(
    KevinTextsApp(
      api: texts,
      secure: SecureChannel(),
      kevin: KevinWithDemo(kevin),
    ),
  );
}

Future<void> _loadTheme(Texts texts) async {
  try {
    appTheme.value = themeFrom(await texts.setting(themeSetting));
  } catch (_) {}
}

/// One chat in a floating bubble (BubbleActivity.kt). The app itself can be
/// open at the same time, or closed.
@pragma('vm:entry-point')
Future<void> bubbleMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final texts = Texts();
  recordErrors(texts);
  final kevin = await _homeKevin(SharedLogin());
  await _loadTheme(texts);
  runApp(BubbleApp(api: texts, kevin: KevinWithDemo(kevin)));
}

/// The spam check of a new text, and Kevin's memory, while the app is closed:
/// Android starts this with no screen (SpamRunner.kt), asks, then ends it.
@pragma('vm:entry-point')
Future<void> spamMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  answerSpamCalls(Texts(), await _homeKevin(SharedLogin()));
  await spamChannel.invokeMethod<void>('ready');
}

/// "Check all chats again" in the background: Android starts this with no
/// screen (RescanService.kt) and ends it when the rescan is done.
@pragma('vm:entry-point')
Future<void> rescanMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await runRescanJob(Texts(), await _homeKevin(SharedLogin()));
}

/// Another Kevin app asks for this app's login while this app is closed:
/// Android starts this with no screen (TextsLoginProvider.kt).
@pragma('vm:entry-point')
Future<void> lendLoginMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final otherApps = SharedLogin();
  await startLendingLogin(otherApps, await _homeKevin(otherApps));
}

/// Kevin on your server. A server with its own CA has it bundled in the
/// build, or installed on the phone and turned on (server_ca.dart); Kevin's
/// connection then trusts only those CAs.
Future<HomeKevin> _homeKevin(SharedLogin otherApps) async {
  try {
    await const ServerCaChannel().load();
  } catch (_) {
    // No CA can be read: Kevin's connection trusts the public CAs.
  }
  return HomeKevin(
    const SecureMemory(),
    otherApps: otherApps,
    trustPhoneCas: _trustPhoneCas,
    connect: (base, cookie, keep) => KevinApi(
      base,
      refreshCookie: cookie,
      onRefreshCookie: keep,
      http: homeHttpClient(ServerCaChannel.currentBytes()),
    ),
  );
}

/// A CA bundled in the build always wins, so then there is nothing to turn on.
Future<void> _trustPhoneCas() async {
  final cas = ServerCaChannel.current;
  if (cas.bundled || cas.phoneCas) return;
  await const ServerCaChannel().usePhoneCas(true);
}

class KevinTextsApp extends StatelessWidget {
  const KevinTextsApp({super.key, required this.api, this.kevin, this.secure});
  final TextsApi api;
  final Kevin? kevin;
  final SecureApi? secure;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: appTheme,
    builder: (_, mode, _) => MaterialApp(
      title: 'Kevin Texts',
      theme: kevinTheme(Brightness.light),
      darkTheme: kevinTheme(Brightness.dark),
      themeMode: mode,
      home: Gate(api: api, kevin: kevin, secure: secure),
    ),
  );
}

/// Shows the set-up screen until the app is the phone's texting app and may
/// read texts. Then it shows the chats.
class Gate extends StatefulWidget {
  const Gate({super.key, required this.api, this.kevin, this.secure});
  final TextsApi api;
  final Kevin? kevin;
  final SecureApi? secure;

  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> with WidgetsBindingObserver {
  TextsStatus? _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // The person can change the texting app in the phone's settings and come
  // back, so look again each time the app comes to the front.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    TextsStatus status;
    try {
      status = await widget.api.status();
    } catch (_) {
      status = TextsStatus.fromMap(const {});
    }
    if (!mounted) return;
    // No longer the texting app: close any open chat, so the set-up screen
    // is what the person sees.
    if (!status.ready) Navigator.of(context).popUntil((r) => r.isFirst);
    setState(() => _status = status);
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (status == null) return const Scaffold(body: SizedBox.shrink());
    if (!status.ready) {
      return SetupScreen(api: widget.api, status: status, onDone: _check);
    }
    return ChatListScreen(
      api: widget.api,
      kevin: widget.kevin,
      secure: widget.secure,
    );
  }
}
