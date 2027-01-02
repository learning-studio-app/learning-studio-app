import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../figures/plot_view.dart';
import '../widgets/track_slider.dart';
import '../lesson/voice_widgets.dart';
import '../papers/contents_sheet.dart';
import '../papers/paper_controller.dart';
import '../papers/reader_page.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../study/study_page.dart';
import '../widgets/controls.dart';
import 'app_controller.dart';
import 'context.dart';

const _shortcuts = [
  ('→ or N, ← or P', 'Next and previous step'),
  ('O', 'Outline'),
  ('/ or R', 'Reply or ask'),
  ('.', 'Stop a reply'),
  ('Shift + Esc', 'Full-height conversation'),
  ('Ctrl/⌘ + Shift + ← →', 'Width of the teacher panel'),
  ('F', 'Focus'),
  ('Space or K', 'Play or pause an animation'),
  ('J, L', 'Back and forward 5 s'),
  ('1–4 or A–D', 'Select a choice'),
  ('Enter', 'Check'),
  ('T', 'Try again'),
  ('Ctrl/⌘ + Enter', 'Send, commit or save'),
  ('Esc', 'Close'),
  ('Ctrl/⌘ + 1, 2, 3, 4', 'Today, Course, Review, Concepts'),
  ('Ctrl/⌘ + F', 'Search concepts'),
  ('Ctrl/⌘ + ,', 'Settings'),
  ('Ctrl/⌘ + / − 0', 'Reading size'),
  ('M', 'Talk with the teacher'),
  ('?', 'This list'),
  ('In a paper: ↑ ↓ Space PgUp PgDn', 'Scroll'),
  ('In a paper: ← →', 'Previous and next page'),
  ('In a paper: G, O, T, P', 'Go to page, Contents, Text view, Pin'),
  ('In a paper: / or R, M, .', 'Ask, Talk, Stop'),
  ('In a paper: Ctrl/⌘ + F, + − 0', 'Find, zoom in, out, fit width'),
];

void showShortcuts(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(24),
        children: [
          Text('Keyboard shortcuts', style: context.text.heading),
          const SizedBox(height: 16),
          for (final (keys, action) in _shortcuts)
            // No talk key where there is nothing to talk with.
            if (keys != 'M' || AppScope.of(context).services.speech.canSpeak)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 140,
                      child: Text(keys, style: context.text.meta),
                    ),
                    Expanded(child: Text(action, style: context.text.label)),
                  ],
                ),
              ),
          AppButton(
            'Close',
            autofocus: true,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    ),
  ),
);

final _along = {
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.pageUp,
  LogicalKeyboardKey.pageDown,
  LogicalKeyboardKey.home,
  LogicalKeyboardKey.end,
};

