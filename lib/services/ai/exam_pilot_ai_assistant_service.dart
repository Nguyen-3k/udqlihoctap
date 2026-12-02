import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

import '../../models/ai_assistant_models.dart';
import '../../models/class_schedule.dart';
import '../../models/class_schedule_occurrence.dart';
import '../../models/personal_time_block.dart';
import '../../models/scheduled_study_session.dart';
import '../../models/smart_timetable_proposal.dart';
import '../../models/study_activity.dart';
import '../../models/study_availability_config.dart';
import '../../models/study_session.dart';
import '../../models/study_streak.dart';
import '../../models/study_task.dart';
import '../../models/subject.dart';
import '../../models/task_priority.dart';
import '../../models/task_status.dart';
import '../../models/user_profile.dart';
import '../class_schedule_resolver.dart';
import '../schedule_conflict_service.dart';
import '../smart_scheduling_engine.dart';
import 'ai_assistant_config.dart';
import 'ai_scope_and_token_guard.dart';
import 'ollama_chat_provider.dart';
import 'ollama_config.dart';

class AiAssistantDataSnapshot {
  final List<StudyTask> tasks;
  final List<Subject> subjects;
  final List<ClassSchedule> schedules;
  final List<ClassScheduleOccurrence> occurrences;
  final List<ScheduledStudySession> confirmedSessions;
  final List<StudySession> studySessions;
  final List<StudyActivity> activities;
  final UserProfile userProfile;
  final StudyStreak studyStreak;
  final StudyAvailabilityConfig studyAvailability;
  final List<PersonalTimeBlock> personalTimeBlocks;

  const AiAssistantDataSnapshot({
    required this.tasks,
    required this.subjects,
    required this.schedules,
    required this.occurrences,
    required this.confirmedSessions,
    required this.studySessions,
    required this.activities,
    required this.userProfile,
    required this.studyStreak,
    required this.studyAvailability,
    required this.personalTimeBlocks,
  });
}

class ExamPilotAiAssistantService {
  final OllamaChatProvider _ollamaProvider;
  final AiScopeAndTokenGuard _guard;
  final SmartSchedulingEngine _schedulingEngine;
  final ScheduleConflictService _conflictService;
  final ClassScheduleResolver _scheduleResolver;
  final bool allowRemoteAi;

  ExamPilotAiAssistantService({
    http.Client? httpClient,
    OllamaChatProvider? ollamaProvider,
    AiScopeAndTokenGuard? guard,
    SmartSchedulingEngine schedulingEngine = const SmartSchedulingEngine(),
    ScheduleConflictService conflictService = const ScheduleConflictService(),
    ClassScheduleResolver scheduleResolver = const ClassScheduleResolver(),
    this.allowRemoteAi = true,
  }) : _ollamaProvider =
           ollamaProvider ?? OllamaChatProvider(httpClient: httpClient),
       _guard = guard ?? AiScopeAndTokenGuard(),
       _schedulingEngine = schedulingEngine,
       _conflictService = conflictService,
       _scheduleResolver = scheduleResolver;

  bool get isInFlight => _guard.isInFlight;

  Future<OllamaConnectionCheckResult> checkOllamaConnection() {
    return _ollamaProvider.checkConnection();
  }

  /// Trích xuất và cập nhật bộ nhớ ngữ cảnh từ lịch sử hội thoại (tin mới ghi đè tin cũ).
  AiConversationMemory extractMemoryFromConversation({
    required List<AiChatMessage> messages,
    required List<Subject> subjects,
    AiConversationMemory existingMemory = const AiConversationMemory(),
    DateTime? now,
  }) {
    var activeSubjectId = existingMemory.activeSubjectId;
    var activeSubjectName = existingMemory.activeSubjectName;
    var activeTaskIds = List<String>.from(existingMemory.activeTaskIds);
    var goal = existingMemory.goal;
    var preferredPeriod = existingMemory.preferredPeriod;
    final avoidedPeriods = Set<String>.from(existingMemory.avoidedPeriods);

    final knownSubjects = <Subject>[...subjects];
    for (final m in messages) {
      if (m.pendingSubjectDraft != null &&
          !knownSubjects.any((s) => s.id == m.pendingSubjectDraft!.id)) {
        knownSubjects.add(m.pendingSubjectDraft!);
      }
    }

    for (final msg in messages) {
      final norm = _stripDiacritics(msg.content);
      final prefs = _extractPeriodPreferences(norm);
      if (msg.role == AiChatRole.user) {
        final mentioned = _findMentionedSubject(
          msg.content.toLowerCase(),
          knownSubjects,
        );
        if (mentioned != null) {
          activeSubjectId = mentioned.id;
          activeSubjectName = mentioned.name;
        }
        if (norm.contains('cai thien ket qua') ||
            norm.contains('yeu mon') ||
            norm.contains('on thi') ||
            norm.contains('danh them thoi gian')) {
          goal = msg.content.trim();
        }
        if (prefs.preferredPeriod != null) {
          preferredPeriod = prefs.preferredPeriod;
          avoidedPeriods.remove(prefs.preferredPeriod);
        }
        for (final avoided in prefs.avoidedPeriods) {
          avoidedPeriods.add(avoided);
          if (preferredPeriod == avoided) {
            preferredPeriod = null;
          }
        }
      } else if (msg.role == AiChatRole.assistant) {
        if (msg.pendingSubjectDraft != null) {
          activeSubjectId = msg.pendingSubjectDraft!.id;
          activeSubjectName = msg.pendingSubjectDraft!.name;
        }
        if (msg.proposal != null && msg.proposal!.proposedSessions.isNotEmpty) {
          final firstSession = msg.proposal!.proposedSessions.first;
          final sid = firstSession.session.subjectId;
          final matched = knownSubjects.where((s) => s.id == sid).firstOrNull;
          if (matched != null) {
            activeSubjectId = matched.id;
            activeSubjectName = matched.name;
          }
          activeTaskIds = msg.proposal!.proposedSessions
              .map((p) => p.task.id)
              .toSet()
              .toList();
        }
      }
    }

    final hasPendingProposal = messages.any(
      (m) => m.proposal != null && !m.isConfirmed && !m.isCancelled,
    );

    return AiConversationMemory(
      activeSubjectId: activeSubjectId,
      activeSubjectName: activeSubjectName,
      activeTaskIds: activeTaskIds,
      goal: goal,
      preferredPeriod: preferredPeriod,
      avoidedPeriods: avoidedPeriods.toList()..sort(),
      hasPendingProposal: hasPendingProposal,
      updatedAt: now ?? DateTime.now(),
    );
  }

  /// Tạo bản tóm tắt hội thoại ngắn gọn để gửi kèm khi lịch sử vượt quá cửa sổ gần nhất.
  String buildCompactConversationSummary({
    required List<AiChatMessage> messages,
    required AiConversationMemory memory,
  }) {
    final memSummary = memory.toPromptSummary();
    final keepCount = AiAssistantConfig.recentTurnsToKeep;
    final nonEmpty = messages
        .where((m) => m.role != AiChatRole.system && m.content.trim().isNotEmpty)
        .toList();
    if (nonEmpty.length <= keepCount) {
      return memSummary;
    }
    final older = nonEmpty.sublist(0, nonEmpty.length - keepCount);
    final snippets = older.map((m) {
      final who = m.role == AiChatRole.user ? 'U' : 'A';
      final compact = m.content.replaceAll(RegExp(r'\s+'), ' ').trim();
      final clipped =
          compact.length > 60 ? '${compact.substring(0, 57)}...' : compact;
      return '$who: $clipped';
    }).toList();
    final combined = [
      if (memSummary.isNotEmpty) memSummary,
      'Lượt trước: ${snippets.join(' | ')}',
    ].join('\n');
    return combined.length > 600 ? '${combined.substring(0, 597)}...' : combined;
  }

  Future<AiChatMessage> sendMessage({
    required String userText,
    required List<AiChatMessage> history,
    required AiAssistantDataSnapshot data,
    AiConversationMemory? memory,
    String? conversationSummary,
    DateTime? now,
  }) async {
    final current = now ?? DateTime.now();
    final effectiveMemory = extractMemoryFromConversation(
      messages: history,
      subjects: data.subjects,
      existingMemory: memory ?? const AiConversationMemory(),
      now: current,
    );
    final validation = AiScopeAndTokenGuard.validateUserMessage(userText);
    if (!validation.isValid) {
      return _assistantMsg(
        validation.errorMessage ?? 'Tin nhắn không hợp lệ.',
        now: current,
        isError: true,
      );
    }

    final trimmed = userText.trim();

    // 1. Check out-of-scope locally (0 Gemini calls)
    if (AiScopeAndTokenGuard.isOutOfScope(trimmed)) {
      return AiChatMessage(
        id: _newId('msg', current),
        role: AiChatRole.assistant,
        content: AiScopeAndTokenGuard.buildPoliteOutOfScopeReply(),
        createdAt: current,
        intent: AiAssistantIntent.outOfScope,
        isOutOfScope: true,
        suggestedReplies: const [
          'Mình còn việc nào chưa xong?',
          'Ngày mai mình có lịch học gì?',
          'Lập kế hoạch ôn tập 7 ngày tới',
        ],
      );
    }

    // 2. Local rate limit & in-flight lock
    final rateCheck = _guard.tryAcquireLocalRateLimit(now: current);
    if (!rateCheck.allowed) {
      return _assistantMsg(
        rateCheck.errorMessage ?? 'Vượt giới hạn gửi yêu cầu.',
        now: current,
        isError: true,
      );
    }

    var consumedRemoteQuota = false;
    try {
      // 3. Check if replying to a pending clarification from assistant
      final lastAssistant = history
          .where((m) => m.role == AiChatRole.assistant)
          .lastOrNull;
      if (lastAssistant?.pendingClarificationDate != null) {
        final range = _parseTimeRange(trimmed);
        if (range != null) {
          return _buildBusyBlockDraftMessage(
            title: lastAssistant!.pendingClarificationTitle ?? 'Việc cá nhân',
            date: lastAssistant.pendingClarificationDate!,
            startTime: range.$1,
            endTime: range.$2,
            data: data,
            now: current,
          );
        }
      }

      // 4. Conversational busy block intent
      final busyResult = _tryHandleBusyBlockIntent(
        trimmed,
        data: data,
        now: current,
      );
      if (busyResult != null) return busyResult;

      // 5. Conversational study plan / adjustment intent
      final planResult = _tryHandleStudyPlanIntent(
        trimmed,
        history: history,
        data: data,
        memory: effectiveMemory,
        now: current,
      );
      if (planResult != null) return planResult;

      // 6. Local-first data Q&A (0 Gemini calls)
      final qaResult = _tryHandleLocalQa(
        trimmed,
        history: history,
        data: data,
        memory: effectiveMemory,
        now: current,
      );
      if (qaResult != null) return qaResult;

      // 7. Local Qwen3:1.7b via Ollama (no cloud LLM / no API key)
      if (allowRemoteAi) {
        consumedRemoteQuota = true;
        final ollamaReply = await _callOllamaAssistant(
          userText: trimmed,
          history: history,
          data: data,
          memory: effectiveMemory,
          conversationSummary: conversationSummary,
          now: current,
        );
        if (ollamaReply.isError) {
          _guard.refundTimestamp(current);
        }
        return ollamaReply;
      }

      // 8. Offline graceful fallback (0 remote calls)
      _guard.refundTimestamp(current);
      return _assistantMsg(
        'Mình chưa nhận diện được rõ yêu cầu này ở chế độ offline. Bạn có thể hỏi cụ thể hơn về:\n'
        '• Công việc chưa xong / deadline gần nhất\n'
        '• Lịch học hôm nay / ngày mai\n'
        '• Giờ học tuần này / tiến độ từng môn\n'
        '• Thêm khoảng bận (ví dụ: "Chiều mai 14:00-16:30 mình bận họp nhóm")\n'
        '• Lập kế hoạch ôn tập ("Lập kế hoạch ôn tập 7 ngày tới")',
        now: current,
        suggestedReplies: AiAssistantConfig.quickSuggestions.take(3).toList(),
      );
    } finally {
      if (!consumedRemoteQuota) {
        // Các thao tác Q&A/lập lịch cục bộ không tiêu thụ quota AI từ xa
        _guard.refundTimestamp(current);
      }
      _guard.releaseInFlight();
    }
  }

