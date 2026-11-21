import 'package:flutter_test/flutter_test.dart';
import 'package:es_td_ngo_mobile/models/vessel_geometry.dart';
import 'package:es_td_ngo_mobile/models/vessel_assemblies.dart';
import 'package:es_td_ngo_mobile/services/vessel_svg_export.dart';

void main() {
  test(
      'group movement keeps child point placement and distinct physical positions',
      () {
    final g = VesselGeometry.create();
    g.shells.first['dimensions'] = {'length_mm': 2000, 'diameter_mm': 1000};
    final a = g.addElement(g.shells.first['id'], 'valve'),
        b = g.addElement(g.shells.first['id'], 'elbow');
    a['placement'] = {
      'mode': 'physical',
      'z_local_mm': 600.0,
      'theta_deg': 90.0
    };
    b['placement'] = {
      'mode': 'physical',
      'z_local_mm': 800.0,
      'theta_deg': 90.0
    };
    g.setPointTemplate(a['id'], 2);
    final original = VesselGeometry.copy(g.points.first['placement']);
    VesselAssemblies.moveGroup(g, {a['id'], b['id'], g.points.first['id']},
        a['id'], {'mode': 'physical', 'z_local_mm': 800.0, 'theta_deg': 90.0});
    expect(b['placement']['z_local_mm'], closeTo(1000, 1e-8));
    expect(g.points.first['placement'], original);
  });
  test('node insertion remaps owners, groups and measured values', () {
    final g = VesselGeometry.create(),
        e = g.addElement(g.shells.first['id'], 'nozzle');
    g.setPointTemplate(e['id'], 2);
    e['result'] = 8.7;
    e['group_id'] = 'old-group';
    g.points.first['result'] = 8.7;
    final node = VesselAssemblies.capture(g, {e['id']}, 'Мой узел'),
        ids = VesselAssemblies.insert(g, node, g.shells.first['id']);
    expect(ids.single, isNot(e['id']));
    expect(g.entity(ids.single)!['result'], isNull);
    final points = g.points.where((p) => p['owner_id'] == ids.single);
    expect(points.length, 2);
    expect(points.every((p) => p['result'] == null && p['status'] == 'planned'),
        true);
    expect(g.entity(ids.single)!['group_id'], isNot('old-group'));
  });
  test(
      'history restoration rejects missing measured IDs and keeps monotonic revision',
      () {
    final g = VesselGeometry.create();
    g.setPointTemplate(g.shells.first['id'], 2);
    final old = VesselGeometry.copy(g.data), id = g.points.first['id'];
    g.data['revision'] = 18;
    (old['control_points'] as List).removeWhere((p) => p['id'] == id);
    expect(() => VesselAssemblies.restore(g, old, {id}, 'Причина'),
        throwsStateError);
    expect(VesselAssemblies.restore(g, g.data, {id}, '').data['revision'], 18);
    expect(
        () => VesselAssemblies.restore(g, g.data, {}, '',
            measuredZones: {'missing'}),
        throwsStateError);
  });
  test('editable dimensions survive reload and SVG export', () {
    final g = VesselGeometry.create();
    g.shells.first['dimensions'] = {'length_mm': 2000, 'diameter_mm': 1000};
    g.data['dimension_annotations'] = [
      {
        'id': VesselGeometry.id(),
        'kind': 'dimension',
        'owner_id': g.shells.first['id'],
        'a': {'u': 0.0, 'v': 0.5},
        'b': {'u': 1.0, 'v': 0.5},
        'offset': 20,
        'label': 'Контрольный размер'
      }
    ];
    final restored = VesselGeometry.load(g.data);
    expect(restored.dimensions.length, 1);
    expect(exportVesselSvg(restored), contains('Контрольный размер'));
  });
}
