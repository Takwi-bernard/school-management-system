import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// One shared shape every official PDF in this system uses - built
/// ONCE here so receipts, report cards, and any future document
/// never re-implement header/stamp logic on their own.
class OfficialBranding {
  final pw.MemoryImage? letterhead;

  /// width / height of the letterhead image, so it can be drawn edge to
  /// edge at exactly its own proportions. Null if it could not be read.
  final double? letterheadAspectRatio;
  final pw.MemoryImage? principalStamp;
  final pw.MemoryImage? proprietorStamp;
  final pw.MemoryImage? disciplineMasterStamp;

  /// Hand signatures (drawn or uploaded by each signer). They are kept
  /// apart from the stamps so a document can show both: the stamp
  /// underneath, the signature across it.
  final pw.MemoryImage? principalSignature;
  final pw.MemoryImage? proprietorSignature;
  final pw.MemoryImage? secretarySignature;

  const OfficialBranding({
    this.letterhead,
    this.letterheadAspectRatio,
    this.principalStamp,
    this.proprietorStamp,
    this.disciplineMasterStamp,
    this.principalSignature,
    this.proprietorSignature,
    this.secretarySignature,
  });

  /// [assets] is the school_assets map already fetched via
  /// officialBrandingProvider - keyed by asset_type. Any missing key
  /// simply produces a null image; a document is never blocked from
  /// generating just because one stamp hasn't been uploaded yet.
  ///
  /// Stamps go through _fetchStamp (background removed) - the
  /// letterhead does NOT, since it's a full rectangular header
  /// image, not a seal meant to sit transparently over content.
  static Future<OfficialBranding> fetch(Map<String, String> assets) async {
    final letterheadBytes = await _fetchBytes(assets['letterhead']);
    return OfficialBranding(
      letterhead: letterheadBytes == null ? null : pw.MemoryImage(letterheadBytes),
      letterheadAspectRatio: letterheadBytes == null ? null : _aspectRatioOf(letterheadBytes),
      principalStamp: await _fetchStamp(assets['principal_stamp']),
      proprietorStamp: await _fetchStamp(assets['proprietor_stamp']),
      disciplineMasterStamp: await _fetchStamp(assets['discipline_master_stamp']),
      principalSignature: await _fetchStamp(assets['principal_signature']),
      proprietorSignature: await _fetchStamp(assets['proprietor_signature']),
      secretarySignature: await _fetchStamp(assets['secretary_signature']),
    );
  }

  static Future<Uint8List?> _fetchBytes(String? url) async {
    if (url == null || url.isEmpty) return null;
    try {
      final res = await http.get(Uri.parse(url));
      if (res.statusCode == 200) return res.bodyBytes;
    } catch (_) {
      // Missing/unreachable image never blocks document generation.
    }
    return null;
  }

  static double? _aspectRatioOf(Uint8List bytes) {
    try {
      final decoded = img.decodeImage(bytes);
      if (decoded == null || decoded.height == 0) return null;
      return decoded.width / decoded.height;
    } catch (_) {
      return null;
    }
  }

  /// A photographed/scanned stamp almost always sits on a white (or
  /// near-white) square background - which then prints as an ugly
  /// white box on the page instead of a clean seal. This strips any
  /// near-white pixel to fully transparent before embedding, so only
  /// the actual ink marks show. Falls back to the untouched image if
  /// decoding fails for any reason - a slightly-wrong-looking stamp
  /// is far better than a document that fails to generate.
  static Future<pw.MemoryImage?> _fetchStamp(String? url) async {
    final bytes = await _fetchBytes(url);
    if (bytes == null) return null;
    try {
      return pw.MemoryImage(await _stripNearWhiteBackground(bytes));
    } catch (_) {
      return pw.MemoryImage(bytes);
    }
  }

  static Future<Uint8List> _stripNearWhiteBackground(Uint8List bytes, {int threshold = 235}) async {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return bytes;
    final rgba = decoded.numChannels == 4 ? decoded : decoded.convert(numChannels: 4);
    for (final pixel in rgba) {
      if (pixel.r >= threshold && pixel.g >= threshold && pixel.b >= threshold) {
        pixel.setRgba(pixel.r, pixel.g, pixel.b, 0);
      }
    }
    return Uint8List.fromList(img.encodePng(rgba));
  }
}

