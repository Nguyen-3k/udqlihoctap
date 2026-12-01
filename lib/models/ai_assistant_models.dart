import 'personal_time_block.dart';
import 'smart_timetable_proposal.dart';
import 'study_task.dart';
import 'subject.dart';

enum AiChatRole { user, assistant, system }

enum AiAssistantIntent {
  studyQa,
  createBusyBlock,
  createStudyPlan,
  adjustStudyPlan,
  clarify,
  outOfScope,
}

class AiBusyBlockDraft {
  final PersonalTimeBlock block;
  final bool hasConfirmedScheduleConflict;
  final String? conflictWarning;
  final List<String> suggestedAlternatives;

  const AiBusyBlockDraft({
    required this.block,
    this.hasConfirmedScheduleConflict = false,
    this.conflictWarning,
    this.suggestedAlternatives = const [],
  });
}

class AiChatMessage {
  final String id;
  final AiChatRole role;
  final String content;
  final DateTime createdAt;
  final AiAssistantIntent intent;
  final SmartTimetableProposal? proposal;
  final AiBusyBlockDraft? busyBlockDraft;
  final bool isOutOfScope;
  final bool isError;
  final bool isConfirmed;
  final bool isCancelled;
  final List<String> suggestedReplies;
  final String? pendingClarificationDate;
  final String? pendingClarificationTitle;
  final Subject? pendingSubjectDraft;
  final StudyTask? pendingTaskDraft;

  const AiChatMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.createdAt,
    this.intent = AiAssistantIntent.studyQa,
    this.proposal,
    this.busyBlockDraft,
    this.isOutOfScope = false,
    this.isError = false,
    this.isConfirmed = false,
    this.isCancelled = false,
    this.suggestedReplies = const [],
    this.pendingClarificationDate,
    this.pendingClarificationTitle,
    this.pendingSubjectDraft,
    this.pendingTaskDraft,
  });

  AiChatMessage copyWith({
    String? content,
    SmartTimetableProposal? proposal,
    AiBusyBlockDraft? busyBlockDraft,
    bool? isConfirmed,
    bool? isCancelled,
    List<String>? suggestedReplies,
  }) {
    return AiChatMessage(
      id: id,
      role: role,
      content: content ?? this.content,
      createdAt: createdAt,
      intent: intent,
      proposal: proposal ?? this.proposal,
      busyBlockDraft: busyBlockDraft ?? this.busyBlockDraft,
      isOutOfScope: isOutOfScope,
      isError: isError,
      isConfirmed: isConfirmed ?? this.isConfirmed,
      isCancelled: isCancelled ?? this.isCancelled,
      suggestedReplies: suggestedReplies ?? this.suggestedReplies,
      pendingClarificationDate: pendingClarificationDate,
      pendingClarificationTitle: pendingClarificationTitle,
      pendingSubjectDraft: pendingSubjectDraft,
      pendingTaskDraft: pendingTaskDraft,
    );
  }
}
