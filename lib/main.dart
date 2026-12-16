import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'data/app_storage.dart';
import 'l10n.dart';
import 'state/app_controller.dart';
import 'ui/chat_shell.dart';
import 'ui/login_screen.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(ChatStudioApp(controller: AppController(storage: SecureAppStorage())));
}

class ChatStudioApp extends StatefulWidget {
  const ChatStudioApp({
    super.key,
    required this.controller,
    this.initialize = true,
  });
  final AppController controller;
  final bool initialize;
  @override
  State<ChatStudioApp> createState() => _ChatStudioAppState();
}

class _ChatStudioAppState extends State<ChatStudioApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _shellState = _readShellState();
    widget.controller.authStore.addListener(_controllerChanged);
    if (widget.initialize) unawaited(widget.controller.initialize());
  }

  late (bool, bool, String, String) _shellState;
  (bool, bool, String, String) _readShellState() => (
    widget.controller.booting,
    widget.controller.authenticated,
    widget.controller.theme,
    widget.controller.language,
  );

  void _controllerChanged() {
    final next = _readShellState();
    // Streaming is a page concern. Do not recreate MaterialApp, themes and
    // inherited theme dependencies at every token batch.
    if (next != _shellState || !next.$2) {
      _shellState = next;
      if (mounted) setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.controller.onForeground();
    if (state == AppLifecycleState.paused) {
      widget.controller.onBackground();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.authStore.removeListener(_controllerChanged);
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Chat Studio',
    debugShowCheckedModeBanner: false,
    theme: chatstudioTheme(Brightness.light),
    darkTheme: chatstudioTheme(Brightness.dark),
    themeMode: switch (widget.controller.theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    },
    locale: widget.controller.language == 'en'
        ? const Locale('en')
        : const Locale('zh', 'CN'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    home: widget.controller.booting
        ? const Scaffold(body: Center(child: ChatStudioMark(size: 64)))
        : widget.controller.authenticated
        ? ChatShell(controller: widget.controller)
        : LoginScreen(controller: widget.controller),
  );
}
