import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:es_td_ngo_mobile/models/vessel_geometry.dart';
import 'package:es_td_ngo_mobile/widgets/vessel_drawing.dart';
import 'package:es_td_ngo_mobile/services/vessel_svg_export.dart';
import 'package:flutter/widgets.dart';
import 'package:es_td_ngo_mobile/models/vessel_checklist.dart';

void main() {
  test('old shell readings keep their physical points under row numbering', () {
    final g = VesselGeometry.create(orientation: 'horizontal');
    final shell = g.shells.first['id'];
    g.setPointTemplate(shell, 12);
    final secondColumnTop = g.points[4], firstColumnSecond = g.points[1];
    for (var i = 0; i < g.points.length; i++) {
      g.points[i]['body_number'] = g.points[i]['local_number'] = i + 1;
    }
    final original = VesselGeometry.copy(secondColumnTop['placement']);
    final checklist = VesselChecklist()
      ..baseVesselScheme = (BaseVesselScheme()..geometry = g.data);
    final primary =
        ThicknessMeasurement(location: 'Обечайка 1', sectionNumber: '5')
          ..schemePointId = secondColumnTop['id']
          ..thickness = 9.3;
    final other =
        ThicknessMeasurement(location: 'Обечайка 1', sectionNumber: '2')
          ..schemePointId = firstColumnSecond['id']
          ..thickness = 9.7;
    checklist.thicknessMeasurements.add(primary);
    checklist.uztSchemes
        .add(UztScheme(label: 'Старая карта')..measurements.add(other));
    updateShellPointNumbers(checklist);
    expect(primary.sectionNumber, '2');
    expect(other.sectionNumber, '4');
    expect(secondColumnTop['placement'], original);
    final restored =
        VesselChecklist.fromJson(jsonDecode(jsonEncode(checklist.toJson())));
    final revision = restored.baseVesselScheme!.geometry!['revision'];
    updateShellPointNumbers(restored);
    expect(restored.baseVesselScheme!.geometry!['revision'], revision);
    expect(
        restored.allThicknessMeasurements
            .map((r) => [r.schemePointId, r.sectionNumber, r.thickness]),
        [
          [secondColumnTop['id'], '2', 9.3],
          [firstColumnSecond['id'], '4', 9.7]
        ]);
  });
  test('six manway cover points lie along its horizontal diameter', () {
    final g = VesselGeometry.create();
    final cover = g.applyLibrary('cover', g.shells.first['id']);
    final points = g.points.where((p) => p['owner_id'] == cover).toList();
    expect(points, hasLength(6));
    for (var i = 0; i < points.length; i++) {
      expect(g.position(points[i]).y, .5);
      expect(g.position(points[i]).x, closeTo((i + 1) / 7, .000001));
    }
    final fixed = points.first;
    fixed['placement']['v'] = .3;
    g.setPointTemplate(cover, 6, preservePointIds: {fixed['id']});
    expect(g.position(fixed).y, .3);
  });

  test('orientation renames heads and preserves IDs and physical positions',
      () {
    final g = VesselGeometry.create();
    final heads = g.parts.where((p) => p['kind'] == 'head').toList();
    final ids = heads.map((p) => p['id']).toList();
    expect(heads.map((p) => p['designation']).toList(),
        ['Верхнее днище', 'Нижнее днище']);
    g.data['orientation'] = 'horizontal';
    g.orientHeadNames();
    expect(heads.map((p) => p['designation']).toList(),
        ['Левое днище', 'Правое днище']);
    expect(heads.map((p) => p['id']).toList(), ids);
    g.data['orientation'] = 'vertical';
    g.orientHeadNames();
    expect(exportVesselSvg(g), contains('Верхнее днище'));
    expect(exportVesselSvg(g), isNot(contains('Левое днище')));
  });
  test(
      'fresh and empty-view documents accept generated detail views before reload',
      () {
    final fresh = VesselGeometry.create();
    final emptyViews = VesselGeometry.copy(fresh.data)..['views'] = [];
    for (final model in [fresh, VesselGeometry.load(emptyViews)]) {
      final views = model.data['views'] as List;
      views.add(<String, dynamic>{
        'id': 'detail',
        'kind': 'part_detail',
        'part_ids': [model.shells.first['id']],
        'revision': 1,
        'image_path': '/test/detail.png'
      });
      expect(VesselGeometry.load(model.data).data['views'].length, 2);
    }
  });
  test('plan rows preserve IDs and never fabricate results', () {
    final w = WeldInspection(weldNumber: 'К2')
      ..schemeZoneId = 'zone'
      ..weldId = 'weld'
      ..controlMethod = 'MPK'
      ..modelRevision = 3;
    expect(w.toJson()['result_status'], 'planned');
    final restored = WeldInspection.fromJson(w.toJson());
    expect(restored.schemeZoneId, 'zone');
    expect(restored.weldId, 'weld');
    restored.pvkDefect = 'Не обнаружены';
    expect(restored.toJson()['result_status'], 'recorded');
    expect(restored.controlMethod, 'MPK');
    expect(restored.uzkDefect, isNull);
    final h = HardnessTest(weldNumber: 'К2')
      ..sectionProfileId = 'profile'
      ..weldId = 'weld';
    expect(h.toJson()['result_status'], 'planned');
    expect(HardnessTest.fromJson(h.toJson()).sectionProfileId, 'profile');
  });
  test(
      'B exterior mirrors projection, cut does not rotate heads, labels do not move points',
      () {
    final g = VesselGeometry.create();
    final b = g.parts.firstWhere((p) => p['side'] == 'B');
    b['dimensions'] = {'diameter_mm': 2000};
    final e = g.addElement(b['id'], 'nozzle');
    e['placement'] = {
      'mode': 'physical',
      'radius_projection_mm': 500,
      'theta_deg': 90
    };
    final normal =
        VesselDrawingLayout(g, const Size(1190, 842), detail: b['id']);
    final mirrored = VesselDrawingLayout(g, const Size(1190, 842),
        detail: b['id'], exteriorB: true);
    expect(normal.marks[e['id']]!.dx,
        greaterThan(normal.parts[b['id']]!.center.dx));
    expect(mirrored.marks[e['id']]!.dx,
        lessThan(mirrored.parts[b['id']]!.center.dx));
    final before = VesselGeometry.copy(e['placement']);
    g.labels[e['id']] = {'dx': 70, 'dy': 30};
    (g.data['views'] as List).first['cut_angle_deg'] = 90;
    expect(e['placement'], before);
    expect(g.position(e).x, .75);
    final svg = exportVesselSvg(g, detail: b['id']);
    expect(svg, contains('<svg'));
    expect(svg, contains('рев. 0'));
    Directory('../artifacts/vessel-constructor-v2').createSync(recursive: true);
    File('../artifacts/vessel-constructor-v2/detail.svg')
        .writeAsStringSync(svg);
  });
  test('archive and restore template uses the same IDs', () {
    final g = VesselGeometry.create();
    final owner = g.shells.first['id'];
    g.setPointTemplate(owner, 12);
    final ids = g.points.map((p) => p['id']).toList();
    g.setPointTemplate(owner, 4);
    g.setPointTemplate(owner, 12);
    expect(g.points.length, 12);
    expect(g.points.map((p) => p['id']).toList(), ids);
    expect(g.points.any((p) => p['archived'] == true), false);
  });
  test('head template uses perpendicular diameters and shifts around fittings',
      () {
    final g = VesselGeometry.create();
    final head = g.parts.firstWhere((p) => p['side'] == 'A');
    head['dimensions'] = {'diameter_mm': 2000};
    g.setPointTemplate(head['id'], 12);
    var points = g.points.where((p) => p['archived'] != true).toList();
    expect(points.where((p) => p['placement']['v'] == .5).length, 6);
    expect(points.where((p) => p['placement']['u'] == .5).length, 6);
    expect(
        points.every(
            (p) => p['placement']['angle_convention'] == 'visio-head-2026'),
        isTrue);
    final manway = g.addElement(head['id'], 'manway');
    manway['dimensions'] = {'diameter_mm': 600};
    g.setPointTemplate(head['id'], 12);
    points = g.points.where((p) => p['archived'] != true).toList();
    for (final p in points) {
      final u = (p['placement']['u'] as num).toDouble();
      final v = (p['placement']['v'] as num).toDouble();
      expect(math.sqrt(math.pow(u - .5, 2) + math.pow(v - .5, 2)),
          greaterThanOrEqualTo(.175 - 1e-9));
    }
  });
  test('template preserves measured point positions and stable IDs', () {
    final g = VesselGeometry.create();
    final head = g.parts.first;
    g.setPointTemplate(head['id'], 12);
    final first = g.points.first;
    first['placement'] = {
      'mode': 'schematic',
      'u': .41,
      'v': .5,
      'angle_convention': 'visio-head-2026'
    };
    final before = VesselGeometry.copy(first['placement']);
    final ids = g.points.map((p) => p['id']).toList();
    g.setPointTemplate(head['id'], 6, preservePointIds: {first['id']});
    expect(first['placement'], before);
    expect(g.points.map((p) => p['id']).toList(), ids);
    expect(g.points.where((p) => p['archived'] != true).length, 6);
  });
  test('legacy physical head angles keep the same projection after loading',
      () {
    for (final side in ['A', 'B']) {
      final g = VesselGeometry.create();
      final head = g.parts.firstWhere((p) => p['side'] == side);
      head['dimensions'] = {'diameter_mm': 2000};
      final e = g.addElement(head['id'], 'nozzle');
      e['placement'] = {
        'mode': 'physical',
        'radius_projection_mm': 500,
        'theta_deg': side == 'A' ? 0 : 90
      };
      final before = g.position(e);
      final restored = VesselGeometry.load(g.data);
      final after = restored.position(restored.elements.first);
      expect(after.x, closeTo(before.x, 1e-9));
      expect(after.y, closeTo(before.y, 1e-9));
      expect(restored.elements.first['placement']['angle_convention'],
          'visio-head-2026');
      expect((restored.data['revision_history'] as List).length, 1);
    }
  });
  test('shared weld with coverage prevents destructive topology change', () {
    final g = VesselGeometry.create();
    (g.data['control_zones'] as List)
        .add({'id': VesselGeometry.id(), 'weld_id': g.welds.last['id']});
    expect(() => g.addShell(), throwsStateError);
    expect(g.shells.length, 1);
  });
  test('invalid physical geometry is not applied', () {
    final g = VesselGeometry.create();
    final e = g.addElement(g.shells.first['id'], 'nozzle');
    e['placement'] = {'mode': 'physical', 'z_local_mm': 350, 'theta_deg': 90};
    expect(g.validateForSave, throwsStateError);
    g.shells.first['dimensions'] = {'length_mm': 1000};
    expect(g.validateForSave, returnsNormally);
    g.shells.first['dimensions'] = {'length_mm': 200};
    expect(g.validateForSave, throwsStateError);
  });
  test('six unequal shells, seven unique shared rings and 72 body points', () {
    final g = VesselGeometry.create(orientation: 'horizontal');
    for (var i = 1; i < 6; i++) {
      g.addShell();
    }
    for (var i = 0; i < 6; i++) {
      g.shells[i]['dimensions'] = {
        'length_mm': i == 5 ? 1000 : 2000,
        'diameter_mm': 2000
      };
      g.setPointTemplate(g.shells[i]['id'], 12);
    }
    expect(g.welds.length, 7);
    expect(g.welds.map((w) => w['id']).toSet().length, 7);
    expect(g.points.length, 72);
    for (var i = 0; i < g.shells.length; i++) {
      final ordered =
          g.points.where((p) => p['owner_id'] == g.shells[i]['id']).toList()
            ..sort((a, b) {
              final pa = g.position(a), pb = g.position(b);
              final row = pa.y.compareTo(pb.y);
              return row == 0 ? pa.x.compareTo(pb.x) : row;
            });
      expect(ordered.map((p) => p['body_number']),
          List.generate(12, (j) => i * 12 + j + 1));
    }
    final e = g.addElement(g.shells[1]['id'], 'nozzle');
    e['placement'] = {
      'mode': 'physical',
      'z_local_mm': 350.0,
      'theta_deg': 90.0
    };
    expect(g.position(e).x, .175);
    expect(g.position(e).y, .25);
    (g.data['views'] as List).first['cut_angle_deg'] = 90;
    expect(g.position(e).y, 0);
    expect(e['placement']['theta_deg'], 90);
    final manway = g.addElement(g.shells.first['id'], 'manway');
    final cover = g.addCover(manway['id']);
    g.setPointTemplate(cover['id'], 6);
    g.addElement(cover['id'], 'nozzle');
    g.addElement(cover['id'], 'nozzle');
    expect(g.points.where((p) => p['body_number'] != null).length, 72);
    expect(g.addCover(manway['id'])['id'], cover['id']);
    (g.data['control_zones'] as List).add({
      'id': VesselGeometry.id(),
      'weld_id': g.welds[1]['id'],
      'designation': 'К2 МК',
      'planned_methods': ['МК'],
      'coverage': {'kind': 'sector', 'unit': 'deg', 'start': 350, 'end': 10}
    });
    expect(VesselGeometry.coverageDegrees(350, 10), 20);
    expect(g.validateForSave, returnsNormally);
  });
  test('shared backend fixture preserves IDs, coordinates and the control plan',
      () {
    final raw = jsonDecode(
            File('../fixtures/vessel-constructor-v2.json').readAsStringSync())
        as Map<String, dynamic>;
    final restored = VesselGeometry.load(raw);
    expect(restored.validateForSave, returnsNormally);
    expect(restored.shells.length, 6);
    expect(restored.welds.length, 7);
    expect(restored.points.length, 78);
    expect(restored.position(restored.elements.first).x, .175);
    expect(restored.position(restored.elements.first).y, 0);
    expect(VesselGeometry.load(restored.data).data, restored.data);
    expect(restored.points.map((p) => p['id']).toList(),
        (raw['control_points'] as List).map((p) => p['id']).toList());
  });
  test(
      'legacy data preserved without inventing dimensions or deduplicating names',
      () {
    final raw = {
      'shell_count': 2,
      'shell': {'length': 1.0, 'diameter': .5},
      'elements': [
        {
          'id': 'old',
          'part_id': 'shell_1',
          'kind': 'nozzle',
          'label': 'A',
          'x': .2,
          'y': .3
        }
      ],
      'nozzles': [
        {'label': 'A', 'position': .5}
      ],
      'private_extension': {'result': 11.8}
    };
    final g = VesselGeometry.load(raw);
    expect(g.elements.length, 2);
    expect(g.shells.first['dimensions'], isEmpty);
    expect(g.data['raw_v1'], raw);
    expect(raw.containsKey('schema_version'), false);
    final restored = VesselGeometry.load(g.data);
    expect(restored.data, g.data);
  });
  test('shrinking template archives points and retains IDs', () {
    final g = VesselGeometry.create();
    final id = g.shells.first['id'];
    g.setPointTemplate(id, 12);
    final ids = g.points.map((p) => p['id']).toList();
    g.setPointTemplate(id, 4);
    expect(g.points.length, 12);
    expect(g.points.where((p) => p['archived'] == true).length, 8);
    expect(g.points.map((p) => p['id']).toList(), ids);
  });
  for (final count in [8, 9]) {
    test('$count shells body numbering', () {
      final g = VesselGeometry.create();
      while (g.shells.length < count) {
        g.addShell();
      }
      for (final s in g.shells) {
        g.setPointTemplate(s['id'], 12);
      }
      expect(g.points.last['body_number'], count * 12);
    });
  }
  test('review reports overlaps without rejecting points on a nozzle', () {
    final g = VesselGeometry.create();
    final shell = g.shells.first;
    shell['dimensions'] = {'length_mm': 2000, 'diameter_mm': 1000};
    final nozzle = g.addElement(shell['id'], 'nozzle');
    nozzle['dimensions'] = {'diameter_mm': 100};
    nozzle['placement'] = {'mode': 'schematic', 'u': .3, 'v': .5};
    g.setPointTemplate(nozzle['id'], 4);
    g.setPointTemplate(shell['id'], 1);
    final shellPoint = g.points.firstWhere((p) => p['owner_id'] == shell['id']);
    shellPoint['placement'] = {'mode': 'schematic', 'u': .3, 'v': .5};
    final issues = g.review();
    expect(issues.any((i) => i.message.contains('точка пересекается')), isTrue);
    expect(
        issues.any((i) =>
            i.message.contains('Точки') && i.message.contains('пересекаются')),
        isFalse);
    expect(g.validateForSave, returnsNormally);
  });
  test('review blocks duplicate IDs, invalid coordinates and orphan references',
      () {
    final g = VesselGeometry.create();
    final shell = g.shells.first;
    shell['dimensions'] = {'length_mm': 2000, 'diameter_mm': 1000};
    final first = g.addElement(shell['id'], 'nozzle');
    final second = g.addElement(shell['id'], 'valve');
    second['id'] = first['id'];
    first['placement'] = {'mode': 'schematic', 'u': 1.2, 'v': .5};
    (g.data['control_zones'] as List).add({
      'id': 'orphan-zone',
      'weld_id': 'missing-weld',
      'designation': 'Зона'
    });
    final errors =
        g.review().where((i) => i.level == VesselIssueLevel.error).toList();
    expect(errors.any((i) => i.message.contains('идентификатор')), isTrue);
    expect(
        errors.any((i) => i.message.contains('координаты вне части')), isTrue);
    expect(errors.any((i) => i.message.contains('шов не найден')), isTrue);
    expect(g.validateForSave, throwsStateError);
  });
  test('review rejects oversized plans without pairwise overlap scanning', () {
    final g = VesselGeometry.create();
    final shell = g.shells.first;
    shell['dimensions'] = {'length_mm': 2000, 'diameter_mm': 1000};
    g.setPointTemplate(shell['id'], 1);
    final template = g.points.single;
    for (var i = 1; i <= 500; i++) {
      final point = VesselGeometry.copy(template);
      point['id'] = 'oversized-point-$i';
      point['local_number'] = i + 1;
      (g.data['control_points'] as List).add(point);
    }
    final issues = g.review();
    expect(
        issues.any((issue) =>
            issue.level == VesselIssueLevel.error &&
            issue.message.contains('больше 500')),
        isTrue);
    expect(
        issues.any((issue) => issue.message.contains('Большая схема')), isTrue);
    expect(
        issues.any((issue) => issue.message.contains('пересекаются')), isFalse);
    expect(g.validateForSave, throwsStateError);
  });
  test('review ignores archived overlaps and accepts finite schematic geometry',
      () {
    final g = VesselGeometry.create();
    final shell = g.shells.first;
    shell['dimensions'] = {'length_mm': 2000, 'diameter_mm': 1000};
    final a = g.addElement(shell['id'], 'nozzle');
    final b = g.addElement(shell['id'], 'nozzle');
    a['placement'] = {'mode': 'schematic', 'u': .3, 'v': .5};
    b['placement'] = {'mode': 'schematic', 'u': .3, 'v': .5};
    b['archived'] = true;
    expect(g.review().where((i) => i.message.contains('близко к элементу')),
        isEmpty);
    expect(g.validateForSave, returnsNormally);
  });
}
