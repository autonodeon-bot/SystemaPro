// Модель данных для чек-листа обследования сосуда

class VesselChecklist {
  Map<String, dynamic> _restoredJson = {};
  bool testData = false;
  // Основная информация
  String? inspectionDate;
  String? inspectionType; // VISUAL, NDT, QUESTIONNAIRE, EXPERTISE
  /// Форма ТО: to-1, to-3, to-33 …
  String? reportFormId;
  String? reportFormTitle;
  String? executors; // Исполнители
  String? organization; // Организация (НГДУ, цех, месторождение)
  
  // Перечень документов (17 пунктов)
  Map<String, bool> documents = {}; // Ключ - номер документа, значение - наличие
  // Доп. сведения по документам (номер и дата)
  Map<String, Map<String, String>> documentsInfo = {}; // { "1": {number: "...", date: "YYYY-MM-DD"} }

  // Данные по ОПО (пункты 1-9). Если false — показываем/заполняем только документы 10-17.
  bool includeOpoData = true;

  /// VESSEL | GAS_SEPARATOR | UNDERGROUND_TANK | OIL_SETTLER — терминология отчёта
  String? equipmentTypeCode;
  
  // Карта обследования
  String? vesselName; // Наименование сосуда
  String? serialNumber; // Заводской номер
  String? regNumber; // Регистрационный номер
  String? inventoryNumber; // Инвентарный номер (разд. 8 отчёта)
  String? equipmentLocation; // Местонахождение объекта (разд. 8)
  String? manufacturer; // Изготовитель
  String? manufactureYear; // Год изготовления
  String? diameter; // Диаметр сосуда
  String? workingPressure; // Рабочее давление
  String? wallThickness; // Толщина стенки (обечайка / днище)
  // Краткая техническая характеристика (таблица 6)
  String? purpose; // Назначение
  String? commissioningYear; // Год ввода в эксплуатацию
  String? designPressure; // Расчётное давление, МПа
  String? testPressure; // Пробное давление, МПа
  String? workingTemperature; // Температура рабочей среды, ℃
  String? designTemperature; // Расчётная температура стенки, ℃
  String? workingMedium; // Наименование рабочей среды
  String? mediumCharacteristics; // устар.: единая характеристика среды
  String? hazardClass; // Класс опасности по ГОСТ 12.1.007
  String? explosionHazard; // Категория взрывоопасности
  String? fireHazard; // Категория пожароопасности
  String? designation; // Условное обозначение
  String? connectionScheme; // Схема подключения сосуда
  String? climaticVersion; // Климатическое исполнение
  String? emptyMass; // Масса порожнего сосуда, кг
  String? loadCycles; // Число циклов нагружения
  String? serviceLife; // Расчётный срок службы, лет
  String? vesselGroup; // Группа сосуда

  // Дополнительные данные о сосуде (раздел «9. Дополнительные данные о сосуде»)
  String? vesselInstalled; // Сосуд установлен (дата/место/примечание)
  String? supervisoryRemarks; // Наличие замечаний надзорных органов
  String? accidentsInfo; // Сведения об авариях, инцидентах и отказах
  String? repairInfo; // Данные о ремонте и реконструкции
  String? mediumGroup; // Группа рабочей среды
  String? corrosionAllowance; // Прибавка для компенсации коррозии, мм
  String? calculationResult; // Формулировка разд. 14
  String? technicalState; // Формулировка техн. состояния (разд. 15)
  String? contractNumber;
  String? contractDate;
  String? workPeriodFrom;
  String? workPeriodTo;
  String? workBasis;
  String? techCardNumber;
  String? documentationConclusion;
  String? vikConclusionText;
  String? vikRoughness;
  String? vikIllumination;
  String? uzkConclusionText;
  String? mpkConclusionText;
  String? opoHazardClass;
  String? opoRegNumber;
  String? operationalConclusion;
  /// Оперативная диагностика: params_ok, vibration, foundation, supports, kip (+ *_note)
  Map<String, String> operationalDiagnostics = {};
  // Анализ результатов предыдущих обследований
  String? previousInspectionResult;
  List<PreviousInspectionRecord> previousInspections = [];

  // ЭПБ: паспортные данные (приложение Б)
  String? constructionType;
  /// Единый параметр ориентации: horizontal | vertical (п.6 встречи 03.08).
  String? orientation;
  String? volume;
  String? schemeIndex;
  /// Файл схемы подключения (путь).
  String? connectionSchemeFile;
  /// Базовая схема сосуда (создаётся на ВИК, используется всеми НК).
  BaseVesselScheme? baseVesselScheme;
  List<VesselElement> vesselElements = [];
  List<HeatTreatmentRecord> heatTreatmentRecords = [];
  List<HydraulicTestRecord> hydraulicTestHistory = [];
  List<NdtControlRecord> ndtControlHistory = [];
  List<RepairRecord> repairHistory = [];
  List<FittingInstrument> fittingsAndInstruments = [];
  Map<String, dynamic>? calculationData;
  String? residualLifeText;
  /// Сведения о заказчике (override поверх report-org-settings).
  Map<String, String> customerInfo = {};
  /// Сведения об организации, проводившей ТД.
  Map<String, String> contractorInfo = {};
  
  // Фото заводской таблички
  String? factoryPlatePhoto;
  
  // Проверки
  bool? matchesDrawing; // Соответствует ли сосуду чертежу
  bool? hasThermalInsulation; // Наличие тепловой изоляции
  String? anticorrosionCoatingState; // Состояние антикоррозионного покрытия
  String? supportState; // Состояние опор
  String? fastenersState; // Состояние крепежных элементов
  bool? hasFlangeMisalignment; // Перекосы фланцевых соединений
  bool? hasNozzleMisalignment; // Непрямолинейность патрубков
  bool? hasVesselRepairs; // Имеются ли места ремонта сосуда
  bool? hasTpaRepairs; // Имеются ли места ремонта ТПА
  String? internalDevicesState; // Состояние внутренних устройств
  
  // ЗРА (Запорно-регулирующая арматура)
  List<ZraItem> zraItems = [];
  
  // СППК (Система предохранительных клапанов)
  List<SppkItem> sppkItems = [];
  
  // Переключающее устройство
  SwitchingDevice? switchingDevice;
  
  // Манометр
  Gauge? gauge;
  
  // Датчик уровня
  LevelSensor? levelSensor;
  
  // Сигнализатор уровня
  LevelAlarm? levelAlarm;
  
  // ВИК и УЗТ клапанов
  List<ValveInspection> valveInspections = [];
  
  // Измерительный контроль - овальность
  List<OvalityMeasurement> ovalityMeasurements = [];
  
  // Измерительный контроль - прогиб
  List<DeflectionMeasurement> deflectionMeasurements = [];
  
  // Дефекты
  bool? hasLocalDeformations; // Локально деформированные зоны
  bool? hasExternalDefects; // Дефекты при наружном осмотре
  bool? hasInternalDefects; // Дефекты при внутреннем осмотре
  bool? hasArmatureDefects; // Дефекты арматуры
  
  // Результаты контроля твердости
  List<HardnessTest> hardnessTests = [];
  
  // Результаты ПВК (МК) и УЗК
  List<WeldInspection> weldInspections = [];
  
  // УЗТ (Ультразвуковая толщинометрия)
  List<ThicknessMeasurement> thicknessMeasurements = [];

  // Множественные схемы контроля УЗТ (П.3.2)
  List<UztScheme> uztSchemes = [];

  // Инженеры по видам обследований (ВИК/УЗК/УЗТ/ПВК и др.)
  List<InspectionEngineer> inspectionEngineers = [];
  
  // Выбранные методы контроля (список кодов: VIK, UZK, UZT, PVK)
  List<String> ndtMethods = [];

  // Дефекты ВИК с фото и размерами
  List<VisualDefect> visualDefects = [];
  
  // Схема контроля (фото/рисунок)
  String? controlSchemeImage;
  
  // Заключение
  String? conclusion;
  
  // Дополнительные данные (JSON)
  Map<String, dynamic>? additionalData;

  Iterable<ThicknessMeasurement> get allThicknessMeasurements sync* {
    yield* thicknessMeasurements;
    for (final scheme in uztSchemes) { yield* scheme.measurements; }
  }

