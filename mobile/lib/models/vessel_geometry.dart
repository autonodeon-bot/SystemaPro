import 'dart:convert';
import 'dart:math' as math;
import 'package:uuid/uuid.dart';

typedef VesselEntity = Map<String, dynamic>;

enum VesselIssueLevel { error, warning }

class VesselValidationIssue {
  final VesselIssueLevel level;
  final String message;
  final String? entityId;
  const VesselValidationIssue(this.level, this.message, [this.entityId]);
}

/// Lossless document: unknown fields survive edits and legacy input is retained.
class VesselGeometry {
  final VesselEntity data;
  Map<String, VesselEntity>? _index;
  int _indexedCount = -1;
  VesselGeometry(this.data) {
    orientHeadNames();
    migrateHeadAngles();
  }
  void migrateHeadAngles() {
    final owners = {
      for (final p in (data['parts'] as List? ?? []))
        p['id'] as String: p as VesselEntity
    };
    for (final key in ['elements', 'control_points']) {
      for (final e in (data[key] as List? ?? []).cast<VesselEntity>()) {
        final owner = owners[e['parent_id'] ?? e['owner_id']];
        final p = e['placement'] as Map?;
        if (owner == null ||
            !['head', 'cover'].contains(owner['kind']) ||
            p == null ||
            p['angle_convention'] == 'visio-head-2026') {
          continue;
        }
        final old = VesselGeometry.copy(p);
        if (p['mode'] == 'physical') {
          final theta = (p['theta_deg'] as num).toDouble();
          p['theta_deg'] =
              (owner['side'] == 'A' ? theta + 90 : 90 - theta) % 360;
          if ((p['theta_deg'] as double) < 0) {
            p['theta_deg'] += 360;
          }
        }
        p['angle_convention'] = 'visio-head-2026';
        if (p['mode'] == 'physical') {
          (data.putIfAbsent('revision_history', () => []) as List).add({
            'entity_id': e['id'],
            'reason': 'Перевод на единый отсчёт Visio без изменения положения',
            'revision': data['revision'] ?? 0,
            'old_placement': old
          });
        }
      }
    }
  }

  void orientHeadNames() {
    const defaults = {
      'левое днище',
      'правое днище',
      'верхнее днище',
      'нижнее днище',
      'днище a',
      'днище b',
      'днище а',
      'днище в'
    };
    for (final p in (data['parts'] as List? ?? [])) {
      if (p['kind'] == 'head' &&
          defaults.contains('${p['designation']}'.trim().toLowerCase())) {
        p['designation'] = data['orientation'] == 'vertical'
            ? (p['side'] == 'A' ? 'Верхнее днище' : 'Нижнее днище')
            : (p['side'] == 'A' ? 'Левое днище' : 'Правое днище');
      }
    }
  }

