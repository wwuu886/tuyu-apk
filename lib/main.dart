import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

const Color kBg = Color(0xFF0B0D12);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: kBg,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const TuyuApp());
}

class TuyuApp extends StatelessWidget {
  const TuyuApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '图玩',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: kBg,
        colorSchemeSeed: const Color(0xFF7C5CFF),
      ),
      home: const PlayPage(),
    );
  }
}

class PlayPage extends StatefulWidget {
  const PlayPage({super.key});

  @override
  State<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends State<PlayPage> with WidgetsBindingObserver {
  static const MethodChannel _media = MethodChannel('tuyu/media');

  HttpServer? _server;
  String? _url;
  String? _error;
  InAppWebViewController? _web;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _server?.close(force: true);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _web != null) {
      _web!.evaluateJavascript(source: 'window.onAppResume && window.onAppResume()');
    }
  }

  Future<void> _boot() async {
    try {
      final html = await rootBundle.loadString('assets/web/index.html');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest req) async {
        req.response.headers.contentType = ContentType.html;
        req.response.headers.set('Cache-Control', 'no-store');
        req.response.write(html);
        await req.response.close();
      });
      _server = server;
      if (!mounted) return;
      setState(() {
        _url = 'http://127.0.0.1:${server.port}/';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '启动失败: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_error != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, style: const TextStyle(color: Colors.white70)),
        ),
      );
    } else if (_url == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = InAppWebView(
        initialUrlRequest: URLRequest(url: WebUri(_url!)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          domStorageEnabled: true,
          databaseEnabled: true,
          allowFileAccess: true,
          allowContentAccess: true,
          allowFileAccessFromFileURLs: true,
          allowUniversalAccessFromFileURLs: true,
          mediaPlaybackRequiresUserGesture: false,
          supportZoom: false,
          builtInZoomControls: false,
          displayZoomControls: false,
          transparentBackground: true,
          useHybridComposition: true,
          cacheEnabled: true,
        ),
        onWebViewCreated: (controller) {
          _web = controller;
          controller.addJavaScriptHandler(
            handlerName: 'saveImage',
            callback: (args) async {
              try {
                final dataUrl = (args.isNotEmpty ? args[0] : '') as String;
                final name = (args.length > 1 && args[1] != null)
                    ? args[1] as String
                    : 'tuyu_${DateTime.now().millisecondsSinceEpoch}';
                final comma = dataUrl.indexOf(',');
                final b64 = comma >= 0 ? dataUrl.substring(comma + 1) : dataUrl;
                final bytes = base64Decode(b64);
                final r = await _media.invokeMethod<String>('savePng', {
                  'bytes': bytes,
                  'name': name,
                });
                return r == 'ok' ? 'ok' : 'fail';
              } catch (e) {
                return 'fail';
              }
            },
          );
        },
      );
    }

    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(top: false, child: body),
    );
  }
}