  /// Luồng lập lịch dùng chung giữa màn hình Lịch thông minh và Chatbot AI:
  /// luôn dùng `SmartSchedulingEngine` để tính slot thực tế, chỉ dùng Qwen (tùy chọn)
  /// để giải thích/khuyên ôn tập ngắn gọn, không tự ghi vào SQLite.
  Future<({SmartTimetableProposal proposal, String? aiAdvice})>
      generateProposalWithAdvice({
    required List<StudyTask> tasks,
    required List<StudySession> studySessions,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    required List<ScheduledStudySession> confirmedScheduledSessions,
    required List<PersonalTimeBlock> personalTimeBlocks,
    required SmartSchedulingConfig config,
    DateTime? now,
    bool includeAiAdvice = true,
  }) async {
    final proposal = _schedulingEngine.generateProposal(
      tasks: tasks,
      studySessions: studySessions,
      fixedSchedules: fixedSchedules,
      occurrences: occurrences,
      confirmedScheduledSessions: confirmedScheduledSessions,
      personalTimeBlocks: personalTimeBlocks,
      config: config,
      now: now,
    );

    if (!includeAiAdvice || proposal.proposedSessions.isEmpty) {
      return (proposal: proposal, aiAdvice: null);
    }

    String? qwenAdvice;
    try {
      final taskSummary = tasks
          .take(5)
          .map((t) => '${t.subject}: ${t.title} (${t.estimatedMinutes}p)')
          .join('; ');
      final sessionSummary = proposal.proposedSessions
          .take(5)
          .map((s) => '${s.scheduledDate} ${s.startTime}-${s.endTime}')
          .join(', ');
      final chatRes = await _ollamaProvider
          .sendChat(
            systemPrompt: OllamaConfig.systemPrompt,
            messages: [
              {
                'role': 'user',
                'content':
                    'SmartSchedulingEngine vừa tạo đề xuất ${proposal.proposedSessions.length} buổi học ($sessionSummary) cho các công việc: $taskSummary (chưa lưu, chờ xác nhận). Hãy giải thích ngắn gọn 1-2 câu lý do sắp xếp và lời khuyên ôn tập bằng tiếng Việt.',
              },
            ],
          )
          .timeout(const Duration(seconds: 6));
      if (chatRes.ok && chatRes.content != null && chatRes.content!.isNotEmpty) {
        qwenAdvice = chatRes.content;
      }
    } catch (_) {
      // Nếu Ollama offline, vẫn giữ nguyên đề xuất SmartSchedulingEngine hoạt động độc lập
    }

    return (proposal: proposal, aiAdvice: qwenAdvice);
  }

  /// Regenerates a study plan proposal from the assistant screen with optional
  /// updated config (e.g., after editing or avoiding a time slot).
  AiChatMessage buildRegeneratedProposalMessage({
    required AiAssistantDataSnapshot data,
    SmartSchedulingConfig? customConfig,
    List<StudyTask>? customTasks,
    List<PersonalTimeBlock>? extraTimeBlocks,
    Subject? pendingSubjectDraft,
    StudyTask? pendingTaskDraft,
    DateTime? now,
    String? introText,
  }) {
    final current = now ?? DateTime.now();
    final config =
        customConfig ?? data.studyAvailability.toSchedulingConfig(horizonDays: 7);
    final candidateTasks =
        customTasks ?? data.tasks.where((t) => t.isActive).toList();
    final allBlocks = [
      ...data.personalTimeBlocks,
      ...?extraTimeBlocks,
    ];

    final proposal = _schedulingEngine.generateProposal(
      tasks: candidateTasks,
      studySessions: data.studySessions,
      fixedSchedules: data.schedules,
      occurrences: data.occurrences,
      confirmedScheduledSessions: data.confirmedSessions,
      personalTimeBlocks: allBlocks,
      config: config,
      now: current,
    );

    final isShortfall =
        config.requestedSessionCount != null &&
        proposal.proposedSessions.length < config.requestedSessionCount!;
    String summary;
    if (proposal.proposedSessions.isEmpty) {
      final conflictDetails = proposal.unscheduledTasks.take(3).map((u) {
        final dl = u.task.deadline != null
            ? ' (hạn ${_fmtYmdHm(u.task.deadline!)})'
            : '';
        return '• **${u.task.title}**$dl: ${u.reason}';
      }).join('\n');
      summary = conflictDetails.isNotEmpty
          ? 'Không thể xếp lịch phù hợp trong ${config.horizonDays} ngày tới vì xung đột thời gian / deadline:\n$conflictDetails\n\n'
              'Mình **không tự ý thay đổi deadline** của công việc. Bạn có thể chọn:\n'
              '1. Gia hạn deadline của công việc sang thời điểm muộn hơn.\n'
              '2. Giữ nguyên deadline và mở thêm khung giờ học khác (Sáng/Chiều) để kịp tiến độ.'
          : 'Không tìm được khung giờ trống phù hợp trong ${config.horizonDays} ngày tới theo cấu hình hiện tại.';
    } else if (isShortfall) {
      final unscheduledNote = proposal.unscheduledTasks.isNotEmpty
          ? '\n\n⚠️ Lưu ý tiến độ: ${proposal.unscheduledTasks.first.reason}'
          : '';
      summary =
          'Mình tìm được ${proposal.proposedSessions.length} khung giờ phù hợp trong thời gian hiện tại (đề xuất tạm, chưa lưu vào lịch). Bạn có thể xem trước hoặc mở rộng thời gian học để mình xếp đủ ${config.requestedSessionCount} buổi nhé.$unscheduledNote';
    } else {
      summary =
          'Mình đã tạo đề xuất ${proposal.proposedSessions.length} buổi học (${proposal.totalAllocatedMinutes} phút, chưa lưu vào lịch). Bạn hãy xem trước, chỉnh sửa thêm nếu cần rồi bấm **Xác nhận lưu lịch** nhé.';
    }

    return AiChatMessage(
      id: _newId('plan', current),
      role: AiChatRole.assistant,
      content: introText != null ? '$introText\n\n$summary' : summary,
      createdAt: current,
      intent: AiAssistantIntent.createStudyPlan,
      proposal: proposal,
      pendingSubjectDraft: pendingSubjectDraft,
      pendingTaskDraft: pendingTaskDraft,
    );
  }

  // ---------------------------------------------------------------------------
  // Local Q&A grounded in real ExamPilot data
  // ---------------------------------------------------------------------------

