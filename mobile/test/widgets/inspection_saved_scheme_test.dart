import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:es_td_ngo_mobile/models/vessel_checklist.dart';
import 'package:es_td_ngo_mobile/widgets/inspection/inspection_survey_card_section.dart';

void main() {
  for (final editable in [true, false]) {
    testWidgets('saved scheme action matches editable=$editable',
        (tester) async {
      var opened = false;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(
        child: InspectionSurveyCardSection(
          checklist: editable
              ? VesselChecklist.fromJson({
                  'base_vessel_scheme': {
                    'geometry': {'schema_version': 2}
                  }
                })
              : VesselChecklist(),
          isCompressor: false,
          factoryPlatePhoto: null,
          controlSchemeImage: File('assets/images/vessel_template.png'),
          additionalObjectPhotos: const [],
          onStateChanged: () {},
          onPickImage: (_, __) {},
          onPickImageFromFile: () {},
          onPickBuiltInTemplate: () {},
          onPickStandardDrawing: () {},
          onOpenSchemeConstructor: () => opened = true,
          onPickAdditionalObjectPhoto: (_) {},
          onRemoveObjectPhoto: (_) {},
        ),
      ))));
      final edit = find.text(
          editable ? 'Редактировать чертёж' : 'Создать чертёж по изображению');
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      expect(opened, isTrue);
    });
  }
}
