import 'package:flutter/material.dart';

// A small square stand-in for a receipt thumbnail when the receipt is a PDF
// (Image.file / Image.network can't draw one). A null [size] fills whatever
// space the parent gives it, e.g. a grid cell.
class PdfThumbnail extends StatelessWidget {
  final double? size;

  const PdfThumbnail({super.key, this.size = 40});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final side = size ?? constraints.biggest.shortestSide;
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFFEE2E2),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(Icons.picture_as_pdf_outlined,
            size: side.isFinite ? side * 0.5 : 32, color: const Color(0xFFDC2626)),
      );
    });
  }
}

// The full-width counterpart of the image preview on a receipt PDF: a banner
// naming the file type, tappable to open the PDF.
class PdfReceiptBanner extends StatelessWidget {
  final VoidCallback? onTap;
  final String? label;
  final double height;

  const PdfReceiptBanner({super.key, this.onTap, this.label, this.height = 96});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFFEF2F2),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.picture_as_pdf_outlined, size: 36, color: Color(0xFFDC2626)),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label ?? 'PDF receipt',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF111827),
                      ),
                    ),
                    if (onTap != null)
                      const Text(
                        'Tap to open',
                        style: TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
