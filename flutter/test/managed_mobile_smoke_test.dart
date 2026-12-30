import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/managed/managed_mobile.dart';

void main() {
  testWidgets('managed mobile welcome fits a phone viewport', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: ManagedMobileGate()));
    await tester.pump();

    expect(find.text('使用企业钉钉登录'), findsOneWidget);
    expect(find.text('手动输入服务器地址'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('manual server entry opens from the welcome page', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: ManagedMobileGate()));
    await tester.pump();
    await tester.tap(find.text('手动输入服务器地址'));
    await tester.pumpAndSettle();

    expect(find.text('连接服务器'), findsWidgets);
    expect(find.widgetWithText(TextField, '服务器地址'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
