import 'dart:convert';
import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';

class VesselPerformanceMetric {
  final int count;
  final int totalMs;
  final int maxMs;
  final int lastMs;
  final int lastCount;
  const VesselPerformanceMetric({
    required this.count,
    required this.totalMs,
    required this.maxMs,
    required this.lastMs,
    required this.lastCount,
  });

  double get averageMs => count == 0 ? 0 : totalMs / count;
}

class VesselPerformanceTelemetry {
  static const _key = 'vessel_constructor_performance_v1';
  static final _operation = RegExp(r'^[a-z0-9_.-]{1,40}$');
  static final _pending = <String, Map<String, dynamic>>{};
  static Future<void> _writes = Future.value();

  static Future<void> record(String operation, Duration elapsed, {int? count}) {
    if (!_operation.hasMatch(operation)) return Future.value();
    final previous = _pending.putIfAbsent(operation, () => <String, dynamic>{});
    final milliseconds = elapsed.inMilliseconds;
    previous['count'] = ((previous['count'] as num?)?.toInt() ?? 0) + 1;
    previous['total_ms'] =
        ((previous['total_ms'] as num?)?.toInt() ?? 0) + milliseconds;
    previous['max_ms'] =
        math.max(((previous['max_ms'] as num?)?.toInt() ?? 0), milliseconds);
    previous['last_ms'] = milliseconds;
    previous['last_count'] = count ?? 0;
    return Future.value();
  }

  static Future<void> flush() {
    if (_pending.isEmpty) return _writes;
    final batch = Map<String, Map<String, dynamic>>.from(_pending);
    _pending.clear();
    _writes = _writes.catchError((_) {}).then((_) => _write(batch));
    return _writes;
  }

  static Future<void> _write(Map<String, Map<String, dynamic>> batch) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      final data = raw == null || raw.isEmpty
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(raw) as Map);
      for (final entry in batch.entries) {
        final previous =
            Map<String, dynamic>.from(data[entry.key] as Map? ?? {});
        final next = entry.value;
        previous['count'] = ((previous['count'] as num?)?.toInt() ?? 0) +
            ((next['count'] as num?)?.toInt() ?? 0);
        previous['total_ms'] = ((previous['total_ms'] as num?)?.toInt() ?? 0) +
            ((next['total_ms'] as num?)?.toInt() ?? 0);
        previous['max_ms'] = math.max(
            ((previous['max_ms'] as num?)?.toInt() ?? 0),
            ((next['max_ms'] as num?)?.toInt() ?? 0));
        previous['last_ms'] = next['last_ms'];
        previous['last_count'] = next['last_count'];
        data[entry.key] = previous;
      }
      await prefs.setString(_key, jsonEncode(data));
    } catch (_) {}
  }

  static Future<Map<String, VesselPerformanceMetric>> read() async {
    await flush();
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return Map<String, dynamic>.from(decoded).map((key, value) => MapEntry(
          key,
          VesselPerformanceMetric(
              count: ((value as Map)['count'] as num?)?.toInt() ?? 0,
              totalMs: ((value['total_ms'] as num?)?.toInt() ?? 0),
              maxMs: ((value['max_ms'] as num?)?.toInt() ?? 0),
              lastMs: ((value['last_ms'] as num?)?.toInt() ?? 0),
              lastCount: ((value['last_count'] as num?)?.toInt() ?? 0))));
    } catch (_) {
      return {};
    }
  }
}
