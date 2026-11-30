import 'dart:convert';
import 'vessel_geometry.dart';

class VesselConflict {
  final String key;
  final String? id;
  final dynamic local, remote;
  final List<dynamic> path;
  final bool localPresent, remotePresent;
  VesselConflict(this.key, this.id, this.local, this.remote,
      {this.path = const [],
      this.localPresent = true,
      this.remotePresent = true});
}

class VesselMerge {
  final VesselEntity merged;
  final List<VesselConflict> conflicts = [];
  static const _deleted = Object();
  static bool same(dynamic a, dynamic b) => jsonEncode(a) == jsonEncode(b);

  VesselMerge(VesselEntity base, VesselEntity local, VesselEntity remote)
      : merged = VesselGeometry.copy(remote) {
    if (local['model_id'] != remote['model_id']) {
      throw StateError('Нельзя объединять разные модели сосудов');
    }
    for (final key in {...base.keys, ...local.keys, ...remote.keys}) {
      if (['revision', 'base_revision', 'operation_id', 'diagnostics']
          .contains(key)) {
        continue;
      }
      final b = base[key], l = local[key], r = remote[key];
      final dynamic value;
      if (l is List && r is List && _entityList(l) && _entityList(r)) {
        value = _mergeList(b, l, r, key);
      } else {
        value = _mergeValue(b, l, r, key, null, const [],
            basePresent: base.containsKey(key),
            localPresent: local.containsKey(key),
            remotePresent: remote.containsKey(key));
      }
      if (identical(value, _deleted)) {
        merged.remove(key);
      } else {
        merged[key] = value;
      }
    }
    merged['base_revision'] = remote['revision'];
    final l = local['revision'] as int, r = remote['revision'] as int;
    merged['revision'] = (l > r ? l : r) + 1;
    merged['operation_id'] = VesselGeometry.id();
  }

  static bool _entityList(List value) =>
      value.every((entry) => entry is Map && entry['id'] != null);

  static dynamic _copy(dynamic value) {
    if (value is Map) return VesselGeometry.copy(value);
    if (value is List) return value.map(_copy).toList();
    return value;
  }

  List<dynamic> _mergeList(dynamic base, List local, List remote, String key) {
    final baseList = base is List ? base : const [];
    final bm = {for (final entry in baseList) entry['id']: entry};
    final lm = {for (final entry in local) entry['id']: entry};
    final rm = {for (final entry in remote) entry['id']: entry};
    final ids = <dynamic>[
      ...rm.keys,
      ...lm.keys.where((id) => !rm.containsKey(id)),
      ...bm.keys.where((id) => !rm.containsKey(id) && !lm.containsKey(id))
    ];
    final result = <dynamic>[];
    for (final id in ids) {
      final be = bm[id], le = lm[id], re = rm[id];
      dynamic chosen;
      if (le != null && re != null) {
        if (be == null) {
          chosen = _mergeMap({}, le, re, key, id as String, const [],
              basePresent: false);
        } else if (same(le, be)) {
          chosen = _copy(re);
        } else if (same(re, be) || same(le, re)) {
          chosen = _copy(le);
        } else {
          chosen = _mergeMap(be, le, re, key, id as String, const [],
              basePresent: true);
        }
      } else if (le != null) {
        if (be == null || same(le, be)) {
          chosen = _copy(le);
        } else {
          conflicts.add(VesselConflict(key, id as String, le, null,
              remotePresent: false));
          chosen = _copy(le);
        }
      } else if (re != null) {
        if (be == null || same(re, be)) {
          chosen = _copy(re);
        } else {
          conflicts.add(
              VesselConflict(key, id as String, null, re, localPresent: false));
          chosen = _copy(re);
        }
      }
      if (chosen != null) result.add(chosen);
    }
    return result;
  }

  Map<String, dynamic> _mergeMap(Map base, Map local, Map remote, String key,
      String? id, List<dynamic> path,
      {required bool basePresent}) {
    final result = <String, dynamic>{
      for (final entry in remote.entries)
        entry.key as String: _copy(entry.value)
    };
    for (final rawField in {...base.keys, ...local.keys, ...remote.keys}) {
      final field = rawField as String;
      final hasBase = basePresent && base.containsKey(field);
      final value = _mergeValue(hasBase ? base[field] : null, local[field],
          remote[field], key, id, [...path, field],
          basePresent: hasBase,
          localPresent: local.containsKey(field),
          remotePresent: remote.containsKey(field));
      if (identical(value, _deleted)) {
        result.remove(field);
      } else {
        result[field] = value;
      }
    }
    return result;
  }

  dynamic _mergeValue(dynamic base, dynamic local, dynamic remote, String key,
      String? id, List<dynamic> path,
      {required bool basePresent,
      required bool localPresent,
      required bool remotePresent}) {
    if (!localPresent && !remotePresent) return _deleted;
    if (localPresent && remotePresent) {
      if (same(local, base)) return _copy(remote);
      if (same(remote, base) || same(local, remote)) return _copy(local);
      if (local is Map && remote is Map) {
        return _mergeMap(base is Map ? base : {}, local, remote, key, id, path,
            basePresent: basePresent && base is Map);
      }
      conflicts.add(VesselConflict(key, id, local, remote, path: path));
      return _copy(remote);
    }
    if (!localPresent) {
      if (!basePresent) return _copy(remote);
      if (same(remote, base)) return _deleted;
      conflicts.add(VesselConflict(key, id, null, remote,
          path: path, localPresent: false));
      return _copy(remote);
    }
    if (!basePresent) return _copy(local);
    if (same(local, base)) return _copy(local);
    conflicts.add(
        VesselConflict(key, id, local, null, path: path, remotePresent: false));
    return _copy(local);
  }

  void _choosePath(
      Map target, List<dynamic> path, bool present, dynamic value) {
    final key = path.first;
    if (path.length == 1) {
      if (present) {
        target[key] = _copy(value);
      } else {
        target.remove(key);
      }
      return;
    }
    final child = target[key];
    if (child is Map) _choosePath(child, path.sublist(1), present, value);
  }

  void choose(VesselConflict conflict, bool useLocal) {
    final present = useLocal ? conflict.localPresent : conflict.remotePresent;
    final value = useLocal ? conflict.local : conflict.remote;
    if (conflict.id != null) {
      final list = merged[conflict.key] as List;
      final index = list.indexWhere((entry) => entry['id'] == conflict.id);
      if (conflict.path.isEmpty) {
        if (index >= 0) {
          if (present) {
            list[index] = _copy(value);
          } else {
            list.removeAt(index);
          }
        } else if (present) {
          list.add(_copy(value));
        }
      } else if (index >= 0) {
        _choosePath(list[index] as Map, conflict.path, present, value);
      }
    } else if (conflict.path.isEmpty) {
      if (present) {
        merged[conflict.key] = _copy(value);
      } else {
        merged.remove(conflict.key);
      }
    } else {
      final target = merged[conflict.key];
      if (target is Map) _choosePath(target, conflict.path, present, value);
    }
    conflicts.remove(conflict);
  }
}
