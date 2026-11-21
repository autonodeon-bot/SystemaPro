import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import 'auth_service.dart';
import 'vessel_editor_assets.dart';

class VesselRemoteAssets {
  static Future<String> owner() async =>
      'user:${(await AuthService().getCurrentUser())?.id ?? 'local'}';
  static Future<Map<String, dynamic>> request(String path,
      {Map<String, dynamic>? body}) async {
    final headers = {
      'Authorization': 'Bearer ${await AuthService().getToken()}',
      'Content-Type': 'application/json'
    };
    final uri =
        Uri.parse('${AppConfig.effectiveApiBaseUrl}/api/vessel-scheme/$path');
    final response = await (body == null
            ? http.get(uri, headers: headers)
            : http.post(uri, headers: headers, body: json.encode(body)))
        .timeout(const Duration(seconds: 8));
    final data = json.decode(utf8.decode(response.bodyBytes));
    if (response.statusCode >= 400)
      throw StateError(data['detail'] is String
          ? data['detail']
          : 'Серверный ресурс недоступен');
    return Map<String, dynamic>.from(data);
  }

  static Future<List<Map<String, dynamic>>> library() async {
    final user = await owner(),
        local = await VesselEditorAssets.list('template', await owner());
    try {
      for (final row in local) {
        await request('library',
            body: {'id': row['id'], 'name': row['name'], 'data': row['data']});
      }
      final remote = await request('library');
      for (final row in remote['items'] as List) {
        await VesselEditorAssets.save(row['id'], 'template', user, row['name'],
            Map<String, dynamic>.from(row['data']));
      }
    } catch (_) {
      /* The local library remains available offline and retries on its next opening. */
    }
    return VesselEditorAssets.list('template', user);
  }
}
