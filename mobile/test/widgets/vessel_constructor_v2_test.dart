import 'package:es_td_ngo_mobile/services/vessel_editor_assets.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:es_td_ngo_mobile/screens/vessel_constructor_v2_screen.dart';
import 'package:es_td_ngo_mobile/models/vessel_geometry.dart';
import 'package:es_td_ngo_mobile/models/vessel_checklist.dart';
import 'package:es_td_ngo_mobile/widgets/vessel_drawing.dart';
import 'package:es_td_ngo_mobile/services/vessel_constructor_store.dart';
import 'package:es_td_ngo_mobile/theme/app_theme.dart';

void main() {
  test(
      'tap placement retains physical coordinates, including points on nozzles',
      () {
    final g = VesselGeometry.create();
    final shell = g.shells.first;
    shell['dimensions'] = {'length_mm': 2000, 'diameter_mm': 1000};
    final nozzle = g.addElement(shell['id'], 'nozzle');
    nozzle['dimensions'] = {'diameter_mm': 100};
    nozzle['placement'] = {
      'mode': 'physical',
      'z_local_mm': 350,
      'theta_deg': 90
    };
    g.setPointTemplate(nozzle['id'], 2);
    final point = g.points.first;
    point['placement'] = {
      'mode': 'physical',
      'radius_projection_mm': 25,
      'theta_deg': 90
    };
    final layout = VesselDrawingLayout(g, vesselSheetSize(g));
    for (final item in [nozzle, point]) {
      final result = layout.placementAt(item, layout.marks[item['id']]!);
      expect(result!['mode'], 'physical');
      expect(result['theta_deg'], closeTo(90, .001));
      final key = item == nozzle ? 'z_local_mm' : 'radius_projection_mm';
      expect(result[key], closeTo(item['placement'][key] as num, .001));
    }
  });
  test('UZT overview projection separates points and preserves measured values',
      () {
    final g = VesselGeometry.create();
    // Use existing template generation to exercise the actual constructor layout.
    g.setPointTemplate(g.shells.first['id'], 12);
    final checklist = VesselChecklist()
      ..baseVesselScheme = (BaseVesselScheme()..geometry = g.data);
    for (final p in g.points) {
      checklist.thicknessMeasurements.add(ThicknessMeasurement(
          location: 'shell', sectionNumber: '${p['local_number']}')
        ..schemePointId = p['id']
        ..thickness = 10.7);
    }
    syncVesselMeasurementProjection(checklist);
    expect(
        checklist.thicknessMeasurements
            .map((p) => '${p.xPercent},${p.yPercent}')
            .toSet()
            .length,
        12);
    expect(
        checklist.thicknessMeasurements.every(
            (p) => p.xPercent! > 0 && p.yPercent! > 0 && p.thickness == 10.7),
        isTrue);
  });
  test('draft retains revision, selection and independent original snapshot',
      () async {
    final original = VesselGeometry.create();
    final input = VesselGeometry.copy(original.data);
    final store =
        VesselConstructorStore(VesselGeometry.load(input), 'store-test');
    store.command((g) {
      store.selection = g.addElement(g.shells.first['id'], 'nozzle')['id'];
    });
    await store.flush();
    expect(store.saveStatus, 'Сохранено на устройстве');
    final restored =
        VesselConstructorStore(VesselGeometry.create(), 'store-test');
    restored.restore((await restored.readDraft())!);
    expect(restored.geometry.elements.length, 1);
    expect(restored.selection, store.selection);
    expect(input['elements'], isEmpty);
    store.undo();
    expect(store.geometry.elements, isEmpty);
    store.redo();
    expect(store.geometry.elements.length, 1);
    await store.discard();
    expect(await restored.readDraft(), isNull);
    final history = await VesselEditorAssets.list('revision', 'store-test');
    expect(history.length, greaterThanOrEqualTo(2));
    expect(history.any((r) => (r['data']['elements'] as List).isEmpty), true);
    expect(
        history.any((r) => (r['data']['elements'] as List).isNotEmpty), true);
    store.dispose();
    restored.dispose();
  });
  setUpAll(() async {
    final icons = File(
        'E:/AndroidDev/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      await (FontLoader('MaterialIcons')
            ..addFont(
                Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
          .load();
    }
    final font = File('C:/Windows/Fonts/arial.ttf');
    if (font.existsSync()) {
      final loader = FontLoader('Roboto')
        ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
      await loader.load();
    }
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(
        Directory.systemTemp.createTempSync('vessel-ui-').path);
  });
  for (final screen in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets('constructor layout and actions $screen', (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final g = VesselGeometry.create();
      g.addShell();
      g.addElement(g.shells.first['id'], 'manway');
      final boundary = GlobalKey();
      await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light,
          home: RepaintBoundary(
              key: boundary,
              child: VesselConstructorV2Screen(
                  initialGeometry: g.data, draftKey: 'test_${screen.width}'))));
      // sqflite runs on a real isolate outside the fake test clock.
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 600)));
      await tester.pumpAndSettle();
      expect(find.text('Конструктор сосуда'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Далее'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Обечаек: 2'), findsOneWidget);
      await tester.tap(find.textContaining('Обечаек: 2'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Обечаек: 3'), findsOneWidget);
      await tester.tap(find.byTooltip('Отменить'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Обечаек: 2'), findsOneWidget);
      await tester.tap(find.text('Элемент'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Штуцер ДУ ≥150 · УЗТ + ПВК/МК'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Reach the export stage and exercise the new presentation controls on
      // both phone and tablet sizes; model coordinates must remain unchanged.
      if (find.text('Отмена').evaluate().isNotEmpty) {
        await tester.tap(find.text('Отмена'));
        await tester.pumpAndSettle();
      }
      for (var step = 0;
          step < 4 && find.text('Печать').evaluate().isEmpty;
          step++) {
        await tester.tap(find.text('Далее'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Печать'));
      await tester.pumpAndSettle();
      expect(find.text('Размерные выноски'), findsOneWidget);
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Закрыть параметры печати'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary)
            .toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final dir = Directory('../artifacts/vessel-constructor-v2')
          ..createSync(recursive: true);
        File('${dir.path}/ui-${screen.width.toInt()}.png')
            .writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }
}
