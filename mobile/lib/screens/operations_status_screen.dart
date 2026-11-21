import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import '../services/auth_service.dart';

class OperationsStatusScreen extends StatefulWidget {
  const OperationsStatusScreen({super.key});
  @override
  State<OperationsStatusScreen> createState() => _OperationsState();
}

class _OperationsState extends State<OperationsStatusScreen> {
  Map<String, dynamic>? data;
  String? error;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({String? read}) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final headers = {
        'Authorization': 'Bearer ${await AuthService().getToken()}'
      };
      final base = '${AppConfig.effectiveApiBaseUrl}/api/operations';
      if (read != null) {
        final r = await http
            .post(Uri.parse('$base/alerts/$read/read'), headers: headers)
            .timeout(const Duration(seconds: 20));
        if (r.statusCode != 200)
          throw StateError('Не удалось отметить уведомление');
      }
      final r = await http
          .get(Uri.parse('$base/status'), headers: headers)
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200)
        throw StateError(
            'Статус доступен администратору при подключении к серверу');
      final result =
          Map<String, dynamic>.from(json.decode(utf8.decode(r.bodyBytes)));
      if (mounted) setState(() => data = result);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Состояние системы'), actions: [
        IconButton(
            onPressed: busy ? null : load, icon: const Icon(Icons.refresh))
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text(
            'Резервная копия и проверка восстановления — ежедневно в 02:00 МСК. Сообщения об ошибках сохраняются внутри системы.'),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Text(error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        for (final entry in (data?['jobs'] as Map? ?? {}).entries)
          Card(
              child: ListTile(
                  title: Text({
                        'backup': 'Резервная копия',
                        'restore': 'Проверка восстановления',
                        'health': 'Доступность',
                        'retention': 'Корзина: 30 дней'
                      }[entry.key] ??
                      entry.key),
                  subtitle: Text(
                      '${entry.value?['status'] == 'ok' ? 'Успешно' : 'Требует проверки'}\n${entry.value?['finished_at'] ?? 'Пока нет данных'}'))),
        const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('Журнал уведомлений')),
        for (final row in data?['alerts'] as List? ?? [])
          Card(
              child: ListTile(
                  title: Text('${row['title']}'),
                  subtitle: Text('${row['message']}\n${row['created_at']}'),
                  trailing: row['is_read'] == true
                      ? const Icon(Icons.done)
                      : IconButton(
                          tooltip: 'Прочитано',
                          onPressed: busy ? null : () => load(read: row['id']),
                          icon: const Icon(Icons.mark_email_read)))),
      ]));
}
