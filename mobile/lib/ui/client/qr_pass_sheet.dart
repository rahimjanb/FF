import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../l10n/gen/app_localizations.dart';
import '../theme.dart';
import '../widgets/af.dart';

/// Opens the QR pass for the club desk over the whole screen. [membership] (when known) names the plan and warns
/// that a scan will be refused.
Future<void> showQrPass(BuildContext context, {Membership? membership}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: AF.bg,
  showDragHandle: true,
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AF.radiusHero))),
  builder: (_) => SizedBox.expand(child: QrPassSheet(membership: membership)),
);

/// Signed code that changes every 30 seconds. The pass is polled while open: a new visit after opening means the
/// desk accepted the scan, and the sheet says so.
class QrPassSheet extends StatefulWidget {
  const QrPassSheet({super.key, this.membership});
  final Membership? membership;

  static const pollEvery = Duration(seconds: 3);

  /// How long one code lives (the API rotates it every 30 seconds).
  static const codeLifetime = 30;

  @override
  State<QrPassSheet> createState() => _QrPassSheetState();
}

class _QrPassSheetState extends State<QrPassSheet> {
  QrPass? _pass;
  bool _failed = false;
  bool _entered = false;
  DateTime? _baseline;
  bool _baselineSet = false;
  bool _loading = false;
  DateTime _refreshAt = DateTime.now();
  Timer? _poll, _tick;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(QrPassSheet.pollEvery, (_) => _load());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    // On a slow connection a request can outlive the 3-second poll: one at a time, so answers never pile up or
    // arrive out of order (an older code replacing a newer one).
    if (_entered || _loading) return;
    _loading = true;
    try {
      final pass = await context.read<ClientRepository>().pass();
      if (!mounted) return;
      setState(() {
        _failed = false;
        _pass = pass;
        _refreshAt = DateTime.now().add(pass.refreshIn);
        if (!_baselineSet) {
          _baselineSet = true;
          _baseline = pass.lastVisitAt;
        } else if (pass.lastVisitAt != null && (_baseline == null || pass.lastVisitAt!.isAfter(_baseline!))) {
          _entered = true;
          HapticFeedback.heavyImpact();
        }
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final m = widget.membership;
    final warn = m != null && !m.isUsable;
    final seconds = _refreshAt.difference(DateTime.now()).inSeconds.clamp(0, QrPassSheet.codeLifetime - 1) + 1;

    final top = Column(
      children: [
        if (m != null) ...[
          Text(
            m.planName.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AF.overline,
          ),
          const SizedBox(height: 4),
        ],
        Text(
          _entered ? t.qrEntryRecorded : t.qrPassTitle,
          textAlign: TextAlign.center,
          style: AF.largeTitle.copyWith(fontSize: 30),
        ),
        const SizedBox(height: 6),
        Text(
          _entered ? t.qrEntryRecordedHint : t.qrPassHint,
          textAlign: TextAlign.center,
          style: AF.rowValue.copyWith(fontSize: 16),
        ),
      ],
    );

    final code = AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: _entered
          ? const _EnteredMark(key: ValueKey('entered'))
          : _pass == null
          ? SizedBox(
              key: const ValueKey('loading'),
              width: 280,
              height: 280,
              child: Center(
                child: _failed ? _Offline(onRetry: _load) : const CircularProgressIndicator(color: AF.exercise),
              ),
            )
          : Container(
              key: const ValueKey('qr'),
              width: 280,
              height: 280,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28)),
              child: Semantics(
                label: t.qrPassTitle,
                image: true,
                child: QrImageView(
                  key: const Key('qr-pass'),
                  data: _pass!.code,
                  errorCorrectionLevel: QrErrorCorrectLevel.M,
                  padding: EdgeInsets.zero,
                  eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
    );

    final status = Column(
      children: [
        if (!_entered && _pass != null) ...[
          if (_failed)
            Text(
              t.qrOffline,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AF.danger, fontSize: 14),
            )
          else
            Container(
              padding: const EdgeInsets.fromLTRB(10, 7, 14, 7),
              decoration: BoxDecoration(color: AF.card, borderRadius: BorderRadius.circular(99)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ActivityRing(
                    progress: seconds / QrPassSheet.codeLifetime,
                    size: 20,
                    thickness: 3.5,
                    trackAlpha: 0.25,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      t.qrRefreshIn(seconds),
                      style: const TextStyle(color: AF.text, fontSize: 15, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          Text(t.qrScreenshotNote, textAlign: TextAlign.center, style: AF.caption),
        ],
        if (warn && !_entered) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AF.tint(AF.warning, 0.1),
              borderRadius: BorderRadius.circular(AF.radiusList),
            ),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: AF.warning, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    t.qrNotUsable,
                    style: const TextStyle(color: AF.warning, fontSize: 14, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );

    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(AF.side, 4, AF.side, 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight.isFinite ? c.maxHeight - 20 : 0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                top,
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(children: [code, const SizedBox(height: 22), status]),
                ),
                SecondaryButton(
                  label: t.close,
                  icon: Icons.close_rounded,
                  color: AF.card,
                  height: 50,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The desk accepted the scan: a full ring with a check.
class _EnteredMark extends StatelessWidget {
  const _EnteredMark({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 280,
    child: Center(
      child: ActivityRing(
        progress: 1,
        color: AF.green,
        size: 220,
        thickness: 18,
        child: Icon(Icons.check_rounded, color: AF.green, size: 110),
      ),
    ),
  );
}

class _Offline extends StatelessWidget {
  const _Offline({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const IconBadge(icon: Icons.wifi_off_rounded, color: AF.gray, size: 56, circle: true),
        const SizedBox(height: 14),
        Text(t.qrOffline, textAlign: TextAlign.center, style: AF.rowValue),
        const SizedBox(height: 14),
        SecondaryButton(
          label: t.retry,
          icon: Icons.refresh_rounded,
          height: 44,
          fontSize: 15,
          expand: false,
          color: AF.card,
          onPressed: onRetry,
        ),
      ],
    );
  }
}
