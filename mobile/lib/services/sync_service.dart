import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as Path;
import 'package:path_provider/path_provider.dart';
import '../models/vessel_checklist.dart';
import '../models/compressor_checklist.dart';
import '../models/equipment.dart';
import '../models/assignment.dart';
import 'api_service.dart';
import 'inspection_archive_service.dart';
import 'database_service.dart';
import 'drawing_templates_service.dart';

/// Сервис для офлайн-режима и синхронизации данных
class SyncService {
  static Future<SyncResult>? _activeSync;

  Future<Map<String, dynamic>?> getCachedInspection(
          {required String equipmentId,
          String? assignmentId,
          String? reportFormId,
          String? inspectionId}) =>
      DatabaseService.cachedInspection(
          equipmentId: equipmentId,
          assignmentId: assignmentId,
          reportFormId: reportFormId,
          inspectionId: inspectionId);
  Future<void> cacheInspection(Map<String, dynamic> item) =>
      DatabaseService.cacheInspection(item);
  Future<Map<String, dynamic>?> getCachedDocument(String documentId) =>
      DatabaseService.cachedInspectionDocument(documentId);
  static const String _prefsKeyLastSync = 'last_sync';
  static const String _prefsKeyOfflineMode = 'offline_mode';

  static final RegExp _serverQuestionnaireIdRe = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  final ApiService _apiService = ApiService();
  static const int _uploadArchiveRetryCount = 3;
  static const Duration _uploadArchiveRetryDelay = Duration(seconds: 2);

  static String? _nonEmptyString(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty || s == 'null' ? null : s;
  }

  static String _queueKey(Map<String, dynamic> item) {
    final assignmentId = _nonEmptyString(item['assignment_id']) ?? '';
    final equipmentId = _nonEmptyString(item['equipment_id']) ?? '';
    final datePerformed = _nonEmptyString(item['date_performed']) ?? '';
    final form =
        item['data'] is Map ? item['data']['report_form_id'] ?? '' : '';
    final inspectionId = _nonEmptyString(item['inspection_id']) ?? '';
    return '$assignmentId|$equipmentId|$form|$datePerformed|$inspectionId';
  }

  static String _normalizeIsoDateTime(String? value) {
    if (value == null || value.trim().isEmpty) {
      return DateTime.now().toIso8601String();
    }
    try {
      return DateTime.parse(value.trim()).toIso8601String();
    } catch (_) {
      return DateTime.now().toIso8601String();
    }
  }