  AiChatMessage? _tryHandleLocalQa(
    String text, {
    List<AiChatMessage> history = const [],
    required AiAssistantDataSnapshot data,
    AiConversationMemory? memory,
    required DateTime now,
  }) {
    final lower = text.toLowerCase();
    final norm = _stripDiacritics(lower);

    // Xử lý câu tự nhiên theo ngữ cảnh ("môn này tôi yếu lắm", "tôi còn chưa học xong phần này")
    if ((norm.contains('mon nay') ||
            norm.contains('mon do') ||
            norm.contains('phan nay')) &&
        (norm.contains('yeu') ||
            norm.contains('kho') ||
            norm.contains('chua hoc xong') ||
            norm.contains('chua xong'))) {
      final ctxSubject = _findSubjectFromHistory(history, data.subjects);
      if (ctxSubject != null) {
        final totalSeconds = data.studySessions
            .where(
              (s) =>
                  s.subjectId == ctxSubject.id &&
                  s.status == StudySessionStatus.completed,
            )
            .fold<int>(0, (sum, s) => sum + s.verifiedStudySeconds);
        final mins = totalSeconds ~/ 60;
        return _assistantMsg(
          'Mình hiểu bạn đang thấy môn **${ctxSubject.name}** khá nặng (đã học thực tế **$mins phút**). '
          'Gợi ý nhỏ: hãy chia thành các phiên ngắn **45 phút** theo Active Recall (tự giải đề/tóm tắt ý chính trước khi xem lại tài liệu).\n\n'
          'Nếu muốn, bạn chỉ cần nhắn **"Xếp thêm 2 buổi cho môn này"** hoặc **"Tuần tới học nhiều hơn một chút"**, mình sẽ lên lịch ngay cho bạn nhé!',
          now: now,
        );
      }
    }

    // A. Unfinished tasks & nearest deadlines
    if (_matchesAny(lower, [
      'chưa xong',
      'chưa hoàn thành',
      'còn việc',
      'việc nào',
      'deadline',
      'hạn chót',
      'cần làm',
      'nhiệm vụ',
      'bài tập nào',
      'công việc nào',
    ])) {
      final pending = data.tasks.where((t) => t.isActive).toList()
        ..sort((a, b) {
          final da = a.deadline;
          final db = b.deadline;
          if (da == null && db == null) return 0;
          if (da == null) return 1;
          if (db == null) return -1;
          return da.compareTo(db);
        });
      if (pending.isEmpty) {
        return _assistantMsg(
          'Tuyệt vời! Bạn không còn công việc nào chưa hoàn thành.',
          now: now,
        );
      }
      final subjectMap = {for (final s in data.subjects) s.id: s.name};
      final lines = pending.take(6).map((t) {
        final subjectName = subjectMap[t.subjectId] ?? 'Chung';
        final deadline = t.deadline;
        final dl = deadline != null ? _fmtDmyHm(deadline.toLocal()) : 'Chưa đặt hạn';
        final overdue =
            deadline != null && deadline.isBefore(now) ? ' (Quá hạn)' : '';
        return '• **${t.title}** ($subjectName) – Hạn: $dl$overdue';
      }).join('\n');
      final more = pending.length > 6
          ? '\n...và ${pending.length - 6} công việc khác.'
          : '';
      return _assistantMsg(
        'Bạn hiện có **${pending.length} công việc chưa hoàn thành** (xếp theo hạn gần nhất):\n$lines$more',
        now: now,
        suggestedReplies: const [
          'Lập kế hoạch ôn tập 7 ngày tới',
          'Ngày mai mình có lịch học gì?',
        ],
      );
    }

    // B. Schedule for today / tomorrow
    if (_matchesAny(lower, [
      'lịch học',
      'ngày mai học gì',
      'hôm nay học gì',
      'cần học những gì',
      'hôm nay tôi cần học',
      'ngày mai tôi cần học',
      'mai có lịch',
      'hôm nay có lịch',
      'lịch ngày mai',
      'lịch hôm nay',
    ])) {
      final isTomorrow = lower.contains('ngày mai') || lower.contains('mai ');
      final targetDate = isTomorrow
          ? DateTime(now.year, now.month, now.day).add(const Duration(days: 1))
          : DateTime(now.year, now.month, now.day);
      final dateStr = _fmtYmd(targetDate);
      final displayDate = _fmtDmy(targetDate);

      final fixed = _scheduleResolver.resolveForDate(
        fixedSchedules: data.schedules,
        occurrences: data.occurrences,
        date: targetDate,
      );
      final planned = data.confirmedSessions
          .where((s) => s.scheduledDate == dateStr)
          .toList()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));
      final busy = data.personalTimeBlocks
          .where((b) => b.date == dateStr)
          .toList()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));

      final subjectMap = {for (final s in data.subjects) s.id: s.name};
      final taskMap = {for (final t in data.tasks) t.id: t.title};
      final parts = <String>[];

      if (fixed.isNotEmpty) {
        parts.add(
          '**Lịch cố định / Lịch thi:**\n' +
              fixed
                  .map(
                    (f) =>
                        '• ${f.startTime}–${f.endTime}: ${f.subjectName}${f.location.isNotEmpty ? " (${f.location})" : ""}',
                  )
                  .join('\n'),
        );
      }
      if (planned.isNotEmpty) {
        parts.add(
          '**Buổi tự học dự kiến:**\n' +
              planned
                  .map(
                    (p) =>
                        '• ${p.startTime}–${p.endTime}: ${taskMap[p.taskId] ?? "Tự học"} (${subjectMap[p.subjectId] ?? "Môn học"})',
                  )
                  .join('\n'),
        );
      }
      if (busy.isNotEmpty) {
        parts.add(
          '**Khoảng bận cá nhân:**\n' +
              busy
                  .map((b) => '• ${b.startTime}–${b.endTime}: ${b.title}')
                  .join('\n'),
        );
      }

      if (parts.isEmpty) {
        return _assistantMsg(
          'Ngày $displayDate bạn chưa có lịch cố định, buổi tự học hay khoảng bận nào được ghi nhận.',
          now: now,
          suggestedReplies: const ['Lập kế hoạch ôn tập 7 ngày tới'],
        );
      }

      return _assistantMsg(
        'Lịch của bạn ngày **$displayDate**:\n\n${parts.join('\n\n')}',
        now: now,
      );
    }

    // C. Weekly goal remaining hours
    if (_matchesAny(lower, [
      'thiếu bao nhiêu giờ',
      'mục tiêu tuần',
      'tuần này học',
      'streak',
      'chuỗi ngày',
    ])) {
      final mondayOffset = now.weekday - DateTime.monday;
      final startOfWeek = DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(Duration(days: mondayOffset));
      final endOfWeek = startOfWeek.add(const Duration(days: 7));

      final weekMinutes = data.activities
          .where((a) {
            final d = a.completedAt.toLocal();
            return !d.isBefore(startOfWeek) && d.isBefore(endOfWeek);
          })
          .fold<int>(0, (sum, a) => sum + a.actualMinutes);

      final verifiedWeekSeconds = data.studySessions
          .where((s) {
            final d = s.startedAt.toLocal();
            return !d.isBefore(startOfWeek) && d.isBefore(endOfWeek);
          })
          .fold<int>(0, (sum, s) => sum + s.verifiedStudySeconds);

      final studiedMinutes = weekMinutes > 0
          ? weekMinutes
          : (verifiedWeekSeconds / 60).floor();
      final targetHours = data.userProfile.weeklyTargetHours;
      final targetMinutes = (targetHours * 60).round();
      final remainingMinutes = (targetMinutes - studiedMinutes).clamp(
        0,
        targetMinutes,
      );
      final studiedHoursStr = (studiedMinutes / 60).toStringAsFixed(1);
      final remainingHoursStr = (remainingMinutes / 60).toStringAsFixed(1);

      return _assistantMsg(
        '**Tiến độ tuần này của bạn:**\n'
        '• Đã học: **$studiedHoursStr giờ** ($studiedMinutes phút)\n'
        '• Mục tiêu tuần: **${targetHours.toStringAsFixed(1)} giờ**\n'
        '• Còn thiếu: **$remainingHoursStr giờ** ($remainingMinutes phút)\n'
        '• Study Streak hiện tại: **${data.studyStreak.currentStreak} ngày** (kỷ lục: ${data.studyStreak.longestStreak} ngày)',
        now: now,
      );
    }

    // D. Study time per subject (using verifiedStudySeconds)
    if (_matchesAny(lower, [
      'đã học môn',
      'thời gian học môn',
      'học được bao lâu',
      'tiến độ môn',
    ])) {
      final matchedSubject = _findMentionedSubject(lower, data.subjects);
      if (matchedSubject != null) {
        final totalSeconds = data.studySessions
            .where((s) => s.subjectId == matchedSubject.id)
            .fold<int>(0, (sum, s) => sum + s.verifiedStudySeconds);
        final mins = (totalSeconds / 60).floor();
        final hoursStr = (totalSeconds / 3600).toStringAsFixed(1);
        final pendingTasks = data.tasks
            .where((t) => t.subjectId == matchedSubject.id && t.isActive)
            .length;
        return _assistantMsg(
          'Môn **${matchedSubject.name}**:\n'
          '• Thời gian học thực tế (verified): **$mins phút** (~$hoursStr giờ)\n'
          '• Công việc chưa hoàn thành: **$pendingTasks**',
          now: now,
        );
      }

      if (data.subjects.isEmpty) {
        return _assistantMsg('Bạn chưa thêm môn học nào trong ExamPilot.', now: now);
      }
      final lines = data.subjects.map((subj) {
        final secs = data.studySessions
            .where((s) => s.subjectId == subj.id)
            .fold<int>(0, (sum, s) => sum + s.verifiedStudySeconds);
        return '• **${subj.name}**: ${(secs / 60).floor()} phút';
      }).join('\n');
      return _assistantMsg(
        '**Thời gian học thực tế theo từng môn:**\n$lines',
        now: now,
      );
    }

    // E. Flexible availability summary
    if (_matchesAny(lower, ['thời gian học linh hoạt', 'khung giờ học'])) {
      final a = data.studyAvailability;
      final slots = <String>[
        'Sáng: ${a.morning.enabled ? "${a.morning.startTime}–${a.morning.endTime}" : "Tắt"}',
        'Chiều: ${a.afternoon.enabled ? "${a.afternoon.startTime}–${a.afternoon.endTime}" : "Tắt"}',
        'Tối: ${a.evening.enabled ? "${a.evening.startTime}–${a.evening.endTime}" : "Tắt"}',
      ].join('\n• ');
      return _assistantMsg(
        '**Cấu hình thời gian học linh hoạt hiện tại:**\n'
        '• $slots\n'
        '• Tối đa mỗi ngày: **${a.maxDailyStudyMinutes} phút**, nghỉ giữa buổi: **${a.breakGapMinutes} phút**',
        now: now,
      );
    }

    return null;
  }

  // ---------------------------------------------------------------------------
  // Conversational Busy Block (PersonalTimeBlock)
  // ---------------------------------------------------------------------------

  AiChatMessage? _tryHandleBusyBlockIntent(
    String text, {
    required AiAssistantDataSnapshot data,
    required DateTime now,
  }) {
    final lower = text.toLowerCase();
    final isBusyIntent = _matchesAny(lower, [
      'bận',
      'không học được',
      'đi làm',
      'đi chơi',
      'ra ngoài',
      'về quê',
      'nghỉ học',
      'họp nhóm',
      'khám bệnh',
      'có việc',
      'thêm lịch bận',
      'khoảng bận',
    ]);
    if (!isBusyIntent) return null;

    final date = _parseDateFromText(lower, now);
    final range = _parseTimeRange(text);
    final norm = _stripDiacritics(lower);
    if (range == null &&
        (_matchesAny(norm, [
          'chuyen nhung buoi',
          'chuyen cac buoi',
          'doi lich',
          'doi cac buoi',
          'sang tuan sau',
          'tuan sau',
        ]) ||
            (_extractPeriodPreferences(norm).avoidedPeriods.isNotEmpty &&
                _tryParseExplicitDate(lower, now) == null &&
                !norm.contains('hom nay') &&
                !norm.contains('ngay mai') &&
                !norm.contains('ngay mot') &&
                !RegExp(r'\bthu\s*[2-7]\b').hasMatch(norm) &&
                !norm.contains('chu nhat')))) {
      return null;
    }
    final title = _extractBusyTitle(text);

    // Check missing / ambiguous time range (e.g. "chiều mai mình bận" without hours)
    if (range == null) {
      final a = data.studyAvailability;
      String hint = 'Bạn muốn đánh dấu bận từ mấy giờ đến mấy giờ?';
      final suggestions = <String>[];
      if (lower.contains('sáng')) {
        hint =
            'Bạn nói "buổi sáng" nhưng chưa nêu khung giờ cụ thể. Bạn muốn bận theo khung Sáng (${a.morning.startTime}–${a.morning.endTime}) hay giờ khác?';
        suggestions.add('${a.morning.startTime} - ${a.morning.endTime}');
      } else if (lower.contains('chiều')) {
        hint =
            'Bạn nói "buổi chiều" nhưng chưa nêu khung giờ cụ thể. Bạn muốn bận theo khung Chiều (${a.afternoon.startTime}–${a.afternoon.endTime}) hay giờ khác?';
        suggestions.add('${a.afternoon.startTime} - ${a.afternoon.endTime}');
      } else if (lower.contains('tối')) {
        hint =
            'Bạn nói "buổi tối" nhưng chưa nêu khung giờ cụ thể. Bạn muốn bận theo khung Tối (${a.evening.startTime}–${a.evening.endTime}) hay giờ khác?';
        suggestions.add('${a.evening.startTime} - ${a.evening.endTime}');
      } else {
        suggestions.addAll(['14:00 - 16:00', '18:30 - 20:30']);
      }

      return AiChatMessage(
        id: _newId('clarify', now),
        role: AiChatRole.assistant,
        content: hint,
        createdAt: now,
        intent: AiAssistantIntent.clarify,
        suggestedReplies: suggestions,
        pendingClarificationDate: date,
        pendingClarificationTitle: title,
      );
    }

    return _buildBusyBlockDraftMessage(
      title: title,
      date: date,
      startTime: range.$1,
      endTime: range.$2,
      data: data,
      now: now,
    );
  }

  AiChatMessage _buildBusyBlockDraftMessage({
    required String title,
    required String date,
    required String startTime,
    required String endTime,
    required AiAssistantDataSnapshot data,
    required DateTime now,
  }) {
    final block = PersonalTimeBlock(
      id: 'ptb_${now.microsecondsSinceEpoch}',
      title: title,
      date: date,
      startTime: startTime,
      endTime: endTime,
      note: 'Tạo qua ExamPilot AI (chờ xác nhận)',
      createdAt: now,
      updatedAt: now,
    );

    try {
      block.validate();
    } on ArgumentError catch (e) {
      return _assistantMsg(
        e.message?.toString() ?? 'Khoảng thời gian bận không hợp lệ.',
        now: now,
        isError: true,
      );
    }

    // Check conflicts against confirmed ScheduledStudySessions
    final tempSession = ScheduledStudySession(
      id: 'check_${block.id}',
      subjectId: 'busy',
      scheduledDate: block.date,
      startTime: block.startTime,
      endTime: block.endTime,
      status: ScheduledStudySessionStatus.planned,
      source: ScheduledStudySessionSource.manual,
      createdAt: now,
      updatedAt: now,
    );

    final conflictResult = _conflictService.checkScheduledSessionConflict(
      candidate: tempSession,
      fixedSchedules: data.schedules,
      occurrences: data.occurrences,
      confirmedSessions: data.confirmedSessions,
      personalTimeBlocks: data.personalTimeBlocks,
    );

    final hasConfirmedConflict =
        conflictResult.hasConflict &&
        conflictResult.conflictType == ConflictType.scheduledSession;
    String? warning;
    final alternatives = <String>[];

    if (hasConfirmedConflict) {
      warning = conflictResult.errorMessage ?? 'Trùng với buổi học dự kiến đã xác nhận.';
      final parsedDate = DateTime.tryParse(date) ?? now;
      final nextDay = parsedDate.add(const Duration(days: 1));
      alternatives.add(
        'Dời buổi học trùng sang ${_fmtDm(nextDay)} khung ${data.studyAvailability.evening.startTime}–${data.studyAvailability.evening.endTime}',
      );
      alternatives.add(
        'Hoặc chọn khung ${data.studyAvailability.morning.startTime}–${data.studyAvailability.morning.endTime} cùng ngày',
      );
    }

    final displayDate = _fmtDmy(DateTime.tryParse(date) ?? now);
    final intro = hasConfirmedConflict
        ? 'Mình đã chuẩn bị khoảng bận **$title** ($displayDate, $startTime–$endTime).\n\n⚠️ **Cảnh báo trùng lịch đã xác nhận:**\n$warning\n\nBạn vẫn có thể xác nhận thêm khoảng bận nếu muốn, hoặc chọn phương án thay thế bên dưới:'
        : 'Mình đã chuẩn bị khoảng thời gian bận **$title** vào ngày **$displayDate** ($startTime–$endTime). Hãy kiểm tra và bấm **Xác nhận thêm** nếu đúng nhé (chưa lưu vào dữ liệu).';

    return AiChatMessage(
      id: _newId('busy', now),
      role: AiChatRole.assistant,
      content: intro,
      createdAt: now,
      intent: AiAssistantIntent.createBusyBlock,
      busyBlockDraft: AiBusyBlockDraft(
        block: block,
        hasConfirmedScheduleConflict: hasConfirmedConflict,
        conflictWarning: warning,
        suggestedAlternatives: alternatives,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Conversational Study Plan Generation / Adjustment
  // ---------------------------------------------------------------------------

  AiChatMessage? _tryHandleStudyPlanIntent(
    String text, {
    List<AiChatMessage> history = const [],
    required AiAssistantDataSnapshot data,
    AiConversationMemory? memory,
    required DateTime now,
  }) {
    final lower = text.toLowerCase();
    final norm = _replaceVietnameseNumberWords(_stripDiacritics(lower));
    final extractedPrefs = _extractPeriodPreferences(norm);
    final isPlanIntent = _matchesAny(norm, [
      'lap ke hoach',
      'tao ke hoach',
      'lap lich',
      'len lich',
      'xep lich',
      'tao buoi hoc',
      'tao mot buoi',
      'tao lich hoc',
      'sap xep',
      'cai thien ket qua',
      'cai thien hoc tap',
      'chi ranh',
      'thuong ranh',
      'ranh vao buoi',
      'tang thoi gian',
      'tang them thoi gian',
      'dang yeu mon',
      'yeu mon',
      'tap trung vao mon',
      'tap trung mon',
      'lich on',
      'muon hoc',
      'muon on',
      'can on',
      'can hoc',
      'on mon',
      'phai hoc mon',
      'doi lich',
      'doi cac buoi',
      'chuyen cac buoi',
      'chuyen mot buoi',
      'chuyen 1 buoi',
      'chuyen nhung buoi',
      'dieu chinh lich',
      'chuyen phien',
      'chuyen buoi',
      'them buoi',
      'thay the de xuat',
      'lam lai',
      'khong thich lich',
      'sang tuan sau',
      'tuan sau',
      'tuan toi',
      'sang toi',
      'sang sang',
      'sang chieu',
      'tranh buoi',
      'giam bot',
      'toi nay toi ranh',
      'ranh, xep lich',
      'vai buoi',
      'hoc bu',
      'kip deadline',
      'khong kip deadline',
    ]) ||
        extractedPrefs.preferredPeriod != null ||
        extractedPrefs.avoidedPeriods.isNotEmpty ||
        RegExp(r'(?:them|bot|giam)\s+(?:\d+\s*)?buoi').hasMatch(norm) ||
        RegExp(r'\d+\s*buoi').hasMatch(norm) ||
        (norm.contains('danh them thoi gian') &&
            _findMentionedSubject(lower, data.subjects) != null);
    if (!isPlanIntent) return null;

    if (norm.contains('tap trung vao mon khac') ||
        norm.contains('tap trung mon khac')) {
      return _assistantMsg(
        'Bạn muốn chuyển sang tập trung vào môn học nào ạ? Hãy nhắn tên môn (ví dụ: "Tập trung vào môn Toán cao cấp") để mình xếp lại lịch phù hợp cho bạn nhé.',
        now: now,
        intent: AiAssistantIntent.clarify,
      );
    }

    final lastPendingMessage = history
        .where((m) => m.proposal != null && !m.isCancelled && !m.isConfirmed)
        .lastOrNull;
    final lastActiveProposal = lastPendingMessage?.proposal;

    // Nếu người dùng nói "chuyển một buổi sang tối/sáng/chiều" khi lịch đề xuất có >= 2 buổi -> hỏi rõ buổi nào
    if ((norm.contains('chuyen mot buoi') || norm.contains('chuyen 1 buoi')) &&
        lastActiveProposal != null &&
        lastActiveProposal.proposedSessions.length > 1) {
      final sessionPreview = lastActiveProposal.proposedSessions
          .asMap()
          .entries
          .take(5)
          .map(
            (e) =>
                '${e.key + 1}. ${e.value.scheduledDate} (${e.value.startTime}-${e.value.endTime})',
          )
          .join('\n');
      return _assistantMsg(
        'Trong đề xuất hiện tại có ${lastActiveProposal.proposedSessions.length} buổi:\n$sessionPreview\n\n'
        'Bạn muốn chuyển buổi số mấy, hay chuyển **toàn bộ lịch** sang khung giờ mới để tránh sửa nhầm nhé?',
        now: now,
        intent: AiAssistantIntent.clarify,
      );
    }

    var horizonDays = 7;
    var startOffsetDays = 0;
    final dayMatch = RegExp(r'(\d+)\s*ngay').firstMatch(norm);
    final weekMatch = RegExp(r'(\d+)\s*tuan').firstMatch(norm);
    final explicitDateStr = _tryParseExplicitDate(lower, now);
    if (norm.contains('tuan sau') || norm.contains('tuan toi')) {
      // Next Monday
      startOffsetDays = (8 - now.weekday).clamp(1, 7);
      horizonDays = 7;
    } else if (weekMatch != null) {
      horizonDays = ((int.tryParse(weekMatch.group(1)!) ?? 1) * 7).clamp(1, 30);
    } else if (dayMatch != null) {
      horizonDays = (int.tryParse(dayMatch.group(1)!) ?? 7).clamp(1, 30);
    } else if (explicitDateStr != null) {
      final targetDate = DateTime.tryParse(explicitDateStr);
      if (targetDate != null) {
        final today = DateTime(now.year, now.month, now.day);
        final diff = targetDate.difference(today).inDays;
        if (diff >= 0) {
          horizonDays = (diff + 1).clamp(1, 30);
        }
      }
    } else if (norm.contains('ngay mai') ||
        norm.contains('toi nai') ||
        norm.contains('toi nay') ||
        norm.contains('hom nai') ||
        norm.contains('hom nay')) {
      horizonDays = 2;
    }

    int? dailyTargetMinutes;
    final perDayMatch = RegExp(
      r'moi\s+ngay\s+(\d+(?:[.,]\d+)?)\s*(tieng|gio|h|phut)\b',
    ).firstMatch(norm);
    if (perDayMatch != null) {
      final rawNum = double.tryParse(perDayMatch.group(1)!.replaceAll(',', '.'));
      final unit = perDayMatch.group(2)!;
      if (rawNum != null && rawNum > 0) {
        dailyTargetMinutes = unit == 'phut'
            ? rawNum.round()
            : (rawNum * 60).round();
      }
    }

    int? requestedMinutes;
    final minMatch = RegExp(r'(\d+)\s*phut\b').firstMatch(norm);
    final hourMatch = RegExp(r'(\d+(?:[.,]\d+)?)\s*(?:tieng|gio)\b').firstMatch(norm);
    if (dailyTargetMinutes != null) {
      requestedMinutes = dailyTargetMinutes * horizonDays;
    } else if (minMatch != null) {
      requestedMinutes = int.tryParse(minMatch.group(1)!);
    } else if (hourMatch != null) {
      final rawHours = double.tryParse(hourMatch.group(1)!.replaceAll(',', '.'));
      if (rawHours != null && rawHours > 0) {
        requestedMinutes = (rawHours * 60).round();
      }
    }

    int? requestedSessions;
    final addSessionMatch = RegExp(r'them\s+(\d+)\s*buoi').firstMatch(norm);
    final removeSessionMatch =
        RegExp(r'(?:bot|giam)\s+(\d+)\s*buoi').firstMatch(norm);
    final exactSessionMatch = RegExp(r'(\d+)\s*buoi').firstMatch(norm);
    final baseCount = lastActiveProposal?.proposedSessions.length ?? 0;

    if (addSessionMatch != null) {
      final delta = int.tryParse(addSessionMatch.group(1)!) ?? 0;
      if (delta > 0) {
        requestedSessions = (baseCount + delta).clamp(1, 30);
      }
    } else if (removeSessionMatch != null) {
      final delta = int.tryParse(removeSessionMatch.group(1)!) ?? 1;
      requestedSessions = (baseCount - delta).clamp(1, 30);
    } else if (exactSessionMatch != null) {
      final count = int.tryParse(exactSessionMatch.group(1)!) ?? 0;
      if (count > 0) {
        requestedSessions = count.clamp(1, 30);
      }
    } else if (norm.contains('vai buoi')) {
      requestedSessions = 3;
    } else if ((norm.contains('nhieu hon') &&
            (norm.contains('tuan toi') || norm.contains('tuan sau'))) ||
        (norm.contains('tang thoi gian') && baseCount > 0)) {
      requestedSessions = (baseCount + 1).clamp(2, 30);
    }

    // Kết hợp danh sách môn hiện có với các môn draft chưa lưu trong lịch sử hội thoại để tránh tạo trùng
    final historyDraftSubjects = history
        .map((m) => m.pendingSubjectDraft)
        .whereType<Subject>()
        .toList();
    final allKnownSubjects = <Subject>[...data.subjects];
    for (final ds in historyDraftSubjects) {
      if (!allKnownSubjects.any(
        (s) => normalizeSubjectKey(s.name) == normalizeSubjectKey(ds.name),
      )) {
        allKnownSubjects.add(ds);
      }
    }

    final hasAnaphoricRef = norm.contains('mon do') ||
        norm.contains('mon nay') ||
        norm.contains('buoi do') ||
        norm.contains('buoi nay') ||
        norm.contains('cac buoi nay') ||
        norm.contains('nhung buoi con lai') ||
        norm.contains('lich tren') ||
        norm.contains('lich nay') ||
        RegExp(r'\b(?:cho|ve|on|hoc|tang|giam)\s+no\b').hasMatch(norm);

    Subject? matchedSubject = _findMentionedSubject(lower, allKnownSubjects);
    if (matchedSubject == null &&
        (hasAnaphoricRef ||
            norm.contains('lam lai') ||
            norm.contains('nhieu hon') ||
            norm.contains('tuan toi') ||
            norm.contains('tuan sau') ||
            norm.contains('chi ranh') ||
            norm.contains('tang thoi gian') ||
            addSessionMatch != null ||
            removeSessionMatch != null)) {
      matchedSubject = _findSubjectFromHistory(history, allKnownSubjects);
      if (matchedSubject == null && memory?.activeSubjectId != null) {
        matchedSubject = allKnownSubjects
            .where((s) => s.id == memory!.activeSubjectId)
            .firstOrNull;
      }
      if (matchedSubject == null && memory?.activeSubjectName != null) {
        final memKey = normalizeSubjectKey(memory!.activeSubjectName!);
        matchedSubject = allKnownSubjects
            .where((s) => normalizeSubjectKey(s.name) == memKey)
            .firstOrNull;
      }
    }

    Subject? pendingSubjectDraft;
    if (matchedSubject == null) {
      final unknownSubject = _extractExplicitSubjectPhrase(text);
      if (unknownSubject != null &&
          !unknownSubject.toLowerCase().contains('đó') &&
          !unknownSubject.toLowerCase().contains('này')) {
        final formattedName = _formatSubjectDisplayName(unknownSubject);
        pendingSubjectDraft = Subject(
          id: _newId('subj', now),
          name: formattedName,
          description: '',
        );
        matchedSubject = pendingSubjectDraft;
      } else if (hasAnaphoricRef && lastActiveProposal == null) {
        return _assistantMsg(
          'Bạn đang muốn nhắc đến môn học hoặc buổi học nào ạ? Hãy nêu tên môn cụ thể (ví dụ: "Ôn môn Cơ sở dữ liệu") để mình hỗ trợ chính xác nhé.',
          now: now,
          intent: AiAssistantIntent.clarify,
        );
      }
    } else if (historyDraftSubjects.any((ds) => ds.id == matchedSubject!.id) &&
        !data.subjects.any((s) => s.id == matchedSubject!.id)) {
      pendingSubjectDraft = matchedSubject;
    }

    final confirmedByTask = <String, int>{};
    for (final ss in data.confirmedSessions) {
      if (ss.taskId != null && ss.status.isActive) {
        confirmedByTask[ss.taskId!] =
            (confirmedByTask[ss.taskId!] ?? 0) + ss.durationMinutes;
      }
    }

    bool isTaskSchedulable(StudyTask t) {
      if (!t.isActive || t.hasScheduledTime || t.estimatedMinutes <= 0) {
        return false;
      }
      if (t.deadline != null && !t.deadline!.toLocal().isAfter(now)) {
        return false;
      }
      final rem = SmartSchedulingEngine.calculateRemainingMinutes(
        t,
        data.studySessions,
      );
      final alreadyConfirmed = confirmedByTask[t.id] ?? 0;
      return rem - alreadyConfirmed > 0;
    }

    var candidateTasks = data.tasks.where((t) {
      if (!t.isActive) return false;
      if (matchedSubject != null) {
        return t.subjectId == matchedSubject.id;
      }
      return true;
    }).toList();

    final hasAnySchedulableExisting = candidateTasks.any(isTaskSchedulable);
    if (matchedSubject != null && !hasAnySchedulableExisting) {
      // Nếu môn đã có task nhưng tất cả đều đã xếp lịch/hoàn thành/quá hạn,
      // tạo draft task mới cho yêu cầu lập kế hoạch mới thay vì trả về 0 buổi.
      candidateTasks = [];
    }

    StudyTask? pendingTaskDraft;
    if (candidateTasks.isEmpty && matchedSubject != null) {
      // Kiểm tra draft task gần đây trong history để tránh tạo trùng khi lặp lại yêu cầu tương tự
      final existingDraftTask = history
          .map((m) => m.pendingTaskDraft)
          .whereType<StudyTask>()
          .where(
            (t) =>
                normalizeSubjectKey(t.subject) ==
                normalizeSubjectKey(matchedSubject!.name),
          )
          .lastOrNull;

      DateTime? parsedDeadline;
      if (explicitDateStr != null) {
        final dt = DateTime.tryParse(explicitDateStr);
        if (dt != null) {
          parsedDeadline = DateTime(dt.year, dt.month, dt.day, 23, 59);
        }
      }

      if (existingDraftTask != null &&
          requestedMinutes == null &&
          (parsedDeadline == null || existingDraftTask.deadline == parsedDeadline)) {
        pendingTaskDraft = existingDraftTask;
      } else {
        final defaultMinutes =
            requestedMinutes ?? ((requestedSessions ?? 3) * 60);
        pendingTaskDraft = StudyTask(
          id: _newId('task', now),
          title: 'Ôn tập môn ${matchedSubject.name}',
          subjectId: matchedSubject.id,
          subject: matchedSubject.name,
          deadline: parsedDeadline,
          estimatedMinutes: defaultMinutes.clamp(30, 1800),
          priority: (lower.contains('gấp') || lower.contains('quan trọng'))
              ? TaskPriority.high
              : TaskPriority.medium,
          status: TaskStatus.todo,
        );
      }
      candidateTasks = [pendingTaskDraft];
    }

    if (candidateTasks.isEmpty) {
      return _assistantMsg(
        'Bạn muốn lập kế hoạch cho môn học nào ạ? Hãy nêu tên môn học (ví dụ: "Ôn môn Kỹ thuật lập trình 5 buổi trước ngày 09/12") để mình tạo môn, công việc và xếp lịch giúp bạn nhé.',
        now: now,
        intent: AiAssistantIntent.clarify,
      );
    }

    if (!candidateTasks.any(isTaskSchedulable)) {
      return _assistantMsg(
        'Các công việc hiện có đều đã được xếp lịch hoặc đã hoàn thành đủ thời lượng dự kiến. '
        'Nếu bạn muốn ôn thêm một môn cụ thể, hãy nhắn tên môn (ví dụ: "Lập kế hoạch ôn Cơ sở dữ liệu 3 ngày, mỗi ngày 2 tiếng") nhé.',
        now: now,
        intent: AiAssistantIntent.clarify,
      );
    }

    // Apply conversational & remembered period constraints uniformly
    final effectivePreferredPeriod = extractedPrefs.preferredPeriod ??
        (extractedPrefs.avoidedPeriods.isEmpty
            ? (_inferPeriodFromHistory(history) ?? memory?.preferredPeriod)
            : null);
    final effectiveAvoidedPeriods = <String>{
      ...?memory?.avoidedPeriods,
      ...extractedPrefs.avoidedPeriods,
    };
    if (effectivePreferredPeriod != null) {
      effectiveAvoidedPeriods.remove(effectivePreferredPeriod);
    }

    final constrained = _applyPeriodConstraints(
      data.studyAvailability,
      preferredPeriod: effectivePreferredPeriod,
      avoidedPeriods: effectiveAvoidedPeriods,
    );
    if (constrained.disabledWarning != null) {
      return _assistantMsg(constrained.disabledWarning!, now: now);
    }
    final availability = constrained.config!;

    // Kiểm tra khả năng kịp deadline khi người dùng hỏi ("Nếu không kịp deadline thì báo tôi")
    if ((norm.contains('kip deadline') || norm.contains('khong kip')) &&
        lastPendingMessage?.proposal != null) {
      final p = lastPendingMessage!.proposal!;
      if (p.hasUnscheduled || p.proposedSessions.isEmpty) {
        final issues = p.unscheduledTasks.map((u) {
          final dl = u.task.deadline != null
              ? ' (hạn ${_fmtYmdHm(u.task.deadline!)})'
              : '';
          return '• **${u.task.title}**$dl: ${u.reason}';
        }).join('\n');
        return _assistantMsg(
          '⚠️ Có nguy cơ **không kịp deadline** với khung giờ hiện tại:\n'
          '${issues.isNotEmpty ? issues : 'Không đủ khung giờ trống trước hạn chót.'}\n\n'
          'Bạn có thể gia hạn deadline của công việc hoặc mở thêm khung giờ học khác để mình xếp bù nhé (mình không tự ý thay đổi deadline).',
          now: now,
        );
      }
      return _assistantMsg(
        '✅ Với đề xuất hiện tại (${p.proposedSessions.length} buổi, ${p.totalAllocatedMinutes} phút), toàn bộ các buổi học đều nằm trước deadline của công việc.',
        now: now,
      );
    }

    if (lastPendingMessage != null &&
        lastPendingMessage.proposal!.proposedSessions.isNotEmpty &&
        !norm.contains('lam lai') &&
        !norm.contains('thay the de xuat') &&
        !norm.contains('khong thich lich')) {
      final liveEdited = _tryEditLiveProposal(
        norm: norm,
        lastPendingMessage: lastPendingMessage,
        matchedSubject: matchedSubject,
        candidateTasks: candidateTasks,
        availability: availability,
        addSessionMatch: addSessionMatch,
        startOffsetDays: startOffsetDays,
        horizonDays: horizonDays,
        data: data,
        now: now,
      );
      if (liveEdited != null) {
        return liveEdited;
      }
    }

    int preferredSession = dailyTargetMinutes != null
        ? dailyTargetMinutes.clamp(30, 90)
        : (requestedMinutes != null ? requestedMinutes.clamp(30, 90) : 60);
    int maxSession = dailyTargetMinutes != null
        ? dailyTargetMinutes.clamp(60, 180)
        : (requestedMinutes != null ? preferredSession : 90);

    if (requestedSessions != null && requestedMinutes == null) {
      final totalRemaining = candidateTasks.fold<int>(
        0,
        (sum, t) =>
            sum +
            SmartSchedulingEngine.calculateRemainingMinutes(
              t,
              data.studySessions,
            ),
      );
      if (totalRemaining > 0) {
        preferredSession = (totalRemaining ~/ requestedSessions).clamp(30, 60);
        maxSession = preferredSession;
      }
    }

    final baseConfig = availability.toSchedulingConfig(
      horizonDays: horizonDays,
      preferredSessionMinutes: preferredSession,
      maxSessionMinutes: maxSession,
      requestedSessionCount: requestedSessions,
      startOffsetDays: startOffsetDays,
    );
    final config = dailyTargetMinutes != null &&
            dailyTargetMinutes > baseConfig.maxDailyStudyMinutes
        ? SmartSchedulingConfig(
            horizonDays: baseConfig.horizonDays,
            minSessionMinutes: baseConfig.minSessionMinutes,
            preferredSessionMinutes: baseConfig.preferredSessionMinutes,
            maxSessionMinutes: baseConfig.maxSessionMinutes,
            breakGapMinutes: baseConfig.breakGapMinutes,
            maxDailyStudyMinutes: dailyTargetMinutes.clamp(30, 480),
            studyWindows: baseConfig.studyWindows,
            allowedWeekdays: baseConfig.allowedWeekdays,
            leadTimeMinutes: baseConfig.leadTimeMinutes,
            requestedSessionCount: baseConfig.requestedSessionCount,
            startOffsetDays: baseConfig.startOffsetDays,
          )
        : baseConfig;
    final intro = (norm.contains('dang yeu') || norm.contains('yeu mon')) &&
            matchedSubject != null
        ? 'Mình đã ghi nhận bạn đang yếu môn **${matchedSubject.name}** và ưu tiên xếp lịch tập trung cho môn này (không làm thay đổi các công việc hay lịch đã xác nhận khác):'
        : matchedSubject != null
        ? 'Đề xuất kế hoạch ôn tập môn **${matchedSubject.name}**${startOffsetDays > 0 ? " (tuần sau)" : ""}:'
        : 'Đề xuất kế hoạch học tập${startOffsetDays > 0 ? " (tuần sau)" : " trong $horizonDays ngày tới"} (dựa trên thời gian học linh hoạt & khoảng bận của bạn):';

    return buildRegeneratedProposalMessage(
      data: data,
      customConfig: config,
      customTasks: candidateTasks,
      pendingSubjectDraft: pendingSubjectDraft,
      pendingTaskDraft: pendingTaskDraft,
      now: now,
      introText: intro,
    );
  }

  AiChatMessage? _tryEditLiveProposal({
    required String norm,
    required AiChatMessage lastPendingMessage,
    required Subject? matchedSubject,
    required List<StudyTask> candidateTasks,
    required StudyAvailabilityConfig availability,
    required RegExpMatch? addSessionMatch,
    required int startOffsetDays,
    required int horizonDays,
    required AiAssistantDataSnapshot data,
    required DateTime now,
  }) {
    final existingProposal = lastPendingMessage.proposal!;
    final existingSessions = existingProposal.proposedSessions;
    final preservedSubjectDraft = lastPendingMessage.pendingSubjectDraft;
    final preservedTaskDraft = lastPendingMessage.pendingTaskDraft;

    final isAddRequest = addSessionMatch != null ||
        norm.contains('hoc them') ||
        norm.contains('them buoi') ||
        norm.contains('them 1 buoi') ||
        norm.contains('them mot buoi');

    final isMoveNextWeek = (norm.contains('tuan sau') || norm.contains('tuan toi')) &&
        (norm.contains('chuyen') || norm.contains('doi') || norm.contains('ban')) &&
        !isAddRequest;

    final isIncreaseDuration =
        norm.contains('tang thoi gian') || norm.contains('tang them thoi gian');

    final isSwitchingSubject = matchedSubject != null &&
        !existingSessions.any((p) => p.session.subjectId == matchedSubject.id);
    if (isSwitchingSubject) {
      return null;
    }

    final prefs = _extractPeriodPreferences(norm);
    final isMovePeriod = (prefs.preferredPeriod != null ||
            prefs.avoidedPeriods.isNotEmpty) &&
        (norm.contains('chuyen') ||
            norm.contains('doi') ||
            norm.contains('sang ')) &&
        !isAddRequest &&
        !isMoveNextWeek;

    if (!isAddRequest &&
        !isMoveNextWeek &&
        !isIncreaseDuration &&
        !isMovePeriod) {
      return null;
    }

    // 0. Chuyển các buổi trong proposal hiện tại sang khung giờ mới (sáng/chiều/tối)
    if (isMovePeriod) {
      final targetTasks = existingSessions.map((p) => p.task).toSet().toList();
      final totalTargetMinutes = existingSessions.fold<int>(
        0,
        (sum, p) => sum + p.durationMinutes,
      );
      final avgSession = (totalTargetMinutes ~/ existingSessions.length)
          .clamp(30, 90);
      final adjustedProposal = _schedulingEngine.generateProposal(
        tasks: targetTasks,
        studySessions: data.studySessions,
        fixedSchedules: data.schedules,
        occurrences: data.occurrences,
        confirmedScheduledSessions: data.confirmedSessions,
        personalTimeBlocks: data.personalTimeBlocks,
        config: availability.toSchedulingConfig(
          horizonDays: horizonDays,
          preferredSessionMinutes: avgSession,
          maxSessionMinutes: avgSession,
          requestedSessionCount: existingSessions.length,
          startOffsetDays: startOffsetDays,
        ),
        now: now,
      );
      if (adjustedProposal.proposedSessions.isEmpty) {
        final conflictDetails = adjustedProposal.unscheduledTasks.take(3).map((u) {
          final dl = u.task.deadline != null
              ? ' (hạn ${_fmtYmdHm(u.task.deadline!)})'
              : '';
          return '• **${u.task.title}**$dl: ${u.reason}';
        }).join('\n');
        return AiChatMessage(
          id: _newId('plan', now),
          role: AiChatRole.assistant,
          content:
              'Không thể chuyển đề xuất hiện tại sang khung giờ mới vì xung đột thời gian / deadline:\n'
              '${conflictDetails.isNotEmpty ? conflictDetails : 'Không còn khung giờ trống phù hợp.'}\n\n'
              'Mình vẫn **giữ nguyên đề xuất cũ** để bạn xem xét, hoặc bạn có thể gia hạn deadline / chọn khung giờ khác.',
          createdAt: now,
          intent: AiAssistantIntent.adjustStudyPlan,
          proposal: existingProposal,
          pendingSubjectDraft: preservedSubjectDraft,
          pendingTaskDraft: preservedTaskDraft,
        );
      }
      return AiChatMessage(
        id: _newId('plan', now),
        role: AiChatRole.assistant,
        content:
            'Mình đã chuyển ${adjustedProposal.proposedSessions.length} buổi học trong đề xuất sang khung giờ mới (${adjustedProposal.totalAllocatedMinutes} phút, chưa lưu vào lịch). Hãy kiểm tra và bấm **Xác nhận lưu lịch** nếu phù hợp nhé.',
        createdAt: now,
        intent: AiAssistantIntent.adjustStudyPlan,
        proposal: adjustedProposal,
        pendingSubjectDraft: preservedSubjectDraft,
        pendingTaskDraft: preservedTaskDraft,
      );
    }

    // 1. Thêm buổi vào proposal hiện tại (giữ nguyên các buổi đã đề xuất)
    if (isAddRequest) {
      var addCount = 1;
      if (addSessionMatch != null) {
        addCount = (int.tryParse(addSessionMatch.group(1)!) ?? 1).clamp(1, 20);
      } else if (norm.contains('mot buoi') || norm.contains('1 buoi')) {
        addCount = 1;
      }

      // Nhận diện thứ cụ thể nếu có ("thứ 6", "thu 6", "cn")
      var targetWeekdays = availability.allowedWeekdays;
      final weekdayMatch = RegExp(r'thu\s*([2-7])').firstMatch(norm);
      if (weekdayMatch != null) {
        final vnDay = int.tryParse(weekdayMatch.group(1)!);
        if (vnDay != null) {
          targetWeekdays = {vnDay - 1}; // DateTime.monday = 1 .. saturday = 6
        }
      } else if (norm.contains('chu nhat')) {
        targetWeekdays = {DateTime.sunday};
      }

      final baseTask = candidateTasks.firstOrNull ??
          preservedTaskDraft ??
          existingSessions.first.task;
      final existingAllocatedForTask = existingSessions
          .where((p) => p.task.id == baseTask.id)
          .fold<int>(0, (sum, p) => sum + p.durationMinutes);
      final verifiedMins = SmartSchedulingEngine.calculateVerifiedStudyMinutes(
        baseTask.id,
        data.studySessions,
      );
      final confirmedMins = data.confirmedSessions
          .where((s) => s.status.isActive && s.taskId == baseTask.id)
          .fold<int>(0, (sum, s) => sum + s.durationMinutes);

      const sessionLen = 60;
      final schedulingTask = baseTask.copyWith(
        estimatedMinutes:
            verifiedMins + confirmedMins + existingAllocatedForTask + addCount * sessionLen,
      );

      final extraConfig = availability
          .copyWith(allowedWeekdays: targetWeekdays)
          .toSchedulingConfig(
            horizonDays: horizonDays,
            preferredSessionMinutes: sessionLen,
            maxSessionMinutes: sessionLen,
            requestedSessionCount: addCount,
            startOffsetDays: startOffsetDays,
          );

      final backgroundWithExisting = [
        ...data.confirmedSessions,
        ...existingSessions.map((p) => p.session),
      ];

      final extraProposal = _schedulingEngine.generateProposal(
        tasks: [schedulingTask],
        studySessions: data.studySessions,
        fixedSchedules: data.schedules,
        occurrences: data.occurrences,
        confirmedScheduledSessions: backgroundWithExisting,
        personalTimeBlocks: data.personalTimeBlocks,
        config: extraConfig,
        now: now,
      );

      final stamp = now.microsecondsSinceEpoch;
      final addedSessions = extraProposal.proposedSessions
          .asMap()
          .entries
          .map(
            (e) => ProposedStudySession(
              session: e.value.session.copyWith(
                id: '${e.value.session.id}_add_${stamp}_${e.key}',
              ),
              task: baseTask,
              priorityScore: e.value.priorityScore,
              reason: e.value.reason,
            ),
          )
          .toList();

      if (addedSessions.isEmpty) {
        return AiChatMessage(
          id: _newId('plan', now),
          role: AiChatRole.assistant,
          content:
              'Không tìm được thêm khung giờ trống phù hợp để bổ sung $addCount buổi. Đề xuất hiện tại (${existingSessions.length} buổi) vẫn được giữ nguyên để bạn xem trước.',
          createdAt: now,
          intent: AiAssistantIntent.adjustStudyPlan,
          proposal: existingProposal,
          pendingSubjectDraft: preservedSubjectDraft,
          pendingTaskDraft: preservedTaskDraft,
        );
      }

      final merged = [...existingSessions, ...addedSessions];
      final mergedProposal = SmartTimetableProposal(
        generatedAt: now.toUtc(),
        proposedSessions: merged,
        unscheduledTasks: extraProposal.unscheduledTasks,
        warnings: extraProposal.warnings,
      );
      final addedCount = addedSessions.length;
      final shortfallNote = addedCount < addCount
          ? ' (không đủ khung giờ trống cho ${addCount - addedCount} buổi còn lại)'
          : '';
      return AiChatMessage(
        id: _newId('plan', now),
        role: AiChatRole.assistant,
        content:
            'Mình đã thêm **$addedCount buổi** vào đề xuất hiện tại$shortfallNote (tổng **${merged.length} buổi**, ${mergedProposal.totalAllocatedMinutes} phút). Bạn hãy kiểm tra rồi bấm **Xác nhận lưu lịch** khi hoàn tất nhé.',
        createdAt: now,
        intent: AiAssistantIntent.adjustStudyPlan,
        proposal: mergedProposal,
        pendingSubjectDraft: preservedSubjectDraft,
        pendingTaskDraft: preservedTaskDraft,
      );
    }

    // 2. Chuyển các buổi chưa xác nhận của tuần hiện tại sang tuần sau
    if (isMoveNextWeek) {
      final offsetNextMon = (8 - now.weekday).clamp(1, 7);
      final nextMonday = DateTime(now.year, now.month, now.day)
          .add(Duration(days: offsetNextMon));
      final nextMondayKey = _fmtYmd(nextMonday);

      final alreadyNextWeek = existingSessions
          .where((p) => p.scheduledDate.compareTo(nextMondayKey) >= 0)
          .toList();
      final toMove = existingSessions
          .where((p) => p.scheduledDate.compareTo(nextMondayKey) < 0)
          .toList();

      if (toMove.isEmpty) {
        return AiChatMessage(
          id: _newId('plan', now),
          role: AiChatRole.assistant,
          content:
              'Tất cả ${existingSessions.length} buổi trong đề xuất hiện tại đã nằm ở tuần sau rồi bạn nhé.',
          createdAt: now,
          intent: AiAssistantIntent.adjustStudyPlan,
          proposal: existingProposal,
          pendingSubjectDraft: preservedSubjectDraft,
          pendingTaskDraft: preservedTaskDraft,
        );
      }

      final taskById = <String, StudyTask>{};
      final moveMinutesByTask = <String, int>{};
      for (final p in toMove) {
        taskById[p.task.id] = p.task;
        moveMinutesByTask[p.task.id] =
            (moveMinutesByTask[p.task.id] ?? 0) + p.durationMinutes;
      }

      final schedulingTasks = <StudyTask>[];
      for (final entry in taskById.entries) {
        final t = entry.value;
        final verified = SmartSchedulingEngine.calculateVerifiedStudyMinutes(
          t.id,
          data.studySessions,
        );
        final confirmed = data.confirmedSessions
            .where((s) => s.status.isActive && s.taskId == t.id)
            .fold<int>(0, (sum, s) => sum + s.durationMinutes);
        final alreadyNext = alreadyNextWeek
            .where((p) => p.task.id == t.id)
            .fold<int>(0, (sum, p) => sum + p.durationMinutes);
        schedulingTasks.add(
          t.copyWith(
            estimatedMinutes:
                verified + confirmed + alreadyNext + (moveMinutesByTask[t.id] ?? 60),
          ),
        );
      }

      final moveConfig = availability.toSchedulingConfig(
        horizonDays: 7,
        preferredSessionMinutes: 60,
        maxSessionMinutes: 90,
        requestedSessionCount: toMove.length,
        startOffsetDays: offsetNextMon,
      );

      final movedProposal = _schedulingEngine.generateProposal(
        tasks: schedulingTasks,
        studySessions: data.studySessions,
        fixedSchedules: data.schedules,
        occurrences: data.occurrences,
        confirmedScheduledSessions: [
          ...data.confirmedSessions,
          ...alreadyNextWeek.map((p) => p.session),
        ],
        personalTimeBlocks: data.personalTimeBlocks,
        config: moveConfig,
        now: now,
      );

      final stamp = now.microsecondsSinceEpoch;
      final movedSessions = movedProposal.proposedSessions
          .asMap()
          .entries
          .map(
            (e) => ProposedStudySession(
              session: e.value.session.copyWith(
                id: '${e.value.session.id}_mv_${stamp}_${e.key}',
              ),
              task: taskById[e.value.task.id] ?? e.value.task,
              priorityScore: e.value.priorityScore,
              reason: e.value.reason,
            ),
          )
          .toList();

      if (movedSessions.isEmpty) {
        return AiChatMessage(
          id: _newId('plan', now),
          role: AiChatRole.assistant,
          content:
              'Không thể chuyển các buổi sang tuần sau vì không còn khung giờ hợp lệ trước deadline hoặc trùng lịch cố định. Đề xuất cũ (${existingSessions.length} buổi) vẫn được giữ nguyên.',
          createdAt: now,
          intent: AiAssistantIntent.adjustStudyPlan,
          proposal: existingProposal,
          pendingSubjectDraft: preservedSubjectDraft,
          pendingTaskDraft: preservedTaskDraft,
        );
      }

      final merged = [...alreadyNextWeek, ...movedSessions];
      final mergedProposal = SmartTimetableProposal(
        generatedAt: now.toUtc(),
        proposedSessions: merged,
        unscheduledTasks: movedProposal.unscheduledTasks,
        warnings: movedProposal.warnings,
      );
      final movedCount = movedSessions.length;
      final shortfallNote = movedCount < toMove.length
          ? ' (${toMove.length - movedCount} buổi chưa đủ khung giờ trống ở tuần sau)'
          : '';
      return AiChatMessage(
        id: _newId('plan', now),
        role: AiChatRole.assistant,
        content:
            'Mình đã chuyển **$movedCount buổi** sang tuần sau$shortfallNote (tổng **${merged.length} buổi**, ${mergedProposal.totalAllocatedMinutes} phút). Đề xuất vẫn đang chờ bạn xác nhận lưu.',
        createdAt: now,
        intent: AiAssistantIntent.adjustStudyPlan,
        proposal: mergedProposal,
        pendingSubjectDraft: preservedSubjectDraft,
        pendingTaskDraft: preservedTaskDraft,
      );
    }

    // 3. Tăng thời lượng cho một môn trong proposal hiện tại (giữ nguyên buổi của môn khác)
    if (isIncreaseDuration) {
      final targetSubjId =
          matchedSubject?.id ?? existingSessions.first.session.subjectId;
      final unaffected = existingSessions
          .where((p) => p.session.subjectId != targetSubjId)
          .toList();
      final affected = existingSessions
          .where((p) => p.session.subjectId == targetSubjId)
          .toList();
      if (affected.isEmpty) return null;

      final targetTask = affected.first.task;
      final currentMins =
          affected.fold<int>(0, (sum, p) => sum + p.durationMinutes);
      final boostedMins = currentMins + 60;
      final verified = SmartSchedulingEngine.calculateVerifiedStudyMinutes(
        targetTask.id,
        data.studySessions,
      );
      final confirmed = data.confirmedSessions
          .where((s) => s.status.isActive && s.taskId == targetTask.id)
          .fold<int>(0, (sum, s) => sum + s.durationMinutes);

      final boostTask = targetTask.copyWith(
        estimatedMinutes: verified + confirmed + boostedMins,
      );

      final boostConfig = availability.toSchedulingConfig(
        horizonDays: horizonDays,
        preferredSessionMinutes: 90,
        maxSessionMinutes: 90,
        startOffsetDays: startOffsetDays,
      );

      final rebuilt = _schedulingEngine.generateProposal(
        tasks: [boostTask],
        studySessions: data.studySessions,
        fixedSchedules: data.schedules,
        occurrences: data.occurrences,
        confirmedScheduledSessions: [
          ...data.confirmedSessions,
          ...unaffected.map((p) => p.session),
        ],
        personalTimeBlocks: data.personalTimeBlocks,
        config: boostConfig,
        now: now,
      );

      if (rebuilt.proposedSessions.isEmpty) {
        return AiChatMessage(
          id: _newId('plan', now),
          role: AiChatRole.assistant,
          content:
              'Không đủ khung giờ trống để tăng thời lượng cho môn **${targetTask.subject}**. Đề xuất cũ vẫn được giữ nguyên.',
          createdAt: now,
          intent: AiAssistantIntent.adjustStudyPlan,
          proposal: existingProposal,
          pendingSubjectDraft: preservedSubjectDraft,
          pendingTaskDraft: preservedTaskDraft,
        );
      }

      final stamp = now.microsecondsSinceEpoch;
      final rebuiltSessions = rebuilt.proposedSessions
          .asMap()
          .entries
          .map(
            (e) => ProposedStudySession(
              session: e.value.session.copyWith(
                id: '${e.value.session.id}_up_${stamp}_${e.key}',
              ),
              task: targetTask,
              priorityScore: e.value.priorityScore,
              reason: e.value.reason,
            ),
          )
          .toList();

      final merged = [...unaffected, ...rebuiltSessions];
      final mergedProposal = SmartTimetableProposal(
        generatedAt: now.toUtc(),
        proposedSessions: merged,
        unscheduledTasks: rebuilt.unscheduledTasks,
        warnings: rebuilt.warnings,
      );
      return AiChatMessage(
        id: _newId('plan', now),
        role: AiChatRole.assistant,
        content:
            'Mình đã tăng thời lượng ôn môn **${targetTask.subject}** lên **${rebuilt.totalAllocatedMinutes} phút** (tổng **${merged.length} buổi**, các môn khác giữ nguyên).',
        createdAt: now,
        intent: AiAssistantIntent.adjustStudyPlan,
        proposal: mergedProposal,
        pendingSubjectDraft: preservedSubjectDraft,
        pendingTaskDraft: preservedTaskDraft,
      );
    }

    return null;
  }

  // ---------------------------------------------------------------------------
  // Local Qwen3:1.7b via Ollama (Wi-Fi LAN)
  // ---------------------------------------------------------------------------

  Future<AiChatMessage> _callOllamaAssistant({
    required String userText,
    required List<AiChatMessage> history,
    required AiAssistantDataSnapshot data,
    AiConversationMemory? memory,
    String? conversationSummary,
    required DateTime now,
  }) async {
    final subjectMap = {for (final s in data.subjects) s.id: s.name};
    final compactContext = {
      'today': _fmtYmd(now),
      'subjects': data.subjects.map((s) => s.name).take(15).toList(),
      'unfinishedTasks': data.tasks
          .where((t) => t.isActive)
          .take(10)
          .map(
            (t) => {
              'title': t.title,
              'subject': subjectMap[t.subjectId] ?? '',
              'deadline': t.deadline != null ? _fmtYmdHm(t.deadline!) : null,
              'estimatedMinutes': t.estimatedMinutes,
            },
          )
          .toList(),
      'weeklyGoalHours': data.userProfile.weeklyTargetHours,
      'streak': data.studyStreak.currentStreak,
      'studyAvailability': data.studyAvailability.toMap(),
      'personalTimeBlocks': data.personalTimeBlocks
          .take(8)
          .map(
            (b) => {
              'title': b.title,
              'date': b.date,
              'start': b.startTime,
              'end': b.endTime,
            },
          )
          .toList(),
      if (memory != null) 'conversationMemory': memory.toJson(),
      if (history.any(
        (m) => m.proposal != null && !m.isConfirmed && !m.isCancelled,
      ))
        'pendingProposal': history
            .lastWhere(
              (m) => m.proposal != null && !m.isConfirmed && !m.isCancelled,
            )
            .proposal!
            .proposedSessions
            .take(8)
            .map(
              (p) => {
                'subject': p.task.subject,
                'task': p.task.title,
                'date': p.scheduledDate,
                'start': p.startTime,
                'end': p.endTime,
              },
            )
            .toList(),
    };

    final trimmedHistory = AiScopeAndTokenGuard.trimAndSummarizeHistory(
      history,
      conversationSummary: conversationSummary,
      memorySummary: memory?.toPromptSummary(),
    );

    final ollamaMessages = <Map<String, String>>[
      {
        'role': 'user',
        'content':
            'Dữ liệu học tập hiện tại của người dùng (JSON, chỉ dùng để tham khảo, chưa tự động lưu): ${jsonEncode(compactContext)}',
      },
      ...trimmedHistory,
      {'role': 'user', 'content': userText},
    ];

    final result = await _ollamaProvider.sendChat(
      systemPrompt: OllamaConfig.systemPrompt,
      messages: ollamaMessages,
    );

    if (!result.ok || result.content == null || result.content!.isEmpty) {
      return _assistantMsg(
        result.errorMessage ??
            'Không thể kết nối tới Qwen (${OllamaConfig.model}) qua Ollama. Hãy đảm bảo máy tính Windows và Ollama đang chạy trên cùng Wi-Fi.',
        now: now,
        isError: true,
      );
    }

    return AiChatMessage(
      id: _newId('ai', now),
      role: AiChatRole.assistant,
      content: result.content!,
      createdAt: now,
      intent: AiAssistantIntent.studyQa,
    );
  }

  /// Trích xuất khung giờ ưu tiên và khung giờ cần tránh từ câu nói tiếng Việt đã chuẩn hóa.
  static ({String? preferredPeriod, Set<String> avoidedPeriods})
      _extractPeriodPreferences(String norm) {
    final avoided = <String>{};
    final avoidMatches = RegExp(
      r'\b(?:tranh|khong hoc duoc|khong the hoc|khong hoc|khong ranh)\s+(?:vao\s+)?(?:buoi\s+)?(sang|chieu|toi)\b',
    ).allMatches(norm);
    for (final m in avoidMatches) {
      final p = m.group(1);
      if (p == 'sang') avoided.add('morning');
      if (p == 'chieu') avoided.add('afternoon');
      if (p == 'toi') avoided.add('evening');
    }

    String? preferred;
    // Bỏ phần câu phủ định trước khi tìm khung giờ ưu tiên để tránh bắt nhầm
    final positiveNorm = norm.replaceAll(
      RegExp(
        r'\b(?:tranh|khong hoc duoc|khong the hoc|khong hoc|khong ranh)\s+(?:vao\s+)?(?:buoi\s+)?(?:sang|chieu|toi)\b',
      ),
      ' ',
    );
    final prefMatch = RegExp(
      r'(?:\b(?:vao\s+)?buoi\s+(sang|chieu|toi)\b|\b(sang|chieu|toi)\s+(?:nay|mai|\d{1,2}[/\-]\d{1,2})\b|\b(?:muon hoc|hoc|on|sang)\s+(sang|chieu|toi)\b)',
    ).firstMatch(positiveNorm);
    if (prefMatch != null) {
      final token =
          prefMatch.group(1) ?? prefMatch.group(2) ?? prefMatch.group(3);
      if (token == 'sang' && !avoided.contains('morning')) preferred = 'morning';
      if (token == 'chieu' && !avoided.contains('afternoon')) {
        preferred = 'afternoon';
      }
      if (token == 'toi' && !avoided.contains('evening')) preferred = 'evening';
    }

    return (preferredPeriod: preferred, avoidedPeriods: avoided);
  }

  /// Áp dụng khung giờ ưu tiên / tránh vào `StudyAvailabilityConfig`.
  static ({StudyAvailabilityConfig? config, String? disabledWarning})
      _applyPeriodConstraints(
    StudyAvailabilityConfig base, {
    String? preferredPeriod,
    Set<String> avoidedPeriods = const {},
  }) {
    var availability = base;
    if (preferredPeriod == 'evening') {
      if (!availability.evening.enabled) {
        return (
          config: null,
          disabledWarning:
              'Khung **Buổi tối** hiện đang tắt trong Cài đặt Thời gian học linh hoạt. Bạn hãy bật lại khung Buổi tối trong tab Cá nhân hoặc chọn khung Sáng/Chiều để mình xếp lịch nhé.',
        );
      }
      availability = availability.copyWith(
        morning: availability.morning.copyWith(enabled: false),
        afternoon: availability.afternoon.copyWith(enabled: false),
        evening: availability.evening.copyWith(enabled: true),
      );
    } else if (preferredPeriod == 'morning') {
      if (!availability.morning.enabled) {
        return (
          config: null,
          disabledWarning:
              'Khung **Buổi sáng** hiện đang tắt trong Cài đặt Thời gian học linh hoạt. Bạn hãy bật lại khung Buổi sáng trong tab Cá nhân hoặc chọn khung Chiều/Tối để mình xếp lịch nhé.',
        );
      }
      availability = availability.copyWith(
        morning: availability.morning.copyWith(enabled: true),
        afternoon: availability.afternoon.copyWith(enabled: false),
        evening: availability.evening.copyWith(enabled: false),
      );
    } else if (preferredPeriod == 'afternoon') {
      if (!availability.afternoon.enabled) {
        return (
          config: null,
          disabledWarning:
              'Khung **Buổi chiều** hiện đang tắt trong Cài đặt Thời gian học linh hoạt. Bạn hãy bật lại khung Buổi chiều trong tab Cá nhân hoặc chọn khung Sáng/Tối để mình xếp lịch nhé.',
        );
      }
      availability = availability.copyWith(
        morning: availability.morning.copyWith(enabled: false),
        afternoon: availability.afternoon.copyWith(enabled: true),
        evening: availability.evening.copyWith(enabled: false),
      );
    }

    if (avoidedPeriods.contains('morning')) {
      availability = availability.copyWith(
        morning: availability.morning.copyWith(enabled: false),
      );
    }
    if (avoidedPeriods.contains('afternoon')) {
      availability = availability.copyWith(
        afternoon: availability.afternoon.copyWith(enabled: false),
      );
    }
    if (avoidedPeriods.contains('evening')) {
      availability = availability.copyWith(
        evening: availability.evening.copyWith(enabled: false),
      );
    }
    return (config: availability, disabledWarning: null);
  }

  static String? _inferPeriodFromHistory(List<AiChatMessage> history) {
    for (var i = history.length - 1; i >= 0; i--) {
      final msg = history[i];
      if (msg.role != AiChatRole.user) continue;
      final n = _stripDiacritics(msg.content);
      final prefs = _extractPeriodPreferences(n);
      if (prefs.preferredPeriod != null) {
        return prefs.preferredPeriod;
      }
    }
    return null;
  }

  static String _replaceVietnameseNumberWords(String norm) {
    const words = {
      'hai': '2',
      'ba': '3',
      'bon': '4',
      'nam': '5',
      'sau': '6',
      'bay': '7',
      'tam': '8',
      'chin': '9',
      'muoi': '10',
    };
    var out = norm;
    for (final entry in words.entries) {
      out = out.replaceAllMapped(
        RegExp('\\b${entry.key}\\s+(buoi|ngay|tuan)\\b'),
        (m) => '${entry.value} ${m.group(1)}',
      );
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Parsing & Formatting Helpers
  // ---------------------------------------------------------------------------

  bool _matchesAny(String text, List<String> keywords) {
    return keywords.any((k) => text.contains(k));
  }

  Subject? _findSubjectFromHistory(
    List<AiChatMessage> history,
    List<Subject> subjects,
  ) {
    for (var i = history.length - 1; i >= 0; i--) {
      final msg = history[i];
      if (msg.proposal != null && msg.proposal!.proposedSessions.isNotEmpty) {
        final sid = msg.proposal!.proposedSessions.first.session.subjectId;
        final match = subjects.where((s) => s.id == sid).firstOrNull;
        if (match != null) return match;
      }
      final mentioned =
          _findMentionedSubject(msg.content.toLowerCase(), subjects);
      if (mentioned != null) return mentioned;
    }
    return null;
  }

  Subject? _findMentionedSubject(String lowerText, List<Subject> subjects) {
    final normalizedText = normalizeSubjectKey(lowerText);
    for (final s in subjects) {
      final name = s.name.trim().toLowerCase();
      if (name.isNotEmpty &&
          (lowerText.contains(name) ||
              normalizedText.contains(normalizeSubjectKey(name)))) {
        return s;
      }
    }
    return null;
  }

  /// Bỏ dấu tiếng Việt và chuẩn hóa khoảng trắng cho NLU (giữ nguyên i/y).
  static String _stripDiacritics(String input) {
    final lower = input.toLowerCase().trim();
    const withDiacritics =
        'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ';
    const withoutDiacritics =
        'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd';
    final buf = StringBuffer();
    for (var i = 0; i < lower.length; i++) {
      final ch = lower[i];
      final idx = withDiacritics.indexOf(ch);
      buf.write(idx >= 0 ? withoutDiacritics[idx] : ch);
    }
    return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Chuẩn hóa tên môn học (bỏ dấu tiếng Việt, đồng nhất i/y, thường hóa) để tránh tạo trùng.
  static String normalizeSubjectKey(String input) {
    return _stripDiacritics(input).replaceAll('y', 'i');
  }

  static String _formatSubjectDisplayName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) return cleaned;
    return cleaned[0].toUpperCase() + cleaned.substring(1);
  }

  String? _extractExplicitSubjectPhrase(String text) {
    final match = RegExp(
      r'\bmôn\s+([^,\.\?\!\n]+?)(?=\s+(?:trước|và|trong|vào|ngày|chiều|sáng|tối|\d)|[,\.\?\!\n]|\s*$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (match == null) return null;
    final extracted = match.group(1)?.trim();
    if (extracted == null || extracted.isEmpty) return null;
    return extracted;
  }

  String? _tryParseExplicitDate(String lower, DateTime now) {
    final dmMatch = RegExp(r'(\d{1,2})[/\-](\d{1,2})').firstMatch(lower);
    if (dmMatch != null) {
      final d = int.tryParse(dmMatch.group(1)!);
      final m = int.tryParse(dmMatch.group(2)!);
      if (d != null && m != null && d >= 1 && d <= 31 && m >= 1 && m <= 12) {
        return _fmtYmd(DateTime(now.year, m, d));
      }
    }
    return null;
  }

  String _parseDateFromText(String lower, DateTime now) {
    final base = DateTime(now.year, now.month, now.day);
    if (lower.contains('ngày mai') || lower.contains('mai')) {
      return _fmtYmd(base.add(const Duration(days: 1)));
    }
    if (lower.contains('ngày mốt') || lower.contains('kia')) {
      return _fmtYmd(base.add(const Duration(days: 2)));
    }
    const weekdayPatterns = <int, List<String>>{
      DateTime.monday: ['thứ hai', 'thứ 2', 't2'],
      DateTime.tuesday: ['thứ ba', 'thứ 3', 't3'],
      DateTime.wednesday: ['thứ tư', 'thứ 4', 't4'],
      DateTime.thursday: ['thứ năm', 'thứ 5', 't5'],
      DateTime.friday: ['thứ sáu', 'thứ 6', 't6'],
      DateTime.saturday: ['thứ bảy', 'thứ 7', 't7'],
      DateTime.sunday: ['chủ nhật', 'cn'],
    };
    for (final entry in weekdayPatterns.entries) {
      if (entry.value.any((p) => lower.contains(p))) {
        var delta = (entry.key - base.weekday) % 7;
        if (delta < 0) delta += 7;
        return _fmtYmd(base.add(Duration(days: delta)));
      }
    }
    final dmMatch = RegExp(r'(\d{1,2})[/\-](\d{1,2})').firstMatch(lower);
    if (dmMatch != null) {
      final d = int.tryParse(dmMatch.group(1)!);
      final m = int.tryParse(dmMatch.group(2)!);
      if (d != null && m != null && d >= 1 && d <= 31 && m >= 1 && m <= 12) {
        return _fmtYmd(DateTime(now.year, m, d));
      }
    }
    return _fmtYmd(base);
  }

  String _fmtYmd(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  String _fmtDm(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}';

  String _fmtDmy(DateTime dt) =>
      '${_fmtDm(dt)}/${dt.year.toString().padLeft(4, '0')}';

  String _fmtDmyHm(DateTime dt) =>
      '${_fmtDm(dt)} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

  String _fmtYmdHm(DateTime dt) =>
      '${_fmtYmd(dt)} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

  (String, String)? _parseTimeRange(String text) {
    final regex = RegExp(
      r'(\d{1,2})\s*(?:[:hH]|giờ)\s*(\d{0,2})\s*(?:-|–|đến|tới)\s*(\d{1,2})\s*(?:[:hH]|giờ)?\s*(\d{0,2})',
    );
    final match = regex.firstMatch(text);
    if (match == null) return null;

    var h1 = int.tryParse(match.group(1) ?? '');
    final m1 = int.tryParse((match.group(2) ?? '').isEmpty ? '0' : match.group(2)!) ?? 0;
    var h2 = int.tryParse(match.group(3) ?? '');
    final m2 = int.tryParse((match.group(4) ?? '').isEmpty ? '0' : match.group(4)!) ?? 0;
    if (h1 == null || h2 == null) return null;

    final lower = text.toLowerCase();
    if ((lower.contains('chiều') || lower.contains('tối')) && h1 < 12) {
      h1 += 12;
      if (h2 < 12) h2 += 12;
    }

    if (h1 < 0 || h1 > 23 || h2 < 0 || h2 > 23 || m1 < 0 || m1 > 59 || m2 < 0 || m2 > 59) {
      return null;
    }
    final startMin = h1 * 60 + m1;
    final endMin = h2 * 60 + m2;
    if (endMin <= startMin) return null;

    final s = '${h1.toString().padLeft(2, '0')}:${m1.toString().padLeft(2, '0')}';
    final e = '${h2.toString().padLeft(2, '0')}:${m2.toString().padLeft(2, '0')}';
    return (s, e);
  }

  String _extractBusyTitle(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('họp nhóm')) return 'Họp nhóm';
    if (lower.contains('đi làm')) return 'Đi làm';
    if (lower.contains('khám bệnh')) return 'Khám bệnh';
    if (lower.contains('họp')) return 'Họp';
    return 'Việc cá nhân';
  }

  AiChatMessage _assistantMsg(
    String content, {
    required DateTime now,
    AiAssistantIntent intent = AiAssistantIntent.studyQa,
    bool isError = false,
    List<String> suggestedReplies = const [],
  }) {
    return AiChatMessage(
      id: _newId('ai', now),
      role: AiChatRole.assistant,
      content: content,
      createdAt: now,
      intent: intent,
      isError: isError,
      suggestedReplies: suggestedReplies,
    );
  }

  String _newId(String prefix, DateTime now) =>
      '${prefix}_${now.microsecondsSinceEpoch}';
}
