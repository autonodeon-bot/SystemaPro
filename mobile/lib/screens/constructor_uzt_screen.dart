import 'package:flutter/material.dart';

import '../models/vessel_checklist.dart';
import '../models/vessel_geometry.dart';
import '../widgets/vessel_drawing.dart';

class ConstructorUztScreen extends StatefulWidget {
  final VesselChecklist checklist;
  final Future<bool> Function() saveDraft;

  const ConstructorUztScreen(
      {super.key, required this.checklist, required this.saveDraft});

  @override
  State<ConstructorUztScreen> createState() => _ConstructorUztScreenState();
}

class _ConstructorUztScreenState extends State<ConstructorUztScreen> {
  late final model =
      VesselGeometry.load(widget.checklist.baseVesselScheme!.geometry);
  late final size = vesselSheetSize(model);
  late final layout = VesselDrawingLayout(model, size);
  late final points = _orderedPoints();
  List<VesselEntity> _orderedPoints() {
    final active = model.points
        .where((p) =>
            p['method'] == 'УЗТ' &&
            p['archived'] != true &&
            model.entity(p['owner_id'])?['archived'] != true &&
            layout.marks.containsKey(p['id']))
        .toList();
    final groups = <String, List<VesselEntity>>{};
    for (final point in active) {
      (groups[point['owner_id']] ??= []).add(point);
    }
    for (final group in groups.values) {
      if (model.entity(group.first['owner_id'])?['kind'] == 'shell') {
        group.sort((a, b) =>
            (a['body_number'] as int).compareTo(b['body_number'] as int));
      }
    }
    return groups.values.expand((group) => group).toList();
  }

  final rows = <String, ThicknessMeasurement>{};
  bool saving = false;

  @override
  void initState() {
    super.initState();
    updateShellPointNumbers(widget.checklist);
    for (final row in widget.checklist.allThicknessMeasurements) {
      final id = row.schemePointId;
      if (id != null && (rows[id] == null || rows[id]!.thickness == null)) {
        rows[id] = row;
      }
    }
  }

  String owner(VesselEntity p) =>
      '${model.entity(p['owner_id'])?['designation'] ?? p['owner_id']}';
  String number(VesselEntity p) => '${p['body_number'] ?? p['local_number']}';
  String title(VesselEntity p) => '${owner(p)} · точка ${number(p)}';

  Future<void> edit(VesselEntity point) async {
    if (saving) return;
    final id = point['id'] as String;
    final existing = rows[id];
    var input = existing?.thickness?.toString().replaceAll('.', ',') ?? '';
    String? error;
    final value = await showDialog<double>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        void submit() {
          final mm = double.tryParse(input.trim().replaceAll(',', '.'));
          if (mm == null || !mm.isFinite || mm <= 0) {
            refresh(() => error = 'Введите толщину больше нуля');
            return;
          }
          Navigator.pop(ctx, mm);
        }

        return AlertDialog(
          title: Text(title(point)),
          content: TextFormField(
            autofocus: true,
            initialValue: input,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
                labelText: 'Измеренная толщина, мм', errorText: error),
            onChanged: (v) => input = v,
            onFieldSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Отмена')),
            FilledButton(onPressed: submit, child: const Text('Сохранить')),
          ],
        );
      }),
    );
    if (value == null || !mounted) return;
    final checklist = widget.checklist;
    final at = layout.marks[id]!;
    final row = existing ??
        ThicknessMeasurement(
            location: owner(point), sectionNumber: number(point));
    row
      ..schemePointId = id
      ..location = owner(point)
      ..sectionNumber = number(point)
      ..xPercent = at.dx / size.width * 100
      ..yPercent = at.dy / size.height * 100
      ..thickness = value;
    // Older versions moved constructor rows into the first supplementary photo map.
    for (final scheme in checklist.uztSchemes) {
      scheme.measurements.remove(row);
    }
    if (!checklist.thicknessMeasurements.contains(row)) {
      checklist.thicknessMeasurements.add(row);
    }
    checklist.thicknessMeasurements.removeWhere((other) =>
        other != row &&
        other.schemePointId == id &&
        other.thickness == null &&
        other.photos.isEmpty &&
        (other.comment ?? '').isEmpty);
    rows[id] = row;
    setState(() => saving = true);
    final ok = await widget.saveDraft();
    if (!mounted) return;
    setState(() => saving = false);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('Не удалось сохранить замер на устройстве'),
        action:
            SnackBarAction(label: 'Повторить', onPressed: () => edit(point)),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final recorded = {
      for (final p in points)
        if (rows[p['id']]?.thickness != null) p['id'] as String
    };
    return Scaffold(
      appBar: AppBar(title: const Text('УЗТ по схеме сосуда')),
      body: SafeArea(
          child: Column(children: [
        Expanded(
            flex: 4,
            child: InteractiveViewer(
              maxScale: 12,
              child: Center(
                  child: FittedBox(
                      child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (tap) {
                  VesselEntity? nearest;
                  var radius = 20.0;
                  for (final p in points) {
                    final distance =
                        (layout.marks[p['id']]! - tap.localPosition).distance;
                    if (distance < radius) {
                      nearest = p;
                      radius = distance;
                    }
                  }
                  if (nearest != null) edit(nearest);
                },
                child: CustomPaint(
                    size: size,
                    painter: VesselDrawingPainter(layout,
                        layer: 'УЗТ', selectedIds: recorded)),
              ))),
            )),
        Padding(
            padding: const EdgeInsets.all(8),
            child: Text(points.isEmpty
                ? 'Добавьте точки УЗТ в конструкторе и примените схему.'
                : 'Заполнено ${recorded.length} из ${points.length}. Выберите точку на схеме или в списке.')),
        Expanded(
            flex: 5,
            child: ListView.builder(
                itemCount: points.length,
                itemBuilder: (_, i) {
                  final point = points[i];
                  final mm = rows[point['id']]?.thickness;
                  return ListTile(
                      key: ValueKey<String>(point['id']),
                      enabled: !saving,
                      title: Text(title(point)),
                      trailing: Text(mm == null
                          ? 'Ввести'
                          : '${mm.toString().replaceAll('.', ',')} мм'),
                      onTap: () => edit(point));
                })),
      ])),
    );
  }
}
