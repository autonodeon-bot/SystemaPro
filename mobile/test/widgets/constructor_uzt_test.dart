import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:es_td_ngo_mobile/models/equipment.dart';
import 'package:es_td_ngo_mobile/models/vessel_checklist.dart';
import 'package:es_td_ngo_mobile/models/vessel_geometry.dart';
import 'package:es_td_ngo_mobile/screens/constructor_uzt_screen.dart';
import 'package:es_td_ngo_mobile/widgets/inspection/inspection_measurements_section.dart';
import 'package:es_td_ngo_mobile/widgets/vessel_drawing.dart';

void main() {
  testWidgets('a first reading only updates its own point when numbers repeat',
      (tester) async {
    final geometry = VesselGeometry.create();
    final heads = geometry.parts.where((p) => p['kind'] == 'head');
    final points = [
      for (final head in heads) geometry.applyLibrary('point', head['id'])
    ];
    final checklist = VesselChecklist()
      ..baseVesselScheme = (BaseVesselScheme()..geometry = geometry.data);
    await tester.pumpWidget(MaterialApp(
        home: ConstructorUztScreen(
            checklist: checklist, saveDraft: () async => true)));
    await tester.tap(find.byKey(ValueKey<String>(points.last)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '5.8');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    final row = checklist.allThicknessMeasurements.single;
    expect(row.thickness, 5.8);
    expect(row.schemePointId, points.last);
    expect(row.sectionNumber, '1');
    expect(find.text('Ввести'), findsWidgets);
  });
  testWidgets('enter and reopen a constructor reading by ID without an image',
      (tester) async {
    final geometry = VesselGeometry.create();
    final owner = geometry.parts.first['id'];
    geometry.setPointTemplate(owner, 2);
    final point = geometry.points.firstWhere((p) => p['owner_id'] == owner);
    geometry.points.lastWhere((p) => p['owner_id'] == owner)['archived'] = true;
    final id = point['id'] as String;
    final old = ThicknessMeasurement(location: 'Днище', sectionNumber: '1')
      ..schemePointId = id
      ..thickness = 6.4
      ..comment = 'Повторный контроль';
    var checklist = VesselChecklist()
      ..baseVesselScheme = (BaseVesselScheme()..geometry = geometry.data);
    checklist.uztSchemes
        .add(UztScheme(label: 'Старая карта')..measurements.add(old));
    String? draft;
    Future<void> start() async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(
                  child: InspectionMeasurementsSection(
                      checklist: checklist,
                      controlSchemeImage: null,
                      equipment: Equipment(id: '1', name: 'Сосуд'),
                      onStateChanged: () {},
                      onThicknessSave: (_, __) {},
                      onSaveConstructorMeasurement: () async {
                        draft = jsonEncode(checklist.toJson());
                        return true;
                      })))));
      final open = find.text('Ввести замеры по схеме конструктора');
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
    }

    await start();
    final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is VesselDrawingPainter);
    final painter =
        (tester.widget<CustomPaint>(canvas).painter as VesselDrawingPainter);
    final box = tester.renderObject<RenderBox>(canvas);
    await tester.tapAt(box.localToGlobal(painter.layout.marks[id]!));
    await tester.pumpAndSettle();
    expect(find.text('6,4'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '0');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('Введите толщину больше нуля'), findsOneWidget);
    expect(draft, isNull);
    await tester.enterText(find.byType(TextFormField), '7,25');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    checklist = VesselChecklist.fromJson(jsonDecode(draft!));
    final saved = checklist.allThicknessMeasurements
        .singleWhere((r) => r.schemePointId == id);
    expect(saved.thickness, 7.25);
    expect(saved.comment, 'Повторный контроль');
    expect(saved.xPercent, isNotNull);
    expect(checklist.uztSchemes.single.measurements, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await start();
    expect(find.text('7,25 мм'), findsOneWidget);
    expect(
        find.byKey(ValueKey<String>(
            geometry.points.lastWhere((p) => p['owner_id'] == owner)['id'])),
        findsNothing);
    await tester.tap(find.byKey(ValueKey(id)));
    await tester.pumpAndSettle();
    expect(find.text('7,25'), findsOneWidget);
  });
}
