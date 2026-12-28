import 'package:bo_scanner/ui/about_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('mail keeps Vietnamese text, line breaks and symbols', () {
    const text = 'Lỗi & góp ý: 50% + thêm?\nDòng 2 #1';
    final uri = feedbackMail(text, version: '1.0.0 (1)', system: 'Android 17');
    expect(uri.scheme, 'mailto');
    expect(uri.path, developerEmail);
    expect(uri.toString(), isNot(contains('+')));
    expect(uri.queryParameters['subject'], 'Phản hồi BoScanner');
    expect(
      uri.queryParameters['body'],
      'Lỗi & góp ý: 50% + thêm?\r\nDòng 2 #1\r\n\r\n---\r\nBoScanner 1.0.0 (1)\r\nAndroid 17',
    );
  });

  testWidgets('empty feedback cannot be sent; text survives a missing mail app', (
    t,
  ) async {
    // What the plugin answers when no app can open the address.
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (_) async => false,
    );
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: FeedbackDialog())));
    FilledButton button() => t.widget(find.byType(FilledButton));
    expect(button().onPressed, isNull);
    await t.enterText(find.byType(TextField), 'Xin chào');
    await t.pump();
    await t.tap(find.text('Tiếp tục'));
    await t.pumpAndSettle();
    expect(find.text('Xin chào'), findsOneWidget);
    expect(find.text('Sao chép'), findsOneWidget);
  });
}
