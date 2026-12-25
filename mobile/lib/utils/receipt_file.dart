import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

// True when [pathOrName] names a PDF. Receipts are PDFs-or-images, and only
// the images can be drawn with Image.file / Image.network, so every receipt
// preview checks this first and falls back to a PDF placeholder.
bool isPdfName(String pathOrName) => pathOrName.toLowerCase().endsWith('.pdf');

const XTypeGroup pdfTypeGroup = XTypeGroup(
  label: 'PDF',
  extensions: ['pdf'],
  mimeTypes: ['application/pdf'],
  uniformTypeIdentifiers: ['com.adobe.pdf'],
);

// Lets the user choose one or more PDF receipts. image_picker only deals in
// photos, so PDFs come through the system document picker instead.
Future<List<File>> pickPdfFiles() async {
  final picked = await openFiles(acceptedTypeGroups: [pdfTypeGroup]);
  return [for (final x in picked) await _asPdfFile(x)];
}

// Same, for a single PDF (attaching a receipt to an existing transaction).
Future<File?> pickPdfFile() async {
  final picked = await openFile(acceptedTypeGroups: [pdfTypeGroup]);
  return picked == null ? null : _asPdfFile(picked);
}

// Some platforms hand back a picked document at a path without its original
// extension. Everything downstream (upload mime type, local thumbnails,
// "is this a PDF" checks) goes by file name, so make sure it ends in .pdf.
Future<File> _asPdfFile(XFile picked) async {
  if (isPdfName(picked.path)) return File(picked.path);
  final renamed = File(p.join(Directory.systemTemp.path, '${const Uuid().v4()}.pdf'));
  return File(picked.path).copy(renamed.path);
}

// Opens a receipt's Drive link (https://drive.google.com/file/d/<id>/view)
// in the browser / Drive app — how a PDF receipt is viewed, since it can't be
// rendered inline like an image.
Future<void> openReceiptUrl(BuildContext context, String driveUrl) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  var opened = false;
  try {
    opened = await launchUrl(Uri.parse(driveUrl), mode: LaunchMode.externalApplication);
  } catch (_) {
    // Reported below.
  }
  if (!opened) {
    messenger?.showSnackBar(const SnackBar(content: Text('Could not open the PDF')));
  }
}