/// The header every official document starts with - full-width
/// letterhead image if one is configured, otherwise falls back to
/// the plain name/logo/motto layout already used before this system
/// existed, so nothing breaks for a school that hasn't uploaded one yet.
///
/// FIX: previously this Container had no explicit width, so inside a
/// centered Column it shrank to the image's own intrinsic size at
/// height:90 and then sat centered - reading as a small, oddly-
/// margined header instead of a proper full-width letterhead band.
/// width: double.infinity makes it span the full page width; no
/// border/decoration is applied, so there's nothing framing its top
/// corners or bottom edge.
pw.Widget buildDocumentHeader({
  required OfficialBranding branding,
  required String schoolName,
  required String motto,
  pw.MemoryImage? fallbackLogo,
}) {
  if (branding.letterhead != null) {
    return pw.Container(
      width: double.infinity,
      height: 100,
      alignment: pw.Alignment.center,
      child: pw.Image(branding.letterhead!, fit: pw.BoxFit.contain),
    );
  }
  return pw.Column(
    children: [
      if (fallbackLogo != null) pw.Image(fallbackLogo, width: 56, height: 56),
      pw.SizedBox(height: 8),
      pw.Text(schoolName, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
      if (motto.isNotEmpty) pw.Text(motto, style: pw.TextStyle(fontSize: 10, fontStyle: pw.FontStyle.italic)),
    ],
  );
}

/// The letterhead drawn edge to edge across [width] points, at exactly
/// the image's own proportions: no fixed-height box, no padding, so
/// there is no dead white space above, below or beside it and whatever
/// follows starts right under it. Use it on a page with small margins
/// (a few millimetres) and pass width = page width - both side margins.
pw.Widget buildFullWidthLetterhead({
  required OfficialBranding branding,
  required double width,
}) {
  final image = branding.letterhead;
  if (image == null) return pw.SizedBox();

  final ratio = branding.letterheadAspectRatio;
  if (ratio == null || ratio <= 0) {
    // Proportions unknown: fall back to a fitted band rather than risk
    // stretching the image.
    return pw.Container(
      width: width,
      height: width / 6,
      alignment: pw.Alignment.center,
      child: pw.Image(image, fit: pw.BoxFit.contain),
    );
  }

  return pw.SizedBox(
    width: width,
    height: width / ratio,
    child: pw.Image(image, fit: pw.BoxFit.fill),
  );
}

/// A signature line for an official document: the stamp (if any) sits
/// underneath, the hand signature (if any) is laid across it, then the
/// line and the signer's title. If neither image exists the space is
/// still left blank above the line so the document can be signed by
/// hand - exactly what the plain "line + title" used to do.
pw.Widget buildSignatureBlock({
  pw.MemoryImage? stamp,
  pw.MemoryImage? signature,
  required String label,
  double width = 140,
  double stampSize = 80,
}) {
  final hasStamp = stamp != null;
  final boxHeight = hasStamp ? stampSize : 46.0;
  return pw.SizedBox(
    width: width,
    child: pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.SizedBox(
          width: width,
          height: boxHeight,
          child: pw.Stack(
            alignment: pw.Alignment.center,
            children: [
              if (stamp != null)
                pw.Container(width: stampSize, height: stampSize, child: pw.Image(stamp, fit: pw.BoxFit.contain)),
              if (signature != null)
                pw.Container(width: width * 0.9, height: boxHeight * 0.62, child: pw.Image(signature, fit: pw.BoxFit.contain)),
            ],
          ),
        ),
        pw.Container(width: width, height: 0.5, color: PdfColors.grey600),
        pw.SizedBox(height: 3),
        pw.Text(label, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
      ],
    ),
  );
}

pw.Widget buildStampBlock(pw.MemoryImage? stamp, {double size = 90}) {
  if (stamp == null) return pw.SizedBox();
  // No forced opacity - that only looks right on a transparent PNG.
  // Background is now actually stripped (see _fetchStamp above)
  // rather than just hoped-for, so full strength is correct here.
  return pw.Container(
    width: size,
    height: size,
    child: pw.Image(stamp, fit: pw.BoxFit.contain),
  );
}

/// A compact version of the letterhead sized for an ID card's small
/// front face - the wide dashboard letterhead would never fit here,
/// so this deliberately renders just logo + school name, small.
pw.Widget buildCompactIdCardHeader({
  required pw.MemoryImage? logo,
  required String schoolName,
  required PdfColor textColor,
}) {
  return pw.Row(
    mainAxisAlignment: pw.MainAxisAlignment.center,
    crossAxisAlignment: pw.CrossAxisAlignment.center,
    children: [
      if (logo != null) ...[
        pw.Container(width: 22, height: 22, child: pw.Image(logo, fit: pw.BoxFit.contain)),
        pw.SizedBox(width: 6),
      ],
      pw.Flexible(
        child: pw.Text(
          schoolName.toUpperCase(),
          textAlign: pw.TextAlign.center,
          maxLines: 2,
          style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: textColor),
        ),
      ),
    ],
  );
}