  static String id() => const Uuid().v4();
  static VesselEntity copy(Map value) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);

  void replace(VesselEntity next) {
    data
      ..clear()
      ..addAll(next);
    _index = null;
    _indexedCount = -1;
  }

  /// A reusable example is a new document, never a shared inspection identity.
  factory VesselGeometry.fromExample(Map<String, dynamic> raw) {
    final ids = <String, String>{};
    void collect(dynamic v) {
      if (v is Map) {
        if (v['id'] is String) ids[v['id']] = id();
        v.values.forEach(collect);
      } else if (v is List) {
        v.forEach(collect);
      }
    }

    collect(raw);
    dynamic remap(dynamic v) {
      if (v is Map)
        return <String, dynamic>{
          for (final e in v.entries) ids[e.key] ?? e.key: remap(e.value)
        };
      if (v is List) return v.map(remap).toList();
      return v is String ? ids[v] ?? v : v;
    }

    final next = remap(raw) as Map<String, dynamic>;
    next['model_id'] = id();
    next['revision'] = 0;
    return VesselGeometry.load(next);
  }
  List<VesselEntity> list(String key) =>
      (data[key] as List).map((e) => e as VesselEntity).toList();
  List<VesselEntity> get parts => list('parts');
  List<VesselEntity> get shells =>
      parts.where((p) => p['kind'] == 'shell').toList();
  List<VesselEntity> get elements => list('elements');
  List<VesselEntity> get welds => list('welds');
  List<VesselEntity> get points => list('control_points');
  List<VesselEntity> get zones => list('control_zones');
  List<VesselEntity> get dimensions =>
      (data['dimension_annotations'] as List? ?? []).cast<VesselEntity>();
  VesselEntity? entity(String? id) {
    final count = (data['parts'] as List).length +
        (data['elements'] as List).length +
        (data['welds'] as List).length +
        (data['control_points'] as List).length +
        (data['control_zones'] as List).length;
    final totalCount = count + dimensions.length;
    if (_index == null || _indexedCount != totalCount) {
      _index = {
        for (final e in [
          ...parts,
          ...elements,
          ...welds,
          ...points,
          ...zones,
          ...dimensions
        ])
          e['id'] as String: e
      };
      _indexedCount = totalCount;
    }
    return _index![id];
  }

  static VesselGeometry create({String orientation = 'vertical'}) {
    final g = VesselGeometry({
      'schema_version': 2,
      'model_id': id(),
      'revision': 0,
      'units': 'mm',
      'equipment_kind': 'vessel',
      'orientation': orientation,
      'print_settings': {'paper': 'auto'},
      'coordinate_frame': {
        'axis': 'A_to_B',
        'view_from': 'A',
        'clockwise': true,
        'zero_description': '',
        'confirmed': false
      },
      'parts': <VesselEntity>[],
      'elements': <VesselEntity>[],
      'welds': <VesselEntity>[],
      'control_points': <VesselEntity>[],
      'control_zones': <VesselEntity>[],
      'control_templates': <VesselEntity>[],
      'views': <VesselEntity>[
        {
          'id': id(),
          'kind': 'development',
          'cut_angle_deg': 0,
          'label_overrides': <String, dynamic>{}
        }
      ],
      'source_documents': <VesselEntity>[],
    });
    for (final side in ['A', 'B']) {
      (g.data['parts'] as List).add({
        'id': id(),
        'kind': 'head',
        'designation': 'Днище $side',
        'side': side,
        'head_type': 'elliptical',
        'dimensions': <String, dynamic>{},
        'confidence': 'unknown'
      });
    }
    g.addShell();
    g.orientHeadNames();
    return g;
  }

  factory VesselGeometry.load(Map<String, dynamic>? raw,
      {String orientation = 'vertical'}) {
    if (raw == null) return create(orientation: orientation);
    if (raw['schema_version'] == 2) {
      final d = copy(raw);
      for (final key in [
        'parts',
        'elements',
        'welds',
        'control_points',
        'control_zones',
        'control_templates',
        'views',
        'source_documents'
      ]) {
        d.putIfAbsent(key, () => <VesselEntity>[]);
      }
      if ((d['views'] as List).isEmpty) {
        d['views'] = <VesselEntity>[
          {
            'id': id(),
            'kind': 'development',
            'cut_angle_deg': 0,
            'label_overrides': <String, dynamic>{}
          }
        ];
      }
      return VesselGeometry(d);
    }
    final g =
        create(orientation: raw['orientation']?.toString() ?? orientation);
    g.data['raw_v1'] = copy(raw);
    g.data['migration_notes'] = [
      'Размеры v1 не считаются подтверждёнными. Координаты условные.',
      'Старые швы и результаты сохранены в raw_v1; требуется сверка привязок.'
    ];
    final count =
        ((raw['shell_count'] ?? (raw['shell'] as Map?)?['count'] ?? 1) as num)
            .toInt()
            .clamp(1, 20);
    while (g.shells.length < count) {
      g.addShell();
    }
    final mapping = <String, String>{
      'head_top': g.parts.firstWhere((p) => p['side'] == 'A')['id'],
      'head_bottom': g.parts.firstWhere((p) => p['side'] == 'B')['id'],
    };
    for (var i = 0; i < g.shells.length; i++) {
      mapping['shell_${i + 1}'] = g.shells[i]['id'];
    }
    g.data['legacy_id_map'] = mapping;
    for (final old in (raw['elements'] as List? ?? [])) {
      final p = mapping[old['part_id']];
      if (p == null) continue;
      final e = g.addElement(p, old['kind'] ?? 'nozzle');
      e['legacy_id'] = old['id'];
      e['designation'] = old['label'] ?? e['designation'];
      e['nominal_dn_mm'] = old['dn'];
      final head = g.entity(p)?['kind'] != 'shell';
      final x = (old['x'] as num? ?? .5).toDouble();
      final y = (old['y'] as num? ?? .5).toDouble();
      e['placement'] = {
        'mode': 'schematic',
        'u': head || g.data['orientation'] == 'horizontal' ? x : y,
        'v': head || g.data['orientation'] == 'horizontal' ? y : x
      };
      if ((old['control_points'] as num? ?? 0) > 0) {
        g.setPointTemplate(e['id'], (old['control_points'] as num).toInt());
      }
    }
    // Do not deduplicate by labels: equal labels can refer to distinct fittings.
    for (final n in (raw['nozzles'] as List? ?? [])) {
      final place = n['place']?.toString() ?? 'shell';
      final axial = (n['axial'] as num? ?? n['position'] as num? ?? .5)
          .toDouble()
          .clamp(0.0, 1.0);
      final si = (axial * count).floor().clamp(0, count - 1);
      final owner = place.contains('top') || place.contains('left')
          ? mapping['head_top']!
          : place.contains('bottom') || place.contains('right')
              ? mapping['head_bottom']!
              : g.shells[si]['id'] as String;
      final e = g.addElement(owner, 'nozzle');
      e['designation'] = n['label'] ?? n['id'] ?? e['designation'];
      e['legacy_nozzle'] = copy(n as Map);
      e['nominal_dn_mm'] = n['dn'];
      e['placement'] = {
        'mode': 'schematic',
        'u': (axial * count - si).clamp(0.0, 1.0),
        'v': (n['circ'] as num? ?? .5).toDouble().clamp(0.0, 1.0)
      };
    }
    g.migrateHeadAngles();
    return g;
  }
  VesselEntity addShell() {
    if (shells.length >= 20) throw StateError('Не более 20 обечаек');
    final endRings = welds
        .where((w) =>
            w['kind'] == 'circumferential' &&
            (w['connected_part_ids'] as List)
                .contains(parts.firstWhere((p) => p['side'] == 'B')['id']))
        .toList();
    if (endRings.any((w) => zones.any((z) => z['weld_id'] == w['id']))) {
      throw StateError(
          'У последнего шва есть зоны контроля. Уточните состав до назначения контроля или отмените его назначение.');
    }
    final p = <String, dynamic>{
      'id': id(),
      'kind': 'shell',
      'order': shells.length,
      'designation': 'Обечайка ${shells.length + 1}',
      'dimensions': <String, dynamic>{},
      'confidence': 'unknown'
    };
    (data['parts'] as List).add(p);
    rebuildRings();
    return p;
  }

  void removeEmptyShell(String partId) {
    if (shells.length <= 1) throw StateError('Нужна хотя бы одна обечайка');
    if (elements.any((e) => e['parent_id'] == partId) ||
        points.any((p) => p['owner_id'] == partId)) {
      throw StateError(
          'В части есть элементы или точки. Удаление заблокировано для сохранности данных.');
    }
    final attached = welds
        .where((w) => (w['connected_part_ids'] as List).contains(partId))
        .toList();
    if (attached.any((w) => zones.any((z) => z['weld_id'] == w['id']))) {
      throw StateError('У шва есть зоны контроля');
    }
    (data['parts'] as List).removeWhere((p) => p['id'] == partId);
    (data['welds'] as List)
        .removeWhere((w) => (w['connected_part_ids'] as List).contains(partId));
    rebuildRings();
    renumber();
  }

  void moveShell(String partId, int delta) {
    if (zones.isNotEmpty) {
      throw StateError(
          'Сначала согласуйте изменение состава: уже заданы зоны контроля швов.');
    }
    final ordered = shells;
    final index = ordered.indexWhere((s) => s['id'] == partId);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= ordered.length) return;
    final p = ordered.removeAt(index);
    ordered.insert(target, p);
    for (var i = 0; i < ordered.length; i++) {
      ordered[i]['order'] = i;
    }
    data['parts'] = [...parts.where((p) => p['kind'] != 'shell'), ...ordered];
    rebuildRings();
    renumber();
  }

  void rebuildRings() {
    _index = null;
    final chain = [
      parts.firstWhere((p) => p['side'] == 'A'),
      ...shells,
      parts.firstWhere((p) => p['side'] == 'B')
    ];
    final old = welds.where((w) => w['kind'] == 'circumferential').toList();
    final rings = <VesselEntity>[];
    for (var i = 0; i < chain.length - 1; i++) {
      final ids = [chain[i]['id'], chain[i + 1]['id']];
      final existing = old
          .where((w) => jsonEncode(w['connected_part_ids']) == jsonEncode(ids));
      rings.add(existing.isNotEmpty
          ? existing.first
          : {
              'id': id(),
              'kind': 'circumferential',
              'designation': 'К${i + 1}',
              'connected_part_ids': ids,
              'geometry': {'boundary_index': i}
            });
      rings.last['geometry'] = {'boundary_index': i};
      rings.last['designation'] = 'К${i + 1}';
    }
    data['welds'] = [
      ...rings,
      ...welds.where((w) => w['kind'] != 'circumferential')
    ];
  }

  VesselEntity addElement(String parentId, String kind) {
    if (elements.length >= 250) throw StateError('Не более 250 элементов');
    final e = <String, dynamic>{
      'id': id(),
      'parent_id': parentId,
      'kind': kind,
      'designation': '${kind == 'manway' ? 'Л' : 'Э'}${elements.length + 1}',
      'placement': {
        'mode': 'schematic',
        'u': .5,
        'v': .5,
        if (['head', 'cover'].contains(entity(parentId)?['kind']))
          'angle_convention': 'visio-head-2026'
      },
      'attachment_to_vessel': 'unknown',
      'end_connection': 'unknown'
    };
    (data['elements'] as List).add(e);
    return e;
  }

  static int? recommendedNozzlePoints(num? dn) => dn == null || dn <= 0
      ? null
      : dn < 150
          ? 2
          : 4;

  String applyLibrary(String preset, String ownerId) {
    final owner = entity(ownerId)!;
    if (preset.startsWith('nozzle_') || preset == 'support') {
      final e = addElement(ownerId, preset == 'support' ? 'support' : 'nozzle');
      e['library_preset'] = preset;
      if (preset != 'support' && preset != 'nozzle_none') {
        final small = preset.contains('small');
        e['nominal_dn_mm'] = small ? 100 : 150;
        setPointTemplate(e['id'], small ? 2 : 4);
        final w = {
          'id': id(),
          'kind': 'attachment',
          'designation': 'Шов ${e['designation']}',
          'connected_part_ids': [ownerId],
          'geometry': {'element_id': e['id']}
        };
        (data['welds'] as List).add(w);
        (data['control_zones'] as List).add({
          'id': id(),
          'kind': 'weld_zone',
          'designation': '${zones.length + 1} уч.',
          'weld_id': w['id'],
          'planned_methods': [if (preset.endsWith('combined')) 'УЗК', 'ПВК'],
          'coverage': {'kind': 'whole'}
        });
      }
      return e['id'];
    }
    if (preset == 'cover') {
      final man =
          owner['kind'] == 'manway' ? owner : addElement(ownerId, 'manway');
      final existingCover = parts
          .where((p) => p['kind'] == 'cover' && p['parent_id'] == man['id'])
          .firstOrNull;
      if (existingCover != null) return existingCover['id'];
      final cover = addCover(man['id']);
      if (!elements.any((e) => e['parent_id'] == cover['id'])) {
        for (var i = 0; i < 2; i++) {
          final n = applyLibrary(
              i == 0 ? 'nozzle_large' : 'nozzle_large_combined', cover['id']);
          entity(n)!['placement'] = {
            'mode': 'schematic',
            'u': .5,
            'v': i == 0 ? .3 : .7,
            'angle_convention': 'visio-head-2026'
          };
        }
      }
      setPointTemplate(cover['id'], 6);
      return cover['id'];
    }
    if (preset == 'point') {
      final n = points.where((p) => p['owner_id'] == ownerId).length + 1;
      final point = {
        'id': id(),
        'owner_id': ownerId,
        'local_number': n,
        'method': 'УЗТ',
        'status': 'planned',
        'placement': {
          'mode': 'schematic',
          'u': .5,
          'v': .5,
          if (['head', 'cover'].contains(owner['kind']))
            'angle_convention': 'visio-head-2026'
        }
      };
      (data['control_points'] as List).add(point);
      renumber();
      return point['id'] as String;
    }
    if (preset == 'longitudinal') {
      if (owner['kind'] == 'shell') {
        addLongWeld(ownerId, 0);
        return welds.last['id'];
      }
      final w = {
        'id': id(),
        'kind': 'head_joint',
        'designation':
            'П${welds.where((w) => w['kind'] != 'circumferential').length + 1}',
        'connected_part_ids': [ownerId],
        'geometry': {'offset_mm': 0}
      };
      (data['welds'] as List).add(w);
      return w['id'] as String;
    }
    final candidates =
        welds.where((w) => (w['connected_part_ids'] as List).contains(ownerId));
    final w = welds.contains(owner)
        ? owner
        : candidates
            .where((w) => preset.contains('ring')
                ? w['kind'] == 'circumferential'
                : w['kind'] != 'circumferential')
            .firstOrNull;
    if (w == null) throw StateError('Сначала выберите соответствующий шов');
    if (preset == 'ring') return w['id'];
    if (preset == 'profile') {
      final section = {
        'id': id(),
        'kind': 'weld_profile',
        'owner_id': w['id'],
        'designation': 'А–А',
        'method': 'ТВ',
        'positions': ['Основной металл', 'ЗТВ', 'Шов', 'ЗТВ', 'Основной металл']
      };
      (data.putIfAbsent('sections', () => []) as List).add(section);
      return w['id'];
    }
    final z = {
      'id': id(),
      'kind': 'weld_zone',
      'designation': '${zones.length + 1} уч.',
      'weld_id': w['id'],
      'planned_methods': ['УЗК', 'ПВК'],
      'coverage': w['kind'] == 'circumferential'
          ? {'kind': 'sector', 'start': 270, 'end': 300}
          : {'kind': 'interval', 'start': .2, 'end': .4}
    };
    (data['control_zones'] as List).add(z);
    return z['id'] as String;
  }

  VesselEntity addCover(String manwayId) {
    final existing = parts.where((p) => p['parent_id'] == manwayId);
    if (existing.isNotEmpty) return existing.first;
    final p = <String, dynamic>{
      'id': id(),
      'kind': 'cover',
      'parent_id': manwayId,
      'designation': 'Крышка ${entity(manwayId)?['designation']}',
      'dimensions': <String, dynamic>{}
    };
    (data['parts'] as List).add(p);
    return p;
  }

  void addLongWeld(String partId, double angle) {
    (data['welds'] as List).add({
      'id': id(),
      'kind': 'longitudinal',
      'designation':
          'П${welds.where((w) => w['kind'] == 'longitudinal').length + 1}',
      'connected_part_ids': [partId],
      'geometry': {'theta_deg': angle % 360}
    });
  }

  void setPointTemplate(String ownerId, int count,
      {Set<String> preservePointIds = const {}}) {
    if (count < 0 || count > 100) throw StateError('Количество точек: 0..100');
    final existing = points.where((p) => p['owner_id'] == ownerId).toList();
    if (points.length + math.max(0, count - existing.length) > 500) {
      throw StateError('Не более 500 точек');
    }
    final owner = entity(ownerId)!;
    final shell = owner['kind'] == 'shell';
    final nozzle = ['nozzle', 'manway'].contains(owner['kind']);
    final disk = ['head', 'cover'].contains(owner['kind']);
    const cardinal = [
      [.18, .5],
      [.82, .5],
      [.5, .18],
      [.5, .82]
    ];
    List<Map<String, double>> axis(int n, bool verticalAxis) {
      final sideCount = (n / 2).ceil();
      return List.generate(n, (i) {
        final offset = n <= 2
            ? .36
            : .44 * ((i ~/ 2) + 1) / (sideCount + 1) * (i.isEven ? 1 : -1);
        return verticalAxis
            ? {'u': .5, 'v': .5 + offset}
            : {'u': .5 + offset, 'v': .5};
      });
    }

    var slots = shell
        ? List.generate(
            count,
            (i) => {
                  'u': (i ~/ 4 + 1) / ((count / 4).ceil() + 1),
                  'v': (i % 4 + .5) / 4
                })
        : nozzle && count <= 4
            ? cardinal.take(count).map((p) => {'u': p[0], 'v': p[1]}).toList()
            : [...axis((count / 2).ceil(), false), ...axis(count ~/ 2, true)];
    if (owner['kind'] == 'cover' && count == 6) {
      slots =
          List.generate(count, (i) => {'u': (i + 1) / (count + 1), 'v': .5});
    }
    if (disk) {
      final ownerDiameter =
          (owner['dimensions']?['diameter_mm'] as num?)?.toDouble() ?? 1000;
      final fittings = elements
          .where((e) =>
              e['parent_id'] == ownerId &&
              ['nozzle', 'manway'].contains(e['kind']) &&
              e['archived'] != true)
          .toList();
      final obstacles = fittings.map((e) {
        final diameter = (e['opening_diameter_mm'] as num? ??
                e['nominal_dn_mm'] as num? ??
                num.tryParse('${e['dn']}') ??
                e['dimensions']?['diameter_mm'] as num? ??
                100)
            .toDouble();
        final at = position(e);
        return {
          'point': math.Point(at.x, at.y),
          'clearance': (diameter / ownerDiameter / 2).clamp(.035, .25) + .025
        };
      }).toList();
      final placed = <math.Point<double>>[];
      slots = slots.map((slot) {
        var next = math.Point(slot['u']!, slot['v']!);
        for (final obstacle in obstacles) {
          final center = obstacle['point'] as math.Point<double>;
          final clearance = obstacle['clearance'] as double;
          if (next.distanceTo(center) >= clearance) continue;
          final direction = next.x < center.x ? -1.0 : 1.0;
          final candidates = [direction, -direction]
              .map((sign) => math.Point(center.x + sign * clearance, next.y))
              .where((p) =>
                  p.x >= .04 &&
                  p.x <= .96 &&
                  p.distanceTo(const math.Point(.5, .5)) <= .48 &&
                  !placed.any((q) => p.distanceTo(q) < .025))
              .toList();
          candidates.sort((a, b) =>
              (a.x - slot['u']!).abs().compareTo((b.x - slot['u']!).abs()));
          if (candidates.isNotEmpty) next = candidates.first;
        }
        placed.add(next);
        return {'u': next.x, 'v': next.y};
      }).toList();
    }
    Map<String, dynamic> placement(Map<String, double> slot) => {
          'mode': 'schematic',
          'u': slot['u'],
          'v': slot['v'],
          if (disk) 'angle_convention': 'visio-head-2026'
        };
    for (var i = 0; i < existing.length; i++) {
      existing[i]['archived'] = i >= count;
      existing[i]['local_number'] = i + 1;
      if (i < count &&
          owner['kind'] != 'cover' &&
          owner['kind'] != 'manway' &&
          !preservePointIds.contains(existing[i]['id'])) {
        existing[i]['placement'] = placement(slots[i]);
      }
    }
    for (var i = existing.length; i < count; i++) {
      (data['control_points'] as List).add(<String, dynamic>{
        'id': id(),
        'owner_id': ownerId,
        'local_number': i + 1,
        'method': 'УЗТ',
        'status': 'planned',
        'template_id': shell ? 'shell_manual_12' : 'manual',
        'placement': placement(slots[i])
      });
    }
    renumber();
  }

  /// Follow the displayed rows of each shell, independently of storage order.
  bool renumber() {
    var changed = false, n = 1;
    final horizontal = data['orientation'] == 'horizontal';
    for (final s in shells) {
      final ordered = [
        for (final p in points
            .where((p) => p['owner_id'] == s['id'] && p['archived'] != true))
          (point: p, at: position(p))
      ];
      double x(math.Point<double> at) => horizontal ? at.x : at.y;
      double y(math.Point<double> at) => horizontal ? at.y : at.x;
      ordered.sort((a, b) => y(a.at).compareTo(y(b.at)));
      for (var start = 0; start < ordered.length;) {
        var end = start + 1;
        // Slight offsets on hand-placed points still belong to the same row.
        while (end < ordered.length &&
            y(ordered[end].at) - y(ordered[start].at) <= .025) {
          end++;
        }
        final row = ordered.sublist(start, end)
          ..sort((a, b) {
            final left = x(a.at).compareTo(x(b.at));
            if (left != 0) return left;
            final top = y(a.at).compareTo(y(b.at));
            return top != 0
                ? top
                : (a.point['id'] as String).compareTo(b.point['id']);
          });
        for (var i = 0; i < row.length; i++) {
          final p = row[i].point, local = start + i + 1;
          if (p['body_number'] != n || p['local_number'] != local)
            changed = true;
          p['body_number'] = n++;
          p['local_number'] = local;
        }
        start = end;
      }
    }
    return changed;
  }

  static double coverageDegrees(double start, double end) =>
      (end - start) % 360;
  double get cut =>
      ((data['views'] as List).first['cut_angle_deg'] as num? ?? 0).toDouble();
  VesselEntity get labels => (data['views'] as List).first.putIfAbsent(
      'label_overrides', () => <String, dynamic>{}) as VesselEntity;

  /// Canonical shell u is axial, v is circumference; disk u/v is viewed from A.
  math.Point<double> position(VesselEntity e) {
    if (e['kind'] == 'head_joint') {
      final owner = entity((e['connected_part_ids'] as List).first);
      final diameter = owner?['dimensions']?['diameter_mm'] as num?;
      return math.Point(
          .5,
          diameter == null || diameter <= 0
              ? .5
              : .5 + (e['geometry']['offset_mm'] as num) / diameter);
    }
    final p = e['placement'] as Map? ?? {};
    final owner = entity(e['parent_id'] ?? e['owner_id']);
    final theta = (p['theta_deg'] as num? ?? 0).toDouble();
    final a = (theta - (owner?['kind'] == 'shell' ? cut : 0)) % 360;
    if (p['mode'] != 'physical') {
      return math.Point(
          (p['u'] as num? ?? .5).toDouble(), (p['v'] as num? ?? .5).toDouble());
    }
    if (owner?['kind'] == 'shell') {
      final length = (owner?['dimensions']?['length_mm'] as num?)?.toDouble();
      return math.Point(
          length == null || length <= 0
              ? .5
              : (p['z_local_mm'] as num? ?? 0).toDouble() / length,
          a / 360);
    }
    final diameter = (owner?['dimensions']?['diameter_mm'] as num?)?.toDouble();
    final r = diameter == null || diameter <= 0
        ? 0
        : (p['radius_projection_mm'] as num? ?? 0).toDouble() / diameter;
    if (p['angle_convention'] == 'visio-head-2026') {
      final sign = owner?['side'] == 'A' ? -1 : 1;
      return math.Point(.5 + sign * r * math.cos(a * math.pi / 180),
          .5 - r * math.sin(a * math.pi / 180));
    }
    return math.Point(.5 + r * math.sin(a * math.pi / 180),
        .5 - r * math.cos(a * math.pi / 180));
  }

  static bool _finite(num? value) => value != null && value.isFinite;
  static bool _active(VesselEntity e) => e['archived'] != true;
  static bool _isPoint(VesselEntity e) =>
      e['owner_id'] is String && e['parent_id'] == null;
  static String _name(VesselEntity e) =>
      e['designation']?.toString() ??
      'Точка ${e['body_number'] ?? e['local_number'] ?? ''}'.trim();

  double? _distanceMm(VesselEntity a, VesselEntity b, VesselEntity owner) {
    final pa = position(a), pb = position(b);
    final dimensions = owner['dimensions'] as Map? ?? const {};
    final diameter = (dimensions['diameter_mm'] as num?)?.toDouble();
    if (owner['kind'] == 'shell') {
      final length = (dimensions['length_mm'] as num?)?.toDouble();
      if (!_finite(length) ||
          !_finite(diameter) ||
          length! <= 0 ||
          diameter! <= 0) {
        return null;
      }
      final dx = (pb.x - pa.x) * length;
      final dy = (pb.y - pa.y) * math.pi * diameter;
      return math.sqrt(dx * dx + dy * dy);
    }
    if (!_finite(diameter) || diameter! <= 0) return null;
    final dx = (pb.x - pa.x) * diameter;
    final dy = (pb.y - pa.y) * diameter;
    return math.sqrt(dx * dx + dy * dy);
  }

  double _radiusMm(VesselEntity e) {
    if (_isPoint(e)) return 3;
    final dimensions = e['dimensions'] as Map? ?? const {};
    final diameter = (e['opening_diameter_mm'] as num? ??
            e['nominal_dn_mm'] as num? ??
            num.tryParse('${e['dn']}') ??
            dimensions['diameter_mm'] as num? ??
            0)
        .toDouble();
    return diameter > 0 ? diameter / 2 : 15;
  }

  bool _tooClose(VesselEntity a, VesselEntity b, VesselEntity owner,
      {double paddingMm = 5}) {
    final distance = _distanceMm(a, b, owner);
    if (distance != null) {
      return distance < _radiusMm(a) + _radiusMm(b) + paddingMm;
    }
    final threshold = _isPoint(a) && _isPoint(b) ? .018 : .05;
    return position(a).distanceTo(position(b)) < threshold;
  }

  List<VesselValidationIssue> review() {
    final out = <VesselValidationIssue>[];
    void error(String message, [String? id]) =>
        out.add(VesselValidationIssue(VesselIssueLevel.error, message, id));
    void warning(String message, [String? id]) =>
        out.add(VesselValidationIssue(VesselIssueLevel.warning, message, id));

    final entities = [
      ...parts,
      ...elements,
      ...welds,
      ...points,
      ...zones,
      ...dimensions
    ];
    final ids = <String>{};
    for (final e in entities) {
      final id = e['id'];
      if (id is! String || id.trim().isEmpty) {
        error('${_name(e)}: не задан идентификатор.');
      } else if (!ids.add(id)) {
        error('${_name(e)}: идентификатор $id повторяется.');
      }
    }

    for (final part in parts) {
      final dimensions = part['dimensions'] as Map? ?? const {};
      for (final key in ['length_mm', 'diameter_mm', 'thickness_mm']) {
        final value = dimensions[key];
        if (value is num && (!value.isFinite || value <= 0)) {
          error('${_name(part)}: некорректный размер $key.',
              part['id'] as String?);
        }
      }
    }

    if (data['coordinate_frame']?['confirmed'] != true) {
      warning('Уточните ноль и подтвердите направление отсчёта A → B.');
    }
    for (final shell in shells) {
      if (shell['dimensions']?['length_mm'] == null) {
        warning('${_name(shell)}: длина неизвестна; схема условная.',
            shell['id'] as String?);
      }
      if (!welds.any((w) =>
          w['kind'] == 'longitudinal' &&
          (w['connected_part_ids'] as List).contains(shell['id']))) {
        warning('${_name(shell)}: продольные швы не заданы.',
            shell['id'] as String?);
      }
    }

    for (final e in [...elements, ...points]) {
      if (!_active(e)) continue;
      final owner = entity(e['parent_id'] ?? e['owner_id']);
      if (owner == null) {
        error('${_name(e)}: часть-владелец не найдена.', e['id'] as String?);
        continue;
      }
      final placement = e['placement'];
      if (placement is! Map) {
        error('${_name(e)}: размещение не задано.', e['id'] as String?);
        continue;
      }
      if (placement['mode'] == 'physical') {
        final shell = owner['kind'] == 'shell';
        final length =
            (owner['dimensions']?[shell ? 'length_mm' : 'diameter_mm'] as num?)
                ?.toDouble();
        final distance =
            (placement[shell ? 'z_local_mm' : 'radius_projection_mm'] as num?)
                ?.toDouble();
        final theta = (placement['theta_deg'] as num?)?.toDouble();
        if (!_finite(length) ||
            length! <= 0 ||
            !_finite(distance) ||
            !_finite(theta)) {
          error('${_name(e)}: проверьте размер части и координату.',
              e['id'] as String?);
        } else if (distance! < 0 || distance > length / (shell ? 1 : 2)) {
          error('${_name(e)}: координата вне части.', e['id'] as String?);
        }
      } else {
        final u = (placement['u'] as num?)?.toDouble();
        final v = (placement['v'] as num?)?.toDouble();
        if (!_finite(u) || !_finite(v) || u! < 0 || u > 1 || v! < 0 || v > 1) {
          error('${_name(e)}: условные координаты вне части.',
              e['id'] as String?);
        }
      }
      final p = position(e);
      if (p.x < 0 || p.x > 1 || p.y < 0 || p.y > 1) {
        warning('${_name(e)}: координаты вне части.', e['id'] as String?);
      }
    }

    for (final weld in welds.where(_active)) {
      final connected = weld['connected_part_ids'] as List? ?? const [];
      if (connected.isEmpty ||
          connected.any((id) => entity(id as String?) == null)) {
        error('${_name(weld)}: не найдена соединённая деталь.',
            weld['id'] as String?);
      }
    }
    for (final zone in zones.where(_active)) {
      if (entity(zone['weld_id'] as String?) == null) {
        error('${_name(zone)}: шов не найден.', zone['id'] as String?);
      }
    }
    for (final section in (data['sections'] as List? ?? [])
        .cast<VesselEntity>()
        .where(_active)) {
      if (entity(section['owner_id'] as String?) == null) {
        error('${_name(section)}: объект-владелец не найден.',
            section['id'] as String?);
      }
    }

    final activeElements = elements.where(_active).toList();
    final activePoints = points.where(_active).toList();
    if (activePoints.length > 500) {
      error('Точек контроля больше 500. Уменьшите план перед применением.');
    }
    if (activePoints.length > 200 || activeElements.length > 100) {
      warning(
          'Большая схема: ${activePoints.length} точек, ${activeElements.length} элементов. Проверьте производительность.');
    }
    if (activePoints.length <= 500) {
      for (var i = 0; i < activeElements.length; i++) {
        final a = activeElements[i];
        final owner = entity(a['parent_id'] ?? a['owner_id']);
        if (owner == null) continue;
        for (var j = i + 1; j < activeElements.length; j++) {
          final b = activeElements[j];
          if ((b['parent_id'] ?? b['owner_id']) != owner['id']) continue;
          if (_tooClose(a, b, owner)) {
            warning('${_name(a)}: близко к элементу «${_name(b)}».',
                a['id'] as String?);
          }
        }
        final p = position(a);
        if (p.x < .025 ||
            p.x > .975 ||
            welds.any((w) =>
                w['kind'] == 'longitudinal' &&
                (w['connected_part_ids'] as List).contains(owner['id']) &&
                ((((w['geometry']['theta_deg'] as num) - cut) % 360 / 360) -
                            p.y)
                        .abs() <
                    .02)) {
          warning(
              '${_name(a)}: рядом со швом; размещение разрешено, нужна проверка.',
              a['id'] as String?);
        }
      }

      for (var i = 0; i < activePoints.length; i++) {
        final a = activePoints[i];
        final owner = entity(a['parent_id'] ?? a['owner_id']);
        if (owner == null) continue;
        for (var j = i + 1; j < activePoints.length; j++) {
          final b = activePoints[j];
          if ((b['parent_id'] ?? b['owner_id']) != owner['id']) continue;
          if (_tooClose(a, b, owner)) {
            warning('Точки ${_name(a)} и ${_name(b)} пересекаются.',
                a['id'] as String?);
          }
        }
        if (['head', 'cover', 'shell'].contains(owner['kind'])) {
          for (final element in activeElements) {
            if ((element['parent_id'] ?? element['owner_id']) != owner['id'])
              continue;
            if (_tooClose(a, element, owner, paddingMm: 8)) {
              warning(
                  '${_name(a)}: точка пересекается с элементом «${_name(element)}».',
                  a['id'] as String?);
            }
          }
        }
      }
    }

    if (data['raw_v1'] != null) {
      warning(
          'Импорт v1: исходник сохранён. Сверьте старые швы и привязки результатов.');
    }
    return out;
  }

  List<String> diagnostics() => review().map((issue) => issue.message).toList();

  void validateForSave() {
    final errors =
        review().where((issue) => issue.level == VesselIssueLevel.error);
    if (errors.isNotEmpty) throw StateError(errors.first.message);
  }
}
