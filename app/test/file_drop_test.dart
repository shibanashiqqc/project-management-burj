import 'dart:io';

import 'package:burj_pm/core/router.dart';
import 'package:burj_pm/core/demo_api.dart';
import 'package:burj_pm/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_api.dart';

/// Demo API that records what was uploaded.
class _Api extends DemoApi {
  _Api({required super.role});
  final uploads = <(String name, Map<String, String> fields, int size)>[];
  @override
  Future<Map<String, dynamic>> upload(String path, {required String fileName, required Uint8List bytes, required String mimeType, Map<String, String> fields = const {}}) {
    uploads.add((fileName, fields, bytes.length));
    return super.upload(path, fileName: fileName, bytes: bytes, mimeType: mimeType, fields: fields);
  }
}

Future<void> _send(WidgetTester t, String method, Object args) => t.binding.defaultBinaryMessenger
    .handlePlatformMessage('desktop_drop', const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)), (_) {});

Future<void> _hover(WidgetTester t, Offset at) async {
  await _send(t, 'entered', [at.dx, at.dy]);
  await _send(t, 'updated', [at.dx, at.dy]);
  await t.pump();
}

/// Same events the Windows plugin sends when files are released over the window.
Future<void> _drop(WidgetTester t, Offset at, List<String> paths) async {
  await _hover(t, at);
  await t.runAsync(() async {
    await _send(t, 'performOperation', paths);
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  await t.pumpAndSettle();
}

void main() {
  late Directory dir;
  String file(String name, [int size = 4]) => (File('${dir.path}/$name')..writeAsBytesSync(Uint8List(size))).path;
  setUp(() => dir = Directory.systemTemp.createTempSync('drop'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<_Api> open(WidgetTester t, String path, {String role = 'ADMIN', String? tab}) async {
    t.view.physicalSize = const Size(1400, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    DemoApi.reset();
    final api = _Api(role: role);
    await t.pumpWidget(ProviderScope(overrides: await testOverrides(api, token: 'tok'), child: const BurjApp()));
    await t.pumpAndSettle();
    ProviderScope.containerOf(t.element(find.byType(BurjApp))).read(routerProvider).go(path);
    await t.pumpAndSettle();
    if (tab != null) {
      await t.tap(find.text(tab).last);
      await t.pumpAndSettle();
    }
    return api;
  }

  testWidgets('dropping on a file type uploads straight to it', (t) async {
    final api = await open(t, '/projects/p1', tab: 'Files');
    await _drop(t, t.getCenter(find.widgetWithText(OutlinedButton, 'Drawings')), [file('a.pdf'), file('b.dwg')]);
    expect(api.uploads.map((u) => (u.$1, u.$2['category'], u.$3)), [('a.pdf', 'DRAWING', 4), ('b.dwg', 'DRAWING', 4)]);
    expect(find.text('2 files uploaded'), findsOneWidget);
  });

  testWidgets('dropping elsewhere on the tab asks for the type, and a dialog blocks further drops', (t) async {
    final api = await open(t, '/projects/p1', tab: 'Files');
    const empty = Offset(800, 1500);
    await _hover(t, empty);
    expect(find.text('Drop to upload to this project'), findsOneWidget);
    await _send(t, 'exited', const <Object>[]);
    await t.pump();
    expect(find.text('Drop to upload to this project'), findsNothing);

    await _drop(t, empty, [file('lpo.pdf')]);
    expect(find.text('What is this file?'), findsOneWidget);
    expect(api.uploads, isEmpty);
    await _drop(t, empty, [file('other.pdf')]);
    expect(find.text('What is this file?'), findsOneWidget);

    await t.tap(find.widgetWithText(OutlinedButton, 'LPO copy').last);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(api.uploads.single.$1, 'lpo.pdf');
    expect(api.uploads.single.$2['category'], 'LPO');
  });

  testWidgets('bad files are reported and do not stop the good ones', (t) async {
    final api = await open(t, '/projects/p1', tab: 'Files');
    final folder = (Directory('${dir.path}/plans')..createSync()).path;
    await _drop(t, t.getCenter(find.widgetWithText(OutlinedButton, 'Photos')), [file('x.exe'), file('big.jpg', 25 * 1024 * 1024 + 1), folder, file('ok.JPG')]);
    expect(api.uploads.map((u) => u.$1), ['ok.JPG']);
    expect(find.textContaining('x.exe: this file type is not supported'), findsOneWidget);
    expect(find.textContaining('big.jpg is larger than 25 MB'), findsOneWidget);
    expect(find.textContaining('plans is a folder'), findsOneWidget);
  });

  testWidgets('site work: drop on a daily report and on a purchase', (t) async {
    final api = await open(t, '/projects/p1', tab: 'Site work');
    await _drop(t, t.getCenter(find.byType(ExpansionTile).first), [file('site.jpg')]);
    expect(api.uploads.single.$2['category'], 'DAILY_REPORT');
    expect(api.uploads.single.$2['dailyReportId'], isNotNull);
    await _drop(t, t.getCenter(find.ancestor(of: find.byType(PopupMenuButton<String>), matching: find.byType(ListTile)).first), [file('bill.pdf')]);
    expect(api.uploads.last.$2['category'], 'PURCHASE_BILL');
    expect(api.uploads.last.$2['purchaseId'], isNotNull);
  });

  testWidgets('invoice: drop on the attachments card', (t) async {
    final id = (DemoStore().invoices.first)['id'];
    final api = await open(t, '/accounts/invoices/$id', role: 'ACCOUNTS');
    await _drop(t, t.getCenter(find.text('Invoice copy and attachments')), [file('inv.pdf')]);
    expect(api.uploads.single.$2, {'category': 'INVOICE', 'invoiceId': id});
  });

  testWidgets('people without upload rights cannot drop', (t) async {
    final id = (DemoStore().invoices.first)['id'];
    final api = await open(t, '/accounts/invoices/$id', role: 'MANAGER');
    await _drop(t, t.getCenter(find.text('Invoice copy and attachments')), [file('inv.pdf')]);
    expect(api.uploads, isEmpty);
    await t.pump(const Duration(seconds: 1));
  });
}
