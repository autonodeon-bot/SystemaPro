import 'package:printing/printing.dart';
import '../theme/app_colors.dart';
import '../widgets/inspection/inspection_section_navigator.dart';
import '../data/report_field_schema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart' as intl;
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:http/http.dart' as http;
import '../services/auth_service.dart';
import '../models/vessel_geometry.dart';
import '../services/inspection_archive_service.dart';
import 'package:path/path.dart' as Path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../models/equipment.dart';
import '../models/assignment.dart';
import '../data/technical_report_form_registry.dart';
import '../data/inspection_form_profiles.dart';
import '../models/vessel_checklist.dart';
import '../models/compressor_checklist.dart';
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../services/inspection_resume.dart';
import '../services/location_service.dart';
import '../services/auto_save_service.dart';
import '../services/database_service.dart';
import '../services/photo_annotation_service.dart';
import '../services/image_resize_service.dart';
import '../services/last_values_service.dart';
import '../services/checklist_pdf_service.dart';
import '../services/inspection_validation_service.dart';
import '../data/checklist_constants.dart';
import '../widgets/inspection/inspection_form_fields.dart';
import '../widgets/inspection/inspection_general_info_section.dart';
import '../widgets/inspection/inspection_documents_section.dart';
import '../widgets/inspection/inspection_survey_card_section.dart';
import '../widgets/inspection/inspection_checks_section.dart';
import '../widgets/inspection/inspection_safety_devices_section.dart';
import '../widgets/inspection/inspection_measurements_section.dart';
import '../widgets/inspection/inspection_defects_section.dart';
import '../widgets/inspection/inspection_pipeline_extra_section.dart';
import '../widgets/inspection/inspection_crane_safety_section.dart';
import '../widgets/inspection/inspection_passport_section.dart';
import 'vessel_scheme_constructor_screen.dart';
import '../widgets/vessel_drawing.dart';
import '../widgets/inspection/inspection_conclusion_section.dart';
import '../widgets/inspection/inspection_report_fields_section.dart';
import '../widgets/inspection/inspection_profile_fields_section.dart';
import 'image_annotation_screen.dart';
import 'inspection_pdf_screen.dart';

class VesselInspectionScreen extends StatefulWidget {
  final Equipment equipment;
  final String? assignmentId;
  final String? existingInspectionId;
  final String? inspectionType;

  /// Форма технического отчёта (to-1, to-3, …).
  final String? reportFormId;

  /// Предзаполнение из шаблона обследования объекта.
  final Map<String, dynamic>? initialChecklistJson;
  final SyncService? syncService;
  final AutoSaveService? autoSaveService;
  final String? sourceRevision;

  const VesselInspectionScreen({
    super.key,
    required this.equipment,
    this.assignmentId,
    this.existingInspectionId,
    this.inspectionType,
    this.reportFormId,
    this.initialChecklistJson,
    this.syncService,
    this.autoSaveService,
    this.sourceRevision,
  });

  @override
  State<VesselInspectionScreen> createState() => _VesselInspectionScreenState();
}

