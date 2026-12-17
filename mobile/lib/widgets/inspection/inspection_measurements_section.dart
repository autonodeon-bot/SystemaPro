import '../../theme/app_colors.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import '../../data/technical_report_form_registry.dart';
import '../../models/vessel_checklist.dart';
import '../../models/equipment.dart';
import '../../data/checklist_constants.dart';
import '../../services/image_resize_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as Path;
import 'inspection_form_fields.dart';
import 'thickness_defaults_editor.dart';
import '../../screens/vessel_pressure_calculation_screen.dart';
import '../../screens/constructor_uzt_screen.dart';

class InspectionMeasurementsSection extends StatelessWidget {
  final VesselChecklist checklist;
  final File? controlSchemeImage;
  final Equipment equipment;
  final VoidCallback onStateChanged;
  final void Function(List<ThicknessMeasurement> measurements, File? image)
      onThicknessSave;
  final void Function(int schemeIndex, List<ThicknessMeasurement> measurements,
      File? image)? onUztSchemeSave;
  final VoidCallback? onBeforeCalculation;
  final Future<bool> Function() onSaveConstructorMeasurement;

  const InspectionMeasurementsSection({
    super.key,
    required this.checklist,
    required this.controlSchemeImage,
    required this.equipment,
    required this.onStateChanged,
    required this.onThicknessSave,
    required this.onSaveConstructorMeasurement,
    this.onUztSchemeSave,
    this.onBeforeCalculation,
  });

