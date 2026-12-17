import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/models/vessel_checklist.dart';
import '../lib/widgets/assignments/saved_inspection_picker.dart';
import '../lib/screens/inspection_pdf_screen.dart';

void main() {
  test('saved inspection selector respects task, equipment and drawing format',
      () {
    Map<String, dynamic> record(String id,
            {String status = 'DRAFT', Map? geometry}) =>
        {
          'id': id,
          'status': status,
          'equipment_id': 'B201',
          'created_at': id,
          'data': {
            'assignment_id': 'a',
            if (geometry != null) 'base_vessel_scheme': {'geometry': geometry}
          }
        };
    final rows = recordsForAssignment([
      record('11'),
      record('07', status: 'SIGNED'),
      record('08', geometry: {'shells': 2}),
      record('10', geometry: {'schema_version': 2}),
      {...record('12'), 'assignment_id': 'b'},
      {...record('13'), 'equipment_id': 'other'},
      {...record('14'), 'is_archived': true},
      {...record('15'), 'is_deleted': true},
    ], 'a', 'B201');
    expect(rows.map((e) => e['id']), ['07', '10', '08', '11']);
    expect(drawingLabel(rows[1]['data']), 'Чертёж');
    expect(drawingLabel(rows[2]['data']), 'Чертёж прежней версии');
    expect(drawingLabel(rows[3]['data']), 'Без схемы');
    expect(drawingLabel({'control_scheme_image': 'old.jpg'}), 'Схема на фото');
  });

  test('standalone geometry survives loading an older inspection', () {
    final form = VesselChecklist.fromJson({
      'scheme_geometry': {'schema_version': 2, 'revision': 20}
    });
    expect(form.baseVesselScheme?.geometry?['revision'], 20);
  });

  testWidgets('retrying failed generation does not reupload the inspection',
      (tester) async {
    int uploads = 0;
    final generated = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: InspectionPdfScreen(
      name: 'В-201',
      upload: () async {
        uploads++;
        return 'accepted';
      },
      generate: (id) async {
        generated.add(id);
        throw Exception('Нет связи');
      },
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Повторить создание PDF'));
    await tester.pumpAndSettle();
    expect(uploads, 1);
    expect(generated, ['accepted', 'accepted']);
  });
}