class _VesselInspectionScreenState extends State<VesselInspectionScreen>
    with WidgetsBindingObserver {
  final _formKey = GlobalKey<FormBuilderState>();
  // Постраничная навигация (П.3.1)
  final _pageController = PageController();
  int _currentPage = 0;
  late TechnicalReportForm _reportForm;
  final ApiService _apiService = const ApiService();
  late final SyncService _syncService = widget.syncService ?? SyncService();
  final LocationService _locationService = LocationService();
  late final AutoSaveService _autoSaveService =
      widget.autoSaveService ?? AutoSaveService();
  final PhotoAnnotationService _photoAnnotationService =
      PhotoAnnotationService();
  final LastValuesService _lastValuesService = LastValuesService();
  bool _isSubmitting = false;
  bool _hasUnsavedChanges = false;
  bool _isAutoSaving = false;
  Future<bool>? _autoSaveInFlight;
  bool _autoSaveRequested = false;
  bool _forceAutoSaveRequested = false;
  bool _lastAutoSaveFailed = false;
  bool _isInitializing = true;
  String? _loadFailure;
  String? _sourceRevision;
  String? _inspectionId;
  String? _persistedContent;
  Map<String, double>? _gpsCoordinates;
  DateTime? _lastAutoSaveTime;
  int _formSeed = 0;
  Timer? _autoSaveTimer;
  int? _restorePageIndex;

  List<String> get _pageLabels => _reportForm.navigationLabels;

  /// Не final: при восстановлении черновика подменяем целиком (все поля).
  late VesselChecklist _checklist;

  bool get _isCompressor {
    final typeCode = widget.equipment.typeCode?.toUpperCase() ?? '';
    final typeName = widget.equipment.typeName?.toUpperCase() ?? '';
    return typeCode.contains('COMPRESSOR') ||
        typeCode.contains('КОМПРЕССОР') ||
        typeName.contains('COMPRESSOR') ||
        typeName.contains('КОМПРЕССОР');
  }

  /// Профиль UI по форме ТО (сосуд / трубопровод / ГПМ / резервуар / …).
  InspectionProfile get _inspectionProfile {
    final id = (_checklist.reportFormId ?? _reportForm.id).toLowerCase();
    return InspectionFormProfiles.forFormId(id);
  }

  bool get _requiresThickness =>
      {
        InspectionProfile.vessel,
        InspectionProfile.pipeline,
        InspectionProfile.tank,
        InspectionProfile.boiler
      }.contains(_inspectionProfile) ||
      _checklist.ndtMethods.any((m) =>
          m.toUpperCase().contains('UZT') || m.toUpperCase().contains('УЗТ'));

  bool get _isVesselReportForm =>
      InspectionFormProfiles.usesVesselSafetyDevices(_inspectionProfile);

  bool get _isPipelineReportForm =>
      InspectionFormProfiles.isPipeline(_inspectionProfile);

  bool get _isCraneReportForm =>
      InspectionFormProfiles.isCrane(_inspectionProfile);

  bool get _isGasSeparator {
    final typeCode = widget.equipment.typeCode?.toUpperCase() ?? '';
    final typeName = widget.equipment.typeName?.toUpperCase() ?? '';
    final attrs = widget.equipment.attributes ?? {};
    final objectType = (attrs['object_type'] ?? '').toString().toLowerCase();
    return typeCode.contains('GAS_SEPARATOR') ||
        typeCode.contains('GAS_SEP') ||
        typeName.contains('ГАЗОСЕПАРАТОР') ||
        objectType == 'gas_separator';
  }

  bool get _isUndergroundTank {
    final typeCode = widget.equipment.typeCode?.toUpperCase() ?? '';
    final typeName = widget.equipment.typeName?.toUpperCase() ?? '';
    final attrs = widget.equipment.attributes ?? {};
    final objectType = (attrs['object_type'] ?? '').toString().toLowerCase();
    final eqName = widget.equipment.name.toUpperCase();
    return typeCode.contains('UNDERGROUND_TANK') ||
        typeName.contains('ЁМКОСТ') ||
        typeName.contains('ЕМКОСТ') ||
        typeName.contains('ПОДЗЕМН') ||
        eqName.contains('ЁМКОСТ') ||
        eqName.contains('ЕМКОСТ') ||
        objectType == 'underground_tank';
  }

  bool get _isOilSettler {
    final typeCode = widget.equipment.typeCode?.toUpperCase() ?? '';
    final typeName = widget.equipment.typeName?.toUpperCase() ?? '';
    final attrs = widget.equipment.attributes ?? {};
    final objectType = (attrs['object_type'] ?? '').toString().toLowerCase();
    final eqName = widget.equipment.name.toUpperCase();
    return typeCode.contains('OIL_SETTLER') ||
        typeName.contains('ОТСТОЙНИК') ||
        eqName.contains('ОТСТОЙНИК') ||
        objectType == 'oil_settler';
  }

  String get _pressureEquipmentTypeCode {
    if (_isGasSeparator) return 'GAS_SEPARATOR';
    if (_isUndergroundTank) return 'UNDERGROUND_TANK';
    if (_isOilSettler) return 'OIL_SETTLER';
    return 'VESSEL';
  }

  File? _factoryPlatePhoto;
  File? _controlSchemeImage;
  List<String> _additionalObjectPhotos = [];

  final Map<String, String> _documentFiles = {};
  String? _questionnaireId;
  List<String> _selectedEquipmentIds = [];
  List<Map<String, String>> _manualVerificationEquipment = [];
  List<Map<String, dynamic>> _engineers = [];
  bool _loadingEngineers = false;
  bool _showAllEngineersList = false;
  final Map<String, Map<String, dynamic>> _selectedEngineerByMethod = {};
  List<Map<String, dynamic>> _opos = [];
  bool _loadingOpos = false;
  String? _selectedOpoId;
  List<String> _organizationOptions = [];
  List<String> _verificationEquipmentLabels = [];
  List<Map<String, dynamic>> _selectedVerificationDetails = [];

  final ImagePicker _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _inspectionId = widget.existingInspectionId;
    _sourceRevision = widget.sourceRevision;
    WidgetsBinding.instance.addObserver(this);
    try {
      final formId = widget.reportFormId ??
          TechnicalReportFormRegistry.suggestFormId(widget.equipment);
      _reportForm = TechnicalReportFormRegistry.getById(formId);

      _checklist = _isCompressor ? CompressorChecklist() : VesselChecklist();
      _checklist.inspectionType = widget.inspectionType;
      _checklist.reportFormId = _reportForm.id;
      _checklist.reportFormTitle = _reportForm.displayTitle;

      final docs = _reportForm.documents.isNotEmpty
          ? _reportForm.documents
          : ChecklistConstants.documents;
      for (var doc in docs) {
        _checklist.documents[doc['number']!] = false;
      }

      _prefillFromEquipment();
      _applyTemplateDefaults();
      final openingSaved =
          _inspectionId != null && widget.initialChecklistJson != null;
      if (openingSaved) {
        _checklist = _isCompressor
            ? CompressorChecklist.fromJson(widget.initialChecklistJson!)
            : VesselChecklist.fromJson(widget.initialChecklistJson!);
        _restoreSavedSelections(widget.initialChecklistJson!);
      }
      _ensureDocumentIdentity();

      Future.microtask(_loadEngineers);
      Future.microtask(_loadOpos);
      Future.microtask(_loadOrganizationOptions);
      Future.microtask(_getGpsCoordinates);
      Future.microtask(_startAutoSaveTimer);

      Future.microtask(() async {
        try {
          final restoredServer =
              !openingSaved && await _restoreServerInspection();
          final serverGeometry = _checklist.baseVesselScheme?.geometry;
          final hadLocal = await _loadLocalPendingIfExists();
          final localGeometry = _checklist.baseVesselScheme?.geometry;
          final pendingGeometry = hadLocal &&
              localGeometry != null &&
              (serverGeometry == null ||
                  serverGeometry['operation_id'] !=
                      localGeometry['operation_id']);
          updateShellPointNumbers(_checklist,
              baseRevision: pendingGeometry
                  ? localGeometry['base_revision'] as int?
                  : null);
          if (openingSaved || hadLocal || restoredServer)
            await _renderSavedGeometry();
          if (!hadLocal &&
              !openingSaved &&
              !restoredServer &&
              _inspectionId == null) {
            await _prefillFromPreviousInspections();
          }
          await _applyAssignmentMeta();
          await _prefillFromOpo();
          if ((openingSaved || restoredServer) && !hadLocal) {
            _persistedContent = inspectionContentSnapshot(_checklist.toJson());
          }
        } catch (error) {
          _loadFailure = 'Не удалось открыть сохранённые данные: $error';
        } finally {
          if (mounted) {
            setState(() => _isInitializing = false);
            final page = _restorePageIndex;
            if (page != null && page >= 0 && page < _pageLabels.length) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _pageController.hasClients) {
                  _pageController.jumpToPage(page);
                  setState(() => _currentPage = page);
                }
              });
            }
          }
        }
      });
    } catch (e) {
      _reportForm = TechnicalReportFormRegistry.getById('to-1');
      _checklist = VesselChecklist();
      _checklist.inspectionType = widget.inspectionType;
      _checklist.reportFormId = _reportForm.id;
      _checklist.reportFormTitle = _reportForm.displayTitle;
      for (var doc in ChecklistConstants.documents) {
        _checklist.documents[doc['number']!] = false;
      }
      print('Ошибка инициализации чек-листа: $e');
      _loadFailure = 'Не удалось прочитать сохранённое обследование: $e';
      _isInitializing = false;
    }
  }

  Future<File?> _loadSavedImage(String? path, String key) async {
    if (path == null || path.isEmpty) return null;
    final match = RegExp(
            r'^/(?:app/)?uploads/questionnaire_documents/([0-9a-fA-F-]{36})/([a-zA-Z0-9_.-]+\.(?:jpe?g|png|webp|JPG|JPEG|PNG|WEBP))$')
        .firstMatch(path);
    if (match == null) return File(path).existsSync() ? File(path) : null;
    final dir = await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/inspection_images/${match[1]}');
    final file = File('${folder.path}/${match[2]}');
    if (file.existsSync() && file.lengthSync() > 0) return file;
    try {
      final token = await AuthService().getToken();
      if (token == null || token.isEmpty) return null;
      final response = await http.get(
          Uri.parse(
              '${ApiService.baseUrl}/api/questionnaires/${match[1]}/documents/$key/download'),
          headers: {
            'Authorization': 'Bearer $token'
          }).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) return null;
      final codec =
          await ui.instantiateImageCodec(response.bodyBytes, targetWidth: 48);
      codec.dispose();
      await folder.create(recursive: true);
      await file.writeAsBytes(response.bodyBytes, flush: true);
      return file;
    } catch (_) {
      return null;
    }
  }

  /// Legacy drawings have a server photo even when no editable geometry exists.
  Future<void> _renderSavedGeometry() async {
    final raw = _checklist.baseVesselScheme?.geometry;
    _factoryPlatePhoto ??= await _loadSavedImage(
        _checklist.factoryPlatePhoto, 'factory_plate_photo');
    if (raw?['schema_version'] != 2) {
      _controlSchemeImage ??= await _loadSavedImage(
          _checklist.controlSchemeImage ??
              _checklist.baseVesselScheme?.imagePath,
          'control_scheme_image');
      return;
    }
    try {
      final model = VesselGeometry.load(raw);
      final dir = await getApplicationDocumentsDirectory();
      final folder = Directory('${dir.path}/vessel_saved_${_inspectionId}');
      await folder.create(recursive: true);
      for (final partId in <String?>[
        null,
        ...model.parts.map((p) => p['id'] as String)
      ]) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder)..scale(1.5);
        final size = vesselSheetSize(model);
        VesselDrawingPainter(VesselDrawingLayout(model, size, detail: partId))
            .paint(canvas, size);
        final picture = recorder.endRecording();
        final image = await picture.toImage(
            (size.width * 1.5).round(), (size.height * 1.5).round());
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('${folder.path}/${partId ?? 'overview'}.png');
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
        picture.dispose();
        if (partId == null) {
          _controlSchemeImage = file;
          _checklist.controlSchemeImage = file.path;
          _checklist.baseVesselScheme!.imagePath = file.path;
        } else {
          final doc = 'vessel_detail_$partId';
          _documentFiles[doc] = file.path;
          for (final view in raw!['views'] as List) {
            if (view['part_id'] == partId ||
                (view['kind'] == 'part_detail' &&
                    (view['part_ids'] as List?)?.firstOrNull == partId)) {
              view['image_path'] = file.path;
            }
          }
        }
      }
      syncVesselMeasurementProjection(_checklist);
      if (mounted) setState(() {});
      if (!_isInitializing) await _autoSaveDraft(force: true);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('Не удалось восстановить изображения схемы: $error')));
    }
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (_hasUnsavedChanges && !_isSubmitting) {
      try {
        _syncFormFieldsToChecklist();
      } catch (_) {}
      // fire-and-forget: данные уже в _checklist
      _autoSaveDraft();
    }
    _pageController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // paused — экран выкл / уход в фон; hidden — Flutter 3.13+
    // inactive не используем: срабатывает на клавиатуру/диалоги
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (!_isSubmitting) {
        try {
          _syncFormFieldsToChecklist();
        } catch (_) {}
        _autoSaveDraft(force: true);
      }
    }
  }

  // ====================================================================
  //  GPS / Таймеры
  // ====================================================================

  Future<void> _getGpsCoordinates() async {
    try {
      final coords = await _locationService.getLastKnownLocation();
      if (coords != null) {
        setState(() {
          _gpsCoordinates = coords;
        });
        if (_checklist.additionalData == null) {
          _checklist.additionalData = {};
        }
        _checklist.additionalData!['gps_coordinates'] = coords;
      }
    } catch (e) {
      print('Ошибка получения GPS координат: $e');
    }
  }

  void _startAutoSaveTimer() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && _hasUnsavedChanges && !_isSubmitting) {
        _autoSaveDraft();
      }
    });
  }

  // ====================================================================
  //  Автосохранение
  // ====================================================================

  /// Подтягивает в FormBuilder актуальные значения из модели (после пикеров / возврата на стр.1).
  void _patchFormFromChecklist() {
    final form = _formKey.currentState;
    if (form == null) return;

    void patch(String name, dynamic value) {
      if (!form.fields.containsKey(name)) return;
      final current = form.fields[name]!.value;
      if (current == value) return;
      // Не затираем уже введённый текст пустым значением из модели
      if (value == null || (value is String && value.trim().isEmpty)) {
        if (current != null && current.toString().trim().isNotEmpty) return;
      }
      form.fields[name]!.didChange(value);
    }

    patch('executors', _checklist.executors);
    patch('organization', _checklist.organization);
    final org = (_checklist.organization ?? '').trim();
    if (org.isNotEmpty) {
      if (_organizationOptions.contains(org)) {
        patch('organization_select', org);
      } else {
        patch('organization_custom', org);
      }
    }
    patch('vessel_name', _checklist.vesselName);
    patch('serial_number', _checklist.serialNumber);
    patch('reg_number', _checklist.regNumber);
    patch('manufacturer', _checklist.manufacturer);
    patch('manufacture_year', _checklist.manufactureYear);
    if (_selectedOpoId != null && _selectedOpoId!.isNotEmpty) {
      patch('opo_id', _selectedOpoId);
    }
    if (_checklist.inspectionDate != null &&
        _checklist.inspectionDate!.trim().isNotEmpty) {
      try {
        patch('inspection_date', DateTime.parse(_checklist.inspectionDate!));
      } catch (_) {}
    }
  }

  /// Переносит значения видимых/живых полей FormBuilder в модель чек-листа.
  void _syncFormFieldsToChecklist() {
    final form = _formKey.currentState;
    if (form == null) return;
    form.save();
    final values = Map<String, dynamic>.from(form.value);

    String? asStr(dynamic v) {
      if (v == null) return null;
      final s = v.toString();
      return s;
    }

    bool? asYesNo(dynamic v) {
      if (v == null) return null;
      final s = v.toString().toLowerCase();
      if (s == 'yes' || s == 'true' || s == 'да') return true;
      if (s == 'no' || s == 'false' || s == 'нет') return false;
      return null;
    }

    /// Не затираем уже заполненное в модели пустым значением из формы
    /// (типичный кейс: пикер исполнителей пишет в checklist, а FormBuilder ещё пуст).
    void setStrPreferNonEmpty(
        String? formVal, void Function(String?) assign, String? current) {
      if (formVal == null) return;
      if (formVal.trim().isEmpty) {
        if (current == null || current.trim().isEmpty) {
          assign(formVal);
        }
        return;
      }
      assign(formVal);
    }

    if (values.containsKey('executors')) {
      setStrPreferNonEmpty(
        asStr(values['executors']),
        (v) => _checklist.executors = v,
        _checklist.executors,
      );
    }
    if (values.containsKey('organization')) {
      setStrPreferNonEmpty(
        asStr(values['organization']),
        (v) => _checklist.organization = v,
        _checklist.organization,
      );
    }
    if (values.containsKey('organization_custom')) {
      setStrPreferNonEmpty(
        asStr(values['organization_custom']),
        (v) => _checklist.organization = v,
        _checklist.organization,
      );
    }
    if (values.containsKey('organization_select')) {
      setStrPreferNonEmpty(
        asStr(values['organization_select']),
        (v) => _checklist.organization = v,
        _checklist.organization,
      );
    }
    if (values.containsKey('vessel_name')) {
      _checklist.vesselName = asStr(values['vessel_name']);
    }
    if (values.containsKey('serial_number')) {
      _checklist.serialNumber = asStr(values['serial_number']);
    }
    if (values.containsKey('reg_number')) {
      _checklist.regNumber = asStr(values['reg_number']);
    }
    if (values.containsKey('manufacturer')) {
      _checklist.manufacturer = asStr(values['manufacturer']);
    }
    if (values.containsKey('manufacture_year')) {
      _checklist.manufactureYear = asStr(values['manufacture_year']);
    }
    if (values.containsKey('conclusion')) {
      _checklist.conclusion = asStr(values['conclusion']);
    }

    final dateVal = values['inspection_date'];
    if (dateVal is DateTime) {
      _checklist.inspectionDate = dateVal.toIso8601String();
    } else if (dateVal != null) {
      final parsed = DateTime.tryParse(dateVal.toString());
      if (parsed != null) {
        _checklist.inspectionDate = parsed.toIso8601String();
      }
    }

    if (!_isCompressor) {
      if (values.containsKey('diameter')) {
        _checklist.diameter = asStr(values['diameter']);
      }
      if (values.containsKey('working_pressure')) {
        _checklist.workingPressure = asStr(values['working_pressure']);
      }
      if (values.containsKey('wall_thickness')) {
        _checklist.wallThickness = asStr(values['wall_thickness']);
      }
      if (values.containsKey('purpose')) {
        _checklist.purpose = asStr(values['purpose']);
      }
      if (values.containsKey('commissioning_year')) {
        _checklist.commissioningYear = asStr(values['commissioning_year']);
      }
      if (values.containsKey('design_pressure')) {
        _checklist.designPressure = asStr(values['design_pressure']);
      }
      if (values.containsKey('test_pressure')) {
        _checklist.testPressure = asStr(values['test_pressure']);
      }
      if (values.containsKey('working_temperature')) {
        _checklist.workingTemperature = asStr(values['working_temperature']);
      }
      if (values.containsKey('design_temperature')) {
        _checklist.designTemperature = asStr(values['design_temperature']);
      }
      if (values.containsKey('working_medium')) {
        _checklist.workingMedium = asStr(values['working_medium']);
      }
      if (values.containsKey('medium_characteristics')) {
        _checklist.mediumCharacteristics =
            asStr(values['medium_characteristics']);
      }
      if (values.containsKey('vessel_group')) {
        _checklist.vesselGroup = asStr(values['vessel_group']);
      }
      if (values.containsKey('medium_group')) {
        _checklist.mediumGroup = asStr(values['medium_group']);
      }
      if (values.containsKey('corrosion_allowance')) {
        _checklist.corrosionAllowance = asStr(values['corrosion_allowance']);
      }
      if (values.containsKey('previous_inspection_result')) {
        _checklist.previousInspectionResult =
            asStr(values['previous_inspection_result']);
      }
      if (values.containsKey('designation')) {
        _checklist.designation = asStr(values['designation']);
      }
      if (values.containsKey('hazard_class')) {
        _checklist.hazardClass = asStr(values['hazard_class']);
      }
      if (values.containsKey('explosion_hazard')) {
        _checklist.explosionHazard = asStr(values['explosion_hazard']);
      }
      if (values.containsKey('fire_hazard')) {
        _checklist.fireHazard = asStr(values['fire_hazard']);
      }
      if (values.containsKey('connection_scheme')) {
        _checklist.connectionScheme = asStr(values['connection_scheme']);
      }
      if (values.containsKey('climatic_version')) {
        _checklist.climaticVersion = asStr(values['climatic_version']);
      }
      if (values.containsKey('empty_mass')) {
        _checklist.emptyMass = asStr(values['empty_mass']);
      }
      if (values.containsKey('load_cycles')) {
        _checklist.loadCycles = asStr(values['load_cycles']);
      }
      if (values.containsKey('service_life')) {
        _checklist.serviceLife = asStr(values['service_life']);
      }
      if (values.containsKey('tech_card_number')) {
        _checklist.techCardNumber = asStr(values['tech_card_number']);
      }
      if (values.containsKey('calculation_result')) {
        _checklist.calculationResult = asStr(values['calculation_result']);
      }
      if (values.containsKey('technical_state')) {
        _checklist.technicalState = asStr(values['technical_state']);
      }
      if (values.containsKey('documentation_conclusion')) {
        _checklist.documentationConclusion =
            asStr(values['documentation_conclusion']);
      }
      if (values.containsKey('operational_conclusion')) {
        _checklist.operationalConclusion =
            asStr(values['operational_conclusion']);
      }
      if (values.containsKey('matches_drawing')) {
        _checklist.matchesDrawing = asYesNo(values['matches_drawing']);
      }
      if (values.containsKey('has_thermal_insulation')) {
        _checklist.hasThermalInsulation =
            asYesNo(values['has_thermal_insulation']);
      }
      if (values.containsKey('anticorrosion_coating')) {
        _checklist.anticorrosionCoatingState =
            asStr(values['anticorrosion_coating']);
      }
      if (values.containsKey('support_state')) {
        _checklist.supportState = asStr(values['support_state']);
      }
      if (values.containsKey('fasteners_state')) {
        _checklist.fastenersState = asStr(values['fasteners_state']);
      }
      if (values.containsKey('has_flange_misalignment')) {
        _checklist.hasFlangeMisalignment =
            asYesNo(values['has_flange_misalignment']);
      }
      if (values.containsKey('has_nozzle_misalignment')) {
        _checklist.hasNozzleMisalignment =
            asYesNo(values['has_nozzle_misalignment']);
      }
      if (values.containsKey('has_vessel_repairs')) {
        _checklist.hasVesselRepairs = asYesNo(values['has_vessel_repairs']);
      }
      if (values.containsKey('has_tpa_repairs')) {
        _checklist.hasTpaRepairs = asYesNo(values['has_tpa_repairs']);
      }
      if (values.containsKey('internal_devices_state')) {
        _checklist.internalDevicesState =
            asStr(values['internal_devices_state']);
      }
      if (values.containsKey('has_local_deformations')) {
        _checklist.hasLocalDeformations =
            asYesNo(values['has_local_deformations']);
      }
      if (values.containsKey('has_external_defects')) {
        _checklist.hasExternalDefects = asYesNo(values['has_external_defects']);
      }
      if (values.containsKey('has_internal_defects')) {
        _checklist.hasInternalDefects = asYesNo(values['has_internal_defects']);
      }
      if (values.containsKey('has_armature_defects')) {
        _checklist.hasArmatureDefects = asYesNo(values['has_armature_defects']);
      }
    } else if (_checklist is CompressorChecklist) {
      final c = _checklist as CompressorChecklist;
      if (values.containsKey('compressor_type')) {
        c.compressorType = asStr(values['compressor_type']);
      }
      if (values.containsKey('power_rating')) {
        c.powerRating = asStr(values['power_rating']) ?? c.powerRating;
      }
      if (values.containsKey('pressure_ratio')) {
        c.pressureRatio = asStr(values['pressure_ratio']) ?? c.pressureRatio;
      }
      if (values.containsKey('flow_rate')) {
        c.flowRate = asStr(values['flow_rate']) ?? c.flowRate;
      }
      if (values.containsKey('rotation_speed')) {
        c.rotationSpeed = asStr(values['rotation_speed']) ?? c.rotationSpeed;
      }
      if (values.containsKey('number_of_stages')) {
        c.numberOfStages =
            asStr(values['number_of_stages']) ?? c.numberOfStages;
      }
    }

    _checklist.additionalData ??= <String, dynamic>{};
    _checklist.additionalData!['current_page'] = _currentPage;
  }

  Future<bool> _autoSaveDraft({bool force = false}) {
    if (_isInitializing || _loadFailure != null) return Future.value(false);
    _autoSaveRequested = true;
    _forceAutoSaveRequested = _forceAutoSaveRequested || force;
    return _autoSaveInFlight ??= _drainAutoSaves();
  }

  Future<bool> _drainAutoSaves() async {
    _isAutoSaving = true;
    var saved = false;
    try {
      while (_autoSaveRequested) {
        final force = _forceAutoSaveRequested;
        _autoSaveRequested = false;
        _forceAutoSaveRequested = false;
        _lastAutoSaveFailed = false;
        saved = await _writeAutoSaveDraft(force: force);
        // Finish a later page revision before callers are told saving is done.
        // A storage error returns control without an endless retry loop.
        if (!saved && !_lastAutoSaveFailed && _hasUnsavedChanges) {
          _autoSaveRequested = true;
          _forceAutoSaveRequested = true;
        }
      }
      return saved;
    } finally {
      _isAutoSaving = false;
      _autoSaveInFlight = null;
    }
  }

  Future<bool> _writeAutoSaveDraft({bool force = false}) async {
    if (_isInitializing || _loadFailure != null) return false;
    if (!force && !_hasUnsavedChanges) return true;

    try {
      await _refreshSavedIdentity();
      _syncFormFieldsToChecklist();

      final inspectionDateStr = _resolveInspectionDateIso();

      _syncManualEquipmentToChecklist();
      _syncObjectPhotosToChecklist();
      _checklist.additionalData ??= <String, dynamic>{};
      _checklist.additionalData!['current_page'] = _currentPage;

      final checklistData = _checklist.toJson();
      final contentSnapshot = inspectionContentSnapshot(checklistData);
      if (_persistedContent == contentSnapshot) {
        _hasUnsavedChanges = false;
        return true;
      }
      final savedSnapshot = json.encode(checklistData);
      checklistData['gps_coordinates'] = _gpsCoordinates;

      await _autoSaveService.saveDraft(
        equipmentId: widget.equipment.id,
        checklistData: checklistData,
        assignmentId: widget.assignmentId,
        inspectionId: _inspectionId,
        sourceRevision: _sourceRevision,
      );

      await _syncService.saveInspectionOffline(
        inspectionId: _inspectionId,
        sourceRevision: _sourceRevision,
        equipmentId: widget.equipment.id,
        checklist: _checklist,
        conclusion: _checklist.conclusion,
        inspectionDate: inspectionDateStr,
        documentFiles: _documentFiles,
        assignmentId: widget.assignmentId,
        verificationEquipmentIds: _selectedEquipmentIds,
        status: 'DRAFT',
      );
      _persistedContent = contentSnapshot;

      if (mounted) {
        _syncFormFieldsToChecklist();
        setState(() {
          _hasUnsavedChanges =
              json.encode(_checklist.toJson()) != savedSnapshot;
          _lastAutoSaveTime = DateTime.now();
        });
      } else {
        _hasUnsavedChanges = false;
        _lastAutoSaveTime = DateTime.now();
      }
      print('Черновик автоматически сохранен');
      return !_hasUnsavedChanges;
    } catch (e) {
      _lastAutoSaveFailed = true;
      print('Ошибка автосохранения черновика: $e');
      return false;
    }
  }

  // ====================================================================
  //  Загрузка данных (ОПО, инженеры, черновики)
  // ====================================================================

  Future<void> _loadOpos() async {
    if (widget.equipment.opoId != null && widget.equipment.opoId!.isNotEmpty) {
      _selectedOpoId = widget.equipment.opoId;
      return;
    }

    setState(() => _loadingOpos = true);
    try {
      var opos = await _syncService.getOfflineOpos();

      if (opos.isEmpty) {
        try {
          String? enterpriseId;
          if (widget.assignmentId != null) {
            try {
              final assignments = await _apiService.getAssignments();
              final assignment = assignments.firstWhere(
                (a) => a.id == widget.assignmentId,
                orElse: () => assignments.first,
              );
              enterpriseId = assignment.enterpriseId;
            } catch (_) {}
          }

          if (enterpriseId != null && enterpriseId.isNotEmpty) {
            opos = await _apiService.getOposByEnterprise(enterpriseId);
            await _syncService.saveOposOffline(opos);
          } else {
            opos = await _apiService.getOpos();
            await _syncService.saveOposOffline(opos);
          }
        } catch (_) {}
      }

      if (!mounted) return;
      String? lastOpoId;
      if (_selectedOpoId == null || _selectedOpoId!.isEmpty) {
        try {
          final prefs = await SharedPreferences.getInstance();
          lastOpoId = prefs.getString('last_opo_id');
        } catch (_) {}
      }
      setState(() {
        _opos = opos;
        _loadingOpos = false;
        if ((_selectedOpoId == null || _selectedOpoId!.isEmpty) &&
            lastOpoId != null &&
            lastOpoId.isNotEmpty &&
            opos.any((o) => (o['id'] as String? ?? '') == lastOpoId)) {
          _selectedOpoId = lastOpoId;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingOpos = false);
    }
  }

  Future<void> _loadEngineers() async {
    setState(() => _loadingEngineers = true);
    try {
      var engineers = await _syncService.getOfflineEngineers();

      try {
        final freshEngineers = await _apiService.getEngineers();
        for (final eng in freshEngineers) {
          final quals = eng['qualifications'];
          if (quals is String) {
            try {
              eng['qualifications'] = json.decode(quals);
            } catch (_) {
              eng['qualifications'] = [];
            }
          }
        }
        await _syncService.saveEngineersOffline(freshEngineers);
        engineers = freshEngineers;
      } catch (_) {
        for (final eng in engineers) {
          final quals = eng['qualifications'];
          if (quals is String) {
            try {
              eng['qualifications'] = json.decode(quals);
            } catch (_) {
              eng['qualifications'] = [];
            }
          }
        }
      }

      if (!mounted) return;
      Map<String, String> lastEngineersByMethod = {};
      try {
        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getString('last_engineers_by_method');
        if (saved != null && saved.isNotEmpty) {
          final decoded = json.decode(saved) as Map<String, dynamic>?;
          if (decoded != null) {
            for (final e in decoded.entries) {
              final id = e.value?.toString();
              if (id != null && id.isNotEmpty) {
                lastEngineersByMethod[e.key] = id;
              }
            }
          }
        }
      } catch (_) {}
      try {
        final last = await _lastValuesService.load();
        if ((_checklist.organization == null ||
                _checklist.organization!.trim().isEmpty) &&
            (last['organization']?.isNotEmpty ?? false)) {
          _checklist.organization = last['organization'];
        }
        if ((_checklist.executors == null ||
                _checklist.executors!.trim().isEmpty) &&
            (last['executors']?.isNotEmpty ?? false)) {
          _checklist.executors = last['executors'];
        }
      } catch (_) {}
      setState(() {
        // Сохраняем уже выбранных инженеров по id — иначе при подгрузке списка
        // с сервера выбор на 1-й странице «слетает».
        final prevSelectedIds = <String, String>{};
        for (final e in _selectedEngineerByMethod.entries) {
          final id = e.value['id']?.toString();
          if (id != null && id.isNotEmpty) {
            prevSelectedIds[e.key] = id;
          }
        }
        _engineers = engineers;
        _loadingEngineers = false;
        _selectedEngineerByMethod.clear();
        for (final ie in _checklist.inspectionEngineers) {
          final match = engineers.firstWhere(
            (e) => e['id']?.toString() == ie.engineerId,
            orElse: () => <String, dynamic>{},
          );
          _selectedEngineerByMethod[ie.method] =
              match.isNotEmpty ? match : _savedEngineerChoice(ie);
        }
        for (final entry in lastEngineersByMethod.entries) {
          final method = entry.key;
          final id = entry.value;
          if (_selectedEngineerByMethod.containsKey(method)) continue;
          final match = engineers.firstWhere(
            (e) => e['id']?.toString() == id,
            orElse: () => <String, dynamic>{},
          );
          if (match.isNotEmpty) {
            _selectedEngineerByMethod[method] = match;
          }
        }
        for (final entry in prevSelectedIds.entries) {
          final method = entry.key;
          final id = entry.value;
          if (_selectedEngineerByMethod.containsKey(method)) continue;
          final match = engineers.firstWhere(
            (e) => e['id']?.toString() == id,
            orElse: () => <String, dynamic>{},
          );
          if (match.isNotEmpty) {
            _selectedEngineerByMethod[method] = match;
          }
        }
        _updateInspectionEngineers();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingEngineers = false);
    }
  }

  Future<void> _loadOrganizationOptions() async {
    try {
      final enterprises = await _apiService.getHierarchyEnterprises();
      final options = <String>[];
      for (final ent in enterprises) {
        final entId = ent['id']?.toString() ?? '';
        final entName = ent['name']?.toString().trim() ?? '';
        if (entId.isEmpty) continue;
        final branches = await _apiService.getHierarchyBranches(entId);
        if (branches.isEmpty && entName.isNotEmpty) {
          options.add(entName);
          continue;
        }
        for (final br in branches) {
          final brName = br['name']?.toString().trim() ?? '';
          final workshops = await _apiService.getHierarchyWorkshops(
            br['id']?.toString() ?? '',
          );
          if (workshops.isEmpty) {
            options.add('$entName / $brName');
          } else {
            for (final ws in workshops) {
              final wsName = ws['name']?.toString().trim() ?? '';
              options.add('$entName / $brName / $wsName');
            }
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _organizationOptions = options.toSet().toList()..sort();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        try {
          _patchFormFromChecklist();
        } catch (_) {}
      });
    } catch (e) {
      print('Ошибка загрузки организаций: $e');
    }
  }

  Future<void> _refreshVerificationLabels() async {
    if (_selectedEquipmentIds.isEmpty) {
      if (mounted)
        setState(() {
          _verificationEquipmentLabels = [];
          _selectedVerificationDetails = [];
        });
      return;
    }
    try {
      var list = await _syncService.getOfflineVerificationEquipment();
      if (list.isEmpty) {
        list = await _apiService.getVerificationEquipment(isActive: true);
      }
      final labels = <String>[];
      final details = <Map<String, dynamic>>[];
      for (final id in _selectedEquipmentIds) {
        Map<String, dynamic>? match;
        for (final e in list) {
          if (e['id']?.toString() == id) {
            match = e;
            break;
          }
        }
        if (match != null) {
          details.add(match);
          final name =
              (match['name'] ?? match['equipment_name'] ?? id).toString();
          labels.add(name);
        } else {
          details.add({'id': id, 'name': 'Прибор $id'});
          labels.add('Прибор $id');
        }
      }
      if (mounted)
        setState(() {
          _verificationEquipmentLabels = labels;
          _selectedVerificationDetails = details;
        });
    } catch (_) {
      if (mounted) {
        setState(() => _verificationEquipmentLabels =
            _selectedEquipmentIds.map((id) => 'Прибор $id').toList());
      }
    }
  }

  void _restoreSavedSelections(Map<String, dynamic> data) {
    _selectedEngineerByMethod.clear();
    for (final engineer in _checklist.inspectionEngineers) {
      final match = _engineers
          .where((e) => e['id']?.toString() == engineer.engineerId)
          .firstOrNull;
      _selectedEngineerByMethod[engineer.method] =
          match ?? _savedEngineerChoice(engineer);
    }
    final extra =
        data['additional_data'] is Map ? data['additional_data'] as Map : {};
    final manual = extra['manual_verification_equipment'];
    if (manual is List) {
      _manualVerificationEquipment = manual
          .whereType<Map>()
          .map((item) => item.map((key, value) =>
              MapEntry(key.toString(), value?.toString() ?? '')))
          .toList();
    }
    final ids = data['verification_equipment_ids'] ??
        extra['verification_equipment_ids'];
    if (ids is List)
      _selectedEquipmentIds = ids.map((id) => id.toString()).toList();
    final photos = extra['object_photos'];
    if (photos is List)
      _additionalObjectPhotos = photos.map((item) => item.toString()).toList();
    final files = data['document_files'];
    if (files is Map) {
      _documentFiles.clear();
      for (final entry in files.entries) {
        final value = entry.value;
        final file =
            value is Map ? value['file_path']?.toString() : value?.toString();
        if (file != null && file.isNotEmpty)
          _documentFiles[entry.key.toString()] = file;
      }
    }
    final plate = _checklist.factoryPlatePhoto;
    if (plate != null && File(plate).existsSync())
      _factoryPlatePhoto = File(plate);
    final scheme = _checklist.controlSchemeImage;
    if (scheme != null && File(scheme).existsSync())
      _controlSchemeImage = File(scheme);
  }

  void _ensureDocumentIdentity() {
    _checklist.additionalData ??= <String, dynamic>{};
    _checklist.additionalData!
        .putIfAbsent('_client_document_id', () => const Uuid().v4());
  }

  Future<void> _refreshSavedIdentity() async {
    _ensureDocumentIdentity();
    final documentId =
        _checklist.additionalData!['_client_document_id'].toString();
    final saved = await _syncService.getCachedDocument(documentId) ??
        await _syncService.getCachedInspection(
            equipmentId: widget.equipment.id,
            assignmentId: widget.assignmentId,
            reportFormId: _checklist.reportFormId,
            inspectionId: _inspectionId);
    if (saved != null &&
        (_inspectionId == null || _inspectionId == saved['inspection_id'])) {
      _inspectionId = saved['inspection_id']?.toString();
      _sourceRevision = saved['source_revision']?.toString() ?? _sourceRevision;
    }
  }

  Future<bool> _restoreServerInspection() async {
    if (_inspectionId == null && widget.assignmentId == null) return false;
    Map<String, dynamic>? saved;
    try {
      saved = await _syncService.getCachedInspection(
          equipmentId: widget.equipment.id,
          assignmentId: widget.assignmentId,
          reportFormId: _checklist.reportFormId,
          inspectionId: _inspectionId);
    } catch (_) {/* A missing local cache must not hide the server copy. */}
    try {
      final records = await _apiService.getInspections(widget.equipment.id);
      final remote = inspectionToResume(records,
          inspectionId: _inspectionId,
          assignmentId: widget.assignmentId,
          reportFormId: _checklist.reportFormId);
      if (remote != null) {
        saved = {
          ...remote,
          'inspection_id': remote['id'],
          'source_revision': remote['revision']
        };
        await _syncService.cacheInspection(saved);
      }
    } catch (error) {
      if (saved == null && _inspectionId != null) rethrow;
    }
    if (saved == null || saved['data'] is! Map) {
      if (_inspectionId != null)
        throw StateError(
            'Сохранённое обследование не найдено. Пустая форма не будет записана поверх него.');
      return false;
    }
    final data = Map<String, dynamic>.from(saved['data']);
    _inspectionId = saved['inspection_id']?.toString();
    _sourceRevision = saved['source_revision']?.toString();
    _checklist = _isCompressor
        ? CompressorChecklist.fromJson(data)
        : VesselChecklist.fromJson(data);
    _ensureDocumentIdentity();
    _reportForm = TechnicalReportFormRegistry.getById(
        _checklist.reportFormId ?? _reportForm.id);
    _restoreSavedSelections(data);
    _formSeed++;
    return true;
  }

  Future<bool> _loadLocalPendingIfExists() async {
    try {
      Map<String, dynamic>? pending =
          await _syncService.getLatestPendingInspection(
        equipmentId: widget.equipment.id,
        assignmentId: widget.assignmentId,
        reportFormId: _checklist.reportFormId,
        inspectionId: _inspectionId,
      );

      Map<String, dynamic>? data =
          (pending?['data'] as Map?)?.cast<String, dynamic>();

      // A newer autosave can exist when the subsequent queue write failed.
      final draft = await _autoSaveService.getDraftForEquipment(
        widget.equipment.id,
        assignmentId: widget.assignmentId,
        inspectionId: _inspectionId,
        reportFormId: _checklist.reportFormId,
      );
      final draftTime = DateTime.tryParse(draft?['saved_at']?.toString() ?? '');
      final queueTime =
          DateTime.tryParse(pending?['timestamp']?.toString() ?? '');
      if (data == null ||
          (draftTime != null &&
              queueTime != null &&
              draftTime.isAfter(queueTime))) {
        if (draft != null) {
          final draftAssignment = draft['assignment_id']?.toString();
          if (widget.assignmentId == null ||
              draftAssignment == null ||
              draftAssignment == widget.assignmentId) {
            final cd = draft['checklist_data'];
            if (cd is Map) {
              data = Map<String, dynamic>.from(cd);
              pending = {
                'data': data,
                'inspection_id':
                    draft['inspection_id'] ?? pending?['inspection_id'],
                'source_revision':
                    draft['source_revision'] ?? pending?['source_revision'],
                'verification_equipment_ids': data['additional_data'] is Map
                    ? (data['additional_data']
                        as Map)['verification_equipment_ids']
                    : null,
                'document_files': data['document_files'],
              };
            }
          }
        }
      }

      if (data == null) return false;
      _inspectionId = pending?['inspection_id']?.toString() ?? _inspectionId;
      _sourceRevision =
          pending?['source_revision']?.toString() ?? _sourceRevision;

      final equipmentType = data['equipment_type']?.toString();
      final isCompressor = equipmentType != null &&
          equipmentType.toUpperCase().contains('COMPRESSOR');

      final loadedChecklist = isCompressor
          ? CompressorChecklist.fromJson(data)
          : VesselChecklist.fromJson(data);

      final ve = pending?['verification_equipment_ids'];
      if (ve is List) {
        _selectedEquipmentIds =
            ve.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
      }
      final manualEqRaw = data['additional_data'] is Map
          ? (data['additional_data'] as Map)['manual_verification_equipment']
          : null;
      if (manualEqRaw is List) {
        _manualVerificationEquipment = manualEqRaw
            .whereType<Map>()
            .map((e) => <String, String>{
                  'name': (e['name'] ?? '').toString(),
                  'serial_number': (e['serial_number'] ?? '').toString(),
                  'verification_certificate_number':
                      (e['verification_certificate_number'] ?? '').toString(),
                  'next_verification_date':
                      (e['next_verification_date'] ?? '').toString(),
                })
            .where((e) =>
                e['name']!.isNotEmpty ||
                e['serial_number']!.isNotEmpty ||
                e['verification_certificate_number']!.isNotEmpty ||
                e['next_verification_date']!.isNotEmpty)
            .toList();
      }
      final objectPhotosRaw = data['additional_data'] is Map
          ? (data['additional_data'] as Map)['object_photos']
          : null;
      if (objectPhotosRaw is List) {
        _additionalObjectPhotos = objectPhotosRaw
            .map((e) => e?.toString() ?? '')
            .where((p) => p.trim().isNotEmpty)
            .toList();
      }

      final savedPage = data['additional_data'] is Map
          ? (data['additional_data'] as Map)['current_page']
          : null;
      if (savedPage is int) {
        _restorePageIndex = savedPage;
      } else if (savedPage != null) {
        _restorePageIndex = int.tryParse(savedPage.toString());
      }

      final docs = pending?['document_files'];
      if (docs is Map) {
        _documentFiles.clear();
        for (final entry in docs.entries) {
          final key = entry.key.toString();
          final val = entry.value;
          if (val is String) {
            _documentFiles[key] = val;
          } else if (val is Map) {
            final m = Map<String, dynamic>.from(val);
            final fp = m['file_path']?.toString();
            if (fp != null && fp.isNotEmpty) {
              _documentFiles[key] = fp;
            }
          }
        }
      }

      for (final docNum in VesselChecklist.multiDocumentNumbers) {
        if (_documentFiles.containsKey(docNum) &&
            !_documentFiles
                .containsKey(VesselChecklist.documentFileKey(docNum, 0))) {
          _documentFiles[VesselChecklist.documentFileKey(docNum, 0)] =
              _documentFiles[docNum]!;
        }
      }

      setState(() {
        // Полная подмена модели — иначе паспорт/таблицы/расчёт теряются
        final j = loadedChecklist.toJson();
        _checklist = isCompressor
            ? CompressorChecklist.fromJson(j)
            : VesselChecklist.fromJson(j);
        _ensureDocumentIdentity();
        _checklist.inspectionType =
            _checklist.inspectionType ?? widget.inspectionType;
        _checklist.reportFormId = _checklist.reportFormId ?? _reportForm.id;
        _checklist.reportFormTitle =
            _checklist.reportFormTitle ?? _reportForm.displayTitle;

        _selectedEngineerByMethod.clear();
        for (final ie in _checklist.inspectionEngineers) {
          final method = ie.method;
          final match = _engineers.firstWhere(
            (e) => e['id']?.toString() == ie.engineerId,
            orElse: () => {},
          );
          _selectedEngineerByMethod[method] =
              match.isNotEmpty ? match : _savedEngineerChoice(ie);
        }

        final fpPath = _checklist.factoryPlatePhoto?.trim() ?? '';
        if (fpPath.isNotEmpty && File(fpPath).existsSync()) {
          _factoryPlatePhoto = File(fpPath);
        } else {
          _factoryPlatePhoto = null;
        }
        final csPath = _checklist.controlSchemeImage?.trim() ?? '';
        if (csPath.isNotEmpty && File(csPath).existsSync()) {
          _controlSchemeImage = File(csPath);
        } else {
          _controlSchemeImage = null;
        }
        _formSeed++;
      });

      await _refreshVerificationLabels();
      return true;
    } catch (e) {
      print('Ошибка загрузки локальных данных: $e');
      rethrow;
    }
  }

  // ====================================================================
  //  Автозаполнение
  // ====================================================================

  /// Поля шаблона обследования — только если в чек-листе ещё пусто.
  void _applyTemplateDefaults() {
    final raw = widget.initialChecklistJson;
    if (raw == null || raw.isEmpty || _isCompressor) return;
    try {
      final tpl = VesselChecklist.fromJson(Map<String, dynamic>.from(raw));

      void mergeStr(
          String? from, void Function(String v) set, String? current) {
        if (from != null &&
            from.trim().isNotEmpty &&
            (current == null || current.trim().isEmpty)) {
          set(from.trim());
        }
      }

      mergeStr(tpl.purpose, (v) => _checklist.purpose = v, _checklist.purpose);
      mergeStr(
        tpl.organization,
        (v) => _checklist.organization = v,
        _checklist.organization,
      );
      mergeStr(
        tpl.previousInspectionResult,
        (v) => _checklist.previousInspectionResult = v,
        _checklist.previousInspectionResult,
      );
      mergeStr(tpl.workingMedium, (v) => _checklist.workingMedium = v,
          _checklist.workingMedium);
      mergeStr(tpl.constructionType, (v) => _checklist.constructionType = v,
          _checklist.constructionType);
      mergeStr(tpl.schemeIndex, (v) => _checklist.schemeIndex = v,
          _checklist.schemeIndex);
      mergeStr(tpl.volume, (v) => _checklist.volume = v, _checklist.volume);
      mergeStr(tpl.residualLifeText, (v) => _checklist.residualLifeText = v,
          _checklist.residualLifeText);

      void mergeNum(
          dynamic from, void Function(String v) set, String? current) {
        if (from != null && (current == null || current.trim().isEmpty)) {
          set(from.toString());
        }
      }

      mergeNum(raw['working_pressure'], (v) => _checklist.workingPressure = v,
          _checklist.workingPressure);
      mergeNum(raw['design_pressure'], (v) => _checklist.designPressure = v,
          _checklist.designPressure);
      mergeNum(raw['test_pressure'], (v) => _checklist.testPressure = v,
          _checklist.testPressure);
      mergeNum(raw['wall_thickness'], (v) => _checklist.wallThickness = v,
          _checklist.wallThickness);
      mergeNum(
          raw['diameter'], (v) => _checklist.diameter = v, _checklist.diameter);
      mergeNum(
          raw['corrosion_allowance'],
          (v) => _checklist.corrosionAllowance = v,
          _checklist.corrosionAllowance);
      mergeNum(
          raw['commissioning_year'],
          (v) => _checklist.commissioningYear = v,
          _checklist.commissioningYear);

      if (tpl.inspectionType != null && tpl.inspectionType!.isNotEmpty) {
        _checklist.inspectionType = tpl.inspectionType;
      }
      if (tpl.equipmentTypeCode != null && tpl.equipmentTypeCode!.isNotEmpty) {
        _checklist.equipmentTypeCode = tpl.equipmentTypeCode;
      }
      _checklist.includeOpoData = tpl.includeOpoData;

      void mergeList<T>(List<T> from, List<T> target) {
        if (from.isNotEmpty && target.isEmpty) {
          target.addAll(from);
        }
      }

      mergeList(tpl.vesselElements, _checklist.vesselElements);
      mergeList(tpl.heatTreatmentRecords, _checklist.heatTreatmentRecords);
      mergeList(tpl.hydraulicTestHistory, _checklist.hydraulicTestHistory);
      mergeList(tpl.ndtControlHistory, _checklist.ndtControlHistory);
      mergeList(tpl.repairHistory, _checklist.repairHistory);
      mergeList(tpl.fittingsAndInstruments, _checklist.fittingsAndInstruments);
      mergeList(tpl.hardnessTests, _checklist.hardnessTests);
      mergeList(tpl.weldInspections, _checklist.weldInspections);
      mergeList(tpl.thicknessMeasurements, _checklist.thicknessMeasurements);

      if (_checklist.calculationData == null && tpl.calculationData != null) {
        _checklist.calculationData =
            Map<String, dynamic>.from(tpl.calculationData!);
      }
    } catch (e) {
      debugPrint('Шаблон обследования: $e');
    }
  }

  /// Подтянуть договор/сроки/техкарту из задания (веб → мобильное → отчёт).
  Future<void> _applyAssignmentMeta() async {
    if (widget.assignmentId == null || widget.assignmentId!.isEmpty) return;
    try {
      Assignment? assignment;
      try {
        for (final a in await _syncService.getOfflineAssignments()) {
          if (a.id == widget.assignmentId) {
            assignment = a;
            break;
          }
        }
      } catch (_) {}
      if (assignment == null) {
        for (final a in await _apiService.getAssignments()) {
          if (a.id == widget.assignmentId) {
            assignment = a;
            break;
          }
        }
      }
      if (assignment == null || !mounted) return;
      final a = assignment;
      setState(() {
        void put(String? cur, String? next, void Function(String) set) {
          if ((cur == null || cur.isEmpty) && next != null && next.isNotEmpty) {
            set(next);
          }
        }

        put(_checklist.contractNumber, a.contractNumber,
            (v) => _checklist.contractNumber = v);
        put(_checklist.contractDate, a.contractDate,
            (v) => _checklist.contractDate = v);
        put(_checklist.workPeriodFrom, a.workPeriodFrom,
            (v) => _checklist.workPeriodFrom = v);
        put(_checklist.workPeriodTo, a.workPeriodTo,
            (v) => _checklist.workPeriodTo = v);
        put(_checklist.workBasis, a.workBasis, (v) => _checklist.workBasis = v);
        put(_checklist.techCardNumber, a.techCardNumber,
            (v) => _checklist.techCardNumber = v);
      });
    } catch (_) {}
  }

  void _prefillFromEquipment() {
    final attrs = widget.equipment.attributes ?? {};
    String? getAttr(String key) {
      final v = attrs[key];
      if (v == null) return null;
      final s = v.toString();
      return s.trim().isEmpty ? null : s.trim();
    }

    _checklist.vesselName = getAttr('vessel_name') ?? widget.equipment.name;
    _checklist.equipmentTypeCode = _pressureEquipmentTypeCode;
    _checklist.serialNumber = getAttr('serial_number') ??
        getAttr('factory_number') ??
        widget.equipment.serialNumber;
    _checklist.regNumber =
        getAttr('reg_number') ?? getAttr('registration_number');
    _checklist.inventoryNumber = getAttr('inventory_number') ??
        getAttr('inv_number') ??
        getAttr('equipment_inventory_number');
    _checklist.equipmentLocation = getAttr('equipment_location') ??
        getAttr('location') ??
        getAttr('installation_location');
    _checklist.manufacturer = getAttr('manufacturer');
    _checklist.manufactureYear = getAttr('manufacture_year');
    _checklist.organization =
        _checklist.organization ?? getAttr('organization');

    if (!_isCompressor) {
      _checklist.diameter = getAttr('diameter');
      _checklist.workingPressure = getAttr('working_pressure');
      _checklist.wallThickness = getAttr('wall_thickness');
      _checklist.purpose = getAttr('purpose') ??
          (_isGasSeparator
              ? 'сепарация нефти и попутного нефтяного газа'
              : _isUndergroundTank
                  ? 'слив нефти, нефтегазоводяной смеси из технологических трубопроводов и аппаратов'
                  : _isOilSettler
                      ? 'трехфазное разделение предварительно подготовленной нефти (нефтегазоводяной смеси)'
                      : null);
      _checklist.commissioningYear = getAttr('commissioning_year') ??
          widget.equipment.commissioningDate?.substring(0, 4);
      _checklist.designPressure = getAttr('design_pressure');
      _checklist.testPressure = getAttr('test_pressure');
      _checklist.workingTemperature = getAttr('working_temperature');
      _checklist.designTemperature = getAttr('design_temperature');
      _checklist.workingMedium = getAttr('working_medium');
      _checklist.mediumCharacteristics = getAttr('medium_characteristics');
      _checklist.vesselGroup = getAttr('vessel_group');
      _checklist.mediumGroup = getAttr('medium_group');
      _checklist.corrosionAllowance = getAttr('corrosion_allowance');
      _checklist.previousInspectionResult =
          getAttr('previous_inspection_result');
      final objectPhotosRaw = attrs['object_photos'];
      if (objectPhotosRaw is List) {
        _additionalObjectPhotos = objectPhotosRaw
            .map((e) => e?.toString() ?? '')
            .where((e) => e.trim().isNotEmpty)
            .toList();
        _syncObjectPhotosToChecklist();
      }
    } else {
      final compressorChecklist = _checklist as CompressorChecklist;
      compressorChecklist.compressorType = getAttr('compressor_type');
      compressorChecklist.powerRating = getAttr('power_rating');
      compressorChecklist.pressureRatio = getAttr('pressure_ratio');
      compressorChecklist.flowRate = getAttr('flow_rate');
      compressorChecklist.rotationSpeed = getAttr('rotation_speed');
      compressorChecklist.numberOfStages = getAttr('number_of_stages');
      compressorChecklist.coolingSystem = getAttr('cooling_system');
      compressorChecklist.lubricationSystem = getAttr('lubrication_system');
    }
  }

  Future<void> _prefillFromPreviousInspections() async {
    try {
      final inspections = await _apiService.getInspections(widget.equipment.id);
      if (inspections.isEmpty) return;

      Map<String, dynamic>? previousInspection;
      for (var insp in inspections) {
        if (insp['status'] == 'COMPLETED' || insp['status'] == 'SIGNED') {
          previousInspection = insp;
          break;
        }
      }
      if (previousInspection == null && inspections.isNotEmpty) {
        previousInspection = inspections.first;
      }
      if (previousInspection == null) return;

      final prevData = previousInspection['data'] as Map<String, dynamic>?;
      if (prevData == null) return;

      if (_checklist.organization == null || _checklist.organization!.isEmpty) {
        final org = prevData['organization']?.toString();
        if (org != null && org.isNotEmpty) _checklist.organization = org;
      }

      if (_checklist.executors == null || _checklist.executors!.isEmpty) {
        final exec = prevData['executors']?.toString();
        if (exec != null && exec.isNotEmpty) _checklist.executors = exec;
      }

      final prevDocs = prevData['documents'] as Map<String, dynamic>?;
      if (prevDocs != null && _checklist.documents.isEmpty) {
        for (var entry in prevDocs.entries) {
          if (entry.value == true) _checklist.documents[entry.key] = true;
        }
      }

      final prevDocsInfo = prevData['documents_info'] as Map<String, dynamic>?;
      if (prevDocsInfo != null) {
        for (var entry in prevDocsInfo.entries) {
          if (!_checklist.documentsInfo.containsKey(entry.key)) {
            _checklist.documentsInfo[entry.key] = entry.value;
          }
        }
      }

      if (!_isCompressor) {
        final v = _checklist;
        if ((v.purpose == null || v.purpose!.isEmpty) &&
            prevData['purpose'] != null)
          v.purpose = prevData['purpose']?.toString();
        if ((v.commissioningYear == null || v.commissioningYear!.isEmpty) &&
            prevData['commissioning_year'] != null)
          v.commissioningYear = prevData['commissioning_year']?.toString();
        if ((v.designPressure == null || v.designPressure!.isEmpty) &&
            prevData['design_pressure'] != null)
          v.designPressure = prevData['design_pressure']?.toString();
        if ((v.testPressure == null || v.testPressure!.isEmpty) &&
            prevData['test_pressure'] != null)
          v.testPressure = prevData['test_pressure']?.toString();
        if ((v.workingTemperature == null || v.workingTemperature!.isEmpty) &&
            prevData['working_temperature'] != null)
          v.workingTemperature = prevData['working_temperature']?.toString();
        if ((v.designTemperature == null || v.designTemperature!.isEmpty) &&
            prevData['design_temperature'] != null)
          v.designTemperature = prevData['design_temperature']?.toString();
        if ((v.workingMedium == null || v.workingMedium!.isEmpty) &&
            prevData['working_medium'] != null)
          v.workingMedium = prevData['working_medium']?.toString();
        if ((v.mediumCharacteristics == null ||
                v.mediumCharacteristics!.isEmpty) &&
            prevData['medium_characteristics'] != null)
          v.mediumCharacteristics =
              prevData['medium_characteristics']?.toString();
        if ((v.vesselGroup == null || v.vesselGroup!.isEmpty) &&
            prevData['vessel_group'] != null)
          v.vesselGroup = prevData['vessel_group']?.toString();
        if ((v.mediumGroup == null || v.mediumGroup!.isEmpty) &&
            prevData['medium_group'] != null)
          v.mediumGroup = prevData['medium_group']?.toString();
        if ((v.corrosionAllowance == null || v.corrosionAllowance!.isEmpty) &&
            prevData['corrosion_allowance'] != null)
          v.corrosionAllowance = prevData['corrosion_allowance']?.toString();
        if ((v.previousInspectionResult == null ||
                v.previousInspectionResult!.isEmpty) &&
            prevData['previous_inspection_result'] != null)
          v.previousInspectionResult =
              prevData['previous_inspection_result']?.toString();
      }

      if (!_isCompressor) {
        final v = _checklist;
        if (prevData['matches_drawing'] != null)
          v.matchesDrawing = prevData['matches_drawing'] == true;
        if (prevData['has_thermal_insulation'] != null)
          v.hasThermalInsulation = prevData['has_thermal_insulation'] == true;
        if (prevData['anticorrosion_coating_state'] != null)
          v.anticorrosionCoatingState =
              prevData['anticorrosion_coating_state']?.toString();
        if (prevData['support_state'] != null)
          v.supportState = prevData['support_state']?.toString();
        if (prevData['fasteners_state'] != null)
          v.fastenersState = prevData['fasteners_state']?.toString();
        if (prevData['has_flange_misalignment'] != null)
          v.hasFlangeMisalignment = prevData['has_flange_misalignment'] == true;
        if (prevData['has_nozzle_misalignment'] != null)
          v.hasNozzleMisalignment = prevData['has_nozzle_misalignment'] == true;
        if (prevData['has_vessel_repairs'] != null)
          v.hasVesselRepairs = prevData['has_vessel_repairs'] == true;
        if (prevData['has_tpa_repairs'] != null)
          v.hasTpaRepairs = prevData['has_tpa_repairs'] == true;
        if (prevData['internal_devices_state'] != null)
          v.internalDevicesState =
              prevData['internal_devices_state']?.toString();
        if (prevData['has_local_deformations'] != null)
          v.hasLocalDeformations = prevData['has_local_deformations'] == true;
        if (prevData['has_external_defects'] != null)
          v.hasExternalDefects = prevData['has_external_defects'] == true;
        if (prevData['has_internal_defects'] != null)
          v.hasInternalDefects = prevData['has_internal_defects'] == true;
        if (prevData['has_armature_defects'] != null)
          v.hasArmatureDefects = prevData['has_armature_defects'] == true;
      }

      if (mounted) {
        // Не пересоздаём FormBuilder, если пользователь уже начал ввод —
        // иначе данные на 1-й странице слетают.
        setState(() {
          if (!_hasUnsavedChanges) {
            _formSeed++;
          }
        });
      }
    } catch (e) {
      print('Ошибка автозаполнения из предыдущих обследований: $e');
    }
  }

  Future<void> _prefillFromOpo() async {
    if (_selectedOpoId == null || _selectedOpoId!.isEmpty) return;
    try {
      final opo = _opos.firstWhere(
        (o) => o['id'] == _selectedOpoId,
        orElse: () => {},
      );
      if (opo.isEmpty) return;
      final hc = opo['hazard_class']?.toString();
      final rn = opo['registration_number']?.toString();
      if ((_checklist.opoHazardClass == null ||
              _checklist.opoHazardClass!.isEmpty) &&
          hc != null &&
          hc.isNotEmpty) {
        _checklist.opoHazardClass = hc;
      }
      if ((_checklist.opoRegNumber == null ||
              _checklist.opoRegNumber!.isEmpty) &&
          rn != null &&
          rn.isNotEmpty) {
        _checklist.opoRegNumber = rn;
      }
      final surveyData = opo['survey_data'] as Map<String, dynamic>?;
      if (surveyData == null) return;
      if ((_checklist.organization == null ||
              _checklist.organization!.isEmpty) &&
          surveyData['organization'] != null) {
        _checklist.organization = surveyData['organization'].toString();
      }
      if ((_checklist.executors == null || _checklist.executors!.isEmpty) &&
          surveyData['executors'] != null) {
        _checklist.executors = surveyData['executors'].toString();
      }
      setState(() {});
    } catch (e) {
      print('Ошибка автозаполнения из ОПО: $e');
    }
  }

  // ====================================================================
  //  Фото / файлы
  // ====================================================================

  Future<String> _maybeAddDateTimeGpsToPhoto(String imagePath,
      {bool force = false}) async {
    if (!force) {
      bool addMeta = true;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setInner) => AlertDialog(
            backgroundColor: AppColors.surface(context),
            title: Text('Добавить на фото?',
                style: TextStyle(color: AppColors.onSurface(context))),
            content: CheckboxListTile(
              value: addMeta,
              onChanged: (v) => setInner(() => addMeta = v ?? true),
              title: Text(
                'Добавить дату и GPS-координаты',
                style: TextStyle(
                    color: AppColors.onSurface(context), fontSize: 15),
              ),
              activeColor: const Color(0xFF3b82f6),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text('Пропустить',
                    style: TextStyle(color: AppColors.mutedText(context))),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, addMeta),
                child: const Text('ОК',
                    style: TextStyle(color: Color(0xFF3b82f6))),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return imagePath;
    }

    final now = DateTime.now();
    final dateStr = intl.DateFormat('dd.MM.yyyy HH:mm').format(now);
    Map<String, double>? coords;
    try {
      coords = await _locationService.getCurrentLocation();
    } catch (_) {}
    coords ??= _gpsCoordinates;
    if (coords == null) {
      try {
        coords = await _locationService.getLastKnownLocation();
      } catch (_) {}
    }
    if (coords == null && force && mounted) {
      final issue = await _locationService.ensureLocationAccess(
          openSettingsOnFailure: true);
      if (issue != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'GPS не получен: $issue. Включите геолокацию и разрешение для приложения, затем сделайте фото повторно.'),
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 5),
          ),
        );
      }
      try {
        coords = await _locationService.getCurrentLocation();
      } catch (_) {}
    }
    final gpsStr = coords != null
        ? '${coords['latitude']!.toStringAsFixed(6)}, ${coords['longitude']!.toStringAsFixed(6)}'
        : null;

    final result =
        await _photoAnnotationService.annotatePhotoWithDateTimeAndGps(
      imagePath: imagePath,
      dateTimeText: dateStr,
      gpsText: gpsStr,
    );
    return result ?? imagePath;
  }

  Future<void> _pickImage(ImageSource source, bool isFactoryPlate) async {
    try {
      if (source == ImageSource.camera) {
        final prefs = await SharedPreferences.getInstance();
        final key = isFactoryPlate
            ? 'photo_factory_plate_hint_shown'
            : 'photo_control_scheme_hint_shown';
        if (!(prefs.getBool(key) ?? false)) {
          await prefs.setBool(key, true);
          if (!mounted) return;
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: AppColors.surface(context),
              title: Text(
                isFactoryPlate ? 'Фото заводской таблички' : 'Схема контроля',
                style: TextStyle(color: AppColors.onSurface(context)),
              ),
              content: Text(
                isFactoryPlate
                    ? 'Снимите крупно заводскую табличку на корпусе оборудования, чтобы были видны все надписи.'
                    : 'Снимите схему контроля или карту обследования крупно и чётко для нанесения точек замера.',
                style: TextStyle(
                    color: AppColors.mutedText(context), fontSize: 14),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Понятно',
                      style: TextStyle(color: Color(0xFF3b82f6))),
                ),
              ],
            ),
          );
          if (!mounted) return;
        }
      }
      final XFile? image = await _imagePicker.pickImage(source: source);
      if (image != null) {
        String finalImagePath = await _maybeAddDateTimeGpsToPhoto(image.path,
            force: isFactoryPlate);

        final shouldAnnotate = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            backgroundColor: AppColors.surface(context),
            title: Text('Разметка фото',
                style: TextStyle(color: AppColors.onSurface(context))),
            content: Text(
              'Добавить стрелки/окружности поверх фото прямо сейчас?',
              style: TextStyle(color: AppColors.mutedText(context)),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, 'skip'),
                child: Text('Пропустить',
                    style: TextStyle(color: AppColors.mutedText(context))),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, 'draw'),
                child: const Text('Разметить',
                    style: TextStyle(color: Color(0xFF3b82f6))),
              ),
            ],
          ),
        );

        if (shouldAnnotate == 'draw' && mounted) {
          final annotated = await Navigator.of(context).push<File>(
            MaterialPageRoute(
              builder: (_) => ImageAnnotationScreen(
                initialImage: File(finalImagePath),
                title: isFactoryPlate ? 'Табличка' : 'Схема контроля',
              ),
            ),
          );
          if (annotated != null) {
            finalImagePath = annotated.path;
          }
        }

        try {
          if (await File(finalImagePath).exists()) {
            final docKey =
                isFactoryPlate ? 'factory_plate_photo' : 'control_scheme_image';
            final persisted = await _persistPickedFile(
              sourcePath: finalImagePath,
              fileName: Path.basename(finalImagePath),
              documentNumber: docKey,
            );
            finalImagePath = persisted;
          }
        } catch (_) {}

        setState(() {
          if (isFactoryPlate) {
            _factoryPlatePhoto = File(finalImagePath);
            _checklist.factoryPlatePhoto = finalImagePath;
          } else {
            _controlSchemeImage = File(finalImagePath);
            _checklist.controlSchemeImage = finalImagePath;
          }
        });
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка выбора изображения: $e')),
      );
    }
  }

  Future<void> _pickImageFromFile() async {
    try {
      final result = await FilePicker.platform
          .pickFiles(type: FileType.image, allowMultiple: false);
      if (result == null || result.files.isEmpty || !mounted) return;
      final path = result.files.single.path;
      if (path == null || path.isEmpty) return;
      final file = File(path);
      if (!await file.exists()) return;
      final finalImagePath = await _persistPickedFile(
        sourcePath: path,
        fileName: Path.basename(path),
        documentNumber: 'control_scheme_image',
      );
      setState(() {
        _controlSchemeImage = File(finalImagePath);
        _checklist.controlSchemeImage = finalImagePath;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Файл выбран'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Ошибка выбора файла: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _pickConnectionSchemeFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'pdf', 'webp'],
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty || !mounted) return;
      final path = result.files.single.path;
      if (path == null || path.isEmpty) return;
      if (!await File(path).exists()) return;
      final persisted = await _persistPickedFile(
        sourcePath: path,
        fileName: Path.basename(path),
        documentNumber: 'connection_scheme_file',
      );
      setState(() {
        _checklist.connectionSchemeFile = persisted;
        _hasUnsavedChanges = true;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Файл схемы подключения прикреплён'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Ошибка выбора файла схемы подключения: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _pickBuiltInTemplate() async {
    try {
      final byteData =
          await rootBundle.load('assets/images/vessel_template.png');
      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/vessel_template.png');
      await file.writeAsBytes(byteData.buffer.asUint8List());
      final persistedPath = await _persistPickedFile(
        sourcePath: file.path,
        fileName: 'vessel_template.png',
        documentNumber: 'control_scheme_image',
      );

      setState(() {
        _controlSchemeImage = File(persistedPath);
        _checklist.controlSchemeImage = persistedPath;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Встроенный шаблон выбран'),
              backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Ошибка загрузки шаблона: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _openSchemeConstructor() async {
    if (_isSubmitting) return;
    final previous = _checklist.baseVesselScheme?.geometry;
    final isLegacy = previous?['schema_version'] != 2;
    final reference = isLegacy ? _controlSchemeImage : null;
    if (isLegacy &&
        (previous != null ||
            _checklist.controlSchemeImage != null ||
            reference != null)) {
      final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                  title: Text(previous == null
                      ? 'Создать чертёж по изображению?'
                      : 'Открыть прежний чертёж?'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (reference != null)
                      Image.file(reference,
                          height: 155,
                          fit: BoxFit.contain,
                          errorBuilder: (_, error, stack) =>
                              const Text('Изображение недоступно')),
                    Text(previous == null
                        ? 'В работе сохранена только картинка. Разместите элементы вручную и сверьте замеры. Новая схема заменит прежнюю после применения.'
                        : 'Проверьте размеры, швы и привязки замеров после переноса. Новая схема сохранится после применения.'),
                  ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Отмена')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Открыть конструктор'))
                  ]));
      if (proceed != true || !mounted) return;
    }
    try {
      _syncFormFieldsToChecklist();
      _syncManualEquipmentToChecklist();
      _syncObjectPhotosToChecklist();
      await _syncService.saveEquipmentOffline([widget.equipment]);
      await _autoSaveService.saveDraft(
        equipmentId: widget.equipment.id,
        checklistData: _checklist.toJson(),
        assignmentId: widget.assignmentId,
        inspectionId: _inspectionId,
        sourceRevision: _sourceRevision,
      );
      if (!mounted) return;
      final typeCode =
          widget.equipment.typeCode?.toLowerCase().replaceAll('-', '_');
      final formId = (_checklist.reportFormId ?? _reportForm.id).toLowerCase();
      final result =
          await Navigator.of(context).push<VesselSchemeConstructorResult>(
        MaterialPageRoute(
          builder: (_) => VesselSchemeConstructorScreen(
            draftKey:
                'vessel_constructor_${widget.equipment.id}_${_inspectionId ?? widget.assignmentId ?? 'new'}',
            measuredPointIds: _checklist.allThicknessMeasurements
                .where((m) => m.thickness != null && m.schemePointId != null)
                .map((m) => m.schemePointId!)
                .toSet(),
            measuredZoneIds: _checklist.weldInspections
                .where((w) =>
                    w.schemeZoneId != null &&
                    w.toJson()['result_status'] == 'recorded')
                .map((w) => w.schemeZoneId!)
                .toSet(),
            legacyMeasurements: [
              for (var i = 0; i < _checklist.thicknessMeasurements.length; i++)
                {
                  ..._checklist.thicknessMeasurements[i].toJson(),
                  'source_index': i
                }
            ],
            initialGeometry: previous,
            referenceImage: reference,
            initialOrientation:
                _checklist.orientation ?? _checklist.constructionType,
            initialEquipmentKind: typeCode,
            initialFormId: formId,
            reloadAppliedGeometry: () async {
              final records =
                  await _apiService.getInspections(widget.equipment.id);
              Map<String, dynamic>? match;
              for (final record in records) {
                if (_inspectionId != null &&
                    record['id']?.toString() == _inspectionId) {
                  match = record;
                  break;
                }
                if (_inspectionId == null &&
                    widget.assignmentId != null &&
                    (record['assignment_id'] ??
                                record['data']?['assignment_id'])
                            ?.toString() ==
                        widget.assignmentId) {
                  match ??= record;
                }
              }
              final data = match?['data'];
              final base = data is Map ? data['base_vessel_scheme'] : null;
              final geometry = base is Map ? base['geometry'] : null;
              if (geometry is Map && geometry['schema_version'] == 2) {
                return Map<String, dynamic>.from(geometry);
              }
              // Legacy geometry is converted locally. The inspection revision
              // still guards the first v2 upload against concurrent changes.
              return null;
            },
          ),
        ),
      );
      if (result == null || !mounted) return;
      final persisted = await _persistPickedFile(
        sourcePath: result.imagePath,
        fileName: 'vessel_scheme_constructor.png',
        documentNumber: 'control_scheme_image',
      );
      if (result.geometry['schema_version'] == 2) {
        for (final view in (result.geometry['views'] as List)) {
          if (!['part_detail', 'section_detail'].contains(view['kind']) ||
              view['image_path'] == null) continue;
          final documentNumber =
              'vessel_detail_${(view['part_ids'] as List).first}';
          view['image_path'] = await _persistPickedFile(
              sourcePath: view['image_path'],
              fileName: '$documentNumber.png',
              documentNumber: documentNumber);
          view['document_number'] = documentNumber;
          _documentFiles[documentNumber] = view['image_path'] as String;
        }
      }
      setState(() {
        _controlSchemeImage = File(persisted);
        _documentFiles['control_scheme_image'] = persisted;
        _checklist.controlSchemeImage = persisted;
        _checklist.orientation = result.orientation;
        _checklist.baseVesselScheme = BaseVesselScheme()
          ..imagePath = persisted
          ..source = 'constructor'
          ..orientation = result.orientation
          ..geometry = result.geometry
          ..points = _checklist.baseVesselScheme?.points ?? [];
        if (result.geometry['schema_version'] == 2) {
          final bindings =
              result.geometry['legacy_point_bindings'] as Map? ?? {};
          for (final binding in bindings.entries) {
            final index = (binding.value['source_index'] as num?)?.toInt();
            if (index != null &&
                index >= 0 &&
                index < _checklist.thicknessMeasurements.length) {
              final row = _checklist.thicknessMeasurements[index];
              final oldId = binding.value['old_point_id'];
              if ((oldId != null && row.schemePointId == oldId) ||
                  (oldId == null &&
                      row.location == binding.value['source_location'] &&
                      row.sectionNumber == binding.value['source_number'])) {
                row.schemePointId = binding.key.toString();
              }
            }
          }
          for (final id in bindings.keys) {
            final duplicates = _checklist.thicknessMeasurements
                .where((m) => m.schemePointId == id)
                .toList();
            if (duplicates.length > 1) {
              final keep = duplicates.firstWhere((m) => m.thickness != null,
                  orElse: () => duplicates.first);
              _checklist.thicknessMeasurements.removeWhere((m) =>
                  m.schemePointId == id &&
                  !identical(m, keep) &&
                  m.thickness == null &&
                  m.photos.isEmpty &&
                  (m.comment ?? '').isEmpty);
            }
          }
          final entities = <String, Map>{
            for (final e in [
              ...result.geometry['parts'] as List,
              ...result.geometry['elements'] as List
            ])
              e['id'] as String: e as Map,
          };
          final welds = <String, Map>{
            for (final w in result.geometry['welds'] as List)
              w['id'] as String: w as Map
          };
          for (final row in _checklist.weldInspections) {
            final name = welds[row.weldId]?['designation'];
            if (name is String) row.weldNumber = name;
          }
          for (final row in _checklist.hardnessTests) {
            final name = welds[row.weldId]?['designation'];
            if (name is String) row.weldNumber = name;
          }
          for (final section in result.geometry['sections'] as List? ?? []) {
            if (section['kind'] == 'weld_profile' &&
                ['ТВ', 'ТВЕРДОМЕТРИЯ', 'ТВЁРДОМЕТРИЯ']
                    .contains(section['method']?.toString().toUpperCase()) &&
                !_checklist.hardnessTests
                    .any((h) => h.sectionProfileId == section['id'])) {
              _checklist.hardnessTests.add(HardnessTest(
                  weldNumber: welds[section['owner_id']]?['designation'] ?? '')
                ..sectionProfileId = section['id']
                ..weldId = section['owner_id']
                ..modelRevision = result.geometry['revision']
                ..areaNumber = section['designation']);
            }
          }
          for (final zone in result.geometry['control_zones'] as List) {
            if (zone['archived'] == true) continue;
            for (final method in zone['planned_methods'] as List) {
              final code = {
                'УЗК': 'UZK',
                'МК': 'MPK',
                'ПВК': 'PVK',
                'ВИК': 'VIK'
              }[method];
              if (code == null) continue;
              if (!_checklist.weldInspections.any((w) =>
                  w.schemeZoneId == zone['id'] && w.controlMethod == code)) {
                final coverage = zone['coverage'] as Map;
                _checklist.weldInspections.add(WeldInspection(
                    weldNumber: welds[zone['weld_id']]?['designation'] ?? '')
                  ..weldId = zone['weld_id']
                  ..schemeZoneId = zone['id']
                  ..modelRevision = result.geometry['revision']
                  ..controlMethod = code
                  ..locationOnControlMap = (coverage['kind'] == 'whole'
                      ? 'Весь шов'
                      : '${coverage['start']} → ${coverage['end']} ${coverage['unit']}'));
              }
            }
          }
          for (final point in result.geometry['control_points'] as List) {
            if (point['archived'] == true) continue;
            final id = point['id'] as String;
            final ownerId = point['owner_id'] as String;
            final ownerName =
                entities[ownerId]?['designation']?.toString() ?? ownerId;
            final number = '${point['body_number'] ?? point['local_number']}';
            final schemePoints = _checklist.baseVesselScheme!.points;
            final existing = schemePoints.where((p) => p.id == id);
            final p = existing.isEmpty
                ? SchemeControlPoint(id: id, number: number, controlType: 'uzt')
                : existing.first;
            p.number = number;
            p.ownerId = ownerId;
            p.elementName = ownerName;
            p.modelRevision = (result.geometry['revision'] as num).toInt();
            if (existing.isEmpty) schemePoints.add(p);
            final rows = _checklist.allThicknessMeasurements
                .where((m) => m.schemePointId == id);
            if (rows.isEmpty) {
              _checklist.thicknessMeasurements.add(ThicknessMeasurement(
                  location: ownerName, sectionNumber: number)
                ..schemePointId = id);
            } else {
              rows.first.location = ownerName;
              rows.first.sectionNumber = number;
            }
          }
        }
        syncVesselMeasurementProjection(_checklist);
        _hasUnsavedChanges = true;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Схема из конструктора применена'),
            backgroundColor: Colors.green,
          ),
        );
      }
      final saved = await _autoSaveDraft(force: true);
      if (saved) {
        await DatabaseService.deleteDraft(
            'vessel_constructor_${widget.equipment.id}_${_inspectionId ?? widget.assignmentId ?? 'new'}');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Ошибка конструктора схемы: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _openNdtZoneEditor(String layer) async {
    if (_checklist.baseVesselScheme?.geometry?['schema_version'] == 2) {
      await _openSchemeConstructor();
      return;
    }
    try {
      final schemePath = _checklist.baseVesselScheme?.imagePath ??
          _checklist.controlSchemeImage ??
          _controlSchemeImage?.path;
      File? schemeFile;
      if (schemePath != null && schemePath.trim().isNotEmpty) {
        final f = File(schemePath);
        if (await f.exists()) schemeFile = f;
      }
      final geo = Map<String, dynamic>.from(
        _checklist.baseVesselScheme?.geometry ?? {},
      );
      final key = layer == 'mpk' ? 'mpk_zones' : 'uzk_zones';
      final existingRaw = geo[key];
      final existing = <Map<String, dynamic>>[];
      if (existingRaw is List) {
        for (final z in existingRaw) {
          if (z is Map) existing.add(Map<String, dynamic>.from(z));
        }
      }
      if (!mounted) return;
      final result = await context.push<Map<String, dynamic>>(
        '/ndt-zone-editor',
        extra: {
          'layer': layer,
          'schemeImage': schemeFile,
          'geometry': geo,
          'existingZones': existing,
          'title': layer == 'mpk' ? 'Зоны МПК на схеме' : 'Зоны УЗК на схеме',
        },
      );
      if (result == null || !mounted) return;
      final zones = result['zones'];
      final zoneKey = (result['zone_key'] as String?) ?? key;
      setState(() {
        final base = _checklist.baseVesselScheme ??
            (BaseVesselScheme()
              ..imagePath = schemePath
              ..source = 'constructor'
              ..orientation = _checklist.orientation);
        final g = Map<String, dynamic>.from(base.geometry ?? {});
        g[zoneKey] = zones is List ? zones : [];
        base.geometry = g;
        if (schemePath != null) base.imagePath ??= schemePath;
        _checklist.baseVesselScheme = base;
        _hasUnsavedChanges = true;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              layer == 'mpk'
                  ? 'Зоны МПК сохранены в схему'
                  : 'Зоны УЗК сохранены в схему',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Ошибка редактора зон: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _pickStandardDrawing() async {
    try {
      final templates = await _apiService.getVesselTemplates();
      if (!mounted) return;
      if (templates.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Нет доступных шаблонов чертежей на сервере'),
              backgroundColor: Colors.orange),
        );
        return;
      }
      final selected = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppColors.surface(context),
          title: Text('Выбрать стандартный чертёж',
              style: TextStyle(color: AppColors.onSurface(context))),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: templates.map((t) {
                final name = t['name'] as String? ?? '';
                return ListTile(
                  title: Text(name,
                      style: TextStyle(color: AppColors.onSurface(context))),
                  onTap: () => Navigator.pop(context, t),
                );
              }).toList(),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('Отмена',
                    style: TextStyle(color: AppColors.mutedText(context)))),
          ],
        ),
      );
      if (selected == null || !mounted) return;
      final templateName = selected['name'] as String? ?? '';
      if (templateName.isEmpty) return;

      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Загрузка чертежа...')));
      final localPath = await _apiService.getVesselTemplate(templateName);
      if (!mounted) return;
      if (localPath == null || localPath.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Не удалось загрузить шаблон'),
              backgroundColor: Colors.red),
        );
        return;
      }
      final persistedPath = await _persistPickedFile(
        sourcePath: localPath,
        fileName: templateName,
        documentNumber: 'control_scheme_image',
      );
      setState(() {
        _controlSchemeImage = File(persistedPath);
        _checklist.controlSchemeImage = persistedPath;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Стандартный чертёж выбран'),
              backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Ошибка выбора чертежа: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _pickAdditionalObjectPhoto(ImageSource source) async {
    try {
      final picked =
          await _imagePicker.pickImage(source: source, imageQuality: 85);
      if (picked == null) return;
      final withMeta = await _maybeAddDateTimeGpsToPhoto(picked.path);
      final persistedPath = await _persistPickedFile(
        sourcePath: withMeta,
        fileName: Path.basename(withMeta),
        documentNumber: 'object_photo',
      );
      setState(() {
        _additionalObjectPhotos.add(persistedPath);
        _hasUnsavedChanges = true;
        _syncObjectPhotosToChecklist();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Ошибка добавления фото: $e'),
            backgroundColor: Colors.red),
      );
    }
  }

  Future<String> _persistPickedFile({
    required String sourcePath,
    required String fileName,
    required String documentNumber,
  }) async {
    final dir = await getApplicationDocumentsDirectory();
    final storageDir = Directory(Path.join(dir.path, 'offline_documents'));
    if (!await storageDir.exists()) {
      await storageDir.create(recursive: true);
    }
    final ts = DateTime.now().millisecondsSinceEpoch;
    final ext = Path.extension(fileName).toLowerCase();
    final isImage = ext == '.jpg' || ext == '.jpeg' || ext == '.png';
    final outFileName = isImage
        ? '${documentNumber}_${ts}_${Path.basenameWithoutExtension(fileName)}.jpg'
        : '${documentNumber}_${ts}_$fileName';
    final targetPath = Path.join(storageDir.path, outFileName);
    final pathToWrite = isImage
        ? await ImageResizeService.resizeIfNeeded(sourcePath)
        : sourcePath;
    await File(pathToWrite).copy(targetPath);
    return targetPath;
  }

  // ====================================================================
  //  Утилиты
  // ====================================================================

  String _resolveInspectionDateIso() {
    if (_checklist.inspectionDate != null &&
        _checklist.inspectionDate!.isNotEmpty) {
      try {
        DateTime.parse(_checklist.inspectionDate!);
        return _checklist.inspectionDate!;
      } catch (_) {
        return DateTime.now().toIso8601String();
      }
    }
    return DateTime.now().toIso8601String();
  }

  void _syncManualEquipmentToChecklist() {
    _checklist.additionalData ??= <String, dynamic>{};
    _checklist.additionalData!['manual_verification_equipment'] =
        _manualVerificationEquipment
            .map((e) => <String, String>{
                  'name': e['name'] ?? '',
                  'serial_number': e['serial_number'] ?? '',
                  'verification_certificate_number':
                      e['verification_certificate_number'] ?? '',
                  'next_verification_date': e['next_verification_date'] ?? '',
                })
            .toList();
  }

  void _syncObjectPhotosToChecklist() {
    _checklist.additionalData ??= <String, dynamic>{};
    _checklist.additionalData!['object_photos'] = List<String>.from(
      _additionalObjectPhotos.where((p) => p.trim().isNotEmpty),
    );
  }

  Map<String, dynamic> _savedEngineerChoice(InspectionEngineer engineer) => {
        'id': engineer.engineerId,
        'full_name': engineer.fullName,
        'certificate_number': engineer.certificateNumber,
        'valid_until': engineer.validUntil,
      };

  void _updateInspectionEngineers() {
    final result = <InspectionEngineer>[];
    final methods = <String>[];
    for (final entry in _selectedEngineerByMethod.entries) {
      final m = entry.key;
      final e = entry.value;
      final ie = InspectionEngineer(method: m);
      ie.engineerId = e['id']?.toString();
      ie.fullName = e['full_name']?.toString();
      final cert = InspectionGeneralInfoSection.extractCertificateForMethod(
          e['qualifications'], m);
      ie.certificateNumber = (cert['certificate_number'] ?? '').isNotEmpty
          ? cert['certificate_number']
          : e['certificate_number']?.toString();
      ie.validUntil = (cert['valid_until'] ?? '').isNotEmpty
          ? cert['valid_until']
          : e['valid_until']?.toString();
      result.add(ie);
      if (m.isNotEmpty) methods.add(m);
    }
    _checklist.inspectionEngineers = result;
    _checklist.ndtMethods = methods;
  }

  // ====================================================================
  //  Сохранение / Подписание
  // ====================================================================

  int _pageForMissingField(String field) {
    if (field.contains('Заключение') ||
        field.contains('корректное число') ||
        field.contains('Справочник')) return 7;
    if (field.contains('УЗТ') || field.contains('Схема контроля')) return 6;
    if (field.contains('таблички')) return 1;
    return 0;
  }

  Future<void> _exportToPdf() async {
    _syncFormFieldsToChecklist();
    try {
      final name = widget.equipment.name;
      final pdfBytes = await ChecklistPdfService.buildPdf(_checklist, name);
      await Printing.sharePdf(
        bytes: pdfBytes,
        filename:
            'obsledovanie_${name.replaceAll(RegExp(r'[^\w\s-]'), '_').replaceAll(RegExp(r'\s+'), '_')}.pdf',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('PDF создан и готов к отправке')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Ошибка экспорта в PDF: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _saveDraft() async {
    if (_isSubmitting || _isAutoSaving) return;
    _syncFormFieldsToChecklist();
    // Черновик должен сохраняться и при незаполненных обязательных полях.
    _formKey.currentState?.save();

    setState(() => _isSubmitting = true);
    try {
      await _refreshSavedIdentity();
      final inspectionDateStr = _resolveInspectionDateIso();
      _syncManualEquipmentToChecklist();
      _syncObjectPhotosToChecklist();
      _checklist.additionalData ??= <String, dynamic>{};
      _checklist.additionalData!['current_page'] = _currentPage;

      final draftData = _checklist.toJson();
      final draftSnapshot = json.encode(draftData);
      await _autoSaveService.saveDraft(
        equipmentId: widget.equipment.id,
        checklistData: draftData,
        assignmentId: widget.assignmentId,
        inspectionId: _inspectionId,
        sourceRevision: _sourceRevision,
      );

      await _syncService.saveInspectionOffline(
        inspectionId: _inspectionId,
        sourceRevision: _sourceRevision,
        equipmentId: widget.equipment.id,
        checklist: _checklist,
        conclusion: _checklist.conclusion,
        inspectionDate: inspectionDateStr,
        documentFiles: _documentFiles,
        assignmentId: widget.assignmentId,
        verificationEquipmentIds: _selectedEquipmentIds,
        status: 'DRAFT',
      );

      if (mounted) {
        _syncFormFieldsToChecklist();
        final changedDuringSave =
            json.encode(_checklist.toJson()) != draftSnapshot;
        setState(() {
          _hasUnsavedChanges = changedDuringSave;
          _lastAutoSaveTime = DateTime.now();
        });
        if (changedDuringSave) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text(
                    'Черновик записан. Есть новые изменения — сохраните их перед выходом.')),
          );
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Черновик сохранен локально. Отправка на сервер при синхронизации.'),
            backgroundColor: Colors.green,
            duration: Duration(seconds: 3),
          ),
        );
        context.pop(true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Ошибка сохранения: $e'),
              backgroundColor: Colors.red,
              duration: const Duration(seconds: 5)),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _signAndFinish() async {
    _syncFormFieldsToChecklist();
    if (!(_formKey.currentState?.saveAndValidate() ?? false)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Пожалуйста, заполните все обязательные поля'),
            backgroundColor: Colors.orange),
      );
      return;
    }

    if (widget.assignmentId == null || widget.assignmentId!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Подписание доступно только для работ по заданию'),
            backgroundColor: Colors.orange),
      );
      return;
    }

    _syncManualEquipmentToChecklist();
    _syncObjectPhotosToChecklist();

    try {
      await ReportFieldSchema.ensureLoaded();
      await _refreshSavedIdentity();
      await _refreshVerificationLabels();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Не удалось проверить данные: $e')));
      return;
    }
    if (!mounted) return;
    final validation = validateInspectionForSign(
      checklist: _checklist,
      selectedEquipmentIds: _selectedEquipmentIds,
      selectedVerificationEquipment: _selectedVerificationDetails,
      manualVerificationEquipment: _manualVerificationEquipment,
      factoryPlatePhoto: _factoryPlatePhoto,
      controlSchemeImage: _controlSchemeImage,
      requireThickness: _requiresThickness,
    );
    if (!validation.isComplete) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Данные обследования неполные'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Перед подписанием заполните:',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                ...validation.missingRequired.map((f) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: TextButton(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _pageController.jumpToPage(_pageForMissingField(f));
                          },
                          child: Text('• $f →')),
                    )),
                if (validation.warnings.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('Предупреждения:',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  ...validation.warnings.map((f) => Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child:
                            Text('• $f', style: const TextStyle(fontSize: 13)),
                      )),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Понятно')),
          ],
        ),
      );
      return;
    }

    final inspectionDateStr = _resolveInspectionDateIso();
    final summary = [
      'Оборудование: ${widget.equipment.name}',
      'Дата: $inspectionDateStr',
      if (_checklist.conclusion?.isNotEmpty ?? false)
        'Заключение: ${_checklist.conclusion!.length > 80 ? "${_checklist.conclusion!.substring(0, 80)}…" : _checklist.conclusion}',
      'Оборудование для поверок: ${_selectedEquipmentIds.length + _manualVerificationEquipment.length}',
    ].join('\n');

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Подписать и завершить?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Краткая сводка перед подписанием:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              const SizedBox(height: 8),
              Text(summary, style: const TextStyle(fontSize: 13)),
              for (final warning in validation.warnings)
                Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(warning,
                        style: const TextStyle(color: Colors.orange))),
              const SizedBox(height: 12),
              const Text(
                'Для отчёта сразу отправим подписанное обследование на сервер. Без связи выберите отправку позже.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'later'),
              child: const Text('Подписать и отправить позже')),
          FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, 'pdf'),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Подписать и открыть PDF')),
        ],
      ),
    );

    if (action == null || !mounted) return;

    setState(() => _isSubmitting = true);
    try {
      await _autoSaveInFlight;
      _ensureDocumentIdentity();
      final documentId =
          _checklist.additionalData!['_client_document_id'].toString();
      await _syncService.saveInspectionOffline(
        inspectionId: _inspectionId,
        sourceRevision: _sourceRevision,
        equipmentId: widget.equipment.id,
        checklist: _checklist,
        conclusion: _checklist.conclusion,
        inspectionDate: inspectionDateStr,
        documentFiles: _documentFiles,
        assignmentId: widget.assignmentId,
        verificationEquipmentIds: _selectedEquipmentIds,
        status: 'SIGNED',
      );

      if (_selectedOpoId != null && _selectedOpoId!.isNotEmpty) {
        try {
          await _apiService.updateEquipmentOpo(
              equipmentId: widget.equipment.id, opoId: _selectedOpoId);
        } catch (e) {
          print('Ошибка обновления ОПО оборудования: $e');
        }
      }

      await _lastValuesService.save(
        organization: _checklist.organization,
        executors: _checklist.executors,
      );

      // Обследование подписано и поставлено в очередь синхронизации —
      // удаляем автосохранённый черновик, чтобы в «Реестре протоколов»
      // оно не отображалось как «не завершён»
      final draftKey = AutoSaveService.draftKey(
        equipmentId: widget.equipment.id,
        assignmentId: widget.assignmentId,
        inspectionId: _inspectionId,
        reportFormId: _checklist.reportFormId,
      );
      await _autoSaveService.deleteDraft(draftKey);

      if (!mounted) return;
      _hasUnsavedChanges = false;
      if (action == 'pdf') {
        final sync = _syncService;
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => InspectionPdfScreen(
                name: widget.equipment.name,
                upload: () => sync.sendSignedForReport(documentId))));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Обследование подписано. Отправьте его через «Синхронизация».')));
      }
      if (mounted) context.pop(true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Ошибка сохранения: $e'),
              backgroundColor: Colors.red,
              duration: const Duration(seconds: 5)),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _previewServerPdf() async {
    if (_isSubmitting) return;
    if (_inspectionId != null) {
      // Never replace a signed inspection with a draft during preview.
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => InspectionPdfScreen(
              name: widget.equipment.name, inspectionId: _inspectionId)));
      return;
    }
    setState(() => _isSubmitting = true);
    String? archive;
    try {
      _syncFormFieldsToChecklist();
      _syncManualEquipmentToChecklist();
      _syncObjectPhotosToChecklist();
      await _syncService.saveInspectionOffline(
        inspectionId: _inspectionId,
        sourceRevision: _sourceRevision,
        equipmentId: widget.equipment.id,
        checklist: _checklist,
        inspectionDate: _resolveInspectionDateIso(),
        conclusion: _checklist.conclusion,
        assignmentId: widget.assignmentId,
        documentFiles: _documentFiles,
        verificationEquipmentIds: _selectedEquipmentIds,
        status: 'DRAFT',
      );
      final draft = await _syncService.getLatestPendingInspection(
          equipmentId: widget.equipment.id,
          assignmentId: widget.assignmentId,
          reportFormId: _checklist.reportFormId,
          inspectionId: _inspectionId);
      if (draft == null || draft['status'] != 'DRAFT')
        throw Exception('Не удалось прочитать сохраненный черновик');
      archive =
          await InspectionArchiveService.buildArchive(inspectionData: draft);
      final uploaded = await _apiService.uploadInspectionArchive(archive);
      final inspectionId = uploaded['id']?.toString();
      if (inspectionId == null)
        throw Exception('Сервер не подтвердил сохранение черновика');
      _sourceRevision = uploaded['revision']?.toString() ?? _sourceRevision;
      await DatabaseService.acknowledgeInspectionUpload(draft,
          serverRevision: _sourceRevision, serverInspectionId: inspectionId);
      _inspectionId = inspectionId;
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => InspectionPdfScreen(
              name: widget.equipment.name,
              inspectionId: inspectionId,
              draft: true)));
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Предпросмотр недоступен: $e. Черновик остается на устройстве.'),
        ));
    } finally {
      if (archive != null) {
        try {
          await File(archive).delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  // ====================================================================
  //  BUILD
  // ====================================================================

  @override
  Widget build(BuildContext context) {
    if (_isInitializing || _loadFailure != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Открытие обследования')),
        body: Center(
            child: _loadFailure == null
                ? const CircularProgressIndicator()
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                        '$_loadFailure\nСуществующие данные не изменены. Вернитесь и повторите открытие.'))),
      );
    }
    final initialValues = <String, dynamic>{
      'executors': _checklist.executors,
      'organization': _checklist.organization,
      'vessel_name': _checklist.vesselName,
      'serial_number': _checklist.serialNumber,
      'reg_number': _checklist.regNumber,
      'manufacturer': _checklist.manufacturer,
      'manufacture_year': _checklist.manufactureYear,
    };

    if (!_isCompressor) {
      initialValues['diameter'] = _checklist.diameter;
      initialValues['working_pressure'] = _checklist.workingPressure;
      initialValues['wall_thickness'] = _checklist.wallThickness;
      initialValues['purpose'] = _checklist.purpose;
      initialValues['commissioning_year'] = _checklist.commissioningYear;
      initialValues['design_pressure'] = _checklist.designPressure;
      initialValues['test_pressure'] = _checklist.testPressure;
      initialValues['working_temperature'] = _checklist.workingTemperature;
      initialValues['design_temperature'] = _checklist.designTemperature;
      initialValues['working_medium'] = _checklist.workingMedium;
      initialValues['medium_characteristics'] =
          _checklist.mediumCharacteristics;
      initialValues['vessel_group'] = _checklist.vesselGroup;
      initialValues['medium_group'] = _checklist.mediumGroup;
      initialValues['corrosion_allowance'] = _checklist.corrosionAllowance;
      initialValues['previous_inspection_result'] =
          _checklist.previousInspectionResult;
    } else {
      final c = _checklist as CompressorChecklist;
      initialValues['compressor_type'] = c.compressorType;
      initialValues['power_rating'] = c.powerRating;
      initialValues['pressure_ratio'] = c.pressureRatio;
      initialValues['flow_rate'] = c.flowRate;
      initialValues['rotation_speed'] = c.rotationSpeed;
      initialValues['number_of_stages'] = c.numberOfStages;
    }

    if (_checklist.inspectionDate != null &&
        _checklist.inspectionDate!.isNotEmpty) {
      try {
        initialValues['inspection_date'] =
            DateTime.parse(_checklist.inspectionDate!);
      } catch (_) {}
    }

    initialValues['conclusion'] = _checklist.conclusion;
    initialValues['calculation_result'] = _checklist.calculationResult;
    initialValues['technical_state'] = _checklist.technicalState;
    initialValues['documentation_conclusion'] =
        _checklist.documentationConclusion;
    initialValues['operational_conclusion'] = _checklist.operationalConclusion;
    initialValues['designation'] = _checklist.designation;
    initialValues['hazard_class'] = _checklist.hazardClass;
    initialValues['explosion_hazard'] = _checklist.explosionHazard;
    initialValues['fire_hazard'] = _checklist.fireHazard;
    initialValues['connection_scheme'] = _checklist.connectionScheme;
    initialValues['climatic_version'] = _checklist.climaticVersion;
    initialValues['empty_mass'] = _checklist.emptyMass;
    initialValues['load_cycles'] = _checklist.loadCycles;
    initialValues['service_life'] = _checklist.serviceLife;
    initialValues['tech_card_number'] = _checklist.techCardNumber;

    if (!_isCompressor) {
      final v = _checklist;
      initialValues['matches_drawing'] = v.matchesDrawing == true
          ? 'yes'
          : (v.matchesDrawing == false ? 'no' : null);
      initialValues['has_thermal_insulation'] = v.hasThermalInsulation == true
          ? 'yes'
          : (v.hasThermalInsulation == false ? 'no' : null);
      initialValues['anticorrosion_coating'] = v.anticorrosionCoatingState;
      initialValues['support_state'] = v.supportState;
      initialValues['fasteners_state'] = v.fastenersState;
      initialValues['has_flange_misalignment'] = v.hasFlangeMisalignment == true
          ? 'yes'
          : (v.hasFlangeMisalignment == false ? 'no' : null);
      initialValues['has_nozzle_misalignment'] = v.hasNozzleMisalignment == true
          ? 'yes'
          : (v.hasNozzleMisalignment == false ? 'no' : null);
      initialValues['has_vessel_repairs'] = v.hasVesselRepairs == true
          ? 'yes'
          : (v.hasVesselRepairs == false ? 'no' : null);
      initialValues['has_tpa_repairs'] = v.hasTpaRepairs == true
          ? 'yes'
          : (v.hasTpaRepairs == false ? 'no' : null);
      initialValues['internal_devices_state'] = v.internalDevicesState;
      initialValues['has_local_deformations'] = v.hasLocalDeformations == true
          ? 'yes'
          : (v.hasLocalDeformations == false ? 'no' : null);
      initialValues['has_external_defects'] = v.hasExternalDefects == true
          ? 'yes'
          : (v.hasExternalDefects == false ? 'no' : null);
      initialValues['has_internal_defects'] = v.hasInternalDefects == true
          ? 'yes'
          : (v.hasInternalDefects == false ? 'no' : null);
      initialValues['has_armature_defects'] = v.hasArmatureDefects == true
          ? 'yes'
          : (v.hasArmatureDefects == false ? 'no' : null);
    }

    final conclusionSection = InspectionConclusionSection(
      checklist: _checklist,
      isSubmitting: _isSubmitting,
      hasAssignment:
          widget.assignmentId != null && widget.assignmentId!.isNotEmpty,
      lastAutoSaveTime: _lastAutoSaveTime,
      selectedEquipmentIds: _selectedEquipmentIds,
      factoryPlatePhoto: _factoryPlatePhoto,
      onSaveDraft: _saveDraft,
      onSignAndFinish: _signAndFinish,
    );

    return PopScope(
      canPop: !_hasUnsavedChanges,
      onPopInvoked: (didPop) async {
        if (!didPop && _hasUnsavedChanges) {
          final shouldPop = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Несохраненные изменения'),
              content: const Text(
                  'У вас есть несохраненные изменения. Сохранить черновик перед выходом?'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Отмена')),
                TextButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Выйти без сохранения')),
                ElevatedButton(
                  onPressed: () async {
                    final saved = await _autoSaveDraft(force: true);
                    if (!context.mounted) return;
                    if (saved) {
                      Navigator.pop(context, true);
                    } else {
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        const SnackBar(
                            content: Text(
                                'Сохранение не завершено. Повторите попытку; данные остаются в форме.')),
                      );
                    }
                  },
                  child: const Text('Сохранить и выйти'),
                ),
              ],
            ),
          );
          if (shouldPop == true && mounted) context.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight:
              MediaQuery.textScalerOf(context).scale(36).clamp(56.0, 96.0),
          titleSpacing: 4,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.equipment.name,
                style: const TextStyle(fontSize: 16),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                _reportForm.displayTitle,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.normal),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          backgroundColor: AppColors.scaffold(context),
          foregroundColor: AppColors.onSurface(context),
          actions: [
            if (_isSubmitting)
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.onSurface(context))),
              )
            else ...[
              IconButton(
                icon: const Icon(Icons.architecture_outlined),
                tooltip: 'Открыть чертёж',
                onPressed: _openSchemeConstructor,
              ),
              IconButton(
                icon: const Icon(Icons.list_alt_outlined, size: 22),
                tooltip: 'Разделы отчёта',
                onPressed: _showSectionNavigator,
              ),
              PopupMenuButton<String>(
                tooltip: 'Дополнительные действия',
                onSelected: (value) => value == 'server-pdf'
                    ? _previewServerPdf()
                    : _exportToPdf(),
                itemBuilder: (_) => [
                  PopupMenuItem(
                      value: 'server-pdf',
                      child: Text(_inspectionId == null
                          ? 'Сохранить на сервер и открыть PDF'
                          : 'Открыть PDF серверной версии')),
                  const PopupMenuItem(
                      value: 'pdf', child: Text('Экспорт черновика в PDF')),
                ],
              ),
              IconButton(
                  icon: const Icon(Icons.save_outlined),
                  onPressed: _saveDraft,
                  tooltip: 'Сохранить черновик'),
            ],
          ],
        ),
        backgroundColor: AppColors.scaffold(context),
        body: SafeArea(
          top: false,
          child: KeyedSubtree(
            key: ValueKey(_formSeed),
            child: FormBuilder(
              key: _formKey,
              onChanged: () {
                if (!_hasUnsavedChanges)
                  setState(() => _hasUnsavedChanges = true);
              },
              initialValue: initialValues,
              child: _buildPageView(conclusionSection),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPageView(InspectionConclusionSection conclusionSection) {
    // Страница 0: Основная информация
    final page0 = _buildSinglePage(
      pageIndex: 0,
      progressWidget: buildInspectionProgressIndicator(
        checklist: _checklist,
        selectedEquipmentIds: _selectedEquipmentIds,
        factoryPlatePhoto: _factoryPlatePhoto,
      ),
      child: InspectionGeneralInfoSection(
        checklist: _checklist,
        selectedEquipmentIds: _selectedEquipmentIds,
        manualVerificationEquipment: _manualVerificationEquipment,
        engineers: _engineers,
        loadingEngineers: _loadingEngineers,
        showAllEngineersList: _showAllEngineersList,
        selectedEngineerByMethod: _selectedEngineerByMethod,
        opos: _opos,
        loadingOpos: _loadingOpos,
        selectedOpoId: _selectedOpoId,
        equipmentOpoId: widget.equipment.opoId,
        organizationOptions: _organizationOptions,
        selectedVerificationLabels: _verificationEquipmentLabels,
        onStateChanged: () {
          setState(() => _hasUnsavedChanges = true);
          // Пикеры (исполнители и т.п.) пишут в checklist, но не в FormBuilder —
          // сразу синхронизируем поле формы, иначе при уходе со стр.1 sync затрёт данные.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            try {
              _patchFormFromChecklist();
            } catch (_) {}
          });
        },
        onEquipmentIdsChanged: (ids) {
          setState(() {
            _selectedEquipmentIds = ids;
            _hasUnsavedChanges = true;
          });
          _refreshVerificationLabels();
        },
        onManualEquipmentChanged: (items) {
          setState(() {
            _manualVerificationEquipment = items;
            _hasUnsavedChanges = true;
            _syncManualEquipmentToChecklist();
          });
        },
        onShowAllEngineersChanged: (v) =>
            setState(() => _showAllEngineersList = v),
        onEngineerSelected: (methodKey, value) {
          setState(() {
            _selectedEngineerByMethod[methodKey] = value;
            _updateInspectionEngineers();
            _hasUnsavedChanges = true;
          });
          final id = value['id']?.toString();
          if (id != null && id.isNotEmpty) {
            SharedPreferences.getInstance().then((prefs) async {
              try {
                final saved = prefs.getString('last_engineers_by_method');
                final map = (saved != null && saved.isNotEmpty)
                    ? Map<String, String>.from((json.decode(saved) as Map).map(
                        (k, v) => MapEntry(k.toString(), v?.toString() ?? '')))
                    : <String, String>{};
                map[methodKey] = id;
                await prefs.setString(
                    'last_engineers_by_method', json.encode(map));
              } catch (_) {}
            });
          }
        },
        onOpoChanged: (value) {
          setState(() => _selectedOpoId = value);
          if (value != null && value.isNotEmpty) {
            SharedPreferences.getInstance()
                .then((prefs) => prefs.setString('last_opo_id', value));
            _apiService
                .updateEquipmentOpo(
                    equipmentId: widget.equipment.id, opoId: value)
                .catchError((e) {
              print('Ошибка обновления ОПО оборудования: $e');
            });
          }
        },
      ),
    );

    // Страница 1: Перечень документов + анализ предыдущих обследований
    final page1 = _buildSinglePage(
      pageIndex: 1,
      child: InspectionDocumentsSection(
        checklist: _checklist,
        documentFiles: _documentFiles,
        questionnaireId: _questionnaireId,
        apiService: _apiService,
        imagePicker: _imagePicker,
        onStateChanged: () => setState(() => _hasUnsavedChanges = true),
      ),
    );

    // Страница 2: Паспорт (приложение Б) — для ЭПБ
    final page2 = _buildSinglePage(
      pageIndex: 2,
      child: InspectionPassportSection(
        checklist: _checklist,
        onStateChanged: () => setState(() => _hasUnsavedChanges = true),
        onPickConnectionSchemeFile: _pickConnectionSchemeFile,
        onClearConnectionSchemeFile: () {
          setState(() {
            _checklist.connectionSchemeFile = null;
            _hasUnsavedChanges = true;
          });
        },
      ),
    );

    // Страница 3: Карта обследования (фото таблички, доп.фото, схема)
    final page3 = _buildSinglePage(
      pageIndex: 3,
      child: InspectionSurveyCardSection(
        checklist: _checklist,
        isCompressor: _isCompressor,
        factoryPlatePhoto: _factoryPlatePhoto,
        controlSchemeImage: _controlSchemeImage,
        additionalObjectPhotos: _additionalObjectPhotos,
        onStateChanged: () => setState(() => _hasUnsavedChanges = true),
        onPickImage: _pickImage,
        onPickImageFromFile: _pickImageFromFile,
        onPickBuiltInTemplate: _pickBuiltInTemplate,
        onPickStandardDrawing: _pickStandardDrawing,
        onOpenSchemeConstructor: _openSchemeConstructor,
        onOpenUzkZones: () => _openNdtZoneEditor('uzk'),
        onOpenMpkZones: () => _openNdtZoneEditor('mpk'),
        onPickAdditionalObjectPhoto: _pickAdditionalObjectPhoto,
        onRemoveObjectPhoto: (idx) {
          setState(() {
            _additionalObjectPhotos.removeAt(idx);
            _hasUnsavedChanges = true;
            _syncObjectPhotosToChecklist();
          });
        },
      ),
    );

    // Страница 4: Проверки + Дефекты (р.11)
    final page4 = _buildSinglePage(
      pageIndex: 4,
      children: [
        InspectionChecksSection(
          checklist: _checklist,
          onStateChanged: () => setState(() => _hasUnsavedChanges = true),
        ),
        const SizedBox(height: 24),
        InspectionDefectsSection(
          checklist: _checklist,
          imagePicker: _imagePicker,
          onStateChanged: () => setState(() => _hasUnsavedChanges = true),
          maybeAddDateTimeGpsToPhoto: _maybeAddDateTimeGpsToPhoto,
        ),
      ],
    );

    // Страница 5: ЗРА+СППК (сосуд) / сварные швы (трубопровод) / безопасность ГПМ
    final page5 = _buildSinglePage(
      pageIndex: 5,
      child: _isVesselReportForm
          ? InspectionSafetyDevicesSection(
              checklist: _checklist,
              onStateChanged: () => setState(() => _hasUnsavedChanges = true),
            )
          : _buildNonVesselPage5(),
    );

    // Страница 6: Измерения 7-10 (овальность, твёрдость, ПВК/УЗК, УЗТ)
    final page6 = _buildSinglePage(
      pageIndex: 6,
      child: InspectionMeasurementsSection(
        onSaveConstructorMeasurement: () {
          setState(() => _hasUnsavedChanges = true);
          return _autoSaveDraft(force: true);
        },
        onBeforeCalculation: _syncFormFieldsToChecklist,
        checklist: _checklist,
        controlSchemeImage: _controlSchemeImage,
        equipment: widget.equipment,
        onStateChanged: () {
          final field = _formKey.currentState?.fields['wall_thickness'];
          if (field != null &&
              field.value?.toString() != _checklist.wallThickness) {
            field.didChange(_checklist.wallThickness);
          }
          setState(() => _hasUnsavedChanges = true);
        },
        onThicknessSave: (measurements, image) {
          setState(() {
            _hasUnsavedChanges = true;
            _checklist.thicknessMeasurements = measurements;
            if (image != null) {
              _controlSchemeImage = image;
              _checklist.controlSchemeImage = image.path;
            }
          });
          _autoSaveDraft(force: true);
        },
        onUztSchemeSave: (schemeIndex, measurements, image) {
          setState(() => _hasUnsavedChanges = true);
          _autoSaveDraft(force: true);
        },
      ),
    );

    // Страница 7: Заключение + кнопки
    final page7 = _buildSinglePage(
      pageIndex: 7,
      children: [
        InspectionProfileFieldsSection(
            checklist: _checklist,
            onChanged: () => setState(() => _hasUnsavedChanges = true)),
        InspectionReportFieldsSection(
          checklist: _checklist,
          onChanged: () => setState(() => _hasUnsavedChanges = true),
        ),
        const SizedBox(height: 24),
        conclusionSection,
      ],
    );

    return Column(
      children: [
        // Липкая панель навигации по разделам
        Material(
          color: AppColors.surface(context),
          child: SizedBox(
            height: 40 + MediaQuery.textScalerOf(context).scale(18),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              itemCount: _pageLabels.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (ctx, idx) {
                final selected = idx == _currentPage;
                return ChoiceChip(
                  selected: selected,
                  label: Text(
                    '${idx + 1}. ${_pageLabels[idx]}',
                    style: TextStyle(
                      fontSize: 11,
                      color: selected
                          ? Colors.white
                          : AppColors.mutedText(context),
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  selectedColor: const Color(0xFF3b82f6),
                  backgroundColor: AppColors.border(context),
                  side: BorderSide(
                    color: selected
                        ? const Color(0xFF3b82f6)
                        : AppColors.border(context),
                  ),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: (_) {
                    _pageController.animateToPage(
                      idx,
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeInOut,
                    );
                  },
                );
              },
            ),
          ),
        ),
        Expanded(
          child: PageView(
            controller: _pageController,
            onPageChanged: (idx) {
              try {
                _syncFormFieldsToChecklist();
              } catch (_) {}
              if (!_isSubmitting) {
                _autoSaveDraft(force: true);
              }
              setState(() {
                _currentPage = idx;
              });
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                try {
                  _patchFormFromChecklist();
                } catch (_) {}
              });
            },
            children: [
              _KeepAlivePage(
                  key: const PageStorageKey('insp_p0'), child: page0),
              _KeepAlivePage(
                  key: const PageStorageKey('insp_p1'), child: page1),
              _KeepAlivePage(
                  key: const PageStorageKey('insp_p2'), child: page2),
              _KeepAlivePage(
                  key: const PageStorageKey('insp_p3'), child: page3),
              _KeepAlivePage(
                  key: const PageStorageKey('insp_p4'), child: page4),
              _KeepAlivePage(
                  key: const PageStorageKey('insp_p5'), child: page5),
              _KeepAlivePage(
                  key: const PageStorageKey('insp_p6'), child: page6),
              _KeepAlivePage(
                  key: const PageStorageKey('insp_p7'), child: page7),
            ],
          ),
        ),
      ],
    );
  }

  /// Страница вместо ЗРА/СППК — по профилю оборудования.
  Widget _buildNonVesselPage5() {
    if (_isPipelineReportForm) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            InspectionFormProfiles.page5Title(_inspectionProfile),
            style: TextStyle(
              color: AppColors.onSurface(context),
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Дефекты ВИК и сварные швы (УЗК/МПК/ВТК) — ниже и на странице протоколов НК. '
            'ЭХЗ, геометрия и расчёт — для приложений трубопроводных форм ТО.',
            style: TextStyle(color: AppColors.mutedText(context)),
          ),
          const SizedBox(height: 12),
          InspectionDefectsSection(
            checklist: _checklist,
            imagePicker: _imagePicker,
            onStateChanged: () => setState(() => _hasUnsavedChanges = true),
            maybeAddDateTimeGpsToPhoto: _maybeAddDateTimeGpsToPhoto,
          ),
          const SizedBox(height: 24),
          InspectionPipelineExtraSection(
            checklist: _checklist,
            onStateChanged: () => setState(() => _hasUnsavedChanges = true),
          ),
        ],
      );
    }
    if (_isCraneReportForm) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InspectionCraneSafetySection(
            checklist: _checklist,
            onStateChanged: () => setState(() => _hasUnsavedChanges = true),
          ),
          const SizedBox(height: 24),
          InspectionDefectsSection(
            checklist: _checklist,
            imagePicker: _imagePicker,
            onStateChanged: () => setState(() => _hasUnsavedChanges = true),
            maybeAddDateTimeGpsToPhoto: _maybeAddDateTimeGpsToPhoto,
          ),
        ],
      );
    }
    // Резервуар / котёл / машины / эл. / арматура / башня / станция / прочее
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          InspectionFormProfiles.page5Title(_inspectionProfile),
          style: TextStyle(
            color: AppColors.onSurface(context),
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Фиксируйте элементы и дефекты объекта по форме ${_reportForm.id}. '
          'Схему контроля стройте конструктором для данного типа оборудования.',
          style: TextStyle(color: AppColors.mutedText(context)),
        ),
        const SizedBox(height: 12),
        InspectionDefectsSection(
          checklist: _checklist,
          imagePicker: _imagePicker,
          onStateChanged: () => setState(() => _hasUnsavedChanges = true),
          maybeAddDateTimeGpsToPhoto: _maybeAddDateTimeGpsToPhoto,
        ),
      ],
    );
  }

  /// Оборачивает один виджет или список виджетов в ScrollView с заголовком страницы
  Widget _buildSinglePage({
    required int pageIndex,
    Widget? child,
    List<Widget>? children,
    Widget? progressWidget,
  }) {
    final bottomPad = 24.0;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
      children: [
        if (progressWidget != null) ...[
          progressWidget,
          const SizedBox(height: 12),
        ],
        _buildPageHeader(pageIndex),
        const SizedBox(height: 12),
        if (child != null) child,
        if (children != null) ...children,
        // Кнопки навигации внизу страницы
        const SizedBox(height: 24),
        _buildPageNavButtons(pageIndex),
      ],
    );
  }

  /// Заголовок страницы с номером и индикатором прогресса
  Widget _buildPageHeader(int pageIndex) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surface(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: kInspectionAccentBlue.withOpacity(0.5)),
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: const BoxDecoration(
              color: kInspectionAccentBlue,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                '${pageIndex + 1}',
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 13),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _reportForm.navigationLabel(pageIndex),
              style: TextStyle(
                  color: AppColors.onSurface(context),
                  fontWeight: FontWeight.w600,
                  fontSize: 14),
            ),
          ),
          Text(
            '${pageIndex + 1} / ${_pageLabels.length}',
            style: TextStyle(color: AppColors.mutedText(context), fontSize: 12),
          ),
        ],
      ),
    );
  }

  /// Кнопки «Назад» / «Далее» внизу страницы
  Widget _buildPageNavButtons(int pageIndex) {
    return Row(
      children: [
        if (pageIndex > 0)
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _pageController.previousPage(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut),
              icon: const Icon(Icons.arrow_back_ios, size: 14),
              label: const Text('Назад'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.mutedText(context),
                side: BorderSide(color: AppColors.border(context)),
              ),
            ),
          ),
        if (pageIndex > 0 && pageIndex < _pageLabels.length - 1)
          const SizedBox(width: 12),
        if (pageIndex < _pageLabels.length - 1)
          Expanded(
            child: ElevatedButton.icon(
              onPressed: () => _pageController.nextPage(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut),
              icon: const Icon(Icons.arrow_forward_ios, size: 14),
              label: const Text('Далее'),
              style: ElevatedButton.styleFrom(
                backgroundColor: kInspectionAccentBlue,
                foregroundColor: Colors.white,
              ),
            ),
          ),
      ],
    );
  }

  /// Bottom sheet навигации по разделам — вызывается только по кнопке.
  void _showSectionNavigator() {
    _syncFormFieldsToChecklist();
    final validation = validateInspectionForSign(
        checklist: _checklist,
        selectedEquipmentIds: _selectedEquipmentIds,
        manualVerificationEquipment: _manualVerificationEquipment,
        factoryPlatePhoto: _factoryPlatePhoto,
        controlSchemeImage: _controlSchemeImage,
        requireThickness: _requiresThickness);
    final missingByPage = <int, int>{};
    for (final field in validation.missingRequired) {
      final page = _pageForMissingField(field);
      missingByPage[page] = (missingByPage[page] ?? 0) + 1;
    }
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => InspectionSectionNavigator(
            labels: _pageLabels,
            currentPage: _currentPage,
            missingByPage: missingByPage,
            onSelected: (page) {
              Navigator.pop(sheetContext);
              _pageController.animateToPage(page,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut);
            }));
  }
}

/// Сохраняет состояние страницы PageView при уходе с неё (поля формы не dispose).
class _KeepAlivePage extends StatefulWidget {
  final Widget child;

  const _KeepAlivePage({super.key, required this.child});

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
