import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';

/// Re-reads a view whenever [version] or [id] changes, keeping the old one on
/// screen meanwhile. Skeleton rules appear only after 300 ms.
class Loader<T> extends StatefulWidget {
  const Loader({
    super.key,
    required this.id,
    required this.version,
    required this.load,
    required this.builder,
    this.errorBuilder,
    this.initial,
  });

  /// Shown from the first frame, until the first read is back.
  final T? initial;

  final Object id;
  final int version;
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data) builder;

  /// Shown instead of the default line when nothing could be read.
  final WidgetBuilder? errorBuilder;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  T? _data;
  bool _has = false;
  bool _slow = false;
  Object? _error;
  Timer? _timer;
  int _ticket = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initial case final data?) {
      _data = data;
      _has = true;
    }
    _run();
  }

  @override
  void didUpdateWidget(Loader<T> old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      _has = false;
      _data = null;
      _run();
    } else if (old.version != widget.version) {
      _run();
    }
  }

  Future<void> _run() async {
    final ticket = ++_ticket;
    _timer?.cancel();
    if (!_has) {
      _timer = Timer(const Duration(milliseconds: 300), () {
        if (mounted) setState(() => _slow = true);
      });
    }
    try {
      final data = await widget.load();
      if (!mounted || ticket != _ticket) return;
      setState(() {
        _data = data;
        _has = true;
        _error = null;
      });
    } catch (e) {
      if (!mounted || ticket != _ticket) return;
      if (e is StudioError && e.kind == ErrorKind.corruptState) {
        AppScope.of(context).handle(e);
      }
      setState(() => _error = e);
    }
    _timer?.cancel();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && !_has) {
      if (widget.errorBuilder case final build?) return build(context);
      return Padding(
        padding: const EdgeInsets.all(32),
        child: Text('This could not be loaded.', style: context.text.label),
      );
    }
    if (_has) return widget.builder(context, _data as T);
    if (!_slow) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final width in [240.0, 320.0, 280.0])
            Container(
              width: width,
              height: 2,
              margin: const EdgeInsets.only(bottom: 24),
              color: context.colors.rule,
            ),
        ],
      ),
    );
  }
}
