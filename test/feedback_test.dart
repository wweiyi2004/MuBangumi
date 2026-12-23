import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/theme/koma_theme.dart';
import 'package:mubangumi/features/feedback/data/feedback_models.dart';
import 'package:mubangumi/features/feedback/data/feedback_service.dart';
import 'package:mubangumi/features/feedback/ui/feedback_screen.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      _handler(options);
}

ResponseBody _jsonResponse(Map<String, dynamic> body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: const {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

FeedbackService _makeService({
  required Future<ResponseBody> Function(RequestOptions options) handler,
  String endpoint = 'https://example.com/api/feedback',
  FeedbackDeviceInfoLoader? deviceInfoLoader,
}) {
  final dio = Dio();
  dio.httpClientAdapter = _StubAdapter(handler);
  return FeedbackService(
    dio: dio,
    endpoint: endpoint,
    deviceInfoLoader: deviceInfoLoader ??
        () async => const FeedbackDeviceInfo(
              appVersion: '3.0.0',
              buildNumber: '5000',
              platform: 'android',
            ),
  );
}

void main() {
  group('FeedbackService validation', () {
    test('rejects empty or overlong messages', () async {
      final service = _makeService(
        handler: (_) async => _jsonResponse({'ok': true}),
      );

      await expectLater(
        service.submit(category: FeedbackCategory.problem, message: '   '),
        throwsA(isA<FeedbackException>()
            .having((e) => e.message, 'message', contains('1–4000'))),
      );
      await expectLater(
        service.submit(
          category: FeedbackCategory.problem,
          message: 'a' * 4001,
        ),
        throwsA(isA<FeedbackException>()
            .having((e) => e.message, 'message', contains('1–4000'))),
      );
    });

    test('rejects invalid contact email', () async {
      final service = _makeService(
        handler: (_) async => _jsonResponse({'ok': true}),
      );

      await expectLater(
        service.submit(
          category: FeedbackCategory.suggestion,
          message: '希望增加导出功能',
          email: 'not-an-email',
        ),
        throwsA(isA<FeedbackException>()
            .having((e) => e.message, 'message', contains('联系邮箱'))),
      );
    });

    test('rejects non-HTTPS non-local endpoint', () async {
      final service = _makeService(
        endpoint: 'http://example.com/api/feedback',
        handler: (_) async => _jsonResponse({'ok': true}),
      );

      await expectLater(
        service.submit(
          category: FeedbackCategory.other,
          message: '测试',
        ),
        throwsA(isA<FeedbackException>()
            .having((e) => e.message, 'message', contains('尚未配置'))),
      );
    });

    test('allows localhost HTTP endpoint', () async {
      final service = _makeService(
        endpoint: 'http://127.0.0.1:8787/api/feedback',
        handler: (_) async => _jsonResponse({'ok': true}),
      );

      await service.submit(
        category: FeedbackCategory.other,
        message: '本地联调',
      );
    });
  });

  group('FeedbackService payload & errors', () {
    test('sends expected JSON schema with device info and honeypot', () async {
      RequestOptions? captured;
      final service = _makeService(
        handler: (options) async {
          captured = options;
          return _jsonResponse({'ok': true});
        },
      );

      await service.submit(
        category: FeedbackCategory.suggestion,
        message: '  希望能支持暗色细节微调  ',
        email: '  user@example.com  ',
        includeDeviceInfo: true,
      );

      expect(captured, isNotNull);
      expect(captured!.method, 'POST');
      expect(captured!.data, {
        'category': 'suggestion',
        'message': '希望能支持暗色细节微调',
        'email': 'user@example.com',
        'includeDeviceInfo': true,
        'appVersion': '3.0.0',
        'buildNumber': '5000',
        'platform': 'android',
        'website': '',
      });
    });

    test('omits device info fields when includeDeviceInfo is false', () async {
      var loaderCalled = false;
      RequestOptions? captured;
      final service = _makeService(
        deviceInfoLoader: () async {
          loaderCalled = true;
          return const FeedbackDeviceInfo(
            appVersion: '3.0.0',
            buildNumber: '5000',
            platform: 'ios',
          );
        },
        handler: (options) async {
          captured = options;
          return _jsonResponse({'ok': true});
        },
      );

      await service.submit(
        category: FeedbackCategory.problem,
        message: '不附带设备信息',
        includeDeviceInfo: false,
      );

      expect(loaderCalled, isFalse);
      expect(captured!.data, {
        'category': 'problem',
        'message': '不附带设备信息',
        'email': '',
        'includeDeviceInfo': false,
        'appVersion': '',
        'buildNumber': '',
        'platform': '',
        'website': '',
      });
    });

    test('throws when worker response does not confirm ok: true', () async {
      final service = _makeService(
        handler: (_) async => _jsonResponse({'ok': false}),
      );

      await expectLater(
        service.submit(category: FeedbackCategory.other, message: 'hi'),
        throwsA(isA<FeedbackException>()
            .having((e) => e.message, 'message', contains('未确认'))),
      );
    });

    test('maps HTTP 400, 413, 429 and 500 error codes to user messages',
        () async {
      const cases = {
        400: '未通过校验',
        413: '过长',
        429: '频繁',
        500: '检查网络',
      };
      for (final entry in cases.entries) {
        final service = _makeService(
          handler: (_) async =>
              _jsonResponse({'error': 'boom'}, statusCode: entry.key),
        );
        await expectLater(
          service.submit(category: FeedbackCategory.problem, message: 'err'),
          throwsA(isA<FeedbackException>()
              .having((e) => e.message, 'message', contains(entry.value))),
        );
      }
    });
  });

  group('FeedbackScreen widget', () {
    Widget buildApp(Brightness brightness, FeedbackService service) {
      return ProviderScope(
        overrides: [
          feedbackServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp(
          theme: buildKomaTheme(brightness, const ThemeSettings()),
          home: const FeedbackScreen(),
        ),
      );
    }

    for (final brightness in Brightness.values) {
      testWidgets('renders cleanly at 360x780 in ${brightness.name} mode',
          (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final service = _makeService(
          handler: (_) async => _jsonResponse({'ok': true}),
        );

        await tester.pumpWidget(buildApp(brightness, service));
        await tester.pumpAndSettle();

        expect(find.text('意见反馈'), findsOneWidget);
        expect(find.text('反馈问题'), findsOneWidget);
        expect(find.text('提出建议'), findsOneWidget);
        expect(find.text('发送反馈'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('submits feedback and shows success state', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      RequestOptions? captured;
      final service = _makeService(
        handler: (options) async {
          captured = options;
          return _jsonResponse({'ok': true});
        },
      );

      await tester.pumpWidget(buildApp(Brightness.light, service));
      await tester.pumpAndSettle();

      await tester.tap(find.text('提出建议'));
      await tester.pump();

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), '希望继续优化列表滑动');
      await tester.enterText(fields.at(1), 'dev@example.com');
      await tester.ensureVisible(find.text('发送反馈'));
      await tester.tap(find.text('发送反馈'));
      await tester.pumpAndSettle();

      expect(captured, isNotNull);
      expect(captured!.data['category'], 'suggestion');
      expect(captured!.data['message'], '希望继续优化列表滑动');
      expect(captured!.data['email'], 'dev@example.com');
      expect(find.text('反馈已发送'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
