// The viewer of a learner's picture and its crop screen (R32.3, UX §7.12), on
// plain bytes.
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/layout.dart';
import 'package:learning_studio/material/crop_screen.dart';
import 'package:learning_studio/material/picture_geometry.dart';
import 'package:learning_studio/material/picture_viewer.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// A PNG of [width] by [height], half dark.
Future<Uint8List> pngBytes(WidgetTester tester, int width, int height) async =>
    (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..color = const Color(0xFFEEEEEE),
      );
      canvas.drawRect(
        Rect.fromLTWH(0, 0, width / 2, height / 2),
        Paint()..color = const Color(0xFF333333),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      return data!.buffer.asUint8List();
    }))!;

/// Lets the picture be decoded.
Future<void> decode(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

Future<void> show(
  WidgetTester tester,
  Widget child, {
  Size size = laptop,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      builder: (context, app) => LayoutScope(
        info: LayoutInfo(
          size: size,
          pointer: size == laptop,
          keys: size == laptop,
          textScale: 1,
          reduceMotion: false,
          readingStep: 2,
        ),
        child: app!,
      ),
      home: Scaffold(body: child),
    ),
  );
  await decode(tester);
}

class _Host extends StatefulWidget {
  const _Host(this.bytes, {this.turns = 0, this.marks = const []});
  final Uint8List bytes;
  final int turns;
  final List<PictureMark> marks;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late final marks = [...widget.marks];
  final log = <String>[];
  String? selected;
  final viewer = GlobalKey<PictureViewerState>();

  @override
  Widget build(BuildContext context) => PictureViewer(
    key: viewer,
    bytes: widget.bytes,
    description: 'Photo, added 3 January',
    turns: widget.turns,
    marks: marks,
    selected: selected,
    onSelect: (id) => setState(() => selected = id),
    onNewMark: (rect) => setState(() {
      marks.add(PictureMark(id: 'm${marks.length + 1}', rect: rect));
    }),
    actions: (mark) => [
      ('Add a note', () => log.add('note ${mark.id}')),
      ('Remove', () => setState(() => marks.remove(mark))),
    ],
    onNoteTap: (mark) => log.add('open ${mark.id}'),
  );
}

// ignore: library_private_types_in_public_api
_HostState host(WidgetTester tester) => tester.state(find.byType(_Host));

Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
}

const _stage = ValueKey('picture stage');

void near(PageRect a, PageRect b) {
  expect(a.left, closeTo(b.left, .01));
  expect(a.top, closeTo(b.top, .01));
  expect(a.width, closeTo(b.width, .01));
  expect(a.height, closeTo(b.height, .01));
}

