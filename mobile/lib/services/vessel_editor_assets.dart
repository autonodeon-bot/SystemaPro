import 'dart:convert';
import '../models/vessel_geometry.dart';
import 'database_service.dart';

class VesselEditorAssets {
  static Future<void> ensure() async {
    final db = await DatabaseService.database;
    await db.execute(
        'CREATE TABLE IF NOT EXISTS vessel_editor_assets(id TEXT PRIMARY KEY,kind TEXT NOT NULL,owner_key TEXT NOT NULL,name TEXT NOT NULL,data TEXT NOT NULL,created_at TEXT NOT NULL)');
  }

  static Future<void> save(String id, String kind, String owner, String name,
      Map<String, dynamic> data) async {
    await ensure();
    final db = await DatabaseService.database;
    await db.rawInsert(
        'INSERT OR IGNORE INTO vessel_editor_assets(id,kind,owner_key,name,data,created_at) VALUES(?,?,?,?,?,?)',
        [
          id,
          kind,
          owner,
          name,
          json.encode(data),
          DateTime.now().toIso8601String()
        ]);
    if (kind == 'revision')
      await db.rawDelete(
          'DELETE FROM vessel_editor_assets WHERE kind=? AND owner_key=? AND id NOT IN (SELECT id FROM vessel_editor_assets WHERE kind=? AND owner_key=? ORDER BY created_at DESC LIMIT 50)',
          ['revision', owner, 'revision', owner]);
  }

  static Future<List<Map<String, dynamic>>> list(
      String kind, String owner) async {
    await ensure();
    final db = await DatabaseService.database;
    return (await db.query('vessel_editor_assets',
            where: 'kind=? AND owner_key=?',
            whereArgs: [kind, owner],
            orderBy: 'created_at DESC'))
        .map((r) => {...r, 'data': json.decode(r['data'] as String)})
        .toList();
  }

  static Future<void> revision(String key, Map<String, dynamic> geometry) =>
      save(
          '$key:${geometry['model_id']}:${geometry['revision']}',
          'revision',
          key,
          'Ревизия ${geometry['revision']}',
          VesselGeometry.copy(geometry));
}
