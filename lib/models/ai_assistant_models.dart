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

  Map<String, dynamic> toJson() => {
        'block': block.toMap(),
        'hasConfirmedScheduleConflict': hasConfirmedScheduleConflict,
        'conflictWarning': conflictWarning,
        'suggestedAlternatives': suggestedAlternatives,
      };

  factory AiBusyBlockDraft.fromJson(Map<String, dynamic> json) {
    final altsRaw = json['suggestedAlternatives'] as List? ?? const [];
    return AiBusyBlockDraft(
      block: PersonalTimeBlock.fromMap(
        Map<String, dynamic>.from(json['block'] as Map),
      ),
      hasConfirmedScheduleConflict:
          json['hasConfirmedScheduleConflict'] == true,
      conflictWarning: json['conflictWarning']?.toString(),
      suggestedAlternatives: altsRaw.map((e) => e.toString()).toList(),
    );
  }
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

  Map<String, dynamic> toPayloadJson() => {
        'intent': intent.name,
        if (proposal != null) 'proposal': proposal!.toJson(),
        if (busyBlockDraft != null)
          'busyBlockDraft': busyBlockDraft!.toJson(),
        'isOutOfScope': isOutOfScope,
        'isError': isError,
        'isConfirmed': isConfirmed,
        'isCancelled': isCancelled,
        if (suggestedReplies.isNotEmpty) 'suggestedReplies': suggestedReplies,
        if (pendingClarificationDate != null)
          'pendingClarificationDate': pendingClarificationDate,
        if (pendingClarificationTitle != null)
          'pendingClarificationTitle': pendingClarificationTitle,
        if (pendingSubjectDraft != null)
          'pendingSubjectDraft': pendingSubjectDraft!.toMap(),
        if (pendingTaskDraft != null)
          'pendingTaskDraft': pendingTaskDraft!.toMap(),
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role.name,
        'content': content,
        'createdAt': createdAt.toUtc().toIso8601String(),
        ...toPayloadJson(),
      };

  factory AiChatMessage.fromJson(Map<String, dynamic> json) {
    final roleName = json['role']?.toString() ?? 'assistant';
    final role = AiChatRole.values.firstWhere(
      (r) => r.name == roleName,
      orElse: () => AiChatRole.assistant,
    );
    final intentName = json['intent']?.toString() ?? 'studyQa';
    final intent = AiAssistantIntent.values.firstWhere(
      (i) => i.name == intentName,
      orElse: () => AiAssistantIntent.studyQa,
    );
    final repliesRaw = json['suggestedReplies'] as List? ?? const [];

    return AiChatMessage(
      id: json['id']?.toString() ?? '',
      role: role,
      content: json['content']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
      intent: intent,
      proposal: json['proposal'] is Map
          ? SmartTimetableProposal.fromJson(
              Map<String, dynamic>.from(json['proposal'] as Map),
            )
          : null,
      busyBlockDraft: json['busyBlockDraft'] is Map
          ? AiBusyBlockDraft.fromJson(
              Map<String, dynamic>.from(json['busyBlockDraft'] as Map),
            )
          : null,
      isOutOfScope: json['isOutOfScope'] == true,
      isError: json['isError'] == true,
      isConfirmed: json['isConfirmed'] == true,
      isCancelled: json['isCancelled'] == true,
      suggestedReplies: repliesRaw.map((e) => e.toString()).toList(),
      pendingClarificationDate: json['pendingClarificationDate']?.toString(),
      pendingClarificationTitle: json['pendingClarificationTitle']?.toString(),
      pendingSubjectDraft: json['pendingSubjectDraft'] is Map
          ? Subject.fromMap(
              Map<String, dynamic>.from(json['pendingSubjectDraft'] as Map),
            )
          : null,
      pendingTaskDraft: json['pendingTaskDraft'] is Map
          ? StudyTask.fromMap(
              Map<String, dynamic>.from(json['pendingTaskDraft'] as Map),
            )
          : null,
    );
  }
}

/// Bộ nhớ ngữ cảnh có cấu trúc của một cuộc hội thoại AI Assistant.
class AiConversationMemory {
  final String? activeSubjectId;
  final String? activeSubjectName;
  final List<String> activeTaskIds;
  final String? goal;
  final String? preferredPeriod; // 'morning' | 'afternoon' | 'evening'
  final List<String> avoidedPeriods;
  final int? horizonDays;
  final int? startOffsetDays;
  final bool hasPendingProposal;
  final DateTime? updatedAt;

  const AiConversationMemory({
    this.activeSubjectId,
    this.activeSubjectName,
    this.activeTaskIds = const [],
    this.goal,
    this.preferredPeriod,
    this.avoidedPeriods = const [],
    this.horizonDays,
    this.startOffsetDays,
    this.hasPendingProposal = false,
    this.updatedAt,
  });

