import 'vessel_geometry.dart';
import 'vessel_editor_tools.dart';

class VesselAssemblies {
  static List<String> roots(VesselGeometry g, Iterable<String> selection) {
    final ids = selection.toSet();
    return ids.where((id) {
      final e = g.entity(id);
      return e != null && !ids.contains(e['owner_id'] ?? e['parent_id']);
    }).toList();
  }

  static void moveGroup(VesselGeometry g, Iterable<String> selection,
      String primary, Map<String, dynamic> placement) {
    final ids = roots(g, selection);
    if (!ids.contains(primary)) ids.add(primary);
    final primaryEntity = g.entity(primary)!;
    final seam = primaryEntity['kind'] == 'longitudinal';
    final before = g.position(primaryEntity);
    final beforeAngle = seam
        ? ((primaryEntity['geometry']['theta_deg'] as num) - g.cut) % 360 / 360
        : before.y;
    VesselEditorTools.move(g, primary, placement);
    final after = g.position(g.entity(primary)!);
    final afterAngle = seam
        ? ((primaryEntity['geometry']['theta_deg'] as num) - g.cut) % 360 / 360
        : after.y;
    for (final id in ids.where((id) => id != primary))
      VesselEditorTools.shift(
          g, id, seam ? 0 : after.x - before.x, afterAngle - beforeAngle);
  }

  static Map<String, dynamic> capture(
      VesselGeometry g, Iterable<String> selected, String name) {
    final rootsIds = roots(g, selected)
        .where((id) => g.elements.any((e) => e['id'] == id))
        .toSet();
    if (rootsIds.isEmpty)
      throw StateError('Выделите элементы, из которых состоит узел');
    final owned = {...rootsIds};
    var changed = true;
    while (changed) {
      changed = false;
      for (final e in [...g.parts, ...g.elements]) {
        if (owned.contains(e['parent_id']) && owned.add(e['id']))
          changed = true;
      }
    }
    final elements = g.elements
        .where((e) => owned.contains(e['id']))
        .map(VesselGeometry.copy)
        .toList();
    for (final e in elements.where((e) => rootsIds.contains(e['id']))) {
      final p = g.position(g.entity(e['id'])!);
      e['parent_id'] = r'$owner';
      e['placement'] = {'mode': 'schematic', 'u': p.x, 'v': p.y};
      e['group_id'] = r'$group';
    }
    final parts = g.parts
        .where((e) => owned.contains(e['id']))
        .map(VesselGeometry.copy)
        .toList();
    final welds = g.welds
        .where((w) =>
            owned.contains(w['geometry']?['element_id']) ||
            (w['connected_part_ids'] as List).every(owned.contains))
        .map(VesselGeometry.copy)
        .toList();
    for (final w in welds) {
      w['connected_part_ids'] = (w['connected_part_ids'] as List)
          .map((id) => owned.contains(id) ? id : r'$owner')
          .toList();
    }
    final weldIds = welds.map((w) => w['id']).toSet();
    final points = g.points
        .where((p) => owned.contains(p['owner_id']) && p['archived'] != true)
        .map(VesselGeometry.copy)
        .toList();
    final zones = g.zones
        .where((z) => weldIds.contains(z['weld_id']) && z['archived'] != true)
        .map(VesselGeometry.copy)
        .toList();
    for (final e in [...parts, ...elements, ...points, ...zones, ...welds]) {
      for (final key in [
        'results',
        'result',
        'measurements',
        'legacy_id',
        'legacy_nozzle',
        'reason'
      ]) {
        e.remove(key);
      }
      if (e['group_id'] != null) e['group_id'] = r'$group';
      e['locked'] = false;
      e['archived'] = false;
      if (points.contains(e) || zones.contains(e)) e['status'] = 'planned';
    }
    return {
      'schema_version': 1,
      'kind': 'vessel_node',
      'name': name,
      'parts': parts,
      'elements': elements,
      'welds': welds,
      'control_points': points,
      'control_zones': zones,
      'root_ids': rootsIds.toList()
    };
  }

  static List<String> insert(
      VesselGeometry g, Map<String, dynamic> template, String ownerId) {
    if (template['kind'] != 'vessel_node' ||
        !g.parts.any((p) => p['id'] == ownerId))
      throw StateError('Выберите деталь для установки узла');
    final ids = <String, String>{
      r'$owner': ownerId,
      r'$group': VesselGeometry.id()
    };
    const keys = [
      'parts',
      'elements',
      'welds',
      'control_points',
      'control_zones'
    ];
    for (final key in keys) {
      for (final e in template[key] as List? ?? []) {
        ids[e['id']] = VesselGeometry.id();
      }
    }
    dynamic remap(dynamic value) {
      if (value is Map)
        return <String, dynamic>{
          for (final e in value.entries) ids[e.key] ?? e.key: remap(e.value)
        };
      if (value is List) return value.map(remap).toList();
      return value is String ? ids[value] ?? value : value;
    }

    if (g.elements.length + (template['elements'] as List).length > 250 ||
        g.points.length + (template['control_points'] as List).length > 500)
      throw StateError('Превышен предел элементов или точек');
    final used = g.elements.map((e) => e['designation']).toSet();
    for (final key in keys) {
      for (final item in template[key] as List? ?? []) {
        final e = remap(item) as Map<String, dynamic>;
        if (key == 'elements') {
          final original = '${e['designation']}';
          var n = 2;
          while (used.contains(e['designation'])) {
            e['designation'] = '$original ($n)';
            n++;
          }
          used.add(e['designation']);
        }
        (g.data[key] as List).add(e);
      }
    }
    g.renumber();
    return (template['root_ids'] as List).map((id) => ids[id]!).toList();
  }

  static VesselGeometry restore(VesselGeometry current,
      Map<String, dynamic> snapshot, Set<String> measured, String reason,
      {Set<String> measuredZones = const {}}) {
    if (snapshot['model_id'] != current.data['model_id'])
      throw StateError('Версия относится к другой схеме');
    final restored = VesselGeometry.load(snapshot);
    for (final id in measuredZones) {
      if (restored.entity(id) == null)
        throw StateError('Версия не содержит зону с результатом контроля');
    }
    for (final id in measured) {
      final old = current.entity(id), next = restored.entity(id);
      if (next == null)
        throw StateError(
            'Версия не содержит точку с результатом. Сначала сохраните её в плане контроля');
      if (old != null &&
          (old['placement'].toString() != next['placement'].toString() ||
              old['owner_id'] != next['owner_id'])) {
        if (reason.trim().isEmpty)
          throw StateError(
              'Для восстановления расположения измеренных точек нужна причина');
        (restored.data.putIfAbsent('revision_history', () => []) as List).add({
          'entity_id': id,
          'reason': reason,
          'old_placement': VesselGeometry.copy(old['placement']),
          'revision': current.data['revision']
        });
      }
    }
    restored.data['revision'] = current.data['revision'];
    return restored;
  }
}