/// The shortcuts of UX §11. Returns true when the key was used.
bool handleShortcut(BuildContext context, AppController app, KeyEvent event) {
  if (event is! KeyDownEvent || !app.ready) return false;
  final key = event.logicalKey;
  final keyboard = HardwareKeyboard.instance;
  final command = keyboard.isControlPressed || keyboard.isMetaPressed;
  final focused = FocusManager.instance.primaryFocus;
  final editing =
      focused?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
  final study = app.route.screen == Screen.study ? app.study : null;
  final paper = app.route.screen == Screen.paper ? app.paper : null;

  if (key == LogicalKeyboardKey.escape &&
      keyboard.isShiftPressed &&
      study != null) {
    study.panelFull = !(study.askOpen && study.panelFull);
    study.openPanel();
    return true;
  }

  // A focused slider or chart moves along itself, not the page (R33).
  if (_along.contains(key) &&
      (focused?.context?.findAncestorWidgetOfExactType<TrackSlider>() != null ||
          focused?.context?.findAncestorWidgetOfExactType<PlotView>() !=
              null)) {
    return false;
  }

  if (paper != null && _paperCommand(paper, key, command)) return true;

  if (key == LogicalKeyboardKey.escape) {
    // Whatever else it closes, it first quiets the teacher.
    if (study != null && app.services.speech.canSpeak && study.voice.speaking) {
      study.voice.interrupt();
      return true;
    }
    // In the message box, the first press only leaves it.
    final boxed = study != null && study.replyFocus.hasFocus;
    if (editing) focused!.unfocus();
    if (study != null) {
      if (boxed) return true;
      if (study.askOpen) {
        study.closeAsk();
      } else if (study.noteOpen) {
        study.closeNote();
      } else if (study.outlineSheet) {
        study
          ..outlineSheet = false
          ..notify();
      } else if (study.focus) {
        study
          ..focus = false
          ..notify();
      } else if (study.panelVisible && study.askState.draft.trim().isEmpty) {
        study.collapsePanel();
      } else {
        return false;
      }
      return true;
    }
    if (app.canBack) {
      app.back();
      return true;
    }
    return false;
  }

  if (command) {
    final widen = key == LogicalKeyboardKey.arrowLeft;
    if (keyboard.isShiftPressed &&
        (widen || key == LogicalKeyboardKey.arrowRight) &&
        study != null &&
        study.docked &&
        study.panelVisible) {
      final width = panelWidthFor(
        MediaQuery.sizeOf(context).width,
        app.settings.panelWidth,
      );
      app.saveSettings(
        panelWidth: (width + (widen ? 20 : -20)).clamp(
          minPanelWidth,
          maxPanelWidth,
        ),
      );
      return true;
    }
    final size = app.settings.readingSize;
    switch (key) {
      case LogicalKeyboardKey.digit1:
        app.go(Screen.today);
      case LogicalKeyboardKey.digit2:
        app.go(Screen.course);
      case LogicalKeyboardKey.digit3:
        app.go(Screen.review);
      case LogicalKeyboardKey.digit4:
        app.go(Screen.concepts);
      case LogicalKeyboardKey.keyF:
        if (app.destination != Screen.concepts) return false;
        app.conceptSearch?.requestFocus();
      case LogicalKeyboardKey.comma:
        app.push(Screen.settings);
      case LogicalKeyboardKey.equal || LogicalKeyboardKey.add:
        app.saveSettings(readingSize: (size + 1).clamp(0, 4));
      case LogicalKeyboardKey.minus:
        app.saveSettings(readingSize: (size - 1).clamp(0, 4));
      case LogicalKeyboardKey.digit0:
        app.saveSettings(readingSize: 2);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (study == null) return false;
        // The message box sends its own, once the last words are in.
        if (study.replyFocus.hasFocus) {
          return false;
        } else if (study.item case TimelineItem_Step(:final field0)
            when field0.prediction?.status == PredictionStatus.open) {
          study.resolveGate(field0, skip: false);
        } else if (study.panelVisible &&
            study.askState.draft.trim().isNotEmpty) {
          study.send();
        } else {
          return false;
        }
      default:
        return false;
    }
    return true;
  }

  if (editing) return false;
  if (event.character == '?') {
    showShortcuts(context);
    return true;
  }
  if (paper != null) {
    final onControl =
        focused?.context?.findAncestorWidgetOfExactType<Tappable>() != null;
    return _paperKey(context, paper, key, onControl);
  }
  if (study == null) return false;
  // Arrows move a focused slider.
  if (focused?.context?.findAncestorWidgetOfExactType<Slider>() != null &&
      (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight)) {
    return false;
  }
  // Space and Enter belong to a focused control.
  final onControl =
      focused?.context?.findAncestorWidgetOfExactType<Tappable>() != null;
  return _studyKey(context, study, key, onControl);
}

bool _studyKey(
  BuildContext context,
  StudyController study,
  LogicalKeyboardKey key,
  bool onControl,
) {
  switch (key) {
    case LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.keyN:
      study.next();
    case LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.keyP:
      study.previous();
    case LogicalKeyboardKey.keyO:
      if (study.outlineFits) {
        study.outlinePane = !study.outlinePane;
      } else {
        study.outlineSheet = !study.outlineSheet;
      }
      study.notify();
    case LogicalKeyboardKey.keyM:
      if (!study.app.services.speech.canSpeak || !study.voice.canTalk) {
        return false;
      }
      talk(context, study);
    case LogicalKeyboardKey.slash || LogicalKeyboardKey.keyR:
      study.openAsk();
    case LogicalKeyboardKey.period:
      if (!study.turns.speaking) return false;
      study.turns.stop();
    case LogicalKeyboardKey.keyF:
      if (!context.layout.expanded) return false;
      study
        ..focus = !study.focus
        ..notify();
    default:
      return _mediaKey(study, key, onControl) ||
          _quizKey(study, key, onControl);
  }
  return true;
}

