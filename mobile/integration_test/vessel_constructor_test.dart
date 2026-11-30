import 'dart:io';

import 'package:es_td_ngo_mobile/models/vessel_geometry.dart';
import 'package:es_td_ngo_mobile/screens/vessel_constructor_v2_screen.dart';
import 'package:es_td_ngo_mobile/screens/vessel_scheme_constructor_screen.dart'
    show VesselSchemeConstructorResult;
import 'package:es_td_ngo_mobile/services/database_service.dart';
import 'package:es_td_ngo_mobile/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _tabletOnly = bool.fromEnvironment('TABLET_ONLY');
const _phoneOnly = bool.fromEnvironment('PHONE_ONLY');
const _captureScreenshots = bool.fromEnvironment('CAPTURE_SCREENSHOTS');

class _ConstructorHarness extends StatefulWidget {
  final String draftKey;

  const _ConstructorHarness({required this.draftKey});

  @override
  State<_ConstructorHarness> createState() => _ConstructorHarnessState();
}

class _ConstructorHarnessState extends State<_ConstructorHarness> {
  VesselSchemeConstructorResult? result;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ElevatedButton(
                onPressed: () async {
                  final value = await Navigator.of(context).push(
                    MaterialPageRoute<VesselSchemeConstructorResult>(
                      builder: (_) => VesselConstructorV2Screen(
                        initialGeometry: VesselGeometry.create().data,
                        draftKey: widget.draftKey,
                      ),
                    ),
                  );
                  if (mounted) setState(() => result = value);
                },
                child: const Text('Открыть конструктор'),
              ),
              if (result != null) ...[
                const Text('Схема применена'),
                Text('Элементов: ${result!.geometry['elements'].length}'),
              ],
            ],
          ),
        ),
      );
}

Future<void> _open(
  WidgetTester tester,
  String draftKey, {
  required Size? size,
}) async {
  await tester.runAsync(() async {
    await DatabaseService.database;
  });
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: _ConstructorHarness(draftKey: draftKey),
  ));
  await tester.tap(find.text('Открыть конструктор'));
  await tester.pump(const Duration(milliseconds: 350));
  for (var attempt = 0; attempt < 200; attempt++) {
    final constructor = find.byType(VesselConstructorV2Screen);
    if (constructor.evaluate().isNotEmpty) {
      final dynamic state = tester.state(constructor);
      if (state.ready == true) break;
    }
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  final constructor = find.byType(VesselConstructorV2Screen);
  expect(constructor, findsOneWidget);
  expect((tester.state(constructor) as dynamic).ready, isTrue);
  await tester.pumpAndSettle();
  expect(find.text('Конструктор сосуда'), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<void> _addNozzle(WidgetTester tester) async {
  final add = find.widgetWithText(OutlinedButton, 'Элемент');
  expect(add, findsOneWidget);
  expect(tester.widget<OutlinedButton>(add).onPressed, isNotNull);
  await tester.tap(add);
  await tester.pumpAndSettle();
  expect(find.textContaining('Добавить на '), findsOneWidget);
  await tester.tap(find.text('Штуцер ДУ ≥150 · УЗТ + ПВК/МК'));
  await tester.pumpAndSettle();
}

Future<void> _lastStep(WidgetTester tester) async {
  for (var step = 0; step < 4; step++) {
    final next = find.text('Далее');
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
  }
  expect(find.text('Применить'), findsOneWidget);
}

Future<void> _takeScreenshot(IntegrationTestWidgetsFlutterBinding binding,
    WidgetTester tester, String name) async {
  await binding.convertFlutterSurfaceToImage();
  await tester.pumpAndSettle();
  final capture = binding.takeScreenshot(name);
  await tester.pump();
  final bytes = await capture;
  expect(bytes.length, greaterThan(1000));
  if (!_captureScreenshots) return;
  final directory = await getExternalStorageDirectory();
  expect(directory, isNotNull);
  final file = File('${directory!.path}/$name.png');
  await file.writeAsBytes(bytes, flush: true);
  expect(await file.exists(), isTrue);
  expect(await file.length(), bytes.length);
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(seconds: 10)));
}