  /// Сохранить диагностику в локальное хранилище для последующей синхронизации
  Future<void> saveInspectionOffline({
    required String equipmentId,
    required VesselChecklist checklist,
    String? conclusion,
    required String inspectionDate,
    Map<String, String>? documentFiles,
    String? assignmentId, // ID задания (версия 3.3.0)
    String? inspectionId,
    String? sourceRevision,
    List<String>?
        verificationEquipmentIds, // ID выбранного оборудования для поверок
    String status = 'DRAFT', // DRAFT / SIGNED
  }) async {
    try {
      final checklistJson = checklist.toJson();
      final localDocumentId =
          checklist.additionalData?['_client_document_id']?.toString();
      final saved = (localDocumentId == null
              ? null
              : await getCachedDocument(localDocumentId)) ??
          await getCachedInspection(
              equipmentId: equipmentId,
              assignmentId: assignmentId,
              reportFormId: checklist.reportFormId,
              inspectionId: inspectionId);
      inspectionId ??= saved?['inspection_id']?.toString();
      sourceRevision ??= saved?['source_revision']?.toString();
      // Добавляем информацию о файлах документов (единый формат: docNumber -> {file_path, file_name})
      // Важно: этот формат должен совпадать с тем, как он читается в syncPendingInspections().
      final structuredDocumentFiles = <String, Map<String, dynamic>>{};

      // Также сохраняем системные вложения чек-листа (фото таблички / схема контроля),
      // чтобы они загрузились на сервер при синхронизации и были доступны в вебе/отчетах.
      // Эти ключи НЕ относятся к перечню документов 1..17.
      void addAttachmentIfPresent(String key) {
        final v = checklistJson[key];
        if (v is String && v.trim().isNotEmpty) {
          structuredDocumentFiles[key] = {
            'file_path': v,
            'file_name': Path.basename(v),
          };
        }
      }

      addAttachmentIfPresent('factory_plate_photo');
      addAttachmentIfPresent('control_scheme_image');
      addAttachmentIfPresent('connection_scheme_file');
      final vesselBase = checklistJson['base_vessel_scheme'];
      final geometry = vesselBase is Map ? vesselBase['geometry'] : null;
      if (geometry is Map && geometry['schema_version'] == 2) {
        for (final view in geometry['views'] as List? ?? []) {
          if (view is! Map) continue;
          final filePath = view['image_path']?.toString();
          final documentNumber = view['document_number']?.toString();
          if (filePath == null ||
              filePath.isEmpty ||
              documentNumber == null ||
              documentNumber.isEmpty) continue;
          structuredDocumentFiles[documentNumber] = {
            'file_path': filePath,
            'file_name': Path.basename(filePath),
          };
        }
      }
      final additionalData = checklistJson['additional_data'];
      if (additionalData is Map) {
        final objectPhotos = additionalData['object_photos'];
        if (objectPhotos is List) {
          for (var i = 0; i < objectPhotos.length; i++) {
            final path = objectPhotos[i]?.toString();
            if (path == null || path.trim().isEmpty) continue;
            structuredDocumentFiles['object_photo_$i'] = {
              'file_path': path,
              'file_name': Path.basename(path),
            };
          }
        }
      }
      if (documentFiles != null && documentFiles.isNotEmpty) {
        for (final entry in documentFiles.entries) {
          structuredDocumentFiles[entry.key] = {
            'file_path': entry.value,
            'file_name': Path.basename(entry.value),
          };
        }
        // Дублируем в data: иногда полезно для предпросмотра/отладки
        checklistJson['document_files'] = structuredDocumentFiles;
      }
      // Фото дефектов ВИК — загружаются на сервер с ключами vd_i_j для отчётов
      final vd = checklistJson['visual_defects'];
      if (vd is List) {
        for (var i = 0; i < vd.length; i++) {
          final d = vd[i];
          if (d is Map && d['photos'] is List) {
            final photos = d['photos'] as List;
            for (var j = 0; j < photos.length; j++) {
              final path = photos[j]?.toString();
              if (path != null && path.trim().isNotEmpty) {
                structuredDocumentFiles['vd_${i}_$j'] = {
                  'file_path': path,
                  'file_name': Path.basename(path),
                };
              }
            }
          }
        }
      }
      // Фото замеров УЗТ (точки замера толщины) — ключи uzt_point_i_j для отчётов
      final thickness = checklistJson['thickness_measurements'];
      if (thickness is List) {
        for (var i = 0; i < thickness.length; i++) {
          final t = thickness[i];
          if (t is Map && t['photos'] is List) {
            final photos = t['photos'] as List;
            for (var j = 0; j < photos.length; j++) {
              final path = photos[j]?.toString();
              if (path != null && path.trim().isNotEmpty) {
                structuredDocumentFiles['uzt_point_${i}_$j'] = {
                  'file_path': path,
                  'file_name': Path.basename(path),
                };
              }
            }
          }
        }
      }

      // Схемы и фото УЗТ (uzt_schemes)
      final uztSchemes = checklistJson['uzt_schemes'];
      if (uztSchemes is List) {
        for (var i = 0; i < uztSchemes.length; i++) {
          final scheme = uztSchemes[i];
          if (scheme is Map) {
            final schemePath = scheme['scheme_image_path']?.toString();
            if (schemePath != null && schemePath.trim().isNotEmpty) {
              structuredDocumentFiles['uzt_scheme_$i'] = {
                'file_path': schemePath,
                'file_name': Path.basename(schemePath),
              };
            }
            final measurements = scheme['measurements'];
            if (measurements is List) {
              for (var j = 0; j < measurements.length; j++) {
                final m = measurements[j];
                if (m is Map && m['photos'] is List) {
                  final photos = m['photos'] as List;
                  for (var k = 0; k < photos.length; k++) {
                    final path = photos[k]?.toString();
                    if (path != null && path.trim().isNotEmpty) {
                      structuredDocumentFiles['uzt_scheme_${i}_point_${j}_$k'] =
                          {
                        'file_path': path,
                        'file_name': Path.basename(path),
                      };
                    }
                  }
                }
              }
            }
          }
        }
      }

      final inspectionData = <String, dynamic>{
        if (inspectionId != null) 'inspection_id': inspectionId,
        if (sourceRevision != null) 'source_revision': sourceRevision,
        'equipment_id': equipmentId,
        'data': checklistJson,
        'conclusion': conclusion,
        'date_performed': _normalizeIsoDateTime(
          _nonEmptyString(inspectionDate) ??
              _nonEmptyString(checklistJson['inspection_date']),
        ),
        // Статус выставляется UI (вариант Б):
        // - "Сохранить" -> DRAFT
        // - "Подписать/Завершить" -> SIGNED
        'status': status,
        'timestamp': DateTime.now().toIso8601String(),
        // Сохраняем структурированный формат, чтобы синхронизация корректно загрузила файлы
        'document_files': structuredDocumentFiles,
        'assignment_id': assignmentId, // ID задания (версия 3.3.0)
        'verification_equipment_ids': verificationEquipmentIds ??
            [], // ID выбранного оборудования для поверок
      };
      inspectionData['client_document_id'] = localDocumentId ??
          saved?['client_document_id'] ??
          await DatabaseService.inspectionDocumentId(inspectionData);
      if (inspectionId != null) {
        final revision = await DatabaseService.getSyncMeta(
            'inspection_revision:$inspectionId');
        final latest = DateTime.tryParse(revision ?? '');
        final provided = DateTime.tryParse(sourceRevision ?? '');
        if (latest != null && (provided == null || latest.isAfter(provided)))
          inspectionData['source_revision'] = revision;
      }
      inspectionData['id'] =
          '${_queueKey(inspectionData)}|${status.toUpperCase()}'
          '${status.toUpperCase() == 'SIGNED' ? '|${inspectionData['timestamp']}' : ''}';
      await DatabaseService.enqueueInspection(inspectionData);
    } catch (e) {
      throw Exception('Ошибка сохранения в офлайн-режиме: $e');
    }
  }

  /// Получить список ожидающих синхронизации диагностик
  Future<List<Map<String, dynamic>>> getPendingInspections() async {
    try {
      return await DatabaseService.getPendingInspections();
    } catch (e) {
      return [];
    }
  }

  /// Локальный статус по заданиям:
  /// - hasDraft: есть локальный черновик (DRAFT)
  /// - hasSigned: есть локально подписанное (SIGNED)
  Future<Map<String, LocalAssignmentInspectionState>>
      getLocalAssignmentInspectionState(
    List<String> assignmentIds,
  ) async {
    final state = <String, LocalAssignmentInspectionState>{};
    try {
      if (assignmentIds.isEmpty) return state;

      // Инициализируем
      for (final id in assignmentIds) {
        state[id] = LocalAssignmentInspectionState.none();
      }

      final pending = await getPendingInspections();
      for (final item in pending) {
        final aId = item['assignment_id']?.toString();
        if (aId == null || aId.isEmpty) continue;
        if (!state.containsKey(aId)) continue;

        final st = (item['status']?.toString().toUpperCase() ?? 'DRAFT');
        final cur = state[aId] ?? LocalAssignmentInspectionState.none();
        if (st == 'SIGNED') {
          state[aId] = cur.copyWith(hasSigned: true);
        } else if (st == 'DRAFT') {
          state[aId] = cur.copyWith(hasDraft: true);
        } else {
          // Игнорируем неизвестные статусы
        }
      }
    } catch (_) {
      // Не роняем UI, просто вернем то, что есть
    }
    return state;
  }

  /// Прогресс отправки: [reportIndex] из [reportTotal], отправлено [bytesSent] из [totalBytes].
  void Function(
          int reportIndex, int reportTotal, int bytesSent, int totalBytes)?
      onUploadProgress;

  static Future<String>? _reportUpload;

  Future<SyncResult> syncPendingInspections() async {
    final report = _reportUpload;
    if (report != null) {
      try {
        await report;
      } catch (_) {/* Retry through the normal queue. */}
    }
    return _activeSync ??=
        _syncPendingInspections().whenComplete(() => _activeSync = null);
  }

  Future<String> sendSignedForReport(String documentId) {
    if (_reportUpload != null) {
      throw StateError('Дождитесь окончания отправки предыдущего отчёта.');
    }
    return _reportUpload = _sendSignedForReport(documentId)
        .whenComplete(() => _reportUpload = null);
  }

