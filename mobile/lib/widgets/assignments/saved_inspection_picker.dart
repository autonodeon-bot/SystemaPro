import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

Map? drawingOf(Map data) {
  final base = data['base_vessel_scheme'];
  for (final geometry in [
    if (base is Map) base['geometry'],
    data['scheme_geometry']
  ]) {
    if (geometry is Map && geometry.isNotEmpty) return geometry;
  }
  return null;
}

String drawingLabel(Map data) {
  final geometry = drawingOf(data);
  if (geometry != null) {
    return geometry['schema_version'] == 2 ? 'Чертёж' : 'Чертёж прежней версии';
  }
  final base = data['base_vessel_scheme'];
  final image =
      data['control_scheme_image'] ?? (base is Map ? base['image_path'] : null);
  return (image ?? '').toString().trim().isEmpty
      ? 'Без схемы'
      : 'Схема на фото';
}

List<Map<String, dynamic>> recordsForAssignment(
    Iterable<Map<String, dynamic>> records,
    String assignmentId,
    String equipmentId) {
  final matches = records.where((item) {
    final data = item['data'];
    return data is Map &&
        item['id'] != null &&
        item['equipment_id'] == equipmentId &&
        item['is_archived'] != true &&
        item['is_deleted'] != true &&
        (item['assignment_id'] ?? data['assignment_id']) == assignmentId;
  }).toList();
  int rank(Map item) {
    if (item['status'] != 'DRAFT') return 0;
    return drawingOf(item['data']) == null ? 2 : 1;
  }

  matches.sort((a, b) {
    final order = rank(a).compareTo(rank(b));
    if (order != 0) return order;
    return (b['created_at'] ?? '')
        .toString()
        .compareTo((a['created_at'] ?? '').toString());
  });
  return matches;
}

Future<Map<String, dynamic>?> chooseInspection(
    BuildContext context, List<Map<String, dynamic>> records,
    {required bool forPdf}) async {
  if (records.isEmpty)
    throw StateError(
        'Обследования этого задания не найдены. Проверьте синхронизацию.');
  if (records.length == 1) return records.single;
  return showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
          child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * .69,
              child: Column(children: [
                Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Text(
                        forPdf
                            ? 'Выберите обследование для PDF'
                            : 'Какое обследование открыть?',
                        style: Theme.of(ctx).textTheme.titleMedium)),
                Expanded(
                    child: ListView.separated(
                        itemCount: records.length,
                        separatorBuilder: (_, index) =>
                            const Divider(height: 1),
                        itemBuilder: (_, index) {
                          final row = records[index];
                          final data = row['data'] as Map;
                          final date = DateTime.tryParse(
                              (row['created_at'] ?? row['date_performed'] ?? '')
                                  .toString());
                          final status = const {
                                'DRAFT': 'Черновик',
                                'SIGNED': 'Подписано',
                                'APPROVED': 'Утверждено',
                                'COMPLETED': 'Завершено'
                              }[row['status']] ??
                              'Обследование';
                          final label = drawingLabel(data);
                          final id = row['id'].toString().split('-').first;
                          return ListTile(
                              leading: Icon(drawingOf(data) != null
                                  ? Icons.architecture
                                  : Icons.description_outlined),
                              title: Text('$status · $label'),
                              subtitle: Text(
                                  '${date == null ? 'Дата не указана' : DateFormat('dd.MM.yyyy HH:mm').format(date.toLocal())} · $id'),
                              onTap: () => Navigator.pop(ctx, row));
                        }))
              ]))));
}
