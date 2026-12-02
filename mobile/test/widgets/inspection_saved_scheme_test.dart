import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:es_td_ngo_mobile/models/vessel_checklist.dart';
import 'package:es_td_ngo_mobile/widgets/inspection/inspection_survey_card_section.dart';

void main() {
  testWidgets('a saved scheme has an edit action beside its preview', (tester) async {
    var opened = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: InspectionSurveyCardSection(
        checklist: VesselChecklist(), isCompressor: false, factoryPlatePhoto: null,
        controlSchemeImage: File('assets/images/vessel_template.png'),
        additionalObjectPhotos: const [], onStateChanged: () {}, onPickImage: (_, __) {},
        onPickImageFromFile: () {}, onPickBuiltInTemplate: () {}, onPickStandardDrawing: () {},
        onOpenSchemeConstructor: () => opened = true,
        onPickAdditionalObjectPhoto: (_) {}, onRemoveObjectPhoto: (_) {},
      ),
    ))));
    final edit = find.text('Редактировать чертёж');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    expect(opened, isTrue);
  });
}