  Future<String> _sendSignedForReport(String documentId) async {
    await _activeSync;
    final pending = (await DatabaseService.getPendingInspections())
        .where((row) =>
            row['client_document_id'] == documentId &&
            row['status'] == 'SIGNED')
        .toList();
    if (pending.isEmpty) {
      final saved = await getCachedDocument(documentId);
      if (saved?['status'] == 'SIGNED' && saved?['inspection_id'] != null) {
        return saved!['inspection_id'].toString();
      }
      throw StateError('Подписанная версия не найдена в очереди.');
    }
    if (!await _apiService.ensureValidToken()) {
      throw Exception('Проверьте сеть и вход в приложение.');
    }
    final result = SyncResult();
    await _sendInspections(pending, result);
    final id = result.uploadedIds[pending.last['id'].toString()];
    if (id == null)
      throw Exception(result.lastFailureReason ?? 'Повторите синхронизацию.');
    return id;
  }

  Future<void> _sendInspections(
      List<Map<String, dynamic>> pendingInspections, SyncResult result) async {
    if (pendingInspections.isNotEmpty) {
      // Отправляем и DRAFT, и SIGNED: офлайн-работа должна появляться на сервере после синхронизации.
      final toSend = List<Map<String, dynamic>>.from(pendingInspections);
      final totalReports = toSend.length;

      for (var reportIndex = 0; reportIndex < toSend.length; reportIndex++) {
        final snapshot = toSend[reportIndex];
        final current = (await getPendingInspections())
            .where((item) => item['id'] == snapshot['id'])
            .firstOrNull;
        if (current == null) continue;
        // A preceding upload may have assigned the server ID/revision to the
        // next local revision of this document while this batch was running.
        final inspectionData = current;
        String? zipPath;
        try {
          final data = inspectionData['data'] as Map<String, dynamic>? ?? {};
          final rawEqId = inspectionData['equipment_id'];
          final equipmentId = rawEqId != null ? rawEqId.toString().trim() : '';
          if (equipmentId.isEmpty) {
            result.lastFailureReason =
                'Нет ID оборудования в сохранённых данных';
            await DatabaseService.recordInspectionSyncError(
                inspectionData, result.lastFailureReason!);

            result.failedCount++;
            continue;
          }

          zipPath = await InspectionArchiveService.buildArchive(
              inspectionData: inspectionData);
          final zipFile = File(zipPath);
          final totalBytes = zipFile.lengthSync();

          final submitResult = await _uploadInspectionArchiveWithRetry(
            zipPath: zipPath,
            reportIndex: reportIndex,
            totalReports: totalReports,
            totalBytes: totalBytes,
          );

          try {
            zipFile.deleteSync();
          } catch (_) {}

          final inspectionId = submitResult['id'] as String?;
          if (inspectionId == null)
            throw StateError('Сервер не подтвердил ID обследования');
          await DatabaseService.acknowledgeInspectionUpload(inspectionData,
              serverInspectionId: inspectionId,
              serverRevision: submitResult['revision']?.toString());
          if (submitResult.containsKey('questionnaire_id') &&
              submitResult['questionnaire_id'] != null) {
            inspectionData['questionnaire_id_synced'] =
                submitResult['questionnaire_id'] as String;
          }

          final checklist = data['equipment_type'] != null &&
                  (data['equipment_type']
                          .toString()
                          .toUpperCase()
                          .contains('COMPRESSOR') ||
                      data['equipment_type']
                          .toString()
                          .toUpperCase()
                          .contains('КОМПРЕССОР'))
              ? CompressorChecklist.fromJson(data)
              : VesselChecklist.fromJson(data);
          try {
            final conflicts = await _apiService.updateEquipmentFromChecklist(
                equipmentId: equipmentId, checklist: checklist);
            if (conflicts.isNotEmpty) result.conflictCount += conflicts.length;
          } catch (e) {
            print('Ошибка обновления данных оборудования: $e');
          }
          final verificationEquipmentIds =
              inspectionData['verification_equipment_ids'] as List<dynamic>?;
          if (verificationEquipmentIds != null &&
              verificationEquipmentIds.isNotEmpty) {
            try {
              final equipmentIds = verificationEquipmentIds
                  .map((id) => id.toString())
                  .where((id) => id.isNotEmpty)
                  .toList();
              if (equipmentIds.isNotEmpty) {
                await _apiService.addEquipmentToInspection(
                    inspectionId, equipmentIds);
              }
            } catch (e) {
              print('Ошибка добавления оборудования для поверок: $e');
            }
          }
          result.uploadedIds[inspectionData['id'].toString()] = inspectionId;
          result.syncedCount++;
        } catch (e) {
          try {
            if (zipPath != null) File(zipPath).deleteSync();
          } catch (_) {}
          result.lastFailureReason = e is Exception ? e.toString() : '$e';
          if (result.lastFailureReason != null &&
              result.lastFailureReason!.startsWith('Exception: ')) {
            result.lastFailureReason =
                result.lastFailureReason!.substring('Exception: '.length);
          }
          print('Синхронизация: ошибка отправки обследования: $e');
          await DatabaseService.recordInspectionSyncError(
              inspectionData, result.lastFailureReason ?? 'Ошибка отправки');

          result.failedCount++;
        }
      }

      // Each accepted revision has already been acknowledged, before follow-up requests.
    }
  }

