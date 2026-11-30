import 'package:es_td_ngo_mobile/services/vessel_performance_telemetry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('stores aggregate timings without payload data', () async {
    await VesselPerformanceTelemetry.record(
        'render.layout', const Duration(milliseconds: 12),
        count: 7);
    await VesselPerformanceTelemetry.record(
        'render.layout', const Duration(milliseconds: 18),
        count: 9);
    await VesselPerformanceTelemetry.record(
        '../invalid', const Duration(milliseconds: 50));

    final metrics = await VesselPerformanceTelemetry.read();
    final metric = metrics['render.layout']!;
    expect(metric.count, 2);
    expect(metric.totalMs, 30);
    expect(metric.maxMs, 18);
    expect(metric.lastMs, 18);
    expect(metric.lastCount, 9);
    expect(metric.averageMs, 15);
    expect(metrics.containsKey('../invalid'), isFalse);

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('vessel_constructor_performance_v1')!;
    expect(raw, isNot(contains('geometry')));
    expect(raw, isNot(contains('designation')));
  });

  test('coalesces a burst of frame samples into one aggregate', () async {
    for (var i = 0; i < 1000; i++) {
      await VesselPerformanceTelemetry.record(
          'render.paint', const Duration(milliseconds: 2),
          count: 120);
    }
    final metric = (await VesselPerformanceTelemetry.read())['render.paint']!;
    expect(metric.count, 1000);
    expect(metric.totalMs, 2000);
    expect(metric.maxMs, 2);
    expect(metric.lastCount, 120);
  });

  test('serializes concurrent writes', () async {
    await Future.wait([
      for (var i = 1; i <= 10; i++)
        VesselPerformanceTelemetry.record(
            'render.paint', Duration(milliseconds: i),
            count: i),
    ]);
    final metric = (await VesselPerformanceTelemetry.read())['render.paint']!;
    expect(metric.count, 10);
    expect(metric.totalMs, 55);
    expect(metric.maxMs, 10);
    expect(metric.lastCount, 10);
  });
}
