import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../src/rust/api/types.dart';
import 'format.dart';

/// What the review added to a lesson: "+3 min warm-up" when all of it is a
/// planned warm-up, which stays after its gap is closed, else "review".
String? addedLabel(LectureRow row, Map<String, double> warmups) {
  if (row.addedMin <= 0) return null;
  final warm = (warmups[row.lectureId] ?? 0) >= row.addedMin - 0.01;
  return '+${mins(row.addedMin)} ${warm ? 'warm-up' : 'review'}';
}

/// Gives [builder] the warm-up minutes still to do in each lesson. It builds at
/// once, with none until they have been read.
class Warmups extends StatefulWidget {
  const Warmups({super.key, required this.builder});
  final Widget Function(BuildContext context, Map<String, double> warmups)
  builder;

  @override
  State<Warmups> createState() => _WarmupsState();
}

class _WarmupsState extends State<Warmups> {
  Map<String, double> _warmups = const {};
  (String?, int)? _read;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh();
  }

  Future<void> _refresh() async {
    final app = AppScope.of(context);
    final id = app.seriesId;
    final wanted = (id, app.version);
    if (id == null || wanted == _read) return;
    _read = wanted;
    try {
      final reviews = await app.studio.reviewOverview(seriesId: id);
      final found = <String, double>{};
      for (final gap in [...reviews.suggested, ...reviews.closed]) {
        for (final op in gap.ops) {
          if (op.kind == OpKind.warmup && op.status == OpStatus.active) {
            found[op.lectureId] = (found[op.lectureId] ?? 0) + op.estMin;
          }
        }
      }
      if (mounted && _read == wanted) setState(() => _warmups = found);
    } on StudioError catch (_) {
      // The minutes are then called review, as all added time was.
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _warmups);
}