void main() {
  test('turning there and back, and the order marks are numbered in', () {
    const r = PageRect(left: .1, top: .2, width: .3, height: .1);
    near(
      turned(r, 1),
      const PageRect(left: .7, top: .1, width: .1, height: .3),
    );
    for (var turns = 0; turns < 4; turns++) {
      near(unturned(turned(r, turns), turns), r);
    }
    expect(
      readingOrder(const [
        PageRect(left: .1, top: .6, width: .2, height: .2),
        PageRect(left: .6, top: .12, width: .2, height: .2),
        PageRect(left: .1, top: .1, width: .2, height: .2),
      ]),
      [2, 1, 0],
    );
    expect(
      placeWords(const PageRect(left: .7, top: .1, width: .1, height: .1)),
      'upper right',
    );
    expect(
      placeWords(const PageRect(left: .4, top: .4, width: .2, height: .2)),
      'middle',
    );
  });

  testWidgets('the picture fits its room, turned or not, and zooms', (
    tester,
  ) async {
    final bytes = await pngBytes(tester, 400, 200);
    for (final turns in [0, 1]) {
      await show(tester, _Host(bytes, turns: turns), size: phone);
      final size = tester.getSize(find.byKey(_stage));
      expect(size.width / size.height, closeTo(turns == 0 ? 2 : .5, .01));
      expect(size.width, lessThanOrEqualTo(phone.width));
      expect(size.height, lessThanOrEqualTo(phone.height));
      await tester.pumpWidget(const SizedBox());
    }
    await show(tester, _Host(bytes));
    final state = host(tester).viewer.currentState!;
    await tester.tap(find.byKey(_stage));
    await key(tester, LogicalKeyboardKey.equal);
    expect(state.zoom, closeTo(1.25, .01));
    await key(tester, LogicalKeyboardKey.digit0);
    expect(state.zoom, 1);
  });

  testWidgets('a mouse drag draws a region with handles, kept in the stored '
      "picture's fractions", (tester) async {
    await show(tester, _Host(await pngBytes(tester, 400, 200), turns: 1));
    host(tester).viewer.currentState!.toggleMarking();
    await tester.pump();
    final stage = tester.getRect(find.byKey(_stage));
    Offset at(double x, double y) =>
        stage.topLeft + Offset(x * stage.width, y * stage.height);
    final gesture = await tester.startGesture(
      at(.1, .2),
      kind: ui.PointerDeviceKind.mouse,
    );
    await gesture.moveTo(at(.5, .4));
    await gesture.moveTo(at(.6, .5));
    await gesture.up();
    await tester.pump();
    expect(host(tester).marks, isEmpty);
    // A corner handle sizes it before it is kept.
    await tester.drag(
      find.byKey(const ValueKey('handle bottom right')),
      Offset(.1 * stage.width, .1 * stage.height),
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.tap(find.text('Keep mark'));
    await tester.pump();
    final seen = turned(host(tester).marks.single.rect, 1);
    expect(seen.left, closeTo(.1, .01));
    expect(seen.top, closeTo(.2, .01));
    expect(seen.width, closeTo(.6, .06));
    expect(seen.height, closeTo(.4, .05));
  });

  testWidgets('a finger holds, then drags; a plain drag draws nothing', (
    tester,
  ) async {
    await show(tester, _Host(await pngBytes(tester, 400, 400)), size: phone);
    host(tester).viewer.currentState!.toggleMarking();
    await tester.pump();
    final stage = tester.getRect(find.byKey(_stage));
    await tester.drag(find.byKey(_stage), const Offset(60, 60));
    await tester.pump();
    expect(find.text('Keep mark'), findsNothing);
    final gesture = await tester.startGesture(stage.center);
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(4, 4));
    await gesture.up();
    await tester.pump();
    // Never smaller than a finger can take hold of.
    await tester.tap(find.text('Keep mark'));
    await tester.pump();
    final rect = host(tester).marks.single.rect;
    expect(rect.width * stage.width, closeTo(24, 1));
    expect(rect.height * stage.height, closeTo(24, 1));
  });

  testWidgets('by keyboard: M, arrows, Shift and arrows, Enter; Esc cancels', (
    tester,
  ) async {
    await show(tester, _Host(await pngBytes(tester, 400, 400)));
    await tester.tap(find.byKey(_stage));
    await key(tester, LogicalKeyboardKey.keyM);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.text('Keep mark'), findsNothing);
    await key(tester, LogicalKeyboardKey.keyM);
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.arrowUp);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await key(tester, LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await key(tester, LogicalKeyboardKey.enter);
    near(
      host(tester).marks.single.rect,
      const PageRect(left: .37, top: .38, width: .3, height: .22),
    );
  });

  testWidgets('marks are numbered in reading order, named for a screen reader, '
      'with their note sign and actions', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(
      tester,
      _Host(
        await pngBytes(tester, 400, 400),
        marks: const [
          PictureMark(
            id: 'low',
            rect: PageRect(left: .1, top: .7, width: .2, height: .2),
          ),
          PictureMark(
            id: 'high',
            rect: PageRect(left: .7, top: .1, width: .2, height: .2),
            note: 'the chain rule step',
            pinned: true,
          ),
        ],
      ),
    );
    expect(
      find.bySemanticsLabel(
        'Mark 1, upper right, pinned, note: the chain rule step',
      ),
      findsOneWidget,
    );
    final second = find.bySemanticsLabel('Mark 2, lower left');
    expect(second, findsOneWidget);
    expect(find.bySemanticsLabel('Photo, added 3 January'), findsOneWidget);
    final actions = tester
        .getSemantics(second)
        .getSemanticsData()
        .customSemanticsActionIds;
    expect(actions, hasLength(2));
    expect(find.bySemanticsLabel('Note on mark 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mark note high')));
    expect(host(tester).log, ['open high']);
    await tester.tap(find.byKey(const ValueKey('mark low')));
    await tester.pump();
    expect(find.text('Mark 2'), findsOneWidget);
    await tester.tap(find.text('Add a note'));
    expect(host(tester).log.last, 'note low');
    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(host(tester).marks.single.id, 'high');
    semantics.dispose();
  });

  testWidgets('bytes that are no picture say so', (tester) async {
    await show(tester, _Host(Uint8List.fromList([1, 2, 3])));
    expect(find.text(unreadablePicture), findsOneWidget);
  });

  testWidgets('crop and turn once: handles, arrows, and another picture', (
    tester,
  ) async {
    final bytes = await pngBytes(tester, 400, 200);
    Crop? chosen;
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => chosen = await cropPicture(context, bytes),
          child: const Text('open'),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await decode(tester);
    }

    await open();
    final stage = tester.getRect(find.byKey(const ValueKey('crop stage')));
    await tester.drag(
      find.byKey(const ValueKey('handle top left')),
      Offset(stage.width / 2, 0),
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Turn'));
    await tester.pump();
    await tester.tap(find.text('Use this'));
    await tester.pumpAndSettle();
    expect(chosen!.another, isFalse);
    expect(chosen!.turns, 1);
    // The right half, now the lower half.
    expect(chosen!.crop.top, closeTo(.5, .03));
    expect(chosen!.crop.height, closeTo(.5, .03));
    expect(chosen!.crop.width, closeTo(1, .001));

    await open();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await key(tester, LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.text('Choose another'));
    await tester.pumpAndSettle();
    expect(chosen!.another, isTrue);
    expect(chosen!.crop.width, closeTo(.98, .001));
  });
}
