import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:es_td_ngo_mobile/models/vessel_geometry.dart';
import 'package:es_td_ngo_mobile/models/vessel_merge.dart';
import 'package:es_td_ngo_mobile/screens/vessel_constructor_v2_screen.dart';
import 'package:es_td_ngo_mobile/services/database_service.dart';
import 'package:es_td_ngo_mobile/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _open(
  WidgetTester tester,
  VesselGeometry geometry,
  String key, {
  Future<Map<String, dynamic>?> Function()? reload,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: VesselConstructorV2Screen(
          initialGeometry: geometry.data,
          draftKey: key,
          reloadAppliedGeometry: reload)));
  for (var n = 0; n < 100; n++) {
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    if (state.ready == true) break;
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _lastStep(WidgetTester tester) async {
  for (var step = 0; step < 4; step++) {
    expect(find.text('Далее'), findsOneWidget);
    await tester.tap(find.text('Далее'));
    await tester.pumpAndSettle();
  }
  expect(find.text('Применить'), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(
        Directory.systemTemp.createTempSync('constructor-v38-').path);
  });
  tearDownAll(DatabaseService.resetForTest);

  test('merge preserves independent additions from both versions', () {
    final base = VesselGeometry.create();
    final local = VesselGeometry.load(VesselGeometry.copy(base.data));
    final remote = VesselGeometry.load(VesselGeometry.copy(base.data));
    final localElement = local.addElement(local.shells.first['id'], 'nozzle');
    final remoteElement =
        remote.addElement(remote.shells.first['id'], 'nozzle');
    final merge = VesselMerge(base.data, local.data, remote.data);
    expect(merge.conflicts, isEmpty);
    expect((merge.merged['elements'] as List).map((e) => e['id']),
        containsAll([localElement['id'], remoteElement['id']]));
  });

  test('merge detects concurrent edits of the same entity', () {
    final base = VesselGeometry.create();
    final element = base.addElement(base.shells.first['id'], 'nozzle');
    final local = VesselGeometry.load(VesselGeometry.copy(base.data));
    final remote = VesselGeometry.load(VesselGeometry.copy(base.data));
    local.entity(element['id'])!['designation'] = 'Мой штуцер';
    remote.entity(element['id'])!['designation'] = 'Серверный штуцер';
    final merge = VesselMerge(base.data, local.data, remote.data);
    expect(merge.conflicts, hasLength(1));
    expect(merge.conflicts.single.id, element['id']);
  });

  testWidgets('hard validation errors block applying a scheme', (tester) async {
    final geometry = VesselGeometry.create();
    geometry.shells.first['dimensions']['diameter_mm'] = 0;
    await _open(tester, geometry, 'v38-invalid-apply');
    await _lastStep(tester);
    await tester.tap(find.text('Применить'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Проверка схемы ·'), findsOneWidget);
    expect(find.byType(VesselConstructorV2Screen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('warnings require confirmation before applying', (tester) async {
    final geometry = VesselGeometry.create();
    await _open(tester, geometry, 'v38-warning-confirm');
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    final result = state.confirmReview() as Future<bool>;
    await tester.pumpAndSettle();
    expect(find.textContaining('Замечания проверки ·'), findsOneWidget);
    await tester.tap(find.text('Применить'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('independent server revision is merged before applying',
      (tester) async {
    final base = VesselGeometry.create();
    final remote = VesselGeometry.load(VesselGeometry.copy(base.data));
    remote.addElement(remote.shells.first['id'], 'nozzle')
      ..['designation'] = 'Серверный штуцер';
    remote.data['revision'] = 7;
    var loads = 0;
    await _open(tester, base, 'v38-independent-merge', reload: () async {
      loads++;
      return VesselGeometry.copy(remote.data);
    });
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    late final String localElementId;
    state.store.command((g) {
      localElementId =
          g.addElement(g.shells.first['id'], 'nozzle')['id'] as String;
      g.entity(localElementId)!['designation'] = 'Локальный штуцер';
    });
    await tester.pumpAndSettle();
    expect(VesselMerge.same(state.store.baseGeometry, remote.data), isFalse);
    expect(state.store.baseGeometry['elements'], isEmpty);
    expect(state.store.geometry.elements, hasLength(1));
    expect(state.store.geometry.elements.single['id'], localElementId);
    final result = state.ensureAppliedVersion() as Future<bool>;
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(find.text('Схема изменилась на сервере'), findsOneWidget);
    final probe = VesselMerge(
        state.store.baseGeometry, state.store.geometry.data, remote.data);
    expect((probe.merged['elements'] as List).map((e) => e['designation']),
        containsAll(['Локальный штуцер', 'Серверный штуцер']));
    await tester.tap(find.text('Объединить'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    final merged = state.store.geometry as VesselGeometry;
    expect(merged.elements.map((e) => e['designation']),
        containsAll(['Локальный штуцер', 'Серверный штуцер']));
    expect(merged.elements.any((e) => e['id'] == localElementId), isTrue);
    expect(merged.data['base_revision'], remote.data['revision']);
    expect(
        merged.data['revision'], greaterThan(remote.data['revision'] as int));
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeping local version still advances the server base revision',
      (tester) async {
    final base = VesselGeometry.create();
    base.data['revision'] = 3;
    final remote = VesselGeometry.load(VesselGeometry.copy(base.data));
    remote.data['revision'] = 9;
    remote.addElement(remote.shells.first['id'], 'nozzle')
      ..['designation'] = 'Серверный штуцер';
    await _open(tester, base, 'v38-independent-merge-local', reload: () async {
      return VesselGeometry.copy(remote.data);
    });
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    state.store.command((g) {
      g.addElement(g.shells.first['id'], 'nozzle')['designation'] =
          'Локальный штуцер';
    });
    await tester.pumpAndSettle();
    final result = state.ensureAppliedVersion() as Future<bool>;
    await tester.pumpAndSettle();
    expect(find.text('Схема изменилась на сервере'), findsOneWidget);
    await tester.tap(find.text('Моя версия'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    final local = state.store.geometry as VesselGeometry;
    expect(local.data['base_revision'], 9);
    expect(local.data['revision'], 10);
    expect(local.elements.map((e) => e['designation']), ['Локальный штуцер']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('same-entity server conflict can keep the local version',
      (tester) async {
    final base = VesselGeometry.create();
    final baseElement = base.addElement(base.shells.first['id'], 'nozzle')
      ..['designation'] = 'Исходный штуцер';
    final remote = VesselGeometry.load(VesselGeometry.copy(base.data));
    remote.entity(baseElement['id'])!['designation'] = 'Серверный штуцер';
    var loads = 0;
    await _open(tester, base, 'v38-conflict-choice', reload: () async {
      loads++;
      return VesselGeometry.copy(remote.data);
    });
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    state.store.command(
        (g) => g.entity(baseElement['id'])!['designation'] = 'Мой штуцер');
    await tester.pumpAndSettle();
    expect(VesselMerge.same(state.store.baseGeometry, remote.data), isFalse);
    final result = state.ensureAppliedVersion() as Future<bool>;
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(find.text('Конфликт с применённой схемой'), findsOneWidget);
    await tester.tap(find.text('Объединить'));
    await tester.pumpAndSettle();
    expect(find.text('Изменения одной и той же детали'), findsOneWidget);
    await tester.tap(find.text('Моя версия').last);
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(state.store.geometry.entity(baseElement['id'])!['designation'],
        'Мой штуцер');
    expect(tester.takeException(), isNull);
  });

  testWidgets('direct local conflict choice advances the server revision',
      (tester) async {
    final base = VesselGeometry.create();
    final baseElement = base.addElement(base.shells.first['id'], 'nozzle')
      ..['designation'] = 'Исходный штуцер';
    final remote = VesselGeometry.load(VesselGeometry.copy(base.data));
    remote.data['revision'] = 9;
    remote.entity(baseElement['id'])!['designation'] = 'Серверный штуцер';
    await _open(tester, base, 'v38-conflict-local-direct', reload: () async {
      return VesselGeometry.copy(remote.data);
    });
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    state.store.command(
        (g) => g.entity(baseElement['id'])!['designation'] = 'Мой штуцер');
    await tester.pumpAndSettle();
    final result = state.ensureAppliedVersion() as Future<bool>;
    await tester.pumpAndSettle();
    expect(find.text('Конфликт с применённой схемой'), findsOneWidget);
    await tester.tap(find.text('Моя версия'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    final local = state.store.geometry as VesselGeometry;
    expect(local.data['base_revision'], 9);
    expect(local.data['revision'], 10);
    expect(local.entity(baseElement['id'])!['designation'], 'Мой штуцер');
    expect(tester.takeException(), isNull);
  });

  testWidgets('server revision check times out without blocking local apply',
      (tester) async {
    final pending = Completer<Map<String, dynamic>?>();
    await _open(tester, VesselGeometry.create(), 'v38-revision-timeout',
        reload: () => pending.future);
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    final result = state.ensureAppliedVersion() as Future<bool>;
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(find.textContaining('Сервер недоступен'), findsOneWidget);
    pending.complete(null);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search and multi-select actions keep the object list open',
      (tester) async {
    final geometry = VesselGeometry.create();
    final shell = geometry.shells.first..['designation'] = 'Искомая обечайка';
    geometry.addElement(shell['id'], 'nozzle')
      ..['designation'] = 'Другой элемент';
    await _open(tester, geometry, 'v38-search-multi');
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    state.setState(() => state.multiple = true);
    state.store.changed();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Части сосуда'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'искомая');
    await tester.pumpAndSettle();
    expect(find.text('Искомая обечайка'), findsOneWidget);
    expect(find.text('Другой элемент'), findsNothing);
    await tester.tap(find.text('Найденные'));
    await tester.pumpAndSettle();
    expect(state.store.selectionIds, {shell['id']});
    expect(find.text('Объекты чертежа'), findsOneWidget);
    await tester.tap(find.text('Снять'));
    await tester.pumpAndSettle();
    expect(state.store.selectionIds, isEmpty);
    expect(find.text('Объекты чертежа'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('quick properties edits the selected object without full panel',
      (tester) async {
    final geometry = VesselGeometry.create();
    final nozzle = geometry.addElement(geometry.shells.first['id'], 'nozzle');
    await _open(tester, geometry, 'v38-quick-properties');
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    state.store.selection = nozzle['id'];
    state.store.changed();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Быстро'));
    await tester.pumpAndSettle();
    expect(find.text('Быстрые действия'), findsOneWidget);
    expect(find.text('Точное размещение'), findsOneWidget);
    await tester.tap(find.text('Заблокировать'));
    await tester.pumpAndSettle();
    expect(state.store.geometry.entity(nozzle['id'])!['locked'], isTrue);
    expect(find.text('Быстрые действия'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('scheme PDF is generated with drawing and review data',
      (tester) async {
    final geometry = VesselGeometry.create();
    await _open(tester, geometry, 'v38-pdf');
    final dynamic state = tester.state(find.byType(VesselConstructorV2Screen));
    final bytes = await tester
        .runAsync(() => state.buildSchemePdf() as Future<Uint8List>);
    expect(bytes, isNotNull);
    expect(String.fromCharCodes(bytes!.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(1000));
    expect(tester.takeException(), isNull);
  });
}
