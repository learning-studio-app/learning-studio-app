import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import 'ask_panel.dart';

enum AskMode { bottom, side, docked }

enum _Detent { peek, half, full }

/// Where Ask sits (UX §6.1). The panel itself is the same in all three.
class AskContainer extends StatefulWidget {
  const AskContainer({super.key, required this.study, required this.mode});
  final StudyController study;
  final AskMode mode;

  @override
  State<AskContainer> createState() => _AskContainerState();
}

class _AskContainerState extends State<AskContainer> {
  _Detent _detent = _Detent.half;
  double _drag = 0;

  StudyController get study => widget.study;

  void _endDrag() {
    final down = _drag > 40;
    final up = _drag < -40;
    _drag = 0;
    if (down && _detent == _Detent.peek) return study.closeAsk();
    if (!down && !up) return;
    setState(() {
      final next = (_detent.index + (up ? 1 : -1)).clamp(0, 2);
      _detent = _Detent.values[next];
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final semantics = Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Ask about this',
    );
    if (widget.mode != AskMode.bottom) {
      return Semantics(
        container: semantics.container,
        explicitChildNodes: true,
        child: Material(
          color: c.surface,
          shape: Border(left: BorderSide(color: c.rule)),
          child: AskPanel(study: study),
        ),
      );
    }
    final window = MediaQueryData.fromView(View.of(context));
    final keyboard = window.viewInsets.bottom > 0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final most = constraints.maxHeight;
        final height = keyboard
            ? math.min(most, math.max(232.0, most * .65))
            : switch (_detent) {
                _Detent.peek => 88.0,
                _Detent.half => math.max(most * .46, math.min(320.0, most)),
                _Detent.full => most,
              };
        return Align(
          alignment: Alignment.bottomCenter,
          child: AnimatedContainer(
            duration: context.layout.motion(200),
            curve: Curves.easeOut,
            height: math.min(height, most),
            width: double.infinity,
            decoration: BoxDecoration(
              boxShadow: const [
                BoxShadow(
                  color: Color(0x1F000000),
                  blurRadius: 24,
                  offset: Offset(0, 4),
                ),
              ],
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(12),
              ),
              border: Border.all(color: c.rule),
              color: c.surface,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: (d) => _drag += d.delta.dy,
                    onVerticalDragEnd: (_) => _endDrag(),
                    excludeFromSemantics: true,
                    child: Tappable(
                      onTap: () => setState(
                        () => _detent = _detent == _Detent.full
                            ? _Detent.half
                            : _Detent.full,
                      ),
                      label: _detent == _Detent.full
                          ? 'Shrink panel'
                          : 'Expand panel',
                      minHeight: 48,
                      minWidth: 96,
                      alignment: Alignment.center,
                      child: Container(
                        width: 32,
                        height: 4,
                        color: c.ruleStrong,
                      ),
                    ),
                  ),
                  Expanded(
                    child: _detent == _Detent.peek && !keyboard
                        ? _Peek(
                            study: study,
                            onOpen: () =>
                                setState(() => _detent = _Detent.half),
                          )
                        : AskPanel(study: study, tight: keyboard),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Peek extends StatelessWidget {
  const _Peek({required this.study, required this.onOpen});
  final StudyController study;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final state = study.askState;
    return Row(
      children: [
        Expanded(
          child: Tappable(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '◈ ${state.pinLabel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.small.copyWith(
                      color: context.colors.mark,
                    ),
                  ),
                  Text(
                    state.draft.isEmpty ? 'What is unclear?' : state.draft,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.label,
                  ),
                ],
              ),
            ),
          ),
        ),
        AppIconButton(
          Icons.close,
          label: 'Close Ask',
          onPressed: study.closeAsk,
        ),
      ],
    );
  }
}
