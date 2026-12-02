import 'package:campuslink/data/providers.dart';
import 'package:campuslink/features/attachments/attachments.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Attachment file(String name, int size) =>
    Attachment(id: name, ownerType: 'announcement', ownerId: 'a1', path: 'announcement/a1/$name', fileName: name, sizeBytes: size);

void main() {
  test('names, sizes and which files can become exams', () {
    expect(fileExtension('Final Exams-Contact.XLSX'), 'xlsx');
    expect(fileExtension('notes'), '');
    expect(fileSizeLabel(2 * 1024 * 1024 + 300000), '2.3 MB');
    expect(fileSizeLabel(830 * 1024), '830 KB');
    expect(file('t.xlsx', 1).isSpreadsheet, isTrue);
    expect(file('t.csv', 1).isSpreadsheet, isTrue);
    expect(file('t.pdf', 1).isSpreadsheet, isFalse);
    // Every type the app offers is one the private bucket accepts (0037).
    expect(AttachmentsApi.mimeByExt.keys, containsAll(['pdf', 'docx', 'xlsx', 'xls', 'pptx', 'jpg', 'png']));
  });

  Future<void> show(WidgetTester t, {required bool examsOffice}) => t.pumpWidget(ProviderScope(
        overrides: [canManageExamsProvider.overrideWith((ref) async => examsOffice)],
        child: MaterialApp(
          home: Scaffold(body: AttachmentList(files: [file('Timetable-Contact.xlsx', 2400000), file('Reminder.pdf', 90000)])),
        ),
      ));

  testWidgets('students see the files; only the exams office gets "Load into Exams"', (t) async {
    await show(t, examsOffice: false);
    await t.pump();
    expect(find.text('Timetable-Contact.xlsx'), findsOneWidget);
    expect(find.text('2.3 MB'), findsOneWidget);
    expect(find.text('Reminder.pdf'), findsOneWidget);
    expect(find.text('Load into Exams'), findsNothing);
  });

  testWidgets('the exams office gets "Load into Exams" next to the spreadsheet only', (t) async {
    await show(t, examsOffice: true);
    await t.pump();
    expect(find.text('Load into Exams'), findsOneWidget, reason: 'only next to the spreadsheet, not the PDF');
  });
}