  @override
  Widget build(BuildContext context) {
    final geometry = checklist.baseVesselScheme?.geometry;
    final hasDrawing = geometry?['schema_version'] == 2;
    final drawingIds = <String>{
      if (hasDrawing)
        for (final p
            in (geometry!['control_points'] as List? ?? []).whereType<Map>())
          if (p['id'] is String) p['id'] as String,
    };
    final manualRows = checklist.thicknessMeasurements
        .where((m) => !drawingIds.contains(m.schemePointId))
        .toList();
    final form =
        TechnicalReportFormRegistry.formForChecklist(checklist.reportFormId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // --- Измерительный контроль (Прил. № 3) ---
        buildSectionHeader(
          form.sectionHeader('measurements_vik',
              fallback: '7. Измерительный контроль'),
        ),
        buildSubsectionHeader('Овальность'),
        buildAddItemButton(
            'Добавить измерение овальности', () => _showOvalityDialog(context)),
        ...checklist.ovalityMeasurements.asMap().entries.map((e) {
          final idx = e.key;
          final m = e.value;
          return buildListItemCard(
            title: 'Овальность, сечение ${m.sectionNumber}',
            subtitle: [
              if (m.maxDiameter != null) 'Dmax=${m.maxDiameter}',
              if (m.minDiameter != null) 'Dmin=${m.minDiameter}',
              if (m.deviationPercent != null) 'Δ%=${m.deviationPercent}',
            ].join(' • '),
            onTap: () => _showOvalityDialog(context, editM: m, editIndex: idx),
            onDelete: () {
              checklist.ovalityMeasurements.removeAt(idx);
              onStateChanged();
            },
            deleteContext: context,
          );
        }),
        buildSubsectionHeader('Прогиб'),
        buildAddItemButton(
            'Добавить измерение прогиба', () => _showDeflectionDialog(context)),
        ...checklist.deflectionMeasurements.asMap().entries.map((e) {
          final idx = e.key;
          final m = e.value;
          return buildListItemCard(
            title: 'Прогиб, участок ${m.sectionNumber}',
            subtitle: [
              if (m.deflectionMm != null) 'мм=${m.deflectionMm}',
              if (m.deflectionPercent != null) '%=${m.deflectionPercent}',
            ].join(' • '),
            onDelete: () {
              checklist.deflectionMeasurements.removeAt(idx);
              onStateChanged();
            },
            deleteContext: context,
          );
        }),

        const SizedBox(height: 24),

        // --- Раздел 8: Твёрдость ---
        buildSectionHeader(
          form.sectionHeader('measurements_hardness',
              fallback: '8. Результаты контроля твердости'),
        ),
        buildAddItemButton(
            'Добавить измерение твердости', () => _showHardnessDialog(context)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            OutlinedButton.icon(
              onPressed: () =>
                  _massAddHardnessZones(context, prefix: 'Т', maxN: 20),
              icon: const Icon(Icons.add_circle_outline, size: 16),
              label: const Text('Участки Т1–Тn'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.mutedText(context),
                side: BorderSide(color: AppColors.border(context)),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () =>
                  _massAddHardnessZones(context, prefix: 'У', maxN: 30),
              icon: const Icon(Icons.add_circle_outline, size: 16),
              label: const Text('Участки У1–Уn'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.mutedText(context),
                side: BorderSide(color: AppColors.border(context)),
              ),
            ),
          ],
        ),
        ...checklist.hardnessTests.asMap().entries.map((e) {
          final idx = e.key;
          final t = e.value;
          return buildListItemCard(
            title: 'Твердость, шов ${t.weldNumber}',
            subtitle: [
              if (t.areaNumber != null && t.areaNumber!.isNotEmpty)
                'Участок: ${t.areaNumber}',
              if (t.hardnessBase != null && t.hardnessBase!.isNotEmpty)
                'Осн: ${t.hardnessBase}',
              if (t.hardnessWeld != null && t.hardnessWeld!.isNotEmpty)
                'Шов: ${t.hardnessWeld}',
              if (t.hardnessHaz != null && t.hardnessHaz!.isNotEmpty)
                'ЗТВ: ${t.hardnessHaz}',
            ].join(' • '),
            onDelete: () {
              checklist.hardnessTests.removeAt(idx);
              onStateChanged();
            },
            deleteContext: context,
          );
        }),

        const SizedBox(height: 24),

        // --- Раздел 9: ПВК (МК) и УЗК ---
        buildSectionHeader(
          form.sectionHeader('measurements_ndt',
              fallback: '9. Результаты ПВК (МК) и УЗК'),
        ),
        buildAddItemButton('Добавить сварное соединение',
            () => _showWeldInspectionDialog(context)),
        ...checklist.weldInspections.asMap().entries.map((e) {
          final idx = e.key;
          final w = e.value;
          return buildListItemCard(
            title: 'Сварное соединение ${w.weldNumber}',
            subtitle: [
              if (w.pvkDefect != null && w.pvkDefect!.isNotEmpty)
                'ПВК/МК: ${w.pvkDefect}',
              if (w.uzkDefect != null && w.uzkDefect!.isNotEmpty)
                'УЗК: ${w.uzkDefect}',
              if (w.xPercent != null && w.yPercent != null)
                'Схема: ${w.xPercent!.toStringAsFixed(0)}%, ${w.yPercent!.toStringAsFixed(0)}%',
              if (w.conclusion != null && w.conclusion!.isNotEmpty)
                'Заключение: ${w.conclusion}',
            ].where((s) => s.isNotEmpty).join(' • '),
            onTap: () =>
                _showWeldInspectionDialog(context, editWeld: w, editIndex: idx),
            onDelete: () {
              checklist.weldInspections.removeAt(idx);
              onStateChanged();
            },
            deleteContext: context,
          );
        }),

        const SizedBox(height: 24),

        // --- Раздел 10: УЗТ (множественные схемы контроля, П.3.2) ---
        buildSectionHeader(
          form.sectionHeader('measurements_uzt',
              fallback: '10. УЗТ (Ультразвуковая толщинометрия)'),
        ),
        // Существующая одиночная схема (обратная совместимость)
        Card(
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: ThicknessDefaultsEditor(
                  settings: checklist.thicknessDefaults,
                  onChanged: (settings) {
                    checklist.setThicknessDefaults(settings);
                    onStateChanged();
                  },
                ))),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.calculate_outlined),
          label: const Text('Рассчитать минимальную толщину по ГОСТ'),
          onPressed: () async {
            onBeforeCalculation?.call();
            await Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => VesselPressureCalculationScreen(
                    checklist: checklist, onChanged: onStateChanged)));
            onStateChanged();
          },
        ),
        if (hasDrawing)
          buildAddItemButton('Ввести замеры по схеме конструктора', () {
            Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ConstructorUztScreen(
                    checklist: checklist,
                    saveDraft: onSaveConstructorMeasurement)));
          }),
        if ((!hasDrawing && checklist.uztSchemes.isEmpty) ||
            (hasDrawing && manualRows.isNotEmpty)) ...[
          if (!hasDrawing) _buildControlSchemePhoto(context),
          buildAddItemButton(
              hasDrawing
                  ? 'Дополнительные замеры вне чертежа'
                  : 'Открыть карту замеров', () async {
            final result = await context.push<Map<String, dynamic>>(
              '/thickness-measurement',
              extra: {
                'schemeImage': controlSchemeImage,
                'existingMeasurements': manualRows,
                'equipment': equipment,
                'thicknessDefaults': checklist.thicknessDefaults,
              },
            );
            if (result != null) {
              if (result['thicknessDefaults'] is ThicknessDefaults)
                checklist.setThicknessDefaults(result['thicknessDefaults']);
              final measurements =
                  result['measurements'] as List<ThicknessMeasurement>?;
              final image = result['image'] as File?;
              if (measurements != null) {
                onThicknessSave([
                  ...checklist.thicknessMeasurements
                      .where((m) => drawingIds.contains(m.schemePointId)),
                  ...measurements,
                ], hasDrawing ? null : image);
              }
            }
          }),
        ],
        ...checklist.uztSchemes.asMap().entries.map((e) {
          final idx = e.key;
          final scheme = e.value;
          return _buildUztSchemeCard(context, idx, scheme, drawingIds);
        }),
        const SizedBox(height: 8),
        buildAddItemButton(
            hasDrawing
                ? 'Добавить дополнительную фотосхему'
                : '+ Добавить схему контроля УЗТ',
            () => _addUztScheme(context)),
      ],
    );
  }

  /// Добавить новую схему УЗТ
  Future<void> _addUztScheme(BuildContext context) async {
    // Если есть данные в старом поле — переносим в первую схему
    if (checklist.baseVesselScheme?.geometry?['schema_version'] != 2 &&
        checklist.uztSchemes.isEmpty &&
        checklist.thicknessMeasurements.isNotEmpty) {
      final first = UztScheme(label: 'Схема 1');
      first.schemeImagePath = checklist.controlSchemeImage;
      first.measurements = List.from(checklist.thicknessMeasurements);
      checklist.uztSchemes.add(first);
      checklist.thicknessMeasurements = [];
      checklist.controlSchemeImage = null;
    }
    final newScheme =
        UztScheme(label: 'Схема ${checklist.uztSchemes.length + 1}');
    checklist.uztSchemes.add(newScheme);
    onStateChanged();
  }

  /// Карточка одной схемы УЗТ
  Widget _buildUztSchemeCard(
      BuildContext context, int idx, UztScheme scheme, Set<String> drawingIds) {
    final manual = scheme.measurements
        .where((m) => !drawingIds.contains(m.schemePointId))
        .toList();
    final schemeFile =
        scheme.schemeImagePath != null ? File(scheme.schemeImagePath!) : null;
    final fileExists = schemeFile != null && schemeFile.existsSync();

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  scheme.label,
                  style: TextStyle(
                      color: AppColors.onSurface(context),
                      fontWeight: FontWeight.bold,
                      fontSize: 15),
                ),
              ),
              // Переименовать схему
              IconButton(
                icon: Icon(Icons.edit,
                    color: AppColors.mutedText(context), size: 18),
                tooltip: 'Переименовать',
                onPressed: () => _renameUztScheme(context, idx, scheme),
              ),
              // Удалить схему
              IconButton(
                icon:
                    const Icon(Icons.delete, color: Colors.redAccent, size: 18),
                tooltip: 'Удалить схему',
                onPressed: () async {
                  final ok = await showConfirmDeleteDialog(context,
                      message:
                          'Удалить схему "${scheme.label}" со всеми замерами?');
                  if (ok) {
                    checklist.thicknessMeasurements.addAll(scheme.measurements
                        .where((m) => drawingIds.contains(m.schemePointId)));
                    checklist.uztSchemes.removeAt(idx);
                    onStateChanged();
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Фото/схема
          if (fileExists)
            GestureDetector(
              onTap: () => _showFullImage(context, schemeFile),
              child: Container(
                height: 150,
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border(context)),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(schemeFile, fit: BoxFit.cover),
                ),
              ),
            ),
          // Кнопки для схемы
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton.icon(
                onPressed: () => _pickSchemeImage(context, idx, scheme),
                icon: const Icon(Icons.image, size: 16),
                label: Text(fileExists ? 'Заменить схему' : 'Добавить схему'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: kInspectionAccentBlue,
                  side: const BorderSide(color: kInspectionAccentBlue),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final result = await context.push<Map<String, dynamic>>(
                    '/thickness-measurement',
                    extra: {
                      'schemeImage': fileExists ? schemeFile : null,
                      'existingMeasurements': manual,
                      'equipment': equipment,
                      'thicknessDefaults': checklist.thicknessDefaults,
                    },
                  );
                  if (result != null) {
                    if (result['thicknessDefaults'] is ThicknessDefaults)
                      checklist
                          .setThicknessDefaults(result['thicknessDefaults']);
                    final measurements =
                        result['measurements'] as List<ThicknessMeasurement>?;
                    final image = result['image'] as File?;
                    if (measurements != null) {
                      scheme.measurements = [
                        ...scheme.measurements
                            .where((m) => drawingIds.contains(m.schemePointId)),
                        ...measurements,
                      ];
                    }
                    if (image != null) {
                      scheme.schemeImagePath = image.path;
                    }
                    onStateChanged();
                    if (onUztSchemeSave != null) {
                      onUztSchemeSave!(idx, measurements ?? [], image);
                    }
                  }
                },
                icon: const Icon(Icons.grid_on, size: 16),
                label: Text('Карта замеров (${manual.length})'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.mutedText(context),
                  side: BorderSide(color: AppColors.border(context)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _renameUztScheme(
      BuildContext context, int idx, UztScheme scheme) async {
    final controller = TextEditingController(text: scheme.label);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface(context),
        title: Text('Название схемы',
            style: TextStyle(color: AppColors.onSurface(context))),
        content: buildDialogTextField(controller, 'Название'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Сохранить')),
        ],
      ),
    );
    if (ok == true && controller.text.trim().isNotEmpty) {
      scheme.label = controller.text.trim();
      onStateChanged();
    }
  }

  Future<void> _pickSchemeImage(
      BuildContext context, int idx, UztScheme scheme) async {
    final picker = ImagePicker();
    final source = await showDialog<ImageSource>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface(context),
        title: Text('Источник схемы',
            style: TextStyle(color: AppColors.onSurface(context))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ImageSource.camera),
            child: const Text('Камера'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ImageSource.gallery),
            child: const Text('Галерея'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
        ],
      ),
    );
    if (source == null) return;
    try {
      final picked = await picker.pickImage(source: source, imageQuality: 80);
      if (picked == null) return;
      final dir = await getApplicationDocumentsDirectory();
      final storageDir = Directory(Path.join(dir.path, 'offline_documents'));
      if (!await storageDir.exists()) await storageDir.create(recursive: true);
      final ts = DateTime.now().millisecondsSinceEpoch;
      final resized = await ImageResizeService.resizeIfNeeded(picked.path);
      final target = Path.join(storageDir.path, 'uzt_scheme_${idx}_$ts.jpg');
      await File(resized).copy(target);
      scheme.schemeImagePath = target;
      onStateChanged();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка загрузки схемы: $e')),
        );
      }
    }
  }

  void _showFullImage(BuildContext context, File image) {
    showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.zero,
        child: Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Center(
                child: Image.file(image, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              top: MediaQuery.of(ctx).padding.top + 8,
              right: 16,
              child: IconButton(
                icon: Icon(Icons.close,
                    color: AppColors.onSurface(context), size: 28),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlSchemePhoto(BuildContext context) {
    if (controlSchemeImage == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Схема контроля',
              style:
                  TextStyle(color: AppColors.mutedText(context), fontSize: 14)),
          const SizedBox(height: 8),
          GestureDetector(
            onTap: () {
              if (!controlSchemeImage!.existsSync()) return;
              showDialog(
                context: context,
                barrierColor: Colors.black87,
                builder: (ctx) => Dialog(
                  backgroundColor: Colors.transparent,
                  insetPadding: EdgeInsets.zero,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      InteractiveViewer(
                        minScale: 0.5,
                        maxScale: 4.0,
                        child: Center(
                          child: Image.file(controlSchemeImage!,
                              fit: BoxFit.contain),
                        ),
                      ),
                      Positioned(
                        top: MediaQuery.of(ctx).padding.top + 8,
                        right: 16,
                        child: IconButton(
                          icon: Icon(Icons.close,
                              color: AppColors.onSurface(context), size: 28),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
            child: Container(
              height: 200,
              width: double.infinity,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border(context)),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(controlSchemeImage!, fit: BoxFit.cover),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --- Диалоги ---

  Future<void> _showOvalityDialog(BuildContext context,
      {OvalityMeasurement? editM, int? editIndex}) async {
    final section = TextEditingController(
        text: editM?.sectionNumber ??
            '${checklist.ovalityMeasurements.length + 1}');
    final maxD = TextEditingController(
        text: editM?.maxDiameter != null ? editM!.maxDiameter!.toString() : '');
    final minD = TextEditingController(
        text: editM?.minDiameter != null ? editM!.minDiameter!.toString() : '');

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface(context),
        title: Text(
            editM != null ? 'Редактировать овальность' : 'Овальность (сечение)',
            style: TextStyle(color: AppColors.onSurface(context))),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              buildDialogTextField(
                  section, 'Номер сечения (I, II, III, 1, 2...)'),
              buildDialogTextField(maxD, 'Макс. диаметр (мм)',
                  keyboard: TextInputType.number),
              buildDialogTextField(minD, 'Мин. диаметр (мм)',
                  keyboard: TextInputType.number),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена')),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(editM != null ? 'Сохранить' : 'Добавить')),
        ],
      ),
    );

    if (ok == true) {
      final maxVal = double.tryParse(maxD.text.replaceAll(',', '.'));
      final minVal = double.tryParse(minD.text.replaceAll(',', '.'));
      double? dev;
      if (maxVal != null && minVal != null && maxVal != 0) {
        dev = ((maxVal - minVal) / maxVal) * 100.0;
      }
      final m = OvalityMeasurement(
        sectionNumber: section.text.trim().isEmpty
            ? '${checklist.ovalityMeasurements.length + 1}'
            : section.text.trim(),
        maxDiameter: maxVal,
        minDiameter: minVal,
        deviationPercent: dev,
      );
      if (editIndex != null) {
        checklist.ovalityMeasurements[editIndex] = m;
      } else {
        checklist.ovalityMeasurements.add(m);
      }
      onStateChanged();
    }
  }

  Future<void> _showDeflectionDialog(BuildContext context) async {
    final section = TextEditingController(
        text: '${checklist.deflectionMeasurements.length + 1}');
    final mm = TextEditingController();
    final pct = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface(context),
        title: Text('Прогиб',
            style: TextStyle(color: AppColors.onSurface(context))),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              buildDialogTextField(section, 'Номер участка'),
              buildDialogTextField(mm, 'Прогиб (мм)',
                  keyboard: TextInputType.number),
              buildDialogTextField(pct, 'Прогиб (%)',
                  keyboard: TextInputType.number),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена')),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Добавить')),
        ],
      ),
    );

    if (ok == true) {
      checklist.deflectionMeasurements.add(
        DeflectionMeasurement(
          sectionNumber: section.text.trim().isEmpty
              ? '${checklist.deflectionMeasurements.length + 1}'
              : section.text.trim(),
          deflectionMm: double.tryParse(mm.text.replaceAll(',', '.')),
          deflectionPercent: double.tryParse(pct.text.replaceAll(',', '.')),
        ),
      );
      onStateChanged();
    }
  }

  Future<void> _showHardnessDialog(BuildContext context) async {
    final weld = TextEditingController();
    final area = TextEditingController();
    final allowedBase = TextEditingController();
    final allowedWeld = TextEditingController();
    final base = TextEditingController();
    final baseT1 = TextEditingController();
    final baseT5 = TextEditingController();
    final w = TextEditingController();
    final haz = TextEditingController();
    final hazT2 = TextEditingController();
    final hazT4 = TextEditingController();
    final xPercent = TextEditingController();
    final yPercent = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface(context),
        title: Text('Твердость',
            style: TextStyle(color: AppColors.onSurface(context))),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              buildDialogTextField(weld, 'Номер шва / участка *'),
              buildDialogTextField(area, 'Номер участка (Т1 / У1 …)'),
              buildDialogTextField(xPercent, 'X % на схеме'),
              buildDialogTextField(yPercent, 'Y % на схеме'),
              buildDialogTextField(allowedBase, 'Допустимая твердость (осн.)'),
              buildDialogTextField(allowedWeld, 'Допустимая твердость (шов)'),
              buildDialogTextField(baseT1, 'Т.1 (основной металл)'),
              buildDialogTextField(baseT5, 'Т.5 (основной металл)'),
              buildDialogTextField(w, 'Т.3 (шов)'),
              buildDialogTextField(hazT2, 'Т.2 (ЗТВ)'),
              buildDialogTextField(hazT4, 'Т.4 (ЗТВ)'),
              buildDialogTextField(base, 'Твердость (осн.) — устар.'),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена')),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Добавить')),
        ],
      ),
    );

    if (ok == true && weld.text.trim().isNotEmpty) {
      final t = HardnessTest(weldNumber: weld.text.trim());
      t.location = weld.text.trim();
      t.areaNumber = area.text.trim().isEmpty ? null : area.text.trim();
      t.pointNumber = t.areaNumber ?? weld.text.trim();
      final xVal = double.tryParse(xPercent.text.trim().replaceAll(',', '.'));
      final yVal = double.tryParse(yPercent.text.trim().replaceAll(',', '.'));
      t.xPercent = (xVal != null && xVal >= 0 && xVal <= 100) ? xVal : null;
      t.yPercent = (yVal != null && yVal >= 0 && yVal <= 100) ? yVal : null;
      t.allowedHardnessBase =
          allowedBase.text.trim().isEmpty ? null : allowedBase.text.trim();
      t.allowedHardnessWeld =
          allowedWeld.text.trim().isEmpty ? null : allowedWeld.text.trim();
      t.hardnessBaseT1 = baseT1.text.trim().isEmpty
          ? (base.text.trim().isEmpty ? null : base.text.trim())
          : baseT1.text.trim();
      t.hardnessBaseT5 =
          baseT5.text.trim().isEmpty ? t.hardnessBaseT1 : baseT5.text.trim();
      t.hardnessWeld = w.text.trim().isEmpty ? null : w.text.trim();
      t.hardnessHazT2 = hazT2.text.trim().isEmpty
          ? (haz.text.trim().isEmpty ? null : haz.text.trim())
          : hazT2.text.trim();
      t.hardnessHazT4 =
          hazT4.text.trim().isEmpty ? t.hardnessHazT2 : hazT4.text.trim();
      t.hardnessBase = t.hardnessBaseT1;
      t.hardnessHaz = t.hardnessHazT2;
      checklist.hardnessTests.add(t);
      onStateChanged();
    }
  }

  Future<void> _massAddHardnessZones(
    BuildContext context, {
    required String prefix,
    required int maxN,
  }) async {
    final countCtrl = TextEditingController(text: prefix == 'Т' ? '5' : '8');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface(context),
        title: Text('Участки $prefix',
            style: TextStyle(color: AppColors.onSurface(context))),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Создать участки $prefix с координатами на схеме (сетка). Макс. $maxN.',
              style:
                  TextStyle(color: AppColors.mutedText(context), fontSize: 13),
            ),
            const SizedBox(height: 12),
            buildDialogTextField(countCtrl, 'Количество'),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Создать')),
        ],
      ),
    );
    if (ok != true) return;
    final want = int.tryParse(countCtrl.text.trim()) ?? 0;
    if (want <= 0) return;
    final existing = checklist.hardnessTests.where((h) {
      final lab = (h.areaNumber ?? h.pointNumber ?? h.weldNumber).toUpperCase();
      return lab.startsWith(prefix) ||
          (prefix == 'Т' && lab.startsWith('T')) ||
          (prefix == 'У' && lab.startsWith('U'));
    }).length;
    final room = maxN - existing;
    if (room <= 0) return;
    final n = want > room ? room : want;
    final cols = n <= 4 ? n : (n > 12 ? 6 : 4);
    final rows = ((n + cols - 1) / cols).ceil();
    for (var i = 0; i < n; i++) {
      final idx = existing + i + 1;
      final col = i % cols;
      final row = i ~/ cols;
      final xp = 14.0 + 72.0 * ((col + 0.5) / cols);
      final yp = (prefix == 'Т' ? 18.0 : 28.0) + 50.0 * ((row + 0.5) / rows);
      final lab = '$prefix$idx';
      final t = HardnessTest(weldNumber: lab);
      t.areaNumber = lab;
      t.pointNumber = lab;
      t.location = lab;
      t.xPercent = double.parse(xp.toStringAsFixed(2));
      t.yPercent = double.parse(yp.toStringAsFixed(2));
      checklist.hardnessTests.add(t);
    }
    onStateChanged();
  }

  Future<void> _showWeldInspectionDialog(BuildContext context,
      {WeldInspection? editWeld, int? editIndex}) async {
    final weld = TextEditingController(text: editWeld?.weldNumber ?? '');
    final loc =
        TextEditingController(text: editWeld?.locationOnControlMap ?? '');
    final pvk = TextEditingController(text: editWeld?.pvkDefect ?? '');
    final uzk = TextEditingController(text: editWeld?.uzkDefect ?? '');
    final defectNumber =
        TextEditingController(text: editWeld?.defectNumber ?? '');
    final eqArea = TextEditingController(text: editWeld?.equivalentArea ?? '');
    final depth = TextEditingController(text: editWeld?.depth ?? '');
    final length = TextEditingController(text: editWeld?.length ?? '');
    String controlMethod = editWeld?.controlMethod?.toUpperCase() ?? 'MPK';
    String character = editWeld?.character ?? '';
    final xPercent = TextEditingController(
        text: editWeld?.xPercent != null
            ? editWeld!.xPercent!.toStringAsFixed(1)
            : '');
    final yPercent = TextEditingController(
        text: editWeld?.yPercent != null
            ? editWeld!.yPercent!.toStringAsFixed(1)
            : '');
    String conclusion =
        editWeld?.conclusion ?? ChecklistConstants.weldConclusions.first;

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface(context),
        title: Text(
            editWeld != null
                ? 'Редактировать сварное соединение'
                : 'Сварное соединение',
            style: TextStyle(color: AppColors.onSurface(context))),
        content: StatefulBuilder(
          builder: (context, setInner) => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                buildDialogTextField(weld, 'Номер шва *'),
                buildDialogTextField(loc, 'Место на карте контроля'),
                DropdownButtonFormField<String>(
                  value: controlMethod,
                  decoration: InputDecoration(
                    labelText: 'Метод контроля (ЭПБ)',
                    labelStyle: TextStyle(color: AppColors.mutedText(context)),
                  ),
                  dropdownColor: AppColors.surface(context),
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                        value: 'MPK',
                        child: Text('МПК',
                            style: TextStyle(
                                color: AppColors.onSurface(context)))),
                    DropdownMenuItem(
                        value: 'UZK',
                        child: Text('УЗК',
                            style: TextStyle(
                                color: AppColors.onSurface(context)))),
                    DropdownMenuItem(
                        value: 'PVK',
                        child: Text('ПВК',
                            style: TextStyle(
                                color: AppColors.onSurface(context)))),
                    DropdownMenuItem(
                        value: 'VIK',
                        child: Text('ВИК',
                            style: TextStyle(
                                color: AppColors.onSurface(context)))),
                  ],
                  onChanged: editWeld?.schemeZoneId != null
                      ? null
                      : (v) => setInner(() => controlMethod = v ?? 'MPK'),
                ),
                buildDialogTextField(pvk, 'Дефект (ПВК/МК)'),
                buildDialogTextField(uzk, 'Дефект (УЗК)'),
                buildDialogTextField(defectNumber, 'Условный номер дефекта'),
                buildDialogTextField(eqArea, 'Эквивалентная площадь Sдеф, мм²',
                    keyboard: TextInputType.number),
                buildDialogTextField(depth, 'Глубина залегания Y, мм',
                    keyboard: TextInputType.number),
                buildDialogTextField(length, 'Протяжённость ΔL, мм',
                    keyboard: TextInputType.number),
                DropdownButtonFormField<String>(
                  value: (character == 'объёмный' || character == 'плоскостной')
                      ? character
                      : '',
                  decoration: InputDecoration(
                    labelText: 'Форма дефекта',
                    labelStyle: TextStyle(color: AppColors.mutedText(context)),
                  ),
                  dropdownColor: AppColors.surface(context),
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                        value: '',
                        child: Text('не указана',
                            style: TextStyle(
                                color: AppColors.mutedText(context)))),
                    DropdownMenuItem(
                        value: 'объёмный',
                        child: Text('объёмный',
                            style: TextStyle(
                                color: AppColors.onSurface(context)))),
                    DropdownMenuItem(
                        value: 'плоскостной',
                        child: Text('плоскостной',
                            style: TextStyle(
                                color: AppColors.onSurface(context)))),
                  ],
                  onChanged: (v) => setInner(() => character = v ?? ''),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: buildDialogTextField(xPercent, 'X % на схеме',
                          keyboard: TextInputType.number),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: buildDialogTextField(yPercent, 'Y % на схеме',
                          keyboard: TextInputType.number),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: conclusion,
                  decoration: InputDecoration(
                    labelText: 'Заключение',
                    labelStyle: TextStyle(color: AppColors.mutedText(context)),
                    enabledBorder: OutlineInputBorder(
                        borderSide:
                            BorderSide(color: AppColors.border(context))),
                    focusedBorder: const OutlineInputBorder(
                        borderSide: BorderSide(color: Colors.blue)),
                  ),
                  dropdownColor: AppColors.surface(context),
                  isExpanded: true,
                  items: ChecklistConstants.weldConclusions
                      .map((c) => DropdownMenuItem(
                          value: c,
                          child: Text(c,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: AppColors.onSurface(context)))))
                      .toList(),
                  onChanged: (v) =>
                      setInner(() => conclusion = v ?? conclusion),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена')),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(editWeld != null ? 'Сохранить' : 'Добавить')),
        ],
      ),
    );

    if (ok == true && weld.text.trim().isNotEmpty) {
      final w = editWeld ?? WeldInspection(weldNumber: weld.text.trim());
      w.weldNumber = weld.text.trim();
      w.locationOnControlMap = loc.text.trim().isEmpty ? null : loc.text.trim();
      w.controlMethod = controlMethod;
      w.pvkDefect = pvk.text.trim().isEmpty ? null : pvk.text.trim();
      w.uzkDefect = uzk.text.trim().isEmpty ? null : uzk.text.trim();
      w.defectNumber =
          defectNumber.text.trim().isEmpty ? null : defectNumber.text.trim();
      w.equivalentArea = eqArea.text.trim().isEmpty ? null : eqArea.text.trim();
      w.depth = depth.text.trim().isEmpty ? null : depth.text.trim();
      w.length = length.text.trim().isEmpty ? null : length.text.trim();
      w.character = character.isEmpty ? null : character;
      w.defectDescription = controlMethod == 'UZK'
          ? (w.uzkDefect ?? 'дефектов не обнаружено')
          : (w.pvkDefect ?? 'дефектов не обнаружено');
      w.conclusion = conclusion;
      final xVal = double.tryParse(xPercent.text.trim().replaceAll(',', '.'));
      final yVal = double.tryParse(yPercent.text.trim().replaceAll(',', '.'));
      w.xPercent = (xVal != null && xVal >= 0 && xVal <= 100) ? xVal : null;
      w.yPercent = (yVal != null && yVal >= 0 && yVal <= 100) ? yVal : null;
      if (editIndex != null) {
        checklist.weldInspections[editIndex] = w;
      } else {
        checklist.weldInspections.add(w);
      }
      onStateChanged();
    }
  }
}
