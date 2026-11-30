import 'package:flutter_test/flutter_test.dart';
import '../../lib/models/vessel_geometry.dart';
import '../../lib/models/vessel_merge.dart';

void main() {
  test('independent edits merge; same entity field requires explicit choice',
      () {
    final base = VesselGeometry.create().data;
    final local = VesselGeometry.copy(base), remote = VesselGeometry.copy(base);
    local['parts'][0]['designation'] = 'Моя A';
    remote['parts'][1]['designation'] = 'Новая B';
    final merged = VesselMerge(base, local, remote);
    expect(merged.conflicts, isEmpty);
    expect(merged.merged['parts'][0]['designation'], 'Моя A');
    remote['parts'][0]['designation'] = 'Новая A';
    final conflict = VesselMerge(base, local, remote);
    expect(conflict.conflicts.length, 1);
    conflict.choose(conflict.conflicts.first, true);
    expect(conflict.conflicts, isEmpty);
    expect(
        (conflict.merged['parts'] as List)
            .where((part) => part['designation'] == 'Моя A'),
        hasLength(1));
  });

  test('different fields of one entity merge without a conflict', () {
    final base = VesselGeometry.create().data;
    final local = VesselGeometry.copy(base), remote = VesselGeometry.copy(base);
    local['parts'][0]['designation'] = 'Моя A';
    remote['parts'][0]['dimensions']['diameter_mm'] = 1200;
    final merged = VesselMerge(base, local, remote);
    expect(merged.conflicts, isEmpty);
    expect(merged.merged['parts'][0]['designation'], 'Моя A');
    expect(merged.merged['parts'][0]['dimensions']['diameter_mm'], 1200);
  });

  test('nested field choice preserves independent changes', () {
    final base = VesselGeometry.create().data;
    final local = VesselGeometry.copy(base), remote = VesselGeometry.copy(base);
    local['parts'][0]['dimensions']['diameter_mm'] = 1100;
    remote['parts'][0]['dimensions']['diameter_mm'] = 1200;
    remote['parts'][0]['dimensions']['thickness_mm'] = 12;
    final merged = VesselMerge(base, local, remote);
    expect(merged.conflicts, hasLength(1));
    final conflict = merged.conflicts.single;
    expect(conflict.path, ['dimensions', 'diameter_mm']);
    merged.choose(conflict, true);
    expect(merged.merged['parts'][0]['dimensions']['diameter_mm'], 1100);
    expect(merged.merged['parts'][0]['dimensions']['thickness_mm'], 12);
  });

  test('top-level map fields merge independently', () {
    final base = VesselGeometry.create().data;
    final local = VesselGeometry.copy(base), remote = VesselGeometry.copy(base);
    local['coordinate_frame']['zero_description'] = 'Локальный ноль';
    remote['coordinate_frame']['confirmed'] = true;
    final merged = VesselMerge(base, local, remote);
    expect(merged.conflicts, isEmpty);
    expect(merged.merged['coordinate_frame']['zero_description'],
        'Локальный ноль');
    expect(merged.merged['coordinate_frame']['confirmed'], isTrue);
  });

  test('field deletion conflict can be resolved without replacing the entity',
      () {
    final base = VesselGeometry.create().data;
    final local = VesselGeometry.copy(base), remote = VesselGeometry.copy(base);
    local['parts'][0].remove('designation');
    remote['parts'][0]['designation'] = 'Серверная A';
    remote['parts'][0]['dimensions']['diameter_mm'] = 1300;
    final merged = VesselMerge(base, local, remote);
    expect(merged.conflicts, hasLength(1));
    final conflict = merged.conflicts.single;
    expect(conflict.path, ['designation']);
    expect(conflict.localPresent, isFalse);
    merged.choose(conflict, true);
    expect(merged.merged['parts'][0].containsKey('designation'), isFalse);
    expect(merged.merged['parts'][0]['dimensions']['diameter_mm'], 1300);
  });
}
