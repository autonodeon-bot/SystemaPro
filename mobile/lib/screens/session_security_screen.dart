import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import '../services/auth_service.dart';

class SessionSecurityScreen extends StatefulWidget {
  const SessionSecurityScreen({super.key});
  @override
  State<SessionSecurityScreen> createState() => _SessionSecurityState();
}

class _SessionSecurityState extends State<SessionSecurityScreen> {
  final current = TextEditingController(),
      next = TextEditingController(),
      repeat = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    current.dispose();
    next.dispose();
    repeat.dispose();
    super.dispose();
  }

  Future<void> send(bool change) async {
    if (change && (next.text != repeat.text || next.text.length < 12)) {
      setState(() => error = 'Пароли должны совпадать; минимум 12 символов');
      return;
    }
    if (!change &&
        await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                        title: const Text('Выйти со всех устройств?'),
                        content: const Text(
                            'Этот сеанс также завершится. Черновики обследований останутся на устройстве.'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(c, false),
                              child: const Text('Отмена')),
                          FilledButton(
                              onPressed: () => Navigator.pop(c, true),
                              child: const Text('Выйти'))
                        ])) !=
            true) return;
    setState(() {
      busy = true;
      error = null;
    });
    final auth = AuthService();
    try {
      final r = await http
          .post(
              Uri.parse(
                  '${AppConfig.effectiveApiBaseUrl}/api/auth/${change ? 'change-password' : 'logout-all'}'),
              headers: {
                'Authorization': 'Bearer ${await auth.getToken()}',
                'Content-Type': 'application/json'
              },
              body: json.encode(change
                  ? {
                      'current_password': current.text,
                      'new_password': next.text
                    }
                  : {}))
          .timeout(const Duration(seconds: 25));
      final data = json.decode(utf8.decode(r.bodyBytes));
      if (r.statusCode != 200)
        throw Exception(data['detail'] is String
            ? data['detail']
            : data['detail']?['errors']?.join('. ') ?? 'Операция не выполнена');
      await auth.logout();
      if (mounted) context.go('/login');
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Пароль и сеансы')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text(
            'Смена пароля завершает все сеансы. Для отправки черновиков потребуется повторный вход; сами черновики сохранятся.'),
        const SizedBox(height: 16),
        for (final row in [
          (current, 'Текущий пароль'),
          (next, 'Новый пароль'),
          (repeat, 'Повтор нового пароля')
        ])
          Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                  controller: row.$1,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(labelText: row.$2))),
        FilledButton(
            onPressed: busy ? null : () => send(true),
            child: const Text('Сменить пароль и завершить сеансы')),
        OutlinedButton(
            onPressed: busy ? null : () => send(false),
            child: const Text('Выйти со всех устройств')),
        if (error != null)
          Text(error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ]));
}
