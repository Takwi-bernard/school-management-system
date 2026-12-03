import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The three signature kinds, stored in the same school_assets table
/// and school-branding bucket the letterhead and stamps already use.
class SignatureTypes {
  static const principal = 'principal_signature';
  static const proprietor = 'proprietor_signature';
  static const secretary = 'secretary_signature';
  static const all = [principal, proprietor, secretary];
}

/// A card where a signer adds, replaces or removes THEIR OWN signature:
/// draw it with a finger / mouse, or upload a photo of it. It appears
/// on report cards and receipts the next time one is generated.
///
/// [onChanged] lets the host screen refresh whatever it caches (for
/// example the official-branding provider) after a save or removal.
class SignatureCard extends StatefulWidget {
  final String schoolId;
  final String assetType;
  final bool isFrench;
  final VoidCallback? onChanged;

  const SignatureCard({
    super.key,
    required this.schoolId,
    required this.assetType,
    required this.isFrench,
    this.onChanged,
  });

  @override
  State<SignatureCard> createState() => _SignatureCardState();
}

class _SignatureCardState extends State<SignatureCard> {
  static const _bucket = 'school-branding';
  static const _maxBytes = 3 * 1024 * 1024;

  SupabaseClient get _c => Supabase.instance.client;

  Map<String, dynamic>? _row;
  bool _loading = true;
  bool _busy = false;
  bool _loadFailed = false;

  String t(String en, String fr) => widget.isFrench ? fr : en;

  String get _title {
    switch (widget.assetType) {
      case SignatureTypes.proprietor:
        return t('Proprietor\'s signature', 'Signature du promoteur');
      case SignatureTypes.secretary:
        return t('Secretary\'s signature', 'Signature du secrétaire');
      default:
        return t('Principal\'s signature', 'Signature du directeur');
    }
  }