  ThicknessDefaults get thicknessDefaults {
    final raw = additionalData?['thickness_defaults'];
    if (raw is Map) return ThicknessDefaults.fromJson(Map<String, dynamic>.from(raw));
    double? uniform(double? Function(ThicknessMeasurement) value) {
      final values = allThicknessMeasurements.map(value).whereType<double>().toSet();
      return values.length == 1 ? values.single : null;
    }
    return ThicknessDefaults(
      nominalThickness: ThicknessDefaults.parse(wallThickness) ?? ThicknessDefaults.parse(_restoredJson['nominal_thickness']) ?? uniform((point) => point.nominalThickness),
      minAllowedThickness: ThicknessDefaults.parse(_restoredJson['min_allowed_thickness']) ?? ThicknessDefaults.parse(calculationData?['min_thickness']) ?? uniform((point) => point.minAllowedThickness),
    );
  }

  void setThicknessDefaults(ThicknessDefaults settings) {
    final previous = thicknessDefaults;
    settings.applyTo(allThicknessMeasurements, previous: previous);
    additionalData ??= {};
    additionalData!['thickness_defaults'] = settings.toJson();
    if (settings.nominalThickness != null && (ThicknessDefaults.parse(wallThickness) != null || (wallThickness ?? '').trim().isEmpty)) {
      wallThickness = settings.nominalThickness.toString();
    }
  }
  
  VesselChecklist();

  /// Пункты документов, где допускается несколько комплектов (номер + дата + файл).
  static const Set<String> multiDocumentNumbers = {'15', '17'};

  List<Map<String, String>> getDocumentSets(String docNumber) {
    final setsRaw = additionalData?['document_sets'];
    if (setsRaw is Map) {
      final list = setsRaw[docNumber];
      if (list is List && list.isNotEmpty) {
        return list
            .whereType<Map>()
            .map((e) => <String, String>{
                  'number': (e['number'] ?? '').toString(),
                  'date': (e['date'] ?? '').toString(),
                  'pages': (e['pages'] ?? '').toString(),
                })
            .toList();
      }
    }
    final info = documentsInfo[docNumber];
    if (info != null &&
        ((info['number'] ?? '').isNotEmpty || (info['date'] ?? '').isNotEmpty)) {
      return [Map<String, String>.from(info)];
    }
    return [];
  }

  void setDocumentSets(String docNumber, List<Map<String, String>> sets) {
    additionalData ??= {};
    final raw = additionalData!['document_sets'];
    if (raw is! Map) {
      additionalData!['document_sets'] = <String, dynamic>{};
    }
    (additionalData!['document_sets'] as Map)[docNumber] = sets
        .map((e) => {
              'number': e['number'] ?? '',
              'date': e['date'] ?? '',
              'pages': e['pages'] ?? '',
            })
        .toList();
    if (sets.isNotEmpty) {
      documentsInfo[docNumber] = Map<String, String>.from(sets.first);
    } else {
      documentsInfo.remove(docNumber);
    }
  }

  void ensureAtLeastOneDocumentSet(String docNumber) {
    if (getDocumentSets(docNumber).isEmpty) {
      setDocumentSets(docNumber, [
        {'number': '', 'date': '', 'pages': ''},
      ]);
    }
  }

  static String documentFileKey(String docNumber, int setIndex) =>
      '${docNumber}_$setIndex';

  static bool? _asBool(dynamic v) {
    if (v == null) return null;
    if (v is bool) return v;
    final s = v.toString().toLowerCase().trim();
    if (s == 'true' || s == '1' || s == 'yes') return true;
    if (s == 'false' || s == '0' || s == 'no') return false;
    return null;
  }