  Future<SyncResult> _syncPendingInspections() async {
    final result = SyncResult();

    try {
      // Проверка подключения
      final isConnected = await _apiService.checkConnection();
      if (!isConnected) {
        result.error = 'Нет подключения к серверу';
        return result;
      }

      // Убедиться, что есть валидный токен (при переходе из офлайна — войти по сохранённым логину/паролю)
      final hasToken = await _apiService.ensureValidToken();
      if (!hasToken) {
        result.error =
            'Войдите в приложение. После входа логин и пароль сохранятся для следующей синхронизации.';
        return result;
      }

      // Загружаем список оборудования с сервера и сохраняем локально
      try {
        final equipmentList = await _apiService.getAllEquipment();
        // Сохраняем оборудование локально для офлайн-режима
        await saveEquipmentOffline(equipmentList);
        result.message = 'Список оборудования обновлен и сохранен локально';
      } catch (e) {
        result.error = 'Ошибка загрузки оборудования: $e';
        // Продолжаем синхронизацию диагностик даже если не удалось загрузить оборудование
      }

      // Загружаем список инженеров с сервера и сохраняем локально
      try {
        final engineers = await _apiService.getEngineers();
        await saveEngineersOffline(engineers);
        if (result.message != null) {
          result.message = '${result.message}; Инженеры обновлены';
        } else {
          result.message = 'Список инженеров обновлен и сохранен локально';
        }
      } catch (e) {
        // Игнорируем ошибки загрузки инженеров, не роняем синхронизацию
        print('Ошибка загрузки инженеров: $e');
      }

      // Загружаем список поверенного оборудования с сервера и сохраняем локально
      try {
        final verificationEquipment =
            await _apiService.getVerificationEquipment();
        await saveVerificationEquipmentOffline(verificationEquipment);
        if (result.message != null) {
          result.message =
              '${result.message}; Поверенное оборудование обновлено';
        } else {
          result.message =
              'Список поверенного оборудования обновлен и сохранен локально';
        }
      } catch (e) {
        // Игнорируем ошибки загрузки поверенного оборудования, не роняем синхронизацию
        print('Ошибка загрузки поверенного оборудования: $e');
      }

      // Загружаем задания инженера и сохраняем локально (для офлайн-режима)
      try {
        final assignments = await _apiService.getAssignments();
        await saveAssignmentsOffline(assignments);

        // Также подтягиваем оборудование по заданиям (MERGE внутри saveEquipmentOffline)
        final enterpriseIds = <String>{};
        for (final a in assignments) {
          try {
            final equipment = await _apiService.getAssignmentEquipment(a.id);
            await saveEquipmentOffline([equipment]);

            // Собираем enterprise_id для загрузки ОПО
            if (a.enterpriseId != null && a.enterpriseId!.isNotEmpty) {
              enterpriseIds.add(a.enterpriseId!);
            }
          } catch (_) {
            // Игнорируем ошибки по одному объекту, не роняем всю синхронизацию
          }
        }

        // Загружаем ОПО для предприятий из заданий
        for (final enterpriseId in enterpriseIds) {
          try {
            final opos = await _apiService.getOposByEnterprise(enterpriseId);
            await saveOposOffline(opos);
          } catch (_) {
            // Игнорируем ошибки загрузки ОПО
          }
        }
      } catch (e) {
        result.message = '${result.message ?? 'Синхронизация завершена'}; '
            'не удалось обновить задания (${e.toString()})';
      }

      final pendingInspections = await getPendingInspections();
      final pendingStandalone = await getPendingStandaloneProtocols();
      final pendingQuestionnaires = await getPendingQuestionnaires();
      final pendingQuestionnaireNdt = await getPendingQuestionnaireNdt();
      if (pendingInspections.isEmpty &&
          pendingStandalone.isEmpty &&
          pendingQuestionnaires.isEmpty &&
          pendingQuestionnaireNdt.isEmpty) {
        result.success = true;
        result.message ??=
            'Синхронизация завершена. Нет данных для отправки на сервер';
        return result;
      }

      final prefs = await SharedPreferences.getInstance();

      // Signed inspections may depend on the protocol for their assignment.
      final standaloneFailed = await _syncPendingStandaloneProtocols(result);
      await DatabaseService.replacePendingStandaloneProtocols(standaloneFailed);

      await _sendInspections(pendingInspections, result);

      final questionnaireFailed = await _syncPendingQuestionnaires(result);
      await DatabaseService.replacePendingQuestionnaires(questionnaireFailed);

      final ndtFailed = await _syncPendingQuestionnaireNdt(result);
      await DatabaseService.replacePendingQuestionnaireNdt(ndtFailed);

      // Дельта заданий после выгрузки — статусы COMPLETED и др. с сервера
      try {
        await syncAssignmentsDelta();
      } catch (e) {
        print('Дельта-синхронизация заданий: $e');
      }

      // Синхронизация ОПО опросников
      try {
        final pendingOpoSurveys = await getPendingOpoSurveys();
        final successfulOpoIds = <String>[];

        for (final surveyData in pendingOpoSurveys) {
          try {
            final opoId = surveyData['opo_id'] as String;
            final survey = surveyData['survey_data'] as Map<String, dynamic>;

            await _apiService.updateOpoSurvey(
              opoId: opoId,
              surveyData: survey,
            );

            successfulOpoIds.add(opoId);
          } catch (e) {
            print('Ошибка синхронизации ОПО: $e');
          }
        }

        // Удаляем успешно отправленные ОПО опросники из sqflite
        for (final opoId in successfulOpoIds) {
          await DatabaseService.deleteOpoSurvey(opoId);
        }
      } catch (e) {
        // Не блокируем основную синхронизацию из-за ошибок ОПО
        print('Ошибка синхронизации ОПО опросников: $e');
      }

      // Обновить время последней синхронизации
      await prefs.setString(
          _prefsKeyLastSync, DateTime.now().toIso8601String());

      result.success = true;
      result.message =
          'Синхронизация завершена: ${result.syncedCount} успешно, ${result.failedCount} ошибок'
          '${result.conflictCount > 0 ? '. Расхождений с карточками: ${result.conflictCount}. Данные оператора сохранены; новые значения доступны в обследовании.' : ''}';
    } catch (e) {
      result.error = 'Ошибка синхронизации: $e';
    }

    return result;
  }

  Future<Map<String, dynamic>> _uploadInspectionArchiveWithRetry({
    required String zipPath,
    required int reportIndex,
    required int totalReports,
    required int totalBytes,
  }) async {
    Object? lastError;
    for (var attempt = 1; attempt <= _uploadArchiveRetryCount; attempt++) {
      try {
        return await _apiService.uploadInspectionArchive(
          zipPath,
          onProgress: (sent, total) {
            onUploadProgress?.call(
              reportIndex + 1,
              totalReports,
              sent,
              total > 0 ? total : totalBytes,
            );
          },
        );
      } on InspectionUploadRejected {
        rethrow;
      } catch (e) {
        lastError = e;
        if (attempt < _uploadArchiveRetryCount) {
          await Future.delayed(_uploadArchiveRetryDelay);
        }
      }
    }
    throw Exception(
      'Не удалось отправить архив после $_uploadArchiveRetryCount попыток: $lastError',
    );
  }

