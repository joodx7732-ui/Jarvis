import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/skill.dart';
import '../models/task_step.dart';
import 'app_localization.dart';
import 'hermes_evolution_service.dart';
import 'skill_memory_service.dart';
import 'task_executor.dart';

/// Autonomous "Macro Recorder" (Self-Creating Hermes Skills)
///
/// Live recording is intentionally disabled in this root-only build. A
/// `getevent`-based recorder would need real device verification, so this
/// build reports the limitation honestly instead of faking success. Replaying
/// already-saved skills still works through [replaySkill]. [stopRecording]
/// keeps accepting [mockEvents] for tests/imports.
class MacroRecorderService extends ChangeNotifier {
  MacroRecorderService._();
  static final MacroRecorderService instance = MacroRecorderService._();

  /// Bangla reason shown when recording is requested.
  static const String recordingUnavailableMessage =
      'এই root-only বিল্ডে লাইভ ম্যাক্রো রেকর্ডিং নিষ্ক্রিয়। getevent-ভিত্তিক '
      'রেকর্ডিং ডিভাইসে যাচাই না করা পর্যন্ত চালু করা হয়নি—ভুয়া সাফল্য দেখানো হয় না। '
      'আগে সেভ করা ম্যাক্রো রিপ্লে করা যাবে।';

  static String get localizedRecordingUnavailableMessage => AppText.t(
        recordingUnavailableMessage,
        'Live macro recording is disabled in this root-only build. A getevent-based '
        'recorder is not enabled until it is verified on a device; no fake success is reported. '
        'Previously saved macros can still be replayed.',
      );

  bool _isRecording = false;
  bool get isRecording => _isRecording;

  String? _lastError;
  String? get lastError => _lastError;

  String? _activeMacroGoal;
  String? get activeMacroGoal => _activeMacroGoal;

  DateTime? _recordingStartedAt;
  DateTime? get recordingStartedAt => _recordingStartedAt;

  final List<Skill> _recordedMacros = [];
  List<Skill> get recordedMacros => List.unmodifiable(_recordedMacros);

  Future<void> init() async {
    await refreshMacros();
  }

  Future<void> refreshMacros() async {
    final all = await SkillMemoryService.instance.all();
    _recordedMacros.clear();
    _recordedMacros.addAll(all);
    notifyListeners();
  }

  /// Recording requires AccessibilityEvent capture and is disabled.
  /// Always returns false; see [recordingUnavailableMessage].
  Future<bool> startRecording(String macroGoal) async {
    debugPrint('[MacroRecorderService] $recordingUnavailableMessage');
    _isRecording = false;
    _activeMacroGoal = null;
    _recordingStartedAt = null;
    _lastError = recordingUnavailableMessage;
    notifyListeners();
    return false;
  }

  /// Cancels any stale in-memory recording state.
  Future<void> cancelRecording() async {
    _isRecording = false;
    _activeMacroGoal = null;
    _recordingStartedAt = null;
    _lastError = null;
    notifyListeners();
  }

  /// Stops recording, synthesizes a [Skill], updates `AGENT.md`, and persists.
  /// Synthetic [mockEvents] may supply [goal] when no live recording exists.
  Future<Skill?> stopRecording({
    List<Map<String, dynamic>>? mockEvents,
    String? goal,
  }) async {
    if (!_isRecording && mockEvents == null) {
      _lastError = recordingUnavailableMessage;
      notifyListeners();
      return null;
    }

    final macroGoal = goal ?? _activeMacroGoal ?? 'Custom Macro';
    _isRecording = false;
    _activeMacroGoal = null;
    _recordingStartedAt = null;
    _lastError = null;
    notifyListeners();

    // Live capture is unavailable without AccessibilityEvent; only synthetic
    // events (tests/imports) can be distilled into a skill.
    final List<Map<dynamic, dynamic>> rawEvents =
        mockEvents ?? const <Map<dynamic, dynamic>>[];

    final steps = distillEventsIntoSteps(rawEvents);
    if (steps.isEmpty) {
      // Provide at least a placeholder click step if user stopped immediately
      steps.add(const TaskStep(
        action: TaskStep.actionWait,
        params: {'ms': 500},
        reasoning: 'Autonomous macro initial wait',
      ));
    }

    // 1. Save into SkillMemoryService
    final skill = await SkillMemoryService.instance.saveOrUpdate(macroGoal, steps);

    // 2. Self-Evolve: Codify into Hermes AGENT.md
    await _codifyIntoAgentMd(skill);

    await refreshMacros();
    return skill;
  }

