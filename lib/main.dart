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
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest req) async {
        await _serve(req);
      });
      _server = server;
      if (!mounted) return;
      setState(() {
        _url = 'http://127.0.0.1:${server.port}/';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '启动失败：$e');
    }
  }

  // 把 assets/web 下的文件按路径对外提供：/index.html、/vendor/*.js、/ort/*.wasm…
  static ContentType _mime(String path) {
    final p = path.toLowerCase();
    if (p.endsWith('.html')) return ContentType.html;
    if (p.endsWith('.js') || p.endsWith('.mjs')) {
      return ContentType('text', 'javascript', charset: 'utf-8');
    }
    if (p.endsWith('.wasm')) return ContentType('application', 'wasm');
    if (p.endsWith('.json')) return ContentType.json;
    return ContentType.binary;
  }

  Future<void> _serve(HttpRequest req) async {
    final res = req.response;
    try {
      var path = Uri.decodeComponent(req.uri.path);
      if (path.isEmpty || path == '/') path = '/index.html';
      if (path.contains('..')) {
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }
      final data = await rootBundle.load('assets/web$path');
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      res.headers.contentType = _mime(path);
      res.headers.set('Cache-Control', 'max-age=86400');
      res.headers.set('Accept-Ranges', 'bytes');

      var start = 0;
      var end = bytes.length - 1;
      final range = req.headers.value(HttpHeaders.rangeHeader);
      if (range != null && range.startsWith('bytes=')) {
        final spec = range.substring(6).split('-');
        final s = int.tryParse(spec[0]);
        final e = spec.length > 1 ? int.tryParse(spec[1]) : null;
        if (s != null) start = s;
        if (e != null) end = e;
        if (end >= bytes.length) end = bytes.length - 1;
        if (start > end) {
          res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          await res.close();
          return;
        }
        res.statusCode = HttpStatus.partialContent;
        res.headers.set('Content-Range', 'bytes $start-$end/${bytes.length}');
      }
      res.headers.contentLength = end - start + 1;
      if (req.method != 'HEAD') {
        res.add(bytes.sublist(start, end + 1));
      }
      await res.close();
    } catch (e) {
      try {
        res.statusCode = HttpStatus.notFound;
        await res.close();
      } catch (_) {}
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
          useOnDownloadStart: false,
          cacheEnabled: true,
          clearCache: false,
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