  AiConversationMemory copyWith({
    String? activeSubjectId,
    String? activeSubjectName,
    List<String>? activeTaskIds,
    String? goal,
    String? preferredPeriod,
    bool clearPreferredPeriod = false,
    List<String>? avoidedPeriods,
    int? horizonDays,
    int? startOffsetDays,
    bool? hasPendingProposal,
    DateTime? updatedAt,
  }) {
    return AiConversationMemory(
      activeSubjectId: activeSubjectId ?? this.activeSubjectId,
      activeSubjectName: activeSubjectName ?? this.activeSubjectName,
      activeTaskIds: activeTaskIds ?? this.activeTaskIds,
      goal: goal ?? this.goal,
      preferredPeriod: clearPreferredPeriod
          ? null
          : (preferredPeriod ?? this.preferredPeriod),
      avoidedPeriods: avoidedPeriods ?? this.avoidedPeriods,
      horizonDays: horizonDays ?? this.horizonDays,
      startOffsetDays: startOffsetDays ?? this.startOffsetDays,
      hasPendingProposal: hasPendingProposal ?? this.hasPendingProposal,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        if (activeSubjectId != null) 'activeSubjectId': activeSubjectId,
        if (activeSubjectName != null) 'activeSubjectName': activeSubjectName,
        if (activeTaskIds.isNotEmpty) 'activeTaskIds': activeTaskIds,
        if (goal != null) 'goal': goal,
        if (preferredPeriod != null) 'preferredPeriod': preferredPeriod,
        if (avoidedPeriods.isNotEmpty) 'avoidedPeriods': avoidedPeriods,
        if (horizonDays != null) 'horizonDays': horizonDays,
        if (startOffsetDays != null) 'startOffsetDays': startOffsetDays,
        'hasPendingProposal': hasPendingProposal,
        if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
      };

  factory AiConversationMemory.fromJson(Map<String, dynamic> json) {
    final taskIdsRaw = json['activeTaskIds'] as List? ?? const [];
    final avoidedRaw = json['avoidedPeriods'] as List? ?? const [];
    return AiConversationMemory(
      activeSubjectId: json['activeSubjectId']?.toString(),
      activeSubjectName: json['activeSubjectName']?.toString(),
      activeTaskIds: taskIdsRaw.map((e) => e.toString()).toList(),
      goal: json['goal']?.toString(),
      preferredPeriod: json['preferredPeriod']?.toString(),
      avoidedPeriods: avoidedRaw.map((e) => e.toString()).toList(),
      horizonDays: (json['horizonDays'] as num?)?.toInt(),
      startOffsetDays: (json['startOffsetDays'] as num?)?.toInt(),
      hasPendingProposal: json['hasPendingProposal'] == true,
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? ''),
    );
  }

  String toPromptSummary() {
    final parts = <String>[];
    if (activeSubjectName != null && activeSubjectName!.isNotEmpty) {
      parts.add('Môn đang trao đổi: $activeSubjectName');
    }
    if (goal != null && goal!.isNotEmpty) {
      parts.add('Mục tiêu: $goal');
    }
    if (preferredPeriod != null && preferredPeriod!.isNotEmpty) {
      const labelMap = {
        'morning': 'Buổi sáng',
        'afternoon': 'Buổi chiều',
        'evening': 'Buổi tối',
      };
      parts.add('Khung giờ ưu tiên: ${labelMap[preferredPeriod] ?? preferredPeriod}');
    }
    if (avoidedPeriods.isNotEmpty) {
      parts.add('Tránh khung giờ: ${avoidedPeriods.join(", ")}');
    }
    if (hasPendingProposal) {
      parts.add('Đang có đề xuất lịch chưa xác nhận');
    }
    return parts.join('; ');
  }
}

/// Đại diện cho một cuộc hội thoại AI Assistant được lưu trữ bền vững.
class AiConversation {
  final String id;
  final String title;
  final String summary;
  final AiConversationMemory memory;
  final List<AiChatMessage> messages;
  final DateTime createdAt;
  final DateTime updatedAt;

  const AiConversation({
    required this.id,
    this.title = 'Trợ lý học tập',
    this.summary = '',
    this.memory = const AiConversationMemory(),
    this.messages = const [],
    required this.createdAt,
    required this.updatedAt,
  });

  AiConversation copyWith({
    String? title,
    String? summary,
    AiConversationMemory? memory,
    List<AiChatMessage>? messages,
    DateTime? updatedAt,
  }) {
    return AiConversation(
      id: id,
      title: title ?? this.title,
      summary: summary ?? this.summary,
      memory: memory ?? this.memory,
      messages: messages ?? this.messages,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'summary': summary,
        'memory': memory.toJson(),
        'messages': messages.map((m) => m.toJson()).toList(),
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  factory AiConversation.fromJson(Map<String, dynamic> json) {
    final msgsRaw = json['messages'] as List? ?? const [];
    return AiConversation(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Trợ lý học tập',
      summary: json['summary']?.toString() ?? '',
      memory: json['memory'] is Map
          ? AiConversationMemory.fromJson(
              Map<String, dynamic>.from(json['memory'] as Map),
            )
          : const AiConversationMemory(),
      messages: msgsRaw
          .whereType<Map>()
          .map((e) => AiChatMessage.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}