  String get _usedOn {
    switch (widget.assetType) {
      case SignatureTypes.proprietor:
        return t('Printed on fee receipts.', 'Imprimée sur les reçus de paiement.');
      case SignatureTypes.secretary:
        return t('Printed on fee receipts ("Issued by").', 'Imprimée sur les reçus de paiement (« Émis par »).');
      default:
        return t('Printed on report cards.', 'Imprimée sur les bulletins.');
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SignatureCard old) {
    super.didUpdateWidget(old);
    if (old.schoolId != widget.schoolId || old.assetType != widget.assetType) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final rows = await _c
          .from('school_assets')
          .select('id, file_url')
          .eq('school_id', widget.schoolId)
          .eq('asset_type', widget.assetType)
          .eq('is_active', true)
          .limit(1);
      final list = List<Map<String, dynamic>>.from(rows);
      if (!mounted) return;
      setState(() {
        _row = list.isEmpty ? null : list.first;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));
  }

  String _friendly(Object e) {
    final raw = e.toString().toLowerCase();
    if (raw.contains('row-level security') || raw.contains('violates') || raw.contains('permission') || raw.contains('not authorized') || raw.contains('unauthorized')) {
      return t('You are not allowed to change this signature.', 'Vous n\'êtes pas autorisé à modifier cette signature.');
    }
    if (raw.contains('socket') || raw.contains('network') || raw.contains('failed host') || raw.contains('timeout') || raw.contains('clientexception')) {
      return t('Network problem. Check your connection and try again.', 'Problème de réseau. Vérifiez votre connexion et réessayez.');
    }
    return t('Could not save the signature. Please try again.', 'Impossible d\'enregistrer la signature. Veuillez réessayer.');
  }

  // ---------------------------------------------------------------- save

  Future<void> _save(Uint8List bytes, String ext) async {
    setState(() => _busy = true);
    try {
      final rnd = math.Random.secure();
      final token = List.generate(10, (_) => rnd.nextInt(36).toRadixString(36)).join();
      final type = widget.assetType;
      final path = '${widget.schoolId}/documents/${type}_$token.$ext';
      final mime = ext == 'png' ? 'image/png' : 'image/jpeg';

      await _c.storage.from(_bucket).uploadBinary(path, bytes, fileOptions: FileOptions(contentType: mime, upsert: false));
      final url = _c.storage.from(_bucket).getPublicUrl(path);

      final data = {'file_name': '$type.$ext', 'file_url': url, 'mime_type': mime, 'file_size': bytes.length};
      final previousUrl = _row?['file_url'] as String?;
      try {
        if (_row != null) {
          await _c.from('school_assets').update({...data, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', _row!['id'] as String);
        } else {
          await _c.from('school_assets').insert({...data, 'school_id': widget.schoolId, 'asset_type': type, 'is_active': true});
        }
      } catch (e) {
        // The record was not saved: do not leave an orphan file behind.
        await _removeObject(url);
        rethrow;
      }
      await _removeObject(previousUrl);

      widget.onChanged?.call();
      await _load();
      if (mounted) setState(() => _busy = false);
      _snack(t('Signature saved. New documents will use it.', 'Signature enregistrée. Les nouveaux documents l\'utiliseront.'));
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _snack(_friendly(e));
    }
  }

  Future<void> _removeObject(String? url) async {
    if (url == null) return;
    const marker = '/$_bucket/';
    final i = url.indexOf(marker);
    if (i < 0) return;
    try {
      await _c.storage.from(_bucket).remove([Uri.decodeComponent(url.substring(i + marker.length).split('?').first)]);
    } catch (_) {
      // A leftover file is harmless; the record is what documents use.
    }
  }

  Future<void> _remove() async {
    final row = _row;
    if (row == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Remove this signature?', 'Retirer cette signature ?')),
        content: Text(t('Documents you create from now on will not have it.', 'Les documents créés à partir de maintenant ne l\'auront plus.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t('Cancel', 'Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(t('Remove', 'Retirer'))),
        ],
      ),
    );
    if (yes != true) return;
    setState(() => _busy = true);
    try {
      await _c.from('school_assets').update({'is_active': false, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', row['id'] as String);
      await _removeObject(row['file_url'] as String?);
      widget.onChanged?.call();
      await _load();
      if (mounted) setState(() => _busy = false);
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _snack(_friendly(e));
    }
  }

  // ------------------------------------------------------------- inputs

  Future<void> _draw() async {
    final bytes = await showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SignaturePadDialog(isFrench: widget.isFrench),
    );
    if (bytes == null) return;
    await _save(bytes, 'png');
  }

  Future<void> _upload() async {
    try {
      // No resizing: it would flatten a transparent PNG.
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      final ext = picked.name.contains('.') ? picked.name.split('.').last.toLowerCase() : '';
      if (ext != 'png' && ext != 'jpg' && ext != 'jpeg') {
        _snack(t('Use a PNG or JPG image.', 'Utilisez une image PNG ou JPG.'));
        return;
      }
      final bytes = await picked.readAsBytes();
      if (bytes.length > _maxBytes) {
        _snack(t('That image is too large (maximum 3 MB).', 'Cette image est trop lourde (3 Mo maximum).'));
        return;
      }
      await _save(bytes, ext == 'png' ? 'png' : 'jpg');
    } catch (e) {
      _snack(_friendly(e));
    }
  }

  // --------------------------------------------------------------- view

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final url = _row?['file_url'] as String?;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.draw_rounded, size: 20, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(_title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900))),
        ]),
        const SizedBox(height: 4),
        Text(
          '$_usedOn ${t('Add only your own signature.', 'Ajoutez uniquement votre propre signature.')}',
          style: theme.textTheme.bodySmall?.copyWith(color: cs.outline, height: 1.4),
        ),
        const SizedBox(height: 14),
        AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          height: 120,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
          ),
          child: _loading
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              : _loadFailed
                  ? TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded, size: 18), label: Text(t('Try again', 'Réessayer')))
                  : url == null
                      ? Text(t('No signature yet', 'Pas encore de signature'), style: theme.textTheme.bodySmall?.copyWith(color: Colors.black45))
                      : Padding(
                          padding: const EdgeInsets.all(10),
                          child: Image.network(
                            url,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.black38),
                          ),
                        ),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            onPressed: (_busy || _loading) ? null : _draw,
            icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.gesture_rounded, size: 18),
            label: Text(url == null ? t('Draw signature', 'Dessiner la signature') : t('Draw again', 'Redessiner')),
          ),
          FilledButton.tonalIcon(
            onPressed: (_busy || _loading) ? null : _upload,
            icon: const Icon(Icons.upload_rounded, size: 18),
            label: Text(t('Upload photo', 'Téléverser une photo')),
          ),
          if (_row != null)
            TextButton.icon(
              onPressed: _busy ? null : _remove,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: Text(t('Remove', 'Retirer')),
            ),
        ]),
      ]),
    );
  }
}

// ====================================================================
// Signature pad
// ====================================================================