  /// Очередь автономного протокола (быстрый контроль, НК, шаблон) для POST после появления сети.
  Future<void> saveStandaloneProtocolOffline({
    required String title,
    required String kind,
    String? templateId,
    String? templateName,
    String? equipmentId,
    String? equipmentName,
    String? assignmentId,
    required Map<String, dynamic> payload,
  }) async {
    final id = 'sp_${DateTime.now().toUtc().millisecondsSinceEpoch}';
    final item = <String, dynamic>{
      'id': id,
      'title': title.trim().isEmpty ? 'Протокол' : title.trim(),
      'kind': kind,
      if (templateId != null && templateId.trim().isNotEmpty)
        'template_id': templateId.trim(),
      if (templateName != null && templateName.trim().isNotEmpty)
        'template_name': templateName.trim(),
      if (equipmentId != null && equipmentId.trim().isNotEmpty)
        'equipment_id': equipmentId.trim(),
      if (equipmentName != null && equipmentName.trim().isNotEmpty)
        'equipment_name': equipmentName.trim(),
      if (assignmentId != null && assignmentId.trim().isNotEmpty)
        'assignment_id': assignmentId.trim(),
      'payload': payload,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    };
    final existing = await DatabaseService.getPendingStandaloneProtocols();
    existing.add(item);
    await DatabaseService.replacePendingStandaloneProtocols(existing);
  }

  Future<List<Map<String, dynamic>>> getPendingStandaloneProtocols() async {
    try {
      return await DatabaseService.getPendingStandaloneProtocols();
    } catch (e) {
      return [];
    }
  }

  /// Сохранить опросный лист в очередь (офлайн или при ошибке сети).
  Future<String> saveQuestionnaireOffline({
    required String equipmentId,
    required Map<String, dynamic> data,
    String? assignmentId,
    String? questionnaireId,
    String status = 'DRAFT',
    String? datePerformed,
    List<Map<String, dynamic>> pendingNdtMethods = const [],
  }) async {
    final localId = 'pq_${DateTime.now().toUtc().millisecondsSinceEpoch}';
    final item = <String, dynamic>{
      'id': localId,
      'equipment_id': equipmentId,
      'data': data,
      'status': status,
      if (assignmentId != null && assignmentId.isNotEmpty)
        'assignment_id': assignmentId,
      if (questionnaireId != null && questionnaireId.isNotEmpty)
        'questionnaire_id': questionnaireId,
      if (datePerformed != null && datePerformed.isNotEmpty)
        'date_performed': datePerformed,
      'pending_ndt_methods': pendingNdtMethods,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    };
    final existing = await getPendingQuestionnaires();
    final removed = existing.where((e) {
      final sameEq = e['equipment_id']?.toString() == equipmentId;
      final sameAsg =
          (e['assignment_id']?.toString() ?? '') == (assignmentId ?? '');
      return sameEq && sameAsg;
    }).toList();
    final keptNdt = <Map<String, dynamic>>[];
    String? preservedLocalId;
    for (final r in removed) {
      preservedLocalId ??= r['id']?.toString();
      final list = r['pending_ndt_methods'];
      if (list is List) {
        for (final m in list) {
          if (m is Map) {
            keptNdt.add(Map<String, dynamic>.from(m));
          }
        }
      }
    }
    final merged = existing.where((e) {
      final sameEq = e['equipment_id']?.toString() == equipmentId;
      final sameAsg =
          (e['assignment_id']?.toString() ?? '') == (assignmentId ?? '');
      return !(sameEq && sameAsg);
    }).toList();
    item['id'] = preservedLocalId ?? localId;
    item['pending_ndt_methods'] = [...keptNdt, ...pendingNdtMethods];
    merged.add(item);
    await DatabaseService.replacePendingQuestionnaires(merged);
    return item['id'] as String;
  }