Future<void> _openPreview(WidgetTester tester) async {
  await tester.tap(find.text('Предпросмотр').last);
  await tester.pump();
  for (var attempt = 0; attempt < 60; attempt++) {
    if (find.text('Предпросмотр схемы').evaluate().isNotEmpty) break;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(find.text('Предпросмотр схемы'), findsOneWidget);
  await tester.pumpAndSettle();
}

Future<void> _applyWithWarnings(WidgetTester tester) async {
  await tester.tap(find.text('Применить'));
  await tester.pumpAndSettle();
  expect(find.textContaining('Замечания проверки ·'), findsOneWidget);
  await tester.tap(find.text('Применить').last);
  await tester.pump();
  for (var attempt = 0; attempt < 120; attempt++) {
    if (find.text('Схема применена').evaluate().isNotEmpty) break;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
  expect(find.text('Схема применена'), findsOneWidget);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  testWidgets('phone constructor edits, checks, previews and applies',
      (tester) async {
    final key =
        'integration-v38-phone-${DateTime.now().millisecondsSinceEpoch}';
    await _open(tester, key, size: null);

    await _addNozzle(tester);
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    expect(state.store.geometry.elements, hasLength(1));

    await tester.tap(find.text('Быстро'));
    await tester.pumpAndSettle();
    expect(find.text('Быстрые действия'), findsOneWidget);
    await tester.tap(find.text('Заблокировать'));
    await tester.pumpAndSettle();
    expect(state.store.geometry.elements.single['locked'], isTrue);

    await _lastStep(tester);
    await tester.tap(find.textContaining('Проверка ·'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Проверка схемы ·'), findsOneWidget);
    await tester.tap(find.text('Закрыть'));
    await tester.pumpAndSettle();
    await _takeScreenshot(binding, tester, 'constructor-phone');

    await _openPreview(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _applyWithWarnings(tester);

    expect(find.text('Элементов: 1'), findsOneWidget);
    final harness = tester
        .state<_ConstructorHarnessState>(find.byType(_ConstructorHarness));
    expect(harness.result!.geometry['elements'], hasLength(1));
    expect((harness.result!.geometry['elements'] as List).single['locked'],
        isTrue);
    expect(tester.takeException(), isNull);
  }, skip: _tabletOnly);

  testWidgets('tablet constructor supports search and multi-select',
      (tester) async {
    final key =
        'integration-v38-tablet-${DateTime.now().millisecondsSinceEpoch}';
    await _open(tester, key, size: null);

    expect(find.text('Весь сосуд'), findsOneWidget);
    await _addNozzle(tester);
    await _addNozzle(tester);
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    expect(state.store.geometry.elements, hasLength(2));
    expect(find.text('Переименовать'), findsOneWidget);

    await tester.tap(find.byTooltip('Инструменты чертежа'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Множественный выбор ·'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Закрыть инструменты'));
    await tester.pumpAndSettle();
    expect(state.multiple, isTrue);
    expect(find.byType(Checkbox), findsWidgets);

    final searchField = find.byWidgetPredicate((widget) =>
        widget is TextField &&
        widget.decoration?.labelText == 'Поиск: обозначение, тип, ДУ');
    await tester.enterText(searchField, 'Штуцер');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsNWidgets(2),
        reason: tester
            .widgetList<Text>(find.byType(Text, skipOffstage: false))
            .map((text) => text.data)
            .whereType<String>()
            .join(' | '));
    await tester.tap(find.text('Снять'));
    await tester.pumpAndSettle();
    expect(state.store.selectionIds, isEmpty);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(state.store.selectionIds, hasLength(1));
    await tester.tap(find.byType(Checkbox).last);
    await tester.pumpAndSettle();
    expect(state.store.selectionIds, hasLength(2));

    await tester.tap(find.text('Быстро'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заблокировать выбранные'));
    await tester.pumpAndSettle();
    expect(state.store.geometry.elements.every((e) => e['locked'] == true),
        isTrue);

    await _lastStep(tester);
    await _takeScreenshot(binding, tester, 'constructor-tablet');
    await _openPreview(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _applyWithWarnings(tester);
    expect(find.text('Элементов: 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: _tabletOnly || _phoneOnly);
}
