import 'package:material_ui/material_ui.dart';

import '../src/rust/api/types.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import 'app.dart';
import 'app_controller.dart';
import 'context.dart';
import 'layout.dart';

const alreadyOpenLine = 'Learning Studio is already open in another window.';
const couldNotOpenLine = 'Learning Studio could not open.';

/// The one place that tells "already open" from any other failure to open. It
/// goes by the name so that it holds before the core has the kind; it can then
/// read `error.kind == ErrorKind.alreadyOpen`.
bool isAlreadyOpen(Object error) =>
    error is StudioError && error.kind.name == 'alreadyOpen';

/// Opens the studio and runs the app. A failure gets a page with Try again,
/// never the recovery page: nothing is known to be wrong with the data.
class StartGate extends StatefulWidget {
  const StartGate({
    super.key,
    required this.open,
    this.alreadyOpen = isAlreadyOpen,
  });

  final Future<AppController> Function() open;
  final bool Function(Object error) alreadyOpen;

  @override
  State<StartGate> createState() => _StartGateState();
}

class _StartGateState extends State<StartGate> {
  /// Kept once opened: opening a second time would find this run's own lock.
  AppController? _app;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final app = _app ?? await widget.open();
      if (!mounted) return;
      setState(() => _app = app);
      await app.start();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final app = _app;
    if (error == null && app != null) return LearningStudioApp(controller: app);
    return MaterialApp(
      title: 'Learning Studio',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return LayoutScope(
          info: LayoutInfo(
            size: media.size,
            pointer: false,
            keys: false,
            textScale: media.textScaler.scale(14) / 14,
            reduceMotion: media.disableAnimations,
            readingStep: 1,
          ),
          child: child!,
        );
      },
      home: error == null
          ? const Scaffold()
          : _Failure(
              error: error,
              alreadyOpen: widget.alreadyOpen(error),
              onRetry: _start,
            ),
    );
  }
}

class _Failure extends StatelessWidget {
  const _Failure({
    required this.error,
    required this.alreadyOpen,
    required this.onRetry,
  });

  final Object error;
  final bool alreadyOpen;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    alreadyOpen ? alreadyOpenLine : couldNotOpenLine,
                    textAlign: TextAlign.center,
                    style: context.text.body,
                  ),
                ),
                if (!alreadyOpen) ...[
                  const SizedBox(height: 12),
                  SelectableText(
                    switch (error) {
                      StudioError(:final message) => message,
                      _ => '$error',
                    },
                    textAlign: TextAlign.center,
                    style: context.text.label,
                  ),
                ],
                const SizedBox(height: 24),
                AppButton(
                  'Try again',
                  kind: ButtonKind.filled,
                  autofocus: true,
                  onPressed: onRetry,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
