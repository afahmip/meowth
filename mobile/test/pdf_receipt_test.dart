import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meowth/api/transaction_api.dart';
import 'package:meowth/models/transaction.dart';
import 'package:meowth/screens/receipt_upload_screen.dart';
import 'package:meowth/screens/transaction_detail_screen.dart';
import 'package:meowth/screens/transaction_form_screen.dart';
import 'package:meowth/utils/receipt_file.dart';
import 'package:meowth/widgets/pdf_receipt.dart';
import 'package:meowth/widgets/transaction_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Stands in for the platform document picker, handing back whatever paths
// the test queues up.
class _FakeFileSelector extends FileSelectorPlatform {
  List<String> paths = [];
  List<XTypeGroup>? lastTypeGroups;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    lastTypeGroups = acceptedTypeGroups;
    return paths.isEmpty ? null : XFile(paths.first);
  }

  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    lastTypeGroups = acceptedTypeGroups;
    return [for (final p in paths) XFile(p)];
  }
}

Transaction _transaction({bool pdf = false, bool withReceipt = true}) => Transaction.fromJson({
      'id': 1,
      'source': 'manual',
      'merchant': 'Cafe',
      'amount': 12.5,
      'currency': 'AED',
      'type': 'expense',
      if (withReceipt) 'receipt_image_url': 'https://drive.google.com/file/d/abc123/view',
      if (pdf) 'receipt_is_pdf': true,
      'items': [],
    });

Future<void> _pumpWithClient(WidgetTester tester, Widget home) {
  tester.view.physicalSize = const Size(800, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return http.runWithClient(() async {
    await tester.pumpWidget(MaterialApp(home: home));
    await tester.pumpAndSettle();
  }, () => MockClient((_) async => http.Response('[]', 200)));
}

void main() {
  late _FakeFileSelector picker;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    picker = _FakeFileSelector();
    FileSelectorPlatform.instance = picker;
  });

  group('file helpers', () {
    test('isPdfName goes by extension, ignoring case', () {
      expect(isPdfName('/tmp/Statement.PDF'), isTrue);
      expect(isPdfName('receipt.pdf'), isTrue);
      expect(isPdfName('receipt.jpg'), isFalse);
      expect(isPdfName('pdf'), isFalse);
      expect(isPdfName(''), isFalse);
    });

    test('the picker only offers PDFs', () async {
      picker.paths = ['/tmp/a.pdf'];
      await pickPdfFiles();

      final group = picker.lastTypeGroups!.single;
      expect(group.extensions, ['pdf']);
      expect(group.mimeTypes, ['application/pdf']);
    });

    test('picking returns every chosen file, or nothing when cancelled', () async {
      picker.paths = ['/tmp/a.pdf', '/tmp/b.PDF'];
      expect((await pickPdfFiles()).map((f) => f.path), ['/tmp/a.pdf', '/tmp/b.PDF']);
      expect((await pickPdfFile())!.path, '/tmp/a.pdf');

      picker.paths = [];
      expect(await pickPdfFiles(), isEmpty);
      expect(await pickPdfFile(), isNull);
    });

    test('a picked document without a .pdf name is copied to one', () async {
      final dir = Directory.systemTemp.createTempSync('pdf_receipt_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final bare = File('${dir.path}/document')..writeAsStringSync('%PDF-1.4 body');
      picker.paths = [bare.path];

      final file = (await pickPdfFile())!;

      expect(isPdfName(file.path), isTrue);
      expect(file.path, isNot(bare.path));
      expect(file.readAsStringSync(), '%PDF-1.4 body');
    });
  });

  group('transaction model', () {
    test('reads whether the receipt is a PDF, defaulting to no', () {
      expect(_transaction(pdf: true).receiptIsPdf, isTrue);
      expect(_transaction().receiptIsPdf, isFalse);
    });
  });

  group('transaction card', () {
    Future<void> pumpCard(WidgetTester tester, Transaction t) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TransactionCard(transaction: t, categoriesById: const {}, onTap: () {}),
        ),
      ));
      await tester.pump();
    }

    testWidgets('shows a PDF tile instead of loading the receipt as an image', (tester) async {
      await pumpCard(tester, _transaction(pdf: true));

      expect(find.byType(PdfThumbnail), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('still loads an image receipt as an image', (tester) async {
      await pumpCard(tester, _transaction());

      expect(find.byType(PdfThumbnail), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });
  });

  group('transaction detail', () {
    testWidgets('shows a tappable PDF banner for a PDF receipt', (tester) async {
      await _pumpWithClient(
        tester,
        TransactionDetailScreen(
          transaction: _transaction(pdf: true),
          api: const TransactionApi('http://x'),
        ),
      );

      expect(find.byType(PdfReceiptBanner), findsOneWidget);
      expect(find.text('PDF receipt'), findsOneWidget);
      expect(find.text('Tap to open'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('keeps the image preview for a photo receipt', (tester) async {
      await _pumpWithClient(
        tester,
        TransactionDetailScreen(
          transaction: _transaction(),
          api: const TransactionApi('http://x'),
        ),
      );

      expect(find.byType(PdfReceiptBanner), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });
  });

  group('transaction form', () {
    testWidgets('offers to attach a PDF and shows an existing PDF receipt', (tester) async {
      await _pumpWithClient(
        tester,
        TransactionFormScreen(
          api: const TransactionApi('http://x'),
          transaction: _transaction(pdf: true),
        ),
      );

      expect(find.text('Attach PDF'), findsOneWidget);
      expect(find.byType(PdfReceiptBanner), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });
  });

  group('receipt upload screen', () {
    testWidgets('picked PDFs join the queue as PDF tiles next to photos', (tester) async {
      await _pumpWithClient(tester, const ReceiptUploadScreen());
      expect(find.text('Choose PDF'), findsOneWidget);
      expect(find.byType(PdfThumbnail), findsNothing);

      picker.paths = ['/tmp/statement.pdf', '/tmp/invoice.pdf'];
      await tester.tap(find.text('Choose PDF'));
      await tester.pumpAndSettle();

      expect(find.byType(PdfThumbnail), findsNWidgets(2));
      expect(find.text('Upload 2'), findsOneWidget);
    });

    testWidgets('a queued PDF can be removed again', (tester) async {
      await _pumpWithClient(tester, const ReceiptUploadScreen());

      picker.paths = ['/tmp/statement.pdf'];
      await tester.tap(find.text('Choose PDF'));
      await tester.pumpAndSettle();
      expect(find.byType(PdfThumbnail), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.byType(PdfThumbnail), findsNothing);
    });

    testWidgets('cancelling the picker queues nothing', (tester) async {
      await _pumpWithClient(tester, const ReceiptUploadScreen());

      picker.paths = [];
      await tester.tap(find.text('Choose PDF'));
      await tester.pumpAndSettle();

      expect(find.byType(PdfThumbnail), findsNothing);
    });

    testWidgets('a pending PDF receipt is reviewed behind a PDF banner', (tester) async {
      await _pumpWithClient(
        tester,
        const ReceiptUploadScreen(
          pendingReceiptId: 7,
          pendingDrafts: [],
          pendingImageUrl: 'https://drive.google.com/file/d/abc123/view',
          pendingImageIsPdf: true,
        ),
      );

      expect(find.byType(PdfReceiptBanner), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });
  });
}