  static double? _asDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    final s = v.toString().replaceAll(',', '.').trim();
    return double.tryParse(s);
  }

  static String? _orientationFromConstruction(String? construction) {
    if (construction == null || construction.isEmpty) return null;
    final s = construction.toLowerCase();
    if (s.contains('горизонт') || s.contains('horizontal')) return 'horizontal';
    if (s.contains('вертикал') || s.contains('vertical')) return 'vertical';
    return null;
  }
  
  Map<String, dynamic> toJson() {
    thicknessDefaults.applyTo(allThicknessMeasurements);
    // Базовая схема: если есть controlSchemeImage — фиксируем как base_vessel_scheme.
    if (baseVesselScheme == null &&
        controlSchemeImage != null &&
        controlSchemeImage!.trim().isNotEmpty) {
      baseVesselScheme = BaseVesselScheme()
        ..imagePath = controlSchemeImage
        ..source = 'vik'
        ..orientation = orientation;
    } else if (baseVesselScheme != null) {
      baseVesselScheme!.orientation ??= orientation;
      if ((baseVesselScheme!.imagePath == null ||
              baseVesselScheme!.imagePath!.isEmpty) &&
          controlSchemeImage != null) {
        baseVesselScheme!.imagePath = controlSchemeImage;
      }
    }
    // Синхронизация точек УЗТ → слой схемы (добавление и обновление координат)
    if (baseVesselScheme != null && thicknessMeasurements.isNotEmpty) {
      for (final m in thicknessMeasurements) {
        final num = m.sectionNumber.trim();
        if (num.isEmpty) continue;
        SchemeControlPoint? existing;
        for (final p in baseVesselScheme!.points) {
          if (p.controlType == 'uzt' &&
              (m.schemePointId != null ? p.id == m.schemePointId :
                (baseVesselScheme!.geometry?['schema_version'] != 2 && p.number == num))) {
            existing = p;
            break;
          }
        }
        if (existing != null) {
          existing.elementName = m.location;
          existing.xPercent = m.xPercent;
          existing.yPercent = m.yPercent;
          existing.value = m.thickness?.toString();
        } else {
          baseVesselScheme!.points.add(SchemeControlPoint(
            id: m.schemePointId ?? 'uzt_$num',
            number: num,
            controlType: 'uzt',
          )
            ..elementName = m.location
            ..xPercent = m.xPercent
            ..yPercent = m.yPercent
            ..value = m.thickness?.toString());
        }
      }
    }
    if (baseVesselScheme != null && hardnessTests.isNotEmpty) {
      for (final h in hardnessTests) {
        final num = (h.pointNumber ?? h.areaNumber ?? h.weldNumber).trim();
        if (num.isEmpty) continue;
        SchemeControlPoint? existing;
        for (final p in baseVesselScheme!.points) {
          if (p.number == num && p.controlType == 'hardness') {
            existing = p;
            break;
          }
        }
        if (existing != null) {
          existing.elementName = h.elementName ?? h.location;
          existing.xPercent = h.xPercent;
          existing.yPercent = h.yPercent;
          existing.value = h.hardnessBase ?? h.hardnessWeld;
        } else {
          baseVesselScheme!.points.add(SchemeControlPoint(
            id: 'hard_$num',
            number: num,
            controlType: 'hardness',
          )
            ..elementName = h.elementName ?? h.location
            ..xPercent = h.xPercent
            ..yPercent = h.yPercent
            ..value = h.hardnessBase ?? h.hardnessWeld);
        }
      }
    }

    return {
      'equipment_type': equipmentTypeCode ?? 'VESSEL',
      ..._restoredJson,
      'min_allowed_thickness': thicknessDefaults.minAllowedThickness,
      'nominal_thickness': thicknessDefaults.nominalThickness,
      'inspection_date': inspectionDate,
      'inspection_type': inspectionType,
      'report_form_id': reportFormId,
      'report_form_title': reportFormTitle,
      'executors': executors,
      'organization': organization,
      'documents': documents,
      'documents_info': documentsInfo.map((k, v) {
        final present = documents[k] ?? false;
        return MapEntry(k, {
          'present': present,
          'number': (v['number'] ?? ''),
          'date': (v['date'] ?? ''),
          'pages': (v['pages'] ?? ''),
        });
      }),
      'include_opo_data': includeOpoData,
      'vessel_name': vesselName,
      'test_data': testData,
      'serial_number': serialNumber,
      'reg_number': regNumber,
      'inventory_number': inventoryNumber,
      'inv_number': inventoryNumber,
      'location': equipmentLocation,
      'equipment_location': equipmentLocation,
      'manufacturer': manufacturer,
      'manufacture_year': manufactureYear,
      'diameter': diameter,
      'working_pressure': workingPressure,
      'wall_thickness': wallThickness,
      'purpose': purpose,
      'commissioning_year': commissioningYear,
      'design_pressure': designPressure,
      'test_pressure': testPressure,
      'working_temperature': workingTemperature,
      'working_medium_temperature': workingTemperature,
      'design_temperature': designTemperature,
      'working_medium': workingMedium,
      'medium_characteristics': mediumCharacteristics,
      'hazard_class': hazardClass,
      'explosion_hazard': explosionHazard,
      'fire_hazard': fireHazard,
      'designation': designation,
      'connection_scheme': connectionScheme,
      'climatic_version': climaticVersion,
      'empty_mass': emptyMass,
      'load_cycles': loadCycles,
      'service_life': serviceLife,
      'vessel_group': vesselGroup,
      'vessel_installed': vesselInstalled,
      'supervisory_remarks': supervisoryRemarks,
      'accidents_info': accidentsInfo,
      'repair_info': repairInfo,
      'medium_group': mediumGroup,
      'corrosion_allowance': corrosionAllowance,
      'calculation_result': calculationResult,
      'technical_state': technicalState,
      'contract_number': contractNumber,
      'contract_date': contractDate,
      'work_period_from': workPeriodFrom,
      'work_period_to': workPeriodTo,
      'work_basis': workBasis,
      'tech_card_number': techCardNumber,
      'documentation_conclusion': documentationConclusion,
      'vik_conclusion_text': vikConclusionText,
      'vik_roughness': vikRoughness,
      'vik_illumination': vikIllumination,
      'uzk_conclusion_text': uzkConclusionText,
      'mpk_conclusion_text': mpkConclusionText,
      'opo_hazard_class': opoHazardClass,
      'opo_reg_number': opoRegNumber,
      'operational_conclusion': operationalConclusion,
      'operational_diagnostics': operationalDiagnostics,
      'previous_inspection_result': previousInspectionResult,
      'previous_inspections': previousInspections.map((e) => e.toJson()).toList(),
      'construction_type': constructionType,
      'orientation': orientation,
      'volume': volume,
      'scheme_index': schemeIndex,
      'connection_scheme_file': connectionSchemeFile,
      'base_vessel_scheme': baseVesselScheme?.toJson(),
      // Дублируем geometry для бэкенда (зоны УЗК/МПК, размеры)
      if (baseVesselScheme?.geometry != null)
        'scheme_geometry': baseVesselScheme!.geometry,
      'customer_info': customerInfo,
      'contractor_info': contractorInfo,
      'vessel_elements': vesselElements.map((e) => e.toJson()).toList(),
      'heat_treatment_records': heatTreatmentRecords.map((e) => e.toJson()).toList(),
      'hydraulic_test_history': hydraulicTestHistory.map((e) => e.toJson()).toList(),
      'ndt_control_history': ndtControlHistory.map((e) => e.toJson()).toList(),
      'repair_history': repairHistory.map((e) => e.toJson()).toList(),
      'fittings_and_instruments': fittingsAndInstruments.map((e) => e.toJson()).toList(),
      'calculation_data': calculationData,
      'residual_life_text': residualLifeText,
      'factory_plate_photo': factoryPlatePhoto,
      'matches_drawing': matchesDrawing,
      'has_thermal_insulation': hasThermalInsulation,
      'anticorrosion_coating_state': anticorrosionCoatingState,
      'support_state': supportState,
      'fasteners_state': fastenersState,
      'has_flange_misalignment': hasFlangeMisalignment,
      'has_nozzle_misalignment': hasNozzleMisalignment,
      'has_vessel_repairs': hasVesselRepairs,
      'has_tpa_repairs': hasTpaRepairs,
      'internal_devices_state': internalDevicesState,
      'zra_items': zraItems.map((e) => e.toJson()).toList(),
      'sppk_items': sppkItems.map((e) => e.toJson()).toList(),
      'switching_device': switchingDevice?.toJson(),
      'gauge': gauge?.toJson(),
      'level_sensor': levelSensor?.toJson(),
      'level_alarm': levelAlarm?.toJson(),
      'valve_inspections': valveInspections.map((e) => e.toJson()).toList(),
      'ovality_measurements': ovalityMeasurements.map((e) => e.toJson()).toList(),
      'deflection_measurements': deflectionMeasurements.map((e) => e.toJson()).toList(),
      'has_local_deformations': hasLocalDeformations,
      'has_external_defects': hasExternalDefects,
      'has_internal_defects': hasInternalDefects,
      'has_armature_defects': hasArmatureDefects,
      'hardness_tests': hardnessTests.map((e) => e.toJson()).toList(),
      'weld_inspections': weldInspections.map((e) => e.toJson()).toList(),
      'thickness_measurements': thicknessMeasurements.map((e) => e.toJson()).toList(),
      'uzt_schemes': uztSchemes.map((e) => e.toJson()).toList(),
      'inspection_engineers': inspectionEngineers.map((e) => e.toJson()).toList(),
      'ndt_methods': ndtMethods, // Выбранные методы контроля
      'visual_defects': visualDefects.map((e) => e.toJson()).toList(),
      'control_scheme_image': controlSchemeImage,
      'conclusion': conclusion,
      'additional_data': additionalData,
    };
  }
  
  factory VesselChecklist.fromJson(Map<String, dynamic> json) {
    return VesselChecklist()..loadJson(json);
  }

  /// Restore all shared fields, including report data, for every equipment type.
  void loadJson(Map<String, dynamic> json) {
    _restoredJson = Map<String, dynamic>.from(json);
    final checklist = this;

    checklist.inspectionDate = json['inspection_date']?.toString();
    checklist.inspectionType = json['inspection_type']?.toString();
    checklist.reportFormId = json['report_form_id']?.toString();
    checklist.reportFormTitle = json['report_form_title']?.toString();
    checklist.executors = json['executors']?.toString();
    checklist.organization = json['organization']?.toString();

    checklist.includeOpoData = _asBool(json['include_opo_data']) ?? true;
    checklist.equipmentTypeCode = json['equipment_type']?.toString();

    final docsRaw = json['documents'];
    if (docsRaw is Map) {
      final m = Map<String, dynamic>.from(docsRaw);
      checklist.documents = m.map((k, v) {
        if (v is Map) {
          final mv = Map<String, dynamic>.from(v);
          final present = _asBool(mv['present']) ?? _asBool(mv['has']) ?? _asBool(mv['value']) ?? false;
          return MapEntry(k.toString(), present);
        }
        return MapEntry(k.toString(), (_asBool(v) ?? false));
      });
    } else {
      checklist.documents = {};
    }

    final docsInfoRaw = json['documents_info'];
    if (docsInfoRaw is Map) {
      final m = Map<String, dynamic>.from(docsInfoRaw);
      checklist.documentsInfo = m.map((k, v) {
        if (v is Map) {
          final mv = Map<String, dynamic>.from(v);
          if (!checklist.documents.containsKey(k.toString())) {
            final present = _asBool(mv['present']) ?? _asBool(mv['has']) ?? _asBool(mv['value']);
            if (present != null) {
              checklist.documents[k.toString()] = present;
            }
          }
          return MapEntry(
            k.toString(),
            {
              ...mv.map((key, value) => MapEntry(key, value?.toString() ?? '')),
              'number': (mv['number'] ?? mv['doc_number'] ?? '').toString(),
              'date': (mv['date'] ?? mv['doc_date'] ?? '').toString(),
            },
          );
        }
        return MapEntry(k.toString(), {'number': '', 'date': ''});
      });
    } else {
      checklist.documentsInfo = {};
    }

    checklist.vesselName = json['vessel_name']?.toString();
    checklist.testData = json['test_data'] == true;
    checklist.serialNumber = json['serial_number']?.toString();
    checklist.regNumber = json['reg_number']?.toString();
    checklist.inventoryNumber = (json['inventory_number'] ?? json['inv_number'])?.toString();
    checklist.equipmentLocation =
        (json['equipment_location'] ?? json['location'])?.toString();
    checklist.manufacturer = json['manufacturer']?.toString();
    checklist.manufactureYear = json['manufacture_year']?.toString();
    checklist.diameter = json['diameter']?.toString();
    checklist.workingPressure = json['working_pressure']?.toString();
    checklist.wallThickness = json['wall_thickness']?.toString();
    checklist.purpose = json['purpose']?.toString();
    checklist.commissioningYear = json['commissioning_year']?.toString();
    checklist.designPressure = json['design_pressure']?.toString();
    checklist.testPressure = json['test_pressure']?.toString();
    checklist.workingTemperature =
        (json['working_medium_temperature'] ?? json['working_temperature'])?.toString();
    checklist.designTemperature = json['design_temperature']?.toString();
    checklist.workingMedium = json['working_medium']?.toString();
    checklist.mediumCharacteristics = json['medium_characteristics']?.toString();
    checklist.hazardClass = json['hazard_class']?.toString();
    checklist.explosionHazard = json['explosion_hazard']?.toString();
    checklist.fireHazard = json['fire_hazard']?.toString();
    checklist.designation = json['designation']?.toString();
    checklist.connectionScheme = json['connection_scheme']?.toString();
    checklist.climaticVersion = json['climatic_version']?.toString();
    checklist.emptyMass = json['empty_mass']?.toString();
    checklist.loadCycles = json['load_cycles']?.toString();
    checklist.serviceLife = json['service_life']?.toString();
    checklist.vesselGroup = json['vessel_group']?.toString();
    checklist.vesselInstalled = json['vessel_installed']?.toString();
    checklist.supervisoryRemarks = json['supervisory_remarks']?.toString();
    checklist.accidentsInfo = json['accidents_info']?.toString();
    checklist.repairInfo = json['repair_info']?.toString();
    checklist.mediumGroup = json['medium_group']?.toString();
    checklist.corrosionAllowance = json['corrosion_allowance']?.toString();
    checklist.calculationResult = json['calculation_result']?.toString();
    checklist.technicalState = json['technical_state']?.toString();
    checklist.contractNumber = json['contract_number']?.toString();
    checklist.contractDate = json['contract_date']?.toString();
    checklist.workPeriodFrom = json['work_period_from']?.toString();
    checklist.workPeriodTo = json['work_period_to']?.toString();
    checklist.workBasis = json['work_basis']?.toString();
    checklist.techCardNumber = json['tech_card_number']?.toString();
    checklist.documentationConclusion = json['documentation_conclusion']?.toString();
    checklist.vikConclusionText = json['vik_conclusion_text']?.toString();
    checklist.vikRoughness = json['vik_roughness']?.toString();
    checklist.vikIllumination =
        (json['vik_illumination'] ?? json['illumination'])?.toString();
    checklist.uzkConclusionText = json['uzk_conclusion_text']?.toString();
    checklist.mpkConclusionText = json['mpk_conclusion_text']?.toString();
    checklist.opoHazardClass = json['opo_hazard_class']?.toString();
    checklist.opoRegNumber = json['opo_reg_number']?.toString();
    checklist.operationalConclusion = json['operational_conclusion']?.toString();
    final op = json['operational_diagnostics'] ?? json['functional_diagnostics'];
    if (op is Map) {
      checklist.operationalDiagnostics = op.map(
        (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
      );
    }
    checklist.previousInspectionResult = json['previous_inspection_result']?.toString();
    checklist.previousInspections = _parseList(
      json['previous_inspections'],
      PreviousInspectionRecord.fromJson,
    );
    checklist.constructionType = json['construction_type']?.toString();
    checklist.orientation = json['orientation']?.toString() ??
        _orientationFromConstruction(checklist.constructionType);
    checklist.volume = json['volume']?.toString();
    checklist.schemeIndex = json['scheme_index']?.toString();
    checklist.connectionSchemeFile = json['connection_scheme_file']?.toString();
    checklist.residualLifeText = json['residual_life_text']?.toString();
    final baseRaw = json['base_vessel_scheme'];
    if (baseRaw is Map) {
      checklist.baseVesselScheme =
          BaseVesselScheme.fromJson(Map<String, dynamic>.from(baseRaw));
    }
    final standaloneGeometry = json['scheme_geometry'];
    if ((checklist.baseVesselScheme?.geometry?.isEmpty ?? true) && standaloneGeometry is Map && standaloneGeometry.isNotEmpty) {
      checklist.baseVesselScheme ??= BaseVesselScheme();
      checklist.baseVesselScheme!.geometry = Map<String, dynamic>.from(standaloneGeometry);
    }
    final custRaw = json['customer_info'];
    if (custRaw is Map) {
      checklist.customerInfo = custRaw.map(
        (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
      );
    }
    final contrRaw = json['contractor_info'];
    if (contrRaw is Map) {
      checklist.contractorInfo = contrRaw.map(
        (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
      );
    }

    checklist.vesselElements = _parseList(json['vessel_elements'], VesselElement.fromJson);
    checklist.heatTreatmentRecords =
        _parseList(json['heat_treatment_records'], HeatTreatmentRecord.fromJson);
    checklist.hydraulicTestHistory =
        _parseList(json['hydraulic_test_history'], HydraulicTestRecord.fromJson);
    checklist.ndtControlHistory =
        _parseList(json['ndt_control_history'], NdtControlRecord.fromJson);
    checklist.repairHistory = _parseList(json['repair_history'], RepairRecord.fromJson);
    checklist.fittingsAndInstruments =
        _parseList(json['fittings_and_instruments'], FittingInstrument.fromJson);

    final calcRaw = json['calculation_data'];
    if (calcRaw is Map) {
      checklist.calculationData = Map<String, dynamic>.from(calcRaw);
    }

    checklist.factoryPlatePhoto = json['factory_plate_photo']?.toString();
    checklist.controlSchemeImage = json['control_scheme_image']?.toString();

    checklist.matchesDrawing = _asBool(json['matches_drawing']);
    checklist.hasThermalInsulation = _asBool(json['has_thermal_insulation']);
    checklist.anticorrosionCoatingState = json['anticorrosion_coating_state']?.toString();
    checklist.supportState = json['support_state']?.toString();
    checklist.fastenersState = json['fasteners_state']?.toString();
    checklist.hasFlangeMisalignment = _asBool(json['has_flange_misalignment']);
    checklist.hasNozzleMisalignment = _asBool(json['has_nozzle_misalignment']);
    checklist.hasVesselRepairs = _asBool(json['has_vessel_repairs']);
    checklist.hasTpaRepairs = _asBool(json['has_tpa_repairs']);
    checklist.internalDevicesState = json['internal_devices_state']?.toString();

    // ЗРА
    final zraRaw = json['zra_items'];
    if (zraRaw is List) {
      checklist.zraItems = zraRaw
          .whereType<Map>()
          .map((e) => ZraItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    // СППК
    final sppkRaw = json['sppk_items'];
    if (sppkRaw is List) {
      checklist.sppkItems = sppkRaw
          .whereType<Map>()
          .map((e) => SppkItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    final swRaw = json['switching_device'];
    if (swRaw is Map) {
      checklist.switchingDevice = SwitchingDevice.fromJson(Map<String, dynamic>.from(swRaw));
    }

    final gaugeRaw = json['gauge'];
    if (gaugeRaw is Map) {
      checklist.gauge = Gauge.fromJson(Map<String, dynamic>.from(gaugeRaw));
    }

    final lsRaw = json['level_sensor'];
    if (lsRaw is Map) {
      checklist.levelSensor = LevelSensor.fromJson(Map<String, dynamic>.from(lsRaw));
    }

    final laRaw = json['level_alarm'];
    if (laRaw is Map) {
      checklist.levelAlarm = LevelAlarm.fromJson(Map<String, dynamic>.from(laRaw));
    }

    final viRaw = json['valve_inspections'];
    if (viRaw is List) {
      checklist.valveInspections = viRaw
          .whereType<Map>()
          .map((e) => ValveInspection.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    final ovRaw = json['ovality_measurements'];
    if (ovRaw is List) {
      checklist.ovalityMeasurements = ovRaw
          .whereType<Map>()
          .map((e) => OvalityMeasurement.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    final defRaw = json['deflection_measurements'];
    if (defRaw is List) {
      checklist.deflectionMeasurements = defRaw
          .whereType<Map>()
          .map((e) => DeflectionMeasurement.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    checklist.hasLocalDeformations = _asBool(json['has_local_deformations']);
    checklist.hasExternalDefects = _asBool(json['has_external_defects']);
    checklist.hasInternalDefects = _asBool(json['has_internal_defects']);
    checklist.hasArmatureDefects = _asBool(json['has_armature_defects']);

    final htRaw = json['hardness_tests'];
    if (htRaw is List) {
      checklist.hardnessTests = htRaw
          .whereType<Map>()
          .map((e) => HardnessTest.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    final wiRaw = json['weld_inspections'];
    if (wiRaw is List) {
      checklist.weldInspections = wiRaw
          .whereType<Map>()
          .map((e) => WeldInspection.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    final tmRaw = json['thickness_measurements'];
    if (tmRaw is List) {
      checklist.thicknessMeasurements = tmRaw
          .whereType<Map>()
          .map((e) => ThicknessMeasurement.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    final uztRaw = json['uzt_schemes'];
    if (uztRaw is List) {
      checklist.uztSchemes = uztRaw
          .whereType<Map>()
          .map((e) => UztScheme.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    final ieRaw = json['inspection_engineers'];
    if (ieRaw is List) {
      checklist.inspectionEngineers = ieRaw
          .whereType<Map>()
          .map((e) => InspectionEngineer.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    final ndtRaw = json['ndt_methods'];
    if (ndtRaw is List) {
      checklist.ndtMethods = ndtRaw.map((e) => e.toString()).toList();
    }

    final vdRaw = json['visual_defects'];
    if (vdRaw is List) {
      checklist.visualDefects = vdRaw
          .whereType<Map>()
          .map((e) => VisualDefect.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    checklist.conclusion = json['conclusion']?.toString();
    
    final adRaw = json['additional_data'];
    if (adRaw is Map) {
      checklist.additionalData = Map<String, dynamic>.from(adRaw);
    }

  }

  static List<T> _parseList<T>(
    dynamic raw,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((e) => fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }
}

class ZraItem {
  String? quantity;
  String? typeSize;
  String? techNumber;
  String? serialNumber;
  String? locationOnScheme;

  ZraItem();
  
  Map<String, dynamic> toJson() => {
    'quantity': quantity,
    'type_size': typeSize,
    'tech_number': techNumber,
    'serial_number': serialNumber,
    'location_on_scheme': locationOnScheme,
  };

  factory ZraItem.fromJson(Map<String, dynamic> json) {
    final item = ZraItem();
    item.quantity = json['quantity']?.toString();
    item.typeSize = json['type_size']?.toString();
    item.techNumber = json['tech_number']?.toString();
    item.serialNumber = json['serial_number']?.toString();
    item.locationOnScheme = json['location_on_scheme']?.toString();
    return item;
  }
}

class SppkItem {
  String? quantity;
  String? typeSize;
  String? techNumber;
  String? serialNumber;
  String? locationOnScheme;

  SppkItem();
  
  Map<String, dynamic> toJson() => {
    'quantity': quantity,
    'type_size': typeSize,
    'tech_number': techNumber,
    'serial_number': serialNumber,
    'location_on_scheme': locationOnScheme,
  };

  factory SppkItem.fromJson(Map<String, dynamic> json) {
    final item = SppkItem();
    item.quantity = json['quantity']?.toString();
    item.typeSize = json['type_size']?.toString();
    item.techNumber = json['tech_number']?.toString();
    item.serialNumber = json['serial_number']?.toString();
    item.locationOnScheme = json['location_on_scheme']?.toString();
    return item;
  }
}

class SwitchingDevice {
  String? quantity;
  String? typeSize;
  String? techNumber;
  String? serialNumber;
  bool? hasVik;
  bool? hasUzt;

  SwitchingDevice();
  
  Map<String, dynamic> toJson() => {
    'quantity': quantity,
    'type_size': typeSize,
    'tech_number': techNumber,
    'serial_number': serialNumber,
    'has_vik': hasVik,
    'has_uzt': hasUzt,
  };

  factory SwitchingDevice.fromJson(Map<String, dynamic> json) {
    final d = SwitchingDevice();
    d.quantity = json['quantity']?.toString();
    d.typeSize = json['type_size']?.toString();
    d.techNumber = json['tech_number']?.toString();
    d.serialNumber = json['serial_number']?.toString();
    d.hasVik = VesselChecklist._asBool(json['has_vik']);
    d.hasUzt = VesselChecklist._asBool(json['has_uzt']);
    return d;
  }
}

class Gauge {
  bool? hasMetrologicalVerification;
  String? verificationDate;
  String? serialNumber;

  Gauge();
  
  Map<String, dynamic> toJson() => {
    'has_metrological_verification': hasMetrologicalVerification,
    'verification_date': verificationDate,
    'serial_number': serialNumber,
  };

  factory Gauge.fromJson(Map<String, dynamic> json) {
    final g = Gauge();
    g.hasMetrologicalVerification =
        VesselChecklist._asBool(json['has_metrological_verification']);
    g.verificationDate = json['verification_date']?.toString();
    g.serialNumber = json['serial_number']?.toString();
    return g;
  }
}

class LevelSensor {
  String? type;
  String? serialNumber;
  String? location;

  LevelSensor();
  
  Map<String, dynamic> toJson() => {
    'type': type,
    'serial_number': serialNumber,
    'location': location,
  };

  factory LevelSensor.fromJson(Map<String, dynamic> json) {
    final s = LevelSensor();
    s.type = json['type']?.toString();
    s.serialNumber = json['serial_number']?.toString();
    s.location = json['location']?.toString();
    return s;
  }
}

class LevelAlarm {
  String? type;
  String? serialNumber;
  String? location;

  LevelAlarm();
  
  Map<String, dynamic> toJson() => {
    'type': type,
    'serial_number': serialNumber,
    'location': location,
  };

  factory LevelAlarm.fromJson(Map<String, dynamic> json) {
    final a = LevelAlarm();
    a.type = json['type']?.toString();
    a.serialNumber = json['serial_number']?.toString();
    a.location = json['location']?.toString();
    return a;
  }
}

class ValveInspection {
  String elementName;
  String locationOnScheme;
  String? technicalState;
  bool? hasUzt;
  
  ValveInspection({
    required this.elementName,
    required this.locationOnScheme,
    this.technicalState,
    this.hasUzt,
  });
  
  Map<String, dynamic> toJson() => {
    'element_name': elementName,
    'location_on_scheme': locationOnScheme,
    'technical_state': technicalState,
    'has_uzt': hasUzt,
  };

  factory ValveInspection.fromJson(Map<String, dynamic> json) {
    return ValveInspection(
      elementName: (json['element_name'] ?? '').toString(),
      locationOnScheme: (json['location_on_scheme'] ?? '').toString(),
      technicalState: json['technical_state']?.toString(),
      hasUzt: VesselChecklist._asBool(json['has_uzt']),
    );
  }
}

class OvalityMeasurement {
  String sectionNumber;
  double? maxDiameter;
  double? minDiameter;
  double? deviationPercent;
  
  OvalityMeasurement({
    required this.sectionNumber,
    this.maxDiameter,
    this.minDiameter,
    this.deviationPercent,
  });
  
  Map<String, dynamic> toJson() => {
    'section_number': sectionNumber,
    'max_diameter': maxDiameter,
    'min_diameter': minDiameter,
    'deviation_percent': deviationPercent,
  };

  factory OvalityMeasurement.fromJson(Map<String, dynamic> json) {
    return OvalityMeasurement(
      sectionNumber: (json['section_number'] ?? '').toString(),
      maxDiameter: VesselChecklist._asDouble(json['max_diameter']),
      minDiameter: VesselChecklist._asDouble(json['min_diameter']),
      deviationPercent: VesselChecklist._asDouble(json['deviation_percent']),
    );
  }
}

class DeflectionMeasurement {
  String sectionNumber;
  double? deflectionMm;
  double? deflectionPercent;
  
  DeflectionMeasurement({
    required this.sectionNumber,
    this.deflectionMm,
    this.deflectionPercent,
  });
  
  Map<String, dynamic> toJson() => {
    'section_number': sectionNumber,
    'deflection_mm': deflectionMm,
    'deflection_percent': deflectionPercent,
  };

  factory DeflectionMeasurement.fromJson(Map<String, dynamic> json) {
    return DeflectionMeasurement(
      sectionNumber: (json['section_number'] ?? '').toString(),
      deflectionMm: VesselChecklist._asDouble(json['deflection_mm']),
      deflectionPercent: VesselChecklist._asDouble(json['deflection_percent']),
    );
  }
}

class HardnessTest {
  String? sectionProfileId;
  String? weldId;
  int? modelRevision;
  String weldNumber;
  String? areaNumber;
  String? location;
  /// Наименование элемента сосуда (обечайка, днище…) — не путать с № точки.
  String? elementName;
  /// Номер точки на схеме (T1, T2…).
  String? pointNumber;
  /// Марка стали (авто из элементов / паспорта).
  String? steelGrade;
  String? allowedHardnessBase;
  String? allowedHardnessWeld;
  String? hardnessBase;
  String? hardnessWeld;
  String? hardnessHaz;
  String? hardnessBaseT1;
  String? hardnessBaseT5;
  String? hardnessHazT2;
  String? hardnessHazT4;
  double? xPercent;
  double? yPercent;
  
  HardnessTest({required this.weldNumber});
  
  Map<String, dynamic> toJson() => {
    'weld_number': weldNumber,
    'section_profile_id': sectionProfileId,
    'weld_id': weldId,
    'model_revision': modelRevision,
    if(sectionProfileId!=null) 'result_status': [hardnessBase,hardnessWeld,hardnessHaz,hardnessBaseT1,hardnessBaseT5,hardnessHazT2,hardnessHazT4].any((s)=>s!=null&&s.trim().isNotEmpty)?'recorded':'planned',
    'location': location ?? weldNumber,
    'element': elementName ?? location,
    'element_name': elementName ?? location,
    'point_number': pointNumber ?? areaNumber,
    'area_number': areaNumber ?? pointNumber,
    'steel_grade': steelGrade,
    'material': steelGrade,
    'allowed_hardness_base': allowedHardnessBase,
    'allowed_hardness_weld': allowedHardnessWeld,
    'hardness_base': hardnessBase ?? hardnessBaseT1,
    'hardness_weld': hardnessWeld,
    'hardness_haz': hardnessHaz ?? hardnessHazT2,
    'hardness_base_t1': hardnessBaseT1 ?? hardnessBase,
    'hardness_base_t5': hardnessBaseT5 ?? hardnessBase,
    'hardness_haz_t2': hardnessHazT2 ?? hardnessHaz,
    'hardness_haz_t4': hardnessHazT4 ?? hardnessHaz,
    'x_percent': xPercent,
    'y_percent': yPercent,
  };

  factory HardnessTest.fromJson(Map<String, dynamic> json) {
    final t = HardnessTest(weldNumber: (json['weld_number'] ?? json['location'] ?? '').toString());
    t.sectionProfileId=json['section_profile_id']?.toString();
    t.weldId=json['weld_id']?.toString();
    t.modelRevision=(json['model_revision'] as num?)?.toInt();
    t.areaNumber = json['area_number']?.toString();
    t.location = json['location']?.toString();
    t.elementName = (json['element_name'] ?? json['element'] ?? json['location'])?.toString();
    t.pointNumber = (json['point_number'] ?? json['area_number'])?.toString();
    t.steelGrade = (json['steel_grade'] ?? json['material'] ?? json['grade'])?.toString();
    t.allowedHardnessBase = json['allowed_hardness_base']?.toString();
    t.allowedHardnessWeld = json['allowed_hardness_weld']?.toString();
    t.hardnessBase = json['hardness_base']?.toString();
    t.hardnessWeld = json['hardness_weld']?.toString();
    t.hardnessHaz = json['hardness_haz']?.toString();
    t.hardnessBaseT1 = json['hardness_base_t1']?.toString();
    t.hardnessBaseT5 = json['hardness_base_t5']?.toString();
    t.hardnessHazT2 = json['hardness_haz_t2']?.toString();
    t.hardnessHazT4 = json['hardness_haz_t4']?.toString();
    t.xPercent = VesselChecklist._asDouble(json['x_percent']);
    t.yPercent = VesselChecklist._asDouble(json['y_percent']);
    return t;
  }
}

class WeldInspection {
  String? weldId;
  String? schemeZoneId;
  int? modelRevision;
  String weldNumber;
  String? locationOnControlMap;
  String? controlMethod; // MPK | UZK
  String? pvkDefect;
  String? uzkDefect;
  String? defectDescription;
  String? conclusion;
  /// Характер дефекта: объёмный | плоскостной
  String? character;
  String? defectNumber;
  String? equivalentArea;
  String? depth;
  String? length;
  double? xPercent;
  double? yPercent;
  
  WeldInspection({required this.weldNumber});
  
  Map<String, dynamic> toJson() => {
    'weld_number': weldNumber,
    'weld_id': weldId,
    'scheme_zone_id': schemeZoneId,
    'model_revision': modelRevision,
    if(schemeZoneId!=null) 'result_status': [pvkDefect,uzkDefect,defectDescription,conclusion].any((s)=>s!=null&&s.trim().isNotEmpty)?'recorded':'planned',
    'joint': weldNumber,
    'location_on_control_map': locationOnControlMap,
    'control_method': controlMethod,
    'pvk_defect': pvkDefect,
    'uzk_defect': uzkDefect,
    'defect_description': defectDescription ??
        (controlMethod?.toUpperCase() == 'UZK' ? uzkDefect : pvkDefect),
    'conclusion': conclusion,
    'character': character,
    'form': character,
    'defect_character': character,
    'defect_number': defectNumber,
    'equivalent_area': equivalentArea,
    'area': equivalentArea,
    'depth': depth,
    'length': length,
    'x_percent': xPercent,
    'y_percent': yPercent,
  };

  factory WeldInspection.fromJson(Map<String, dynamic> json) {
    final w = WeldInspection(weldNumber: (json['weld_number'] ?? json['joint'] ?? '').toString());
    w.weldId = json['weld_id']?.toString();
    w.schemeZoneId = json['scheme_zone_id']?.toString();
    w.modelRevision = (json['model_revision'] as num?)?.toInt();
    w.locationOnControlMap = json['location_on_control_map']?.toString();
    w.controlMethod = json['control_method']?.toString() ?? json['method']?.toString();
    w.pvkDefect = json['pvk_defect']?.toString();
    w.uzkDefect = json['uzk_defect']?.toString();
    w.defectDescription = json['defect_description']?.toString();
    w.conclusion = json['conclusion']?.toString();
    w.character = (json['character'] ?? json['form'] ?? json['defect_character'])?.toString();
    w.defectNumber = json['defect_number']?.toString();
    w.equivalentArea = (json['equivalent_area'] ?? json['area'])?.toString();
    w.depth = json['depth']?.toString();
    w.length = json['length']?.toString();
    w.xPercent = VesselChecklist._asDouble(json['x_percent']);
    w.yPercent = VesselChecklist._asDouble(json['y_percent']);
    return w;
  }
}

class ThicknessDefaults {
  final double? nominalThickness;
  final double? minAllowedThickness;
  final String? basis;
  const ThicknessDefaults({this.nominalThickness, this.minAllowedThickness, this.basis});

  static double? parse(dynamic value) {
    final number = double.tryParse((value ?? '').toString().trim().replaceAll(',', '.'));
    return number != null && number.isFinite && number > 0 ? number : null;
  }

  factory ThicknessDefaults.fromJson(Map<String, dynamic> data) => ThicknessDefaults(
    nominalThickness: parse(data['nominal_thickness']),
    minAllowedThickness: parse(data['min_allowed_thickness']),
    basis: data['basis']?.toString(),
  );
  Map<String, dynamic> toJson() => {
    'nominal_thickness': nominalThickness, 'min_allowed_thickness': minAllowedThickness, 'basis': basis,
  };
  void applyTo(Iterable<ThicknessMeasurement> points, {ThicknessDefaults? previous}) {
    for (final point in points) {
      if (point.nominalThickness == null || (previous != null && point.nominalThickness == previous.nominalThickness)) {
        point.nominalThickness = nominalThickness;
      }
      if (point.minAllowedThickness == null || (previous != null && point.minAllowedThickness == previous.minAllowedThickness)) {
        point.minAllowedThickness = minAllowedThickness;
      }
    }
  }
}

class ThicknessMeasurement {
  String location; // Наименование элемента (обечайка, днище, патрубок)
  String sectionNumber; // № точки (T1, T2…)
  double? nominalThickness; // Номинальная толщина, мм
  double? thickness; // Фактическая толщина, мм
  double? minAllowedThickness; // Отбраковочная толщина, мм
  String? comment;
  double? xPercent; // Позиция на схеме X
  double? yPercent; // Позиция на схеме Y
  List<String> photos = []; // Фото замеров для отчёта
  /// id точки на базовой схеме (если есть)
  String? schemePointId;

  ThicknessMeasurement({
    required this.location,
    required this.sectionNumber,
  });

  Map<String, dynamic> toJson() => {
    'location': location,
    'element': location,
    'element_name': location,
    'section_number': sectionNumber,
    'point_number': sectionNumber,
    'nominal_thickness': nominalThickness,
    'thickness': thickness,
    'min_allowed_thickness': minAllowedThickness,
    'comment': comment,
    'x_percent': xPercent,
    'y_percent': yPercent,
    'photos': photos,
    'scheme_point_id': schemePointId,
  };

  factory ThicknessMeasurement.fromJson(Map<String, dynamic> json) {
    final t = ThicknessMeasurement(
      location: (json['location'] ?? json['element_name'] ?? json['element'] ?? '').toString(),
      sectionNumber: (json['section_number'] ?? json['point_number'] ?? '').toString(),
    );
    t.nominalThickness = VesselChecklist._asDouble(json['nominal_thickness']);
    t.thickness = VesselChecklist._asDouble(json['thickness']);
    t.minAllowedThickness = VesselChecklist._asDouble(json['min_allowed_thickness']);
    t.comment = json['comment']?.toString();
    t.xPercent = VesselChecklist._asDouble(json['x_percent']);
    t.yPercent = VesselChecklist._asDouble(json['y_percent']);
    t.schemePointId = json['scheme_point_id']?.toString();
    final ph = json['photos'];
    if (ph is List) {
      t.photos = ph.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    }
    return t;
  }
}

class InspectionEngineer {
  String method; // ВИК, УЗК, УЗТ, ПВК и т.д.
  String? engineerId;
  String? fullName;
  String? certificateNumber;
  String? validUntil;

  InspectionEngineer({required this.method});

  Map<String, dynamic> toJson() => {
    'method': method,
    'engineer_id': engineerId,
    'full_name': fullName,
    'certificate_number': certificateNumber,
    'valid_until': validUntil,
  };

  factory InspectionEngineer.fromJson(Map<String, dynamic> json) {
    final e = InspectionEngineer(method: (json['method'] ?? '').toString());
    e.engineerId = json['engineer_id']?.toString();
    e.fullName = json['full_name']?.toString();
    e.certificateNumber = json['certificate_number']?.toString();
    e.validUntil = json['valid_until']?.toString();
    return e;
  }
}

/// Схема контроля УЗТ (связка «схема + таблица замеров»). П.3.2
class UztScheme {
  String label; // Название схемы, напр. «Схема 1 — Обечайка»
  String? schemeImagePath; // Путь к фото/схеме
  List<ThicknessMeasurement> measurements = [];

  UztScheme({required this.label});

  Map<String, dynamic> toJson() => {
        'label': label,
        'scheme_image_path': schemeImagePath,
        'measurements': measurements.map((e) => e.toJson()).toList(),
      };

  factory UztScheme.fromJson(Map<String, dynamic> json) {
    final s = UztScheme(label: (json['label'] ?? 'Схема').toString());
    s.schemeImagePath = json['scheme_image_path']?.toString();
    final mRaw = json['measurements'];
    if (mRaw is List) {
      s.measurements = mRaw
          .whereType<Map>()
          .map((e) => ThicknessMeasurement.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return s;
  }
}

class VisualDefect {
  String? defectType; // коррозия, вмятина, трещина, и т.д.
  String? location; // одновременно — «объект контроля» (фундаменты, сварные соединения и т.д.)
  String? size;
  String? description;
  // Зона осмотра — «external» (наружный) / «internal» (внутренний) —
  // нужна, чтобы объект попал в нужный раздел таблицы результатов ВИК.
  String? zone;
  // Итоговая оценка качества по объекту контроля (Годен / Не годен).
  String? assessment;
  // Объём контроля по объекту (напр. «100%»).
  String? scope;
  /// Для трубопроводов: номер шва, ориентация, размеры дефекта.
  String? weldNumber;
  String? diameter;
  String? clockPosition;
  String? lengthMm;
  String? widthMm;
  String? depthMm;
  List<String> photos = [];

  VisualDefect();

  Map<String, dynamic> toJson() => {
    'defect_type': defectType,
    'location': location,
    'object': location,
    'size': size,
    'description': description,
    'zone': zone,
    'assessment': assessment,
    'scope': scope,
    'weld_number': weldNumber,
    'joint_number': weldNumber,
    'diameter': diameter,
    'dn': diameter,
    'clock': clockPosition,
    'orientation': clockPosition,
    'clock_position': clockPosition,
    'length': lengthMm,
    'length_mm': lengthMm,
    'width': widthMm,
    'width_mm': widthMm,
    'depth': depthMm,
    'depth_mm': depthMm,
    'photos': photos,
  };

  factory VisualDefect.fromJson(Map<String, dynamic> json) {
    final d = VisualDefect();
    d.defectType = json['defect_type']?.toString();
    d.location = json['location']?.toString() ?? json['object']?.toString();
    d.size = json['size']?.toString();
    d.description = json['description']?.toString();
    d.zone = json['zone']?.toString();
    d.assessment = json['assessment']?.toString();
    d.scope = json['scope']?.toString();
    d.weldNumber =
        (json['weld_number'] ?? json['joint_number'])?.toString();
    d.diameter = (json['diameter'] ?? json['dn'])?.toString();
    d.clockPosition =
        (json['clock'] ?? json['orientation'] ?? json['clock_position'])
            ?.toString();
    d.lengthMm = (json['length'] ?? json['length_mm'])?.toString();
    d.widthMm = (json['width'] ?? json['width_mm'])?.toString();
    d.depthMm = (json['depth'] ?? json['depth_mm'])?.toString();
    final ph = json['photos'];
    if (ph is List) {
      d.photos = ph.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    }
    return d;
  }
}

class VesselElement {
  String? name;
  String? diameterMm;
  String? lengthMm;
  String? wallThicknessMm;
  String? calcThickness; // расчётная толщина до прибавки на коррозию
  String? material;
  String? gost;
  String? weldData;
  String? electrodes;
  String? ndtMethod;
  // Механические испытания материала (табл. материалов в отчёте)
  String? yieldStrength;
  String? tensileStrength;
  String? elongation;
  String? reduction;
  String? impact;
  String? testTemperature;
  String? specimenType;

  VesselElement();

  Map<String, dynamic> toJson() => {
        'name': name,
        'diameter_mm': diameterMm,
        'length_mm': lengthMm,
        'wall_thickness_mm': wallThicknessMm,
        'calc_thickness': calcThickness,
        'material': material,
        'gost': gost,
        'weld_data': weldData,
        'electrodes': electrodes,
        'ndt_method': ndtMethod,
        'yield_strength': yieldStrength,
        'tensile_strength': tensileStrength,
        'elongation': elongation,
        'reduction': reduction,
        'impact': impact,
        'temperature': testTemperature,
        'specimen_type': specimenType,
      };

  factory VesselElement.fromJson(Map<String, dynamic> json) {
    final e = VesselElement();
    e.name = json['name']?.toString();
    e.diameterMm = json['diameter_mm']?.toString();
    e.lengthMm = json['length_mm']?.toString();
    e.wallThicknessMm = json['wall_thickness_mm']?.toString();
    e.calcThickness =
        (json['calc_thickness'] ?? json['calculated_thickness'])?.toString();
    e.material = json['material']?.toString();
    e.gost = json['gost']?.toString();
    e.weldData = json['weld_data']?.toString();
    e.electrodes = json['electrodes']?.toString();
    e.ndtMethod = json['ndt_method']?.toString();
    e.yieldStrength = json['yield_strength']?.toString();
    e.tensileStrength = json['tensile_strength']?.toString();
    e.elongation = json['elongation']?.toString();
    e.reduction = json['reduction']?.toString();
    e.impact = json['impact']?.toString();
    e.testTemperature = json['temperature']?.toString();
    e.specimenType = json['specimen_type']?.toString();
    return e;
  }
}

class PreviousInspectionRecord {
  String? kind;
  String? date;
  String? reportNumber;
  String? result;
  String? scope;
  String? organization;

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'type': kind,
        'date': date,
        'report_number': reportNumber,
        'result': result,
        'scope': scope,
        'volume': scope,
        'organization': organization,
      };

  static PreviousInspectionRecord fromJson(Map<String, dynamic> json) {
    final r = PreviousInspectionRecord();
    r.kind = (json['kind'] ?? json['type'])?.toString();
    r.date = json['date']?.toString();
    r.reportNumber = json['report_number']?.toString();
    r.result = json['result']?.toString();
    r.scope = (json['scope'] ?? json['volume'])?.toString();
    r.organization = (json['organization'] ?? json['executor'])?.toString();
    return r;
  }
}

class HeatTreatmentRecord {
  String? element;
  String? type;
  /// Режим термообработки (отдельное поле, п.14).
  String? mode;
  String? temperature;
  String? duration;
  String? cooling;

  HeatTreatmentRecord();

  Map<String, dynamic> toJson() => {
        'element': element,
        'type': type,
        'mode': mode,
        'regime': mode,
        'temperature': temperature,
        'duration': duration,
        'cooling': cooling,
      };

  factory HeatTreatmentRecord.fromJson(Map<String, dynamic> json) {
    final r = HeatTreatmentRecord();
    r.element = json['element']?.toString();
    r.type = json['type']?.toString();
    r.mode = (json['mode'] ?? json['regime'] ?? json['heat_mode'])?.toString();
    r.temperature = json['temperature']?.toString();
    r.duration = json['duration']?.toString();
    r.cooling = json['cooling']?.toString();
    return r;
  }
}

class HydraulicTestRecord {
  String? date;
  String? testType;
  String? pressure;
  String? medium;
  String? temperature;
  String? note;

  HydraulicTestRecord();

  Map<String, dynamic> toJson() => {
        'date': date,
        'test_type': testType,
        'type': testType,
        'pressure': pressure,
        'medium': medium,
        'temperature': temperature,
        'note': note,
      };

  factory HydraulicTestRecord.fromJson(Map<String, dynamic> json) {
    final r = HydraulicTestRecord();
    r.date = json['date']?.toString();
    r.testType = (json['test_type'] ?? json['type'])?.toString();
    r.pressure = json['pressure']?.toString();
    r.medium = json['medium']?.toString();
    r.temperature = json['temperature']?.toString();
    r.note = json['note']?.toString();
    return r;
  }
}

class NdtControlRecord {
  String? date;
  String? kind;
  String? scope;
  String? result;
  String? organization;

  NdtControlRecord();

  Map<String, dynamic> toJson() => {
        'date': date,
        'kind': kind,
        'type': kind,
        'control_type': kind,
        'scope': scope,
        'volume': scope,
        'result': result,
        'organization': organization,
      };

  factory NdtControlRecord.fromJson(Map<String, dynamic> json) {
    final r = NdtControlRecord();
    r.date = json['date']?.toString();
    r.kind = (json['kind'] ?? json['type'] ?? json['control_type'])?.toString();
    r.scope = (json['scope'] ?? json['volume'])?.toString();
    r.result = json['result']?.toString();
    r.organization = (json['organization'] ?? json['executor'])?.toString();
    return r;
  }
}

class RepairRecord {
  String? year;
  String? description;
  String? ndtResult;

  RepairRecord();

  Map<String, dynamic> toJson() => {
        'year': year,
        'description': description,
        'ndt_result': ndtResult,
      };

  factory RepairRecord.fromJson(Map<String, dynamic> json) {
    final r = RepairRecord();
    r.year = json['year']?.toString();
    r.description = json['description']?.toString();
    r.ndtResult = json['ndt_result']?.toString();
    return r;
  }
}

class FittingInstrument {
  String? name;
  String? quantity;
  String? dn;
  String? pressure;

  FittingInstrument();

  Map<String, dynamic> toJson() => {
        'name': name,
        'quantity': quantity,
        'dn': dn,
        'pressure': pressure,
      };

  factory FittingInstrument.fromJson(Map<String, dynamic> json) {
    final f = FittingInstrument();
    f.name = json['name']?.toString();
    f.quantity = json['quantity']?.toString();
    f.dn = json['dn']?.toString();
    f.pressure = json['pressure']?.toString();
    return f;
  }
}

/// Точка/зона контроля на базовой схеме сосуда (общая для всех методов НК).
class SchemeControlPoint {
  String? ownerId;
  String? weldId;
  int? modelRevision;
  String id;
  String number; // T1, Зона-1…
  String? elementName;
  String controlType; // uzt | hardness | uzk | mpk | vik | custom
  double? xPercent;
  double? yPercent;
  String? value;
  String? comment;

  SchemeControlPoint({
    required this.id,
    required this.number,
    this.controlType = 'custom',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'number': number,
        'point_number': number,
        'element': elementName,
        'element_name': elementName,
        'element_id': ownerId,
        'owner_id': ownerId,
        'weld_id': weldId,
        'model_revision': modelRevision,
        'control_type': controlType,
        'x_percent': xPercent,
        'y_percent': yPercent,
        'value': value,
        'comment': comment,
      };

  factory SchemeControlPoint.fromJson(Map<String, dynamic> json) {
    final p = SchemeControlPoint(
      id: (json['id'] ?? '').toString(),
      number: (json['number'] ?? json['point_number'] ?? '').toString(),
      controlType: (json['control_type'] ?? 'custom').toString(),
    );
    p.elementName =
        (json['element_name'] ?? json['element'] ?? json['element_id'])?.toString();
    p.xPercent = VesselChecklist._asDouble(json['x_percent']);
    p.ownerId = json['owner_id']?.toString();
    p.weldId = json['weld_id']?.toString();
    p.modelRevision = (json['model_revision'] as num?)?.toInt();
    p.yPercent = VesselChecklist._asDouble(json['y_percent']);
    p.value = json['value']?.toString();
    p.comment = json['comment']?.toString();
    return p;
  }
}

/// Базовая схема сосуда: создаётся на ВИК, переиспользуется УЗТ/твёрдость/УЗК/МПК.
class BaseVesselScheme {
  String? imagePath;
  /// vik | drawing_template | upload | constructor
  String? source;
  String? orientation; // horizontal | vertical
  /// Параметрическая геометрия конструктора (JSON-совместимый Map).
  Map<String, dynamic>? geometry;
  List<SchemeControlPoint> points = [];

  BaseVesselScheme();

  Map<String, dynamic> toJson() => {
        'image_path': imagePath,
        'scheme_image_path': imagePath,
        'source': source,
        'orientation': orientation,
        if (geometry != null) 'geometry': geometry,
        'points': points.map((e) => e.toJson()).toList(),
      };

  factory BaseVesselScheme.fromJson(Map<String, dynamic> json) {
    final s = BaseVesselScheme();
    s.imagePath =
        (json['image_path'] ?? json['scheme_image_path'] ?? json['path'])?.toString();
    s.source = json['source']?.toString();
    s.orientation = json['orientation']?.toString();
    final g = json['geometry'];
    if (g is Map) {
      s.geometry = Map<String, dynamic>.from(g);
    }
    final raw = json['points'];
    if (raw is List) {
      s.points = raw
          .whereType<Map>()
          .map((e) => SchemeControlPoint.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return s;
  }
}