const _ink = Color(0xFF14213D);

class _SignaturePadDialog extends StatefulWidget {
  final bool isFrench;
  const _SignaturePadDialog({required this.isFrench});

  @override
  State<_SignaturePadDialog> createState() => _SignaturePadDialogState();
}

class _SignaturePadDialogState extends State<_SignaturePadDialog> {
  final List<List<Offset>> _strokes = [];
  bool _saving = false;

  String t(String en, String fr) => widget.isFrench ? fr : en;

  double get _inkLength {
    double total = 0;
    for (final s in _strokes) {
      for (var i = 1; i < s.length; i++) {
        total += (s[i] - s[i - 1]).distance;
      }
    }
    return total;
  }

  Future<Uint8List?> _export() async {
    final pts = _strokes.expand((s) => s).toList();
    if (pts.isEmpty) return null;
    var minX = pts.first.dx, maxX = pts.first.dx, minY = pts.first.dy, maxY = pts.first.dy;
    for (final p in pts) {
      minX = math.min(minX, p.dx);
      maxX = math.max(maxX, p.dx);
      minY = math.min(minY, p.dy);
      maxY = math.max(maxY, p.dy);
    }
    const pad = 10.0;
    const scale = 3.0;
    final w = (maxX - minX) + pad * 2;
    final h = (maxY - minY) + pad * 2;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(scale);
    canvas.translate(pad - minX, pad - minY);
    _InkPainter.paintStrokes(canvas, _strokes);
    final picture = recorder.endRecording();
    final image = await picture.toImage((w * scale).ceil(), (h * scale).ceil());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }

  Future<void> _done() async {
    if (_inkLength < 40) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(t('Please sign a little longer.', 'Veuillez signer un peu plus longuement.'))));
      return;
    }
    setState(() => _saving = true);
    try {
      final bytes = await _export();
      if (!mounted) return;
      if (bytes == null) {
        setState(() => _saving = false);
        return;
      }
      Navigator.pop(context, bytes);
    } catch (_) {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(t('Sign here', 'Signez ici'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text(
              t('Use your finger or mouse. You can clear and start again.', 'Utilisez votre doigt ou la souris. Vous pouvez effacer et recommencer.'),
              style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
            ),
            const SizedBox(height: 14),
            AspectRatio(
              aspectRatio: 2.2,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(15),
                  child: Stack(children: [
                    Positioned(
                      left: 18,
                      right: 18,
                      bottom: 34,
                      child: Container(height: 1, color: Colors.black12),
                    ),
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (d) => setState(() => _strokes.add([d.localPosition])),
                        onPanUpdate: (d) => setState(() {
                          if (_strokes.isNotEmpty) _strokes.last.add(d.localPosition);
                        }),
                        child: CustomPaint(painter: _InkPainter(_strokes)),
                      ),
                    ),
                    if (_strokes.isEmpty)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Center(child: Text(t('Sign inside this box', 'Signez dans ce cadre'), style: const TextStyle(color: Colors.black26))),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(children: [
              TextButton.icon(
                onPressed: _saving || _strokes.isEmpty ? null : () => setState(_strokes.clear),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(t('Clear', 'Effacer')),
              ),
              const Spacer(),
              TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(t('Cancel', 'Annuler'))),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _saving || _strokes.isEmpty ? null : _done,
                child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(t('Use this signature', 'Utiliser cette signature')),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _InkPainter extends CustomPainter {
  final List<List<Offset>> strokes;
  _InkPainter(this.strokes);

  static void paintStrokes(Canvas canvas, List<List<Offset>> strokes) {
    final line = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final dot = Paint()
      ..color = _ink
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    for (final s in strokes) {
      if (s.isEmpty) continue;
      if (s.length == 1) {
        canvas.drawCircle(s.first, 1.5, dot);
        continue;
      }
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (var i = 1; i < s.length - 1; i++) {
        final mid = Offset((s[i].dx + s[i + 1].dx) / 2, (s[i].dy + s[i + 1].dy) / 2);
        path.quadraticBezierTo(s[i].dx, s[i].dy, mid.dx, mid.dy);
      }
      path.lineTo(s.last.dx, s.last.dy);
      canvas.drawPath(path, line);
    }
  }

  @override
  void paint(Canvas canvas, Size size) => paintStrokes(canvas, strokes);

  @override
  bool shouldRepaint(covariant _InkPainter old) => true;
}
