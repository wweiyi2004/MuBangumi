import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:webview_flutter_windows/webview_flutter_windows.dart';

/// Separate entry point, private disposable browser profile, local HTML only.
/// Never reads the application's accounts, cookies, or secure storage.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Windows WebView renders local HTML and blocks navigation before requests',
    (tester) async {
      if (!Platform.isWindows) return;
      final profile = Directory(
        '${Directory.current.path}/.dart_tool/webview-smoke/'
        '${DateTime.now().microsecondsSinceEpoch}',
      );
      await profile.create(recursive: true);
      await WebviewController.initializeEnvironment(
        userDataPath: profile.path,
      ).timeout(const Duration(seconds: 20));
      final controller = WebviewController();
      try {
        await controller.initialize().timeout(const Duration(seconds: 20));
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: Webview(controller))),
        );
        await controller
            .loadStringContent(
              '<html><body><div id="fixture">bridge-ready</div></body></html>',
            )
            .timeout(const Duration(seconds: 10));
        Object? result;
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 200));
          result = await controller
              .executeScript(
                'JSON.stringify({text: document.getElementById("fixture")?.textContent})',
              )
              .timeout(const Duration(seconds: 5));
          for (var n = 0; n < 2 && result is String; n++) {
            result = jsonDecode(result);
          }
          if (result is Map && result['text'] == 'bridge-ready') break;
        }
        expect(result, isA<Map>());
        expect((result as Map)['text'], 'bridge-ready');

        // Both HTTPS hosts map only to disposable local HTML. No real Bangumi
        // account, public subdomain or remote server participates in this test.
        final allowed = Directory('${profile.path}/allowed');
        final blocked = Directory('${profile.path}/blocked');
        await allowed.create();
        await blocked.create();
        await File('${allowed.path}/index.html').writeAsString(
          '<html><body><div id="fixture">official-local</div></body></html>',
        );
        await File('${blocked.path}/index.html').writeAsString(
          '<html><body><div id="fixture">blocked-loaded</div>'
          '<script>parent.postMessage("blocked-frame-ran", "*")</script></body></html>',
        );
        await controller.addVirtualHostNameMapping(
          'bgm.tv',
          allowed.path,
          WebviewHostResourceAccessKind.denyCors,
        );
        await controller.addVirtualHostNameMapping(
          'evil.bgm.tv',
          blocked.path,
          WebviewHostResourceAccessKind.denyCors,
        );
        await controller.setAllowedNavigationOrigins(['https://bgm.tv']);
        await controller.setCookie(
          const WebviewCookie(
            name: 'chii_auth',
            value: 'synthetic-navigation-test',
            domain: '.bgm.tv',
          ),
        );
        Future<String?> documentText() async {
          Object? text = await controller.executeScript(
            'JSON.stringify(document.getElementById("fixture")?.textContent)',
          );
          for (var n = 0; n < 2 && text is String; n++) {
            try {
              text = jsonDecode(text);
            } on FormatException {
              break;
            }
          }
          return text as String?;
        }

        await controller.loadUrl('https://bgm.tv/index.html');
        for (var i = 0; i < 50; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          if (await documentText() == 'official-local') break;
        }
        expect(await documentText(), 'official-local');
        final rejected = controller.url.firstWhere(
          (url) => url == 'https://evil.bgm.tv/index.html',
        );
        await controller.loadUrl('https://evil.bgm.tv/index.html');
        await rejected.timeout(const Duration(seconds: 5));
        await tester.pump(const Duration(milliseconds: 500));
        expect(await documentText(), 'official-local');

        final redirected = controller.url.firstWhere(
          (url) => url == 'https://evil.bgm.tv/index.html',
        );
        await controller.executeScript(
          'location.replace("https://evil.bgm.tv/index.html")',
        );
        await redirected.timeout(const Duration(seconds: 5));
        await tester.pump(const Duration(milliseconds: 500));
        expect(await documentText(), 'official-local');
        await controller.executeScript('''
        window.blockedFrameRan = false;
        window.addEventListener('message', (e) => {
          if (e.data === 'blocked-frame-ran') window.blockedFrameRan = true;
        });
        var frame = document.createElement('iframe');
        frame.src = 'https://evil.bgm.tv/index.html';
        document.body.appendChild(frame);
      ''');
        await tester.pump(const Duration(seconds: 1));
        final frameRan = await controller.executeScript(
          'window.blockedFrameRan',
        );
        expect(frameRan == true || frameRan == 'true', isFalse);

        // A blocked navigation must not even reach a local HTTP listener.
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final received = <String>[];
        server.listen((request) async {
          received.add('${request.method} ${request.uri.path}');
          await request.response.close();
        });
        try {
          final url = 'http://127.0.0.1:${server.port}/private';
          final rejected = controller.url.firstWhere((value) => value == url);
          await controller.loadUrl(url);
          await rejected.timeout(const Duration(seconds: 5));
          await tester.pump(const Duration(milliseconds: 500));
          expect(received, isEmpty);
          expect(await documentText(), 'official-local');
          final redirected = controller.url.firstWhere((value) => value == url);
          await controller.executeScript('location.href = ${jsonEncode(url)}');
          await redirected.timeout(const Duration(seconds: 5));
          await tester.pump(const Duration(milliseconds: 500));
          expect(received, isEmpty);
        } finally {
          await server.close(force: true);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        // Disposal joins unfinished native creation; do not hide a timeout with
        // an unbounded finally block. The isolated profile stays for diagnosis.
        unawaited(controller.dispose().catchError((Object _) {}));
      }
    },
  );
}