/// Escape and the Ctrl/⌘ keys that mean something else in a paper.
bool _paperCommand(
  PaperController paper,
  LogicalKeyboardKey key,
  bool command,
) {
  if (key == LogicalKeyboardKey.escape) {
    final chat = paper.chat;
    // Whatever else it closes, it first quiets the teacher.
    if (chat.app.services.speech.canSpeak && chat.voice.speaking) {
      chat.voice.interrupt();
    } else if (chat.askOpen || chat.open && chat.replyFocus.hasFocus) {
      // Beside the paper the first press only leaves the box.
      chat.beside ? chat.replyFocus.unfocus() : chat.close();
    } else if (paper.findOpen) {
      paper.closeFind();
    } else if (paper.pdf.selection != null) {
      paper.pdf.clearSelection();
    } else if (paper.tappedPin != null) {
      paper.tapPin(null);
    } else {
      return false;
    }
    return true;
  }
  if (!command || !paper.readable) return false;
  switch (key) {
    case LogicalKeyboardKey.keyF:
      paper.openFind();
    case LogicalKeyboardKey.equal || LogicalKeyboardKey.add
        when !paper.textView:
      paper.pdf.zoomIn();
    case LogicalKeyboardKey.minus when !paper.textView:
      paper.pdf.zoomOut();
    case LogicalKeyboardKey.digit0 when !paper.textView:
      paper.pdf.fitWidth();
    // In Text view these change the reading size, as on any page.
    default:
      return false;
  }
  return true;
}

bool _paperKey(
  BuildContext context,
  PaperController paper,
  LogicalKeyboardKey key,
  bool onControl,
) {
  final shift = HardwareKeyboard.instance.isShiftPressed;
  switch (key) {
    case LogicalKeyboardKey.arrowDown:
      paper.scrollBy(.1);
    case LogicalKeyboardKey.arrowUp:
      paper.scrollBy(-.1);
    case LogicalKeyboardKey.pageDown:
      paper.scrollBy(.9);
    case LogicalKeyboardKey.pageUp:
      paper.scrollBy(-.9);
    case LogicalKeyboardKey.space when !onControl:
      paper.scrollBy(shift ? -.9 : .9);
    case LogicalKeyboardKey.arrowLeft when paper.readable:
      paper.goToPage(paper.page - 1);
    case LogicalKeyboardKey.arrowRight when paper.readable:
      paper.goToPage(paper.page + 1);
    case LogicalKeyboardKey.keyG:
      showGoToPage(context, paper);
    case LogicalKeyboardKey.keyO:
      showContents(context, paper);
    case LogicalKeyboardKey.keyT:
      paper.toggleText();
    case LogicalKeyboardKey.keyP:
      paper.pinHere();
    case LogicalKeyboardKey.slash || LogicalKeyboardKey.keyR:
      paper.chat.openAsk();
    case LogicalKeyboardKey.keyM:
      if (!paper.app.services.speech.canSpeak || !paper.chat.voice.canTalk) {
        return false;
      }
      talk(context, paper.chat);
    case LogicalKeyboardKey.period:
      if (!paper.chat.speaking) return false;
      paper.chat.stop();
    default:
      return false;
  }
  return true;
}

bool _mediaKey(StudyController study, LogicalKeyboardKey key, bool onControl) {
  if (study.item is! TimelineItem_Step) return false;
  final player = study.playerFor(study.anchorStep);
  if (player == null ||
      study.anchorStep.prediction?.status == PredictionStatus.open) {
    return false;
  }
  switch (key) {
    case LogicalKeyboardKey.space when !onControl:
    case LogicalKeyboardKey.keyK:
      player.playing ? player.pause() : player.play();
    case LogicalKeyboardKey.keyJ:
      player.seek(player.position - const Duration(seconds: 5));
    case LogicalKeyboardKey.keyL:
      player.seek(player.position + const Duration(seconds: 5));
    default:
      return false;
  }
  return true;
}

bool _quizKey(StudyController study, LogicalKeyboardKey key, bool onControl) {
  final quizzes = switch (study.item) {
    TimelineItem_Step(:final field0) => field0.quizzes,
    TimelineItem_Stop(:final field0) => [
      for (final op in field0.items) ...op.quizzes,
    ],
  };
  final open = [
    for (final q in quizzes)
      if (study.quizState(q).verdictFor(q) == null) q,
  ];
  if (key == LogicalKeyboardKey.keyT) {
    final wrong = [
      for (final q in quizzes)
        if (study.quizState(q).verdictFor(q)?.correct == false) q,
    ];
    if (wrong.isEmpty) return false;
    study.retry(wrong.first);
    return true;
  }
  if (open.isEmpty) return false;
  final quiz = open.first;
  final state = study.quizState(quiz);
  if (key == LogicalKeyboardKey.enter) {
    if (onControl || state.selected == null) return false;
    study.check(quiz);
    return true;
  }
  const digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
  ];
  const letters = [
    LogicalKeyboardKey.keyA,
    LogicalKeyboardKey.keyB,
    LogicalKeyboardKey.keyC,
    LogicalKeyboardKey.keyD,
  ];
  var choice = digits.indexOf(key);
  if (choice < 0) choice = letters.indexOf(key);
  if (choice < 0 || choice >= quiz.choices.length) return false;
  state.selected = choice;
  study.notify();
  return true;
}
