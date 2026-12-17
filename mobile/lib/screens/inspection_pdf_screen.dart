import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../services/api_service.dart';

/// The upload and the PDF are separate operations. Retrying the PDF must
/// never send a second copy of an already accepted inspection.
class InspectionPdfScreen extends StatefulWidget {
  const InspectionPdfScreen(
      {super.key,
      required this.name,
      this.inspectionId,
      this.upload,
      this.draft = false,
      this.generate})
      : assert((inspectionId == null) != (upload == null));
  final String name;
  final String? inspectionId;
  final Future<String> Function()? upload;
  final Future<List<int>> Function(String)? generate;
  final bool draft;

  @override
  State<InspectionPdfScreen> createState() => _InspectionPdfScreenState();
}

class _InspectionPdfScreenState extends State<InspectionPdfScreen> {
  String? _id;
  Uint8List? _bytes;
  String? _error;
  @override
  void initState() {
    super.initState();
    _id = widget.inspectionId;
    _load();
  }

  Future<void> _load() async {
    try {
      if (_id == null) {
        final id = await widget.upload!();
        if (!mounted) return;
        setState(() => _id = id);
      }
      final bytes =
          await (widget.generate ?? ApiService().generateInspectionPdf)(_id!);
      if (mounted) setState(() => _bytes = Uint8List.fromList(bytes));
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = _id == null;
    final bytes = _bytes;
    return Scaffold(
        appBar: AppBar(
            title:
                Text(widget.draft ? 'Черновик отчёта' : 'Технический отчёт')),
        body: SafeArea(
            child: bytes != null
                ? PdfPreview(
                    build: (_) async => bytes,
                    canChangePageFormat: false,
                    canChangeOrientation: false,
                    canDebug: false,
                    pdfFileName: 'report-$_id.pdf')
                : Center(
                    child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(widget.name,
                              style: Theme.of(context).textTheme.titleMedium,
                              textAlign: TextAlign.center),
                          const SizedBox(height: 20),
                          if (_error == null) ...[
                            const CircularProgressIndicator(),
                            const SizedBox(height: 16),
                            Text(
                                pending
                                    ? 'Отправляем подписанное обследование…'
                                    : 'Формируем PDF на сервере…',
                                textAlign: TextAlign.center),
                          ] else ...[
                            Text(
                                pending
                                    ? 'Отправка не подтверждена. Проверьте очередь синхронизации.'
                                    : 'Обследование на сервере. PDF пока недоступен.',
                                textAlign: TextAlign.center),
                            const SizedBox(height: 8),
                            Text(_error!,
                                maxLines: 6,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center),
                            const SizedBox(height: 16),
                            FilledButton(
                                onPressed: () {
                                  setState(() => _error = null);
                                  _load();
                                },
                                child: Text(pending
                                    ? 'Повторить отправку'
                                    : 'Повторить создание PDF')),
                          ],
                        ])))));
  }
}