  Future<List<Map<String, dynamic>>> getPendingQuestionnaires() async {
    try {
      return await DatabaseService.getPendingQuestionnaires();
    } catch (e) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> getPendingQuestionnaireNdt() async {
    try {
      return await DatabaseService.getPendingQuestionnaireNdt();
    } catch (e) {
      return [];
    }
  }

  bool isServerQuestionnaireId(String? id) {
    if (id == null || id.trim().isEmpty) return false;
    return _serverQuestionnaireIdRe.hasMatch(id.trim());
  }

  bool isPendingQuestionnaireLocalId(String id) => id.trim().startsWith('pq_');

  /// Поставить метод НК с фото в офлайн-очередь.
  Future<String> queueNdtMethodOffline({
    required String questionnaireId,
    required Map<String, dynamic> methodData,
    List<String> localPhotoPaths = const [],
    bool photosAnnotated = true,
  }) async {
    final offlinePhotos = await _persistNdtPhotoPaths(
      localPhotoPaths,
      annotated: photosAnnotated,
    );
    final entry = <String, dynamic>{
      ...methodData,
      'photos': <dynamic>[],
      'offline_photo_paths': offlinePhotos,
    };

    if (isPendingQuestionnaireLocalId(questionnaireId)) {
      await _appendNdtToPendingQuestionnaire(questionnaireId, entry);
      return questionnaireId;
    }

    final localId = 'qndt_${DateTime.now().toUtc().millisecondsSinceEpoch}';
    await DatabaseService.addPendingQuestionnaireNdt({
      'id': localId,
      'questionnaire_id': questionnaireId,
      'method_data': entry,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    });
    return localId;
  }

  Future<void> _appendNdtToPendingQuestionnaire(
    String localQuestionnaireId,
    Map<String, dynamic> methodEntry,
  ) async {
    final existing = await getPendingQuestionnaires();
    final idx = existing.indexWhere(
      (e) => e['id']?.toString() == localQuestionnaireId,
    );
    if (idx < 0) {
      throw Exception('Опросный лист не найден в локальной очереди');
    }
    final item = Map<String, dynamic>.from(existing[idx]);
    final ndt = <Map<String, dynamic>>[];
    final rawList = item['pending_ndt_methods'];
    if (rawList is List) {
      for (final m in rawList) {
        if (m is Map) ndt.add(Map<String, dynamic>.from(m));
      }
    }
    ndt.add(methodEntry);
    item['pending_ndt_methods'] = ndt;
    existing[idx] = item;
    await DatabaseService.replacePendingQuestionnaires(existing);
  }

  Future<List<Map<String, dynamic>>> _persistNdtPhotoPaths(
    List<String> paths, {
    bool annotated = true,
  }) async {
    if (paths.isEmpty) return [];
    final dir = await getApplicationDocumentsDirectory();
    final sub = Directory('${dir.path}/pending_ndt_photos');
    if (!await sub.exists()) {
      await sub.create(recursive: true);
    }
    final result = <Map<String, dynamic>>[];
    for (final path in paths) {
      final src = File(path);
      if (!await src.exists()) continue;
      final name =
          '${DateTime.now().toUtc().millisecondsSinceEpoch}_${Path.basename(path)}';
      final dest = File('${sub.path}/$name');
      await src.copy(dest.path);
      result.add({'path': dest.path, 'annotated': annotated});
    }
    return result;
  }

  Map<String, dynamic> _ndtPayloadForApi(Map<String, dynamic> raw) {
    final m = Map<String, dynamic>.from(raw);
    m.remove('offline_photo_paths');
    m['photos'] ??= <dynamic>[];
    return m;
  }

  Future<void> _uploadOfflineNdtPhotos({
    required String questionnaireId,
    required String methodId,
    required List<dynamic>? photoPaths,
  }) async {
    if (photoPaths == null || photoPaths.isEmpty) return;
    for (final item in photoPaths) {
      if (item is! Map) continue;
      final path = item['path']?.toString() ?? '';
      if (path.isEmpty) continue;
      final file = File(path);
      if (!file.existsSync()) continue;
      final annotated = item['annotated'] == true;
      await _apiService.uploadNdtMethodPhoto(
        questionnaireId: questionnaireId,
        methodId: methodId,
        filePath: path,
        annotated: annotated,
      );
    }
  }

  Future<String?> _syncSingleNdtMethodEntry({
    required String questionnaireId,
    required Map<String, dynamic> rawMethod,
  }) async {
    final photoPaths = rawMethod['offline_photo_paths'];
    final methodData = _ndtPayloadForApi(rawMethod);
    final created = await _apiService.addNDTMethod(
      questionnaireId: questionnaireId,
      methodData: methodData,
    );
    final methodId = created['id']?.toString();
    if (methodId != null && methodId.isNotEmpty) {
      await _uploadOfflineNdtPhotos(
        questionnaireId: questionnaireId,
        methodId: methodId,
        photoPaths: photoPaths is List ? photoPaths : null,
      );
    }
    return methodId;
  }

  Future<List<Map<String, dynamic>>> _syncPendingQuestionnaireNdt(
    SyncResult result,
  ) async {
    final pending = await getPendingQuestionnaireNdt();
    if (pending.isEmpty) return [];

    final failed = <Map<String, dynamic>>[];
    for (final item in pending) {
      try {
        final qid = item['questionnaire_id']?.toString().trim() ?? '';
        if (!isServerQuestionnaireId(qid)) {
          failed.add(item);
          result.failedCount++;
          continue;
        }
        final raw = item['method_data'];
        if (raw is! Map) {
          failed.add(item);
          result.failedCount++;
          continue;
        }
        final methodData = Map<String, dynamic>.from(raw);
        await _syncSingleNdtMethodEntry(
          questionnaireId: qid,
          rawMethod: methodData,
        );
        result.syncedCount++;
      } catch (e) {
        result.failedCount++;
        result.lastFailureReason = e is Exception
            ? e.toString().replaceFirst('Exception: ', '')
            : '$e';
        failed.add(item);
      }
    }
    return failed;
  }

  Future<List<Map<String, dynamic>>> _syncPendingQuestionnaires(
    SyncResult result,
  ) async {
    final pending = await getPendingQuestionnaires();
    if (pending.isEmpty) return [];

    final failed = <Map<String, dynamic>>[];
    for (final item in pending) {
      try {
        final equipmentId = item['equipment_id']?.toString().trim() ?? '';
        if (equipmentId.isEmpty) {
          failed.add(item);
          result.failedCount++;
          continue;
        }
        final data = item['data'] is Map
            ? Map<String, dynamic>.from(item['data'] as Map)
            : <String, dynamic>{};
        var serverQid = item['questionnaire_id']?.toString().trim();
        final assignmentId = item['assignment_id']?.toString().trim();
        final status = item['status']?.toString() ?? 'DRAFT';
        final datePerf = item['date_performed']?.toString();

        final response = await _apiService.saveQuestionnaire(
          equipmentId: equipmentId,
          data: data,
          assignmentId: (assignmentId != null && assignmentId.isNotEmpty)
              ? assignmentId
              : null,
          questionnaireId:
              (serverQid != null && serverQid.isNotEmpty) ? serverQid : null,
          status: status,
          datePerformed: datePerf,
        );
        serverQid = response['id']?.toString() ?? serverQid;
        if (serverQid == null || serverQid.isEmpty) {
          throw Exception('Сервер не вернул id опросного листа');
        }

        final ndtList = item['pending_ndt_methods'];
        if (ndtList is List) {
          for (final raw in ndtList) {
            if (raw is! Map) continue;
            await _syncSingleNdtMethodEntry(
              questionnaireId: serverQid,
              rawMethod: Map<String, dynamic>.from(raw),
            );
          }
        }
        result.syncedCount++;
      } catch (e) {
        result.failedCount++;
        result.lastFailureReason = e is Exception
            ? e.toString().replaceFirst('Exception: ', '')
            : '$e';
        failed.add(item);
      }
    }
    return failed;
  }

  Future<List<Map<String, dynamic>>> _syncPendingStandaloneProtocols(
    SyncResult result,
  ) async {
    final pending = await getPendingStandaloneProtocols();
    if (pending.isEmpty) return [];

    final failed = <Map<String, dynamic>>[];
    for (final item in pending) {
      try {
        final payload = item['payload'];
        final mapPayload = payload is Map<String, dynamic>
            ? payload
            : (payload is Map
                ? Map<String, dynamic>.from(payload)
                : <String, dynamic>{});

        var aid = item['assignment_id']?.toString().trim();
        if (aid == null || aid.isEmpty) {
          final fromPayload = mapPayload['assignment_id']?.toString().trim();
          if (fromPayload != null && fromPayload.isNotEmpty) {
            aid = fromPayload;
          }
        }

        await _apiService.submitStandaloneProtocol(
          title: item['title']?.toString() ?? 'Протокол',
          kind: item['kind']?.toString() ?? 'quick_control',
          templateId: item['template_id']?.toString(),
          templateName: item['template_name']?.toString(),
          equipmentId: item['equipment_id']?.toString(),
          equipmentName: item['equipment_name']?.toString(),
          assignmentId: (aid != null && aid.isNotEmpty) ? aid : null,
          payload: mapPayload,
        );
        result.syncedCount++;
      } catch (e) {
        result.failedCount++;
        result.lastFailureReason = e is Exception
            ? e.toString().replaceFirst('Exception: ', '')
            : '$e';
        failed.add(item);
      }
    }
    return failed;
  }

  /// Получить время последней синхронизации
  Future<DateTime?> getLastSyncTime() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastSyncStr = prefs.getString(_prefsKeyLastSync);
      if (lastSyncStr != null) {
        return DateTime.parse(lastSyncStr);
      }
    } catch (e) {
      // Игнорировать ошибки
    }
    return null;
  }

  /// Очистить все ожидающие диагностики
  Future<void> clearPendingInspections() async {
    await DatabaseService.clearPendingInspections();
  }

  /// Установить режим офлайн
  Future<void> setOfflineMode(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsKeyOfflineMode, enabled);
  }

  /// Получить режим офлайн
  Future<bool> isOfflineMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefsKeyOfflineMode) ?? false;
  }

  /// Сохранить список оборудования локально для офлайн-режима (sqflite)
  Future<void> saveEquipmentOffline(List<Equipment> equipmentList) async {
    try {
      final jsonList = equipmentList.map((eq) => eq.toJson()).toList();
      await DatabaseService.saveEquipment(jsonList);
    } catch (e) {
      throw Exception('Ошибка сохранения оборудования локально: $e');
    }
  }

  /// Сохранить список инженеров локально для офлайн-режима (sqflite, MERGE)
  Future<void> saveEngineersOffline(
      List<Map<String, dynamic>> engineers) async {
    try {
      await DatabaseService.saveEngineers(engineers);
    } catch (e) {
      throw Exception('Ошибка сохранения инженеров локально: $e');
    }
  }

  /// Получить список инженеров из локального хранилища (sqflite)
  Future<List<Map<String, dynamic>>> getOfflineEngineers() async {
    try {
      return await DatabaseService.getEngineers();
    } catch (e) {
      return [];
    }
  }

  /// Сохранить список поверенного оборудования локально для офлайн-режима (sqflite, MERGE)
  Future<void> saveVerificationEquipmentOffline(
      List<Map<String, dynamic>> equipment) async {
    try {
      await DatabaseService.saveVerificationEquipment(equipment);
    } catch (e) {
      throw Exception(
          'Ошибка сохранения поверенного оборудования локально: $e');
    }
  }

  /// Получить список поверенного оборудования из локального хранилища (sqflite)
  Future<List<Map<String, dynamic>>> getOfflineVerificationEquipment() async {
    try {
      return await DatabaseService.getVerificationEquipment();
    } catch (e) {
      return [];
    }
  }

  /// Очистить офлайн-данные (при выходе/смене пользователя).
  /// Очередь неотправленных обследований (pending_inspections) и автономных
  /// протоколов (pending_standalone_protocols) НЕ очищаем,
  /// чтобы после повторного входа можно было подключиться и синхронизировать.
  Future<void> clearOfflineCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsKeyLastSync);
    await prefs.remove(_prefsKeyOfflineMode);
    await DatabaseService.clearAllCaches();
  }

  /// Полная очистка, включая очередь неотправленных обследований (только по явному запросу пользователя).
  Future<void> clearOfflineCacheIncludingPending() async {
    await DatabaseService.clearPendingInspections();
    await DatabaseService.clearPendingStandaloneProtocols();
    await clearOfflineCache();
  }

  /// Синхронизировать шаблоны чертежей (П.2 ТЗ 2026-04).
  ///
  /// Делает дельта-sync (по last_sync), при необходимости docачивает свежие
  /// PNG/JPG и обновляет sqflite.drawing_templates.
  /// Возвращает количество обновлённых шаблонов.
  Future<int> syncDrawingTemplates({List<String>? equipmentIds}) async {
    try {
      final svc = DrawingTemplatesService();
      return await svc.syncDelta(equipmentIds: equipmentIds);
    } catch (e) {
      // ignore: avoid_print
      print('SyncService.syncDrawingTemplates error: $e');
      return 0;
    }
  }

  /// Предзагрузка шаблонов для набора оборудования (напр., при открытии
  /// списка заданий, чтобы инженер мог работать офлайн).
  Future<int> prefetchDrawingTemplatesForAssignments(
      List<Assignment> assignments) async {
    final ids = assignments
        .map((a) => a.equipmentId)
        .where((e) => e.isNotEmpty)
        .cast<String>()
        .toSet()
        .toList();
    if (ids.isEmpty) return 0;
    final svc = DrawingTemplatesService();
    return svc.prefetchForEquipmentIds(ids);
  }

  /// Получить список оборудования из локального хранилища (sqflite)
  Future<List<Equipment>> getOfflineEquipment() async {
    try {
      final rows = await DatabaseService.getEquipment();
      return rows.map((jsonData) {
        final map = jsonData is Map<String, dynamic>
            ? jsonData
            : json.decode(jsonData.toString()) as Map<String, dynamic>;
        return Equipment.fromJson(map);
      }).toList();
    } catch (e) {
      return [];
    }
  }

  /// Сохранить список заданий локально для офлайн-режима (sqflite, версия 3.3.0)
  Future<void> saveAssignmentsOffline(List<Assignment> assignments) async {
    try {
      final jsonList = assignments.map((a) => a.toJson()).toList();
      await DatabaseService.saveAssignments(jsonList);
    } catch (e) {
      throw Exception('Ошибка сохранения заданий локально: $e');
    }
  }

  /// Получить список заданий из локального хранилища (sqflite, версия 3.3.0)
  Future<List<Assignment>> getOfflineAssignments() async {
    try {
      final rows = await DatabaseService.getAssignments();
      return rows.map((jsonData) {
        final map = jsonData is Map<String, dynamic>
            ? jsonData
            : json.decode(jsonData.toString()) as Map<String, dynamic>;
        return Assignment.fromJson(map);
      }).toList();
    } catch (e) {
      return [];
    }
  }

  /// Сохранить опросник ОПО в офлайн-режиме (sqflite, версия 3.7.0)
  Future<void> saveOpoSurveyOffline({
    required String opoId,
    required Map<String, dynamic> surveyData,
  }) async {
    try {
      final surveyEntry = {
        'survey_data': surveyData,
        'timestamp': DateTime.now().toIso8601String(),
      };
      await DatabaseService.saveOpoSurvey(opoId, surveyEntry);
    } catch (e) {
      throw Exception('Ошибка сохранения опросника ОПО: $e');
    }
  }

  /// Получить список ожидающих синхронизации опросников ОПО (sqflite, версия 3.7.0)
  Future<List<Map<String, dynamic>>> getPendingOpoSurveys() async {
    try {
      return await DatabaseService.getOpoSurveys();
    } catch (e) {
      return [];
    }
  }

  /// Сохранить список ОПО локально для офлайн-режима (sqflite, MERGE)
  Future<void> saveOposOffline(List<Map<String, dynamic>> opos) async {
    try {
      await DatabaseService.saveOpos(opos);
    } catch (e) {
      throw Exception('Ошибка сохранения ОПО локально: $e');
    }
  }

  /// Получить список ОПО из локального хранилища (sqflite)
  Future<List<Map<String, dynamic>>> getOfflineOpos() async {
    try {
      return await DatabaseService.getOpos();
    } catch (e) {
      return [];
    }
  }

  // ─── Delta sync ──────────────────────────────────────────────────────────

  static const String _prefsKeyLastAssignmentsSync =
      'last_assignments_sync'; // хранится в sync_metadata (sqflite)

  /// Инкрементальная синхронизация заданий (дельта).
  /// Запрашивает только изменённые записи с момента последней синхронизации,
  /// мерджит с локальным кэшем и обновляет метку времени.
  Future<List<dynamic>> syncAssignmentsDelta() async {
    final lastSyncStr =
        await DatabaseService.getSyncMeta(_prefsKeyLastAssignmentsSync);

    final assignments =
        await _apiService.getAssignmentsDelta(since: lastSyncStr);

    final cached = await DatabaseService.getAssignments();

    final Map<String, dynamic> assignmentMap = {};
    for (var a in cached) {
      if (a is Map<String, dynamic>) {
        final id = a['id']?.toString();
        if (id != null) assignmentMap[id] = a;
      }
    }
    for (var a in assignments) {
      if (a is Map<String, dynamic>) {
        final id = a['id']?.toString();
        if (id != null) assignmentMap[id] = a;
      }
    }

    final merged = assignmentMap.values.toList();

    final mergedAssignments = merged
        .whereType<Map<String, dynamic>>()
        .map((j) => Assignment.fromJson(j))
        .toList();
    await saveAssignmentsOffline(mergedAssignments);

    await DatabaseService.setSyncMeta(
      _prefsKeyLastAssignmentsSync,
      DateTime.now().toUtc().toIso8601String(),
    );

    return merged;
  }

  // ─── Conflict-aware full sync ──────────────────────────────────────────

  /// Полная синхронизация с определением конфликтов:
  /// 1. Отправить локальные обследования
  /// 2. Скачать дельту заданий
  /// 3. Обновить оборудование
  Future<SyncResultFull> syncWithConflictDetection() async {
    final results = SyncResultFull();

    try {
      final uploaded = await syncPendingInspections();
      results.uploaded = uploaded.syncedCount;
      results.uploadFailed = uploaded.failedCount;

      try {
        final updated = await syncAssignmentsDelta();
        results.updatedAssignments = updated.length;
      } catch (e) {
        results.deltaSyncError = e.toString();
      }

      try {
        final equipmentList = await _apiService.getAllEquipment();
        await saveEquipmentOffline(equipmentList);
      } catch (_) {}

      results.success = true;
    } catch (e) {
      results.success = false;
      results.error = e.toString();
    }

    return results;
  }

  /// Получить последний ожидающий inspection для оборудования (версия 3.7.0)
  Future<Map<String, dynamic>?> getLatestPendingInspection({
    required String equipmentId,
    String? assignmentId,
    String? reportFormId,
    String? inspectionId,
  }) async {
    try {
      if (inspectionId == null && (assignmentId ?? '').isNotEmpty) {
        inspectionId = (await getCachedInspection(
                equipmentId: equipmentId,
                assignmentId: assignmentId,
                reportFormId: reportFormId))?['inspection_id']
            ?.toString();
      }
      final pending = await getPendingInspections();

      // Фильтруем по equipment_id и assignment_id (если указан)
      final matching = pending.where((item) {
        final eqId = item['equipment_id']?.toString();
        if (eqId != equipmentId) return false;
        if ((item['inspection_id'] ?? '') != (inspectionId ?? '')) return false;
        if (reportFormId != null &&
            (item['data'] is! Map ||
                item['data']['report_form_id'] != reportFormId)) return false;

        final aId = item['assignment_id']?.toString() ?? '';
        if (aId != (assignmentId ?? '')) return false;

        return true;
      }).toList();

      if (matching.isEmpty) return null;

      // Сортируем по timestamp (новые первыми) и возвращаем последний
      matching.sort((a, b) {
        final tsA = a['timestamp'] as String? ?? '';
        final tsB = b['timestamp'] as String? ?? '';
        return tsB.compareTo(tsA);
      });

      return matching.first;
    } catch (e) {
      return null;
    }
  }
}

class SyncResult {
  final Map<String, String> uploadedIds = {};
  bool success = false;
  int syncedCount = 0;
  int failedCount = 0;
  int conflictCount = 0;
  String? message;
  String? error;

  /// Текст последней ошибки при отправке обследования (для показа пользователю).
  String? lastFailureReason;
}

class SyncResultFull {
  bool success = false;
  int uploaded = 0;
  int uploadFailed = 0;
  int updatedAssignments = 0;
  String? error;
  String? deltaSyncError;
}

class LocalAssignmentInspectionState {
  final bool hasDraft;
  final bool hasSigned;

  const LocalAssignmentInspectionState({
    required this.hasDraft,
    required this.hasSigned,
  });

  factory LocalAssignmentInspectionState.none() =>
      const LocalAssignmentInspectionState(hasDraft: false, hasSigned: false);
  LocalAssignmentInspectionState copyWith({bool? hasDraft, bool? hasSigned}) {
    return LocalAssignmentInspectionState(
      hasDraft: hasDraft ?? this.hasDraft,
      hasSigned: hasSigned ?? this.hasSigned,
    );
  }
}