  /// Converts recorded event maps into high-level [TaskStep]s.
  List<TaskStep> distillEventsIntoSteps(List<Map<dynamic, dynamic>> events) {
    final steps = <TaskStep>[];

    for (final e in events) {
      final type = e['type']?.toString();
      final pkg = e['package']?.toString();

      if (steps.isEmpty && pkg != null && pkg.isNotEmpty) {
        steps.add(TaskStep(
          action: TaskStep.actionOpenApp,
          params: {'app': pkg},
          reasoning: 'Macro launch target application "$pkg"',
        ));
      }

      if (type == 'click') {
        final label = e['label']?.toString().trim() ?? '';
        final x = (e['x'] as num?)?.toInt() ?? 0;
        final y = (e['y'] as num?)?.toInt() ?? 0;

        if (label.isNotEmpty) {
          steps.add(TaskStep(
            action: TaskStep.actionClickText,
            params: {'text': label},
            reasoning: 'Macro click on "$label"',
          ));
        } else if (x > 0 && y > 0) {
          steps.add(TaskStep(
            action: TaskStep.actionClickAt,
            params: {'x': x, 'y': y},
            reasoning: 'Macro click at coordinates ($x, $y)',
          ));
        }
      } else if (type == 'type') {
        final text = e['text']?.toString() ?? '';
        if (text.isNotEmpty) {
          steps.add(TaskStep(
            action: TaskStep.actionTypeText,
            params: {'text': text},
            reasoning: 'Macro enter text "$text"',
          ));
          steps.add(const TaskStep(
            action: TaskStep.actionPressEnter,
            params: {},
            reasoning: 'Macro submit input',
          ));
        }
      } else if (type == 'scroll') {
        final dir = e['direction']?.toString() ?? 'down';
        steps.add(TaskStep(
          action: TaskStep.actionScroll,
          params: {'direction': dir},
          reasoning: 'Macro scroll $dir',
        ));
      }
    }

    return steps;
  }

  /// Codifies the newly created macro skill into Hermes `AGENT.md`.
  Future<void> _codifyIntoAgentMd(Skill skill) async {
    try {
      final hermes = HermesEvolutionService.instance;
      final currentAgentMd = hermes.agentMd;

      final skillEntry = '''

### Macro: ${skill.goal}
- Created: ${DateTime.now().toIso8601String().split('T').first}
- Step Count: ${skill.steps.length}
- Replayable Actions:
${skill.steps.asMap().entries.map((entry) => '  ${entry.key + 1}. ${entry.value.action} ${entry.value.params}').join('\n')}
''';

      String updated;
      if (currentAgentMd.contains('## Learned Skills & Autonomous Macros')) {
        updated = currentAgentMd.replaceFirst(
          '## Learned Skills & Autonomous Macros',
          '## Learned Skills & Autonomous Macros$skillEntry',
        );
      } else {
        updated = '$currentAgentMd\n\n## Learned Skills & Autonomous Macros$skillEntry';
      }

      await hermes.updateAgent(updated);
    } catch (e) {
      debugPrint('[MacroRecorderService] Error updating AGENT.md: $e');
    }
  }

  /// Replays a recorded macro skill through [TaskExecutor].
  Future<void> replaySkill(Skill skill) async {
    final executor = TaskExecutor.instance;
    await executor.executeTask(skill.goal);
  }

  /// Deletes a recorded macro skill.
  Future<void> deleteSkill(String skillId) async {
    await SkillMemoryService.instance.delete(skillId);
    await refreshMacros();
  }
}
