import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/scan_feedback.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

typedef ScannerView = Widget Function(ValueChanged<String> onCode);

/// The camera. Replaced in tests, which have none.
final scannerViewProvider = Provider<ScannerView>(
  (ref) =>
      (onCode) => _Camera(onCode: onCode),
);

/// The card in front of the camera is read many times a second: lets each
/// card through once until it was gone for three seconds.
class RepeatFilter {
  String? _last;
  DateTime _lastAt = DateTime(0);

  bool accept(String code) {
    final now = DateTime.now();
    final repeated =
        code == _last && now.difference(_lastAt) < const Duration(seconds: 3);
    _last = code;
    _lastAt = now;
    return !repeated;
  }
}

/// Reads student cards one after another. [onStudent] opens the student; the
/// camera goes on when it completes.
class ScanScreen extends ConsumerStatefulWidget {
  const new({required this.onStudent, super.key});

  final Future<void> Function(BuildContext context, StudentRow student)
  onStudent;

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  /// Looking up a card, or showing its student.
  bool _busy = false;
  bool _loading = false;
  String? _message;
  final _repeats = RepeatFilter();

  Future<void> _read(String code) async {
    if (_busy || !_repeats.accept(code)) return;
    setState(() {
      _busy = _loading = true;
      _message = null;
    });
    final l10n = AppLocalizations.of(context);
    final result = code.startsWith(StudentCard.qrPrefix)
        ? await ref.read(studentRepositoryProvider).byCard(code)
        : const Err<StudentRow>(NotFoundFailure());
    if (!mounted) return;
    setState(() => _loading = false);
    switch (result) {
      case Ok(:final value):
        ScanFeedback.good();
        await widget.onStudent(context, value);
      case Err(:final failure):
        ScanFeedback.bad();
        _message = failure is NotFoundFailure
            ? l10n.cardUnknown
            : failureMessage(l10n, failure);
    }
    if (!mounted) return;
    // The same card is still there after closing his page.
    _repeats.accept(code);
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final message = _message;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.scanCard)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(child: ref.watch(scannerViewProvider)(_read)),
            if (_loading) const LinearProgressIndicator(),
            Semantics(
              liveRegion: true,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                color: message == null ? null : colors.errorContainer,
                child: Text(
                  message ?? l10n.scanHint,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Camera extends StatefulWidget {
  const new({required this.onCode});

  final ValueChanged<String> onCode;

  @override
  State<_Camera> createState() => _CameraState();
}

class _CameraState extends State<_Camera> {
  // More pixels and automatic zoom: the card is read from further away.
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    cameraResolution: const Size(1920, 1080),
    autoZoom: true,
  );

  @override
  void dispose() {
    _controller.dispose().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(
          controller: _controller,
          onDetect: (capture) {
            final code = capture.barcodes.firstOrNull?.rawValue;
            if (code != null) widget.onCode(code);
          },
          errorBuilder: (context, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                error.errorCode == MobileScannerErrorCode.permissionDenied
                    ? l10n.cameraDenied
                    : l10n.cameraFailed,
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
        PositionedDirectional(
          bottom: 16,
          end: 16,
          child: IconButton.filledTonal(
            tooltip: l10n.torch,
            icon: const Icon(Icons.flashlight_on),
            onPressed: _controller.toggleTorch,
          ),
        ),
      ],
    );
  }
}

/// What a teacher sees after a scan: name, number and grade.
Future<void> showStudent(BuildContext context, StudentRow s) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.check_circle, size: 48),
        title: Text(s.name),
        content: Text(
          ['${s.number}', ?s.grade].join(' · '),
          textAlign: TextAlign.center,
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(AppLocalizations.of(context).done),
          ),
        ],
      ),
    );
