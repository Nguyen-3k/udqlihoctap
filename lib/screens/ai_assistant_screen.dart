import 'package:flutter/material.dart';

import '../models/ai_assistant_models.dart';
import '../models/personal_time_block.dart';
import '../models/smart_timetable_proposal.dart';
import '../models/study_task.dart';
import '../models/subject.dart';
import '../services/ai/ai_assistant_config.dart';
import '../services/ai/exam_pilot_ai_assistant_service.dart';
import '../services/smart_timetable_save_coordinator.dart';
import '../theme/app_colors.dart';
import '../widgets/ai_markdown_text.dart';
import '../widgets/ai_proposal_card.dart';

class AiAssistantScreen extends StatefulWidget {
  final AiAssistantDataSnapshot dataSnapshot;
  final ExamPilotAiAssistantService? aiService;
  final Future<SmartTimetableConfirmResult> Function(
    List<ProposedStudySession> sessions,
    bool replaceExistingSmartPlanned,
  ) onConfirmSmartTimetable;
  final Future<SmartTimetableConfirmResult> Function(
    List<ProposedStudySession> sessions,
    bool replaceExistingSmartPlanned, {
    Subject? newSubject,
    StudyTask? newTask,
  })? onConfirmSmartTimetableWithDrafts;
  final Future<void> Function(PersonalTimeBlock block) onConfirmAddTimeBlock;

  const AiAssistantScreen({
    super.key,
    required this.dataSnapshot,
    required this.onConfirmSmartTimetable,
    this.onConfirmSmartTimetableWithDrafts,
    required this.onConfirmAddTimeBlock,
    this.aiService,
  });

  @override
  State<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends State<AiAssistantScreen> {
  late final ExamPilotAiAssistantService _aiService;
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<AiChatMessage> _messages = [];
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _aiService = widget.aiService ?? ExamPilotAiAssistantService();
  }

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _sendText([String? presetText]) async {
    final text = (presetText ?? _inputController.text).trim();
    if (text.isEmpty || _isSending) return;

    if (presetText == null) {
      _inputController.clear();
    }

    final now = DateTime.now();
    final userMsg = AiChatMessage(
      id: 'user_${now.microsecondsSinceEpoch}',
      role: AiChatRole.user,
      content: text,
      createdAt: now,
    );

    final historySnapshot = List<AiChatMessage>.from(_messages);
    setState(() {
      _messages.add(userMsg);
      _isSending = true;
    });
    _scrollToBottom();

    try {
      final reply = await _aiService.sendMessage(
        userText: text,
        history: historySnapshot,
        data: widget.dataSnapshot,
        now: DateTime.now(),
      );

      if (!mounted) return;
      setState(() {
        if (reply.proposal != null) {
          _cancelPendingProposals();
        }
        _messages.add(reply);
      });
      _scrollToBottom();
    } finally {
      if (mounted) {
        setState(() {
          _isSending = false;
        });
      }
    }
  }

  void _retryFromErrorBubble(int errorIndex) {
    if (_isSending) return;
    for (var i = errorIndex - 1; i >= 0; i--) {
      if (_messages[i].role == AiChatRole.user) {
        _sendText(_messages[i].content);
        return;
      }
    }
  }

  void _cancelPendingProposals() {
    for (var i = 0; i < _messages.length; i++) {
      final m = _messages[i];
      if (m.proposal != null && !m.isConfirmed && !m.isCancelled) {
        _messages[i] = m.copyWith(isCancelled: true);
      }
    }
  }

  void _clearChat() {
    setState(() {
      _messages.clear();
    });
  }

  void _deleteProposalSession(int msgIndex, int sessionIndex) {
    final msg = _messages[msgIndex];
    final proposal = msg.proposal;
    if (proposal == null || msg.isConfirmed || msg.isCancelled) return;
    final updated = List<ProposedStudySession>.from(proposal.proposedSessions)
      ..removeAt(sessionIndex);
    setState(() {
      _messages[msgIndex] = msg.copyWith(
        proposal: SmartTimetableProposal(
          proposedSessions: updated,
          unscheduledTasks: proposal.unscheduledTasks,
          warnings: proposal.warnings,
          generatedAt: proposal.generatedAt,
        ),
      );
    });
  }

  Future<void> _editProposalSession(int msgIndex, int sessionIndex) async {
    final msg = _messages[msgIndex];
    final proposal = msg.proposal;
    if (proposal == null || msg.isConfirmed || msg.isCancelled) return;
    final proposed = proposal.proposedSessions[sessionIndex];

    final startCtrl = TextEditingController(text: proposed.startTime);
    final endCtrl = TextEditingController(text: proposed.endTime);

    final updatedTimes = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Sửa giờ học: ${proposed.task.title}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: startCtrl,
              decoration: const InputDecoration(
                labelText: 'Giờ bắt đầu (HH:mm)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: endCtrl,
              decoration: const InputDecoration(
                labelText: 'Giờ kết thúc (HH:mm)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              ctx,
              (startCtrl.text.trim(), endCtrl.text.trim()),
            ),
            child: const Text('Áp dụng'),
          ),
        ],
      ),
    );

    if (updatedTimes == null || !mounted) return;
    final startMin = _parseHHmm(updatedTimes.$1);
    final endMin = _parseHHmm(updatedTimes.$2);
    if (startMin == null || endMin == null || endMin <= startMin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Khung giờ không hợp lệ (ví dụ 19:00 - 20:30).'),
        ),
      );
      return;
    }

    final updated = List<ProposedStudySession>.from(proposal.proposedSessions);
    updated[sessionIndex] = ProposedStudySession(
      session: proposed.session.copyWith(
        startTime: updatedTimes.$1,
        endTime: updatedTimes.$2,
        updatedAt: DateTime.now(),
      ),
      task: proposed.task,
      priorityScore: proposed.priorityScore,
      reason: proposed.reason,
    );

    setState(() {
      _messages[msgIndex] = msg.copyWith(
        proposal: SmartTimetableProposal(
          proposedSessions: updated,
          unscheduledTasks: proposal.unscheduledTasks,
          warnings: proposal.warnings,
          generatedAt: proposal.generatedAt,
        ),
      );
    });
  }

  void _regenerateProposal(int msgIndex) {
    final regenerated = _aiService.buildRegeneratedProposalMessage(
      data: widget.dataSnapshot,
      now: DateTime.now(),
      introText: 'Mình đã tạo lại đề xuất kế hoạch học tập mới cho bạn:',
    );
    setState(() {
      _cancelPendingProposals();
      _messages[msgIndex] = _messages[msgIndex].copyWith(isCancelled: true);
      _messages.add(regenerated);
    });
    _scrollToBottom();
  }

  Future<void> _confirmProposal(int msgIndex) async {
    final msg = _messages[msgIndex];
    final proposal = msg.proposal;
    if (proposal == null || msg.isConfirmed || msg.isCancelled) return;

    setState(() => _isSending = true);
    final result = widget.onConfirmSmartTimetableWithDrafts != null
        ? await widget.onConfirmSmartTimetableWithDrafts!(
            proposal.proposedSessions,
            false,
            newSubject: msg.pendingSubjectDraft,
            newTask: msg.pendingTaskDraft,
          )
        : await widget.onConfirmSmartTimetable(
            proposal.proposedSessions,
            false,
          );
    if (!mounted) return;

    setState(() {
      _isSending = false;
      if (result.succeeded) {
        _messages[msgIndex] = msg.copyWith(isConfirmed: true);
      }
      _messages.add(
        AiChatMessage(
          id: 'confirm_${DateTime.now().microsecondsSinceEpoch}',
          role: AiChatRole.assistant,
          content: result.succeeded
              ? '✅ ${result.message}'
              : '⚠️ Không thể lưu lịch: ${result.message}',
          createdAt: DateTime.now(),
          isError: !result.succeeded,
        ),
      );
    });
    _scrollToBottom();
  }

  Future<void> _confirmBusyBlock(int msgIndex) async {
    final msg = _messages[msgIndex];
    final draft = msg.busyBlockDraft;
    if (draft == null || msg.isConfirmed || msg.isCancelled) return;

    setState(() => _isSending = true);
    try {
      await widget.onConfirmAddTimeBlock(draft.block);
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _messages[msgIndex] = msg.copyWith(isConfirmed: true);
        _messages.add(
          AiChatMessage(
            id: 'busy_ok_${DateTime.now().microsecondsSinceEpoch}',
            role: AiChatRole.assistant,
            content:
                '✅ Đã lưu khoảng bận **${draft.block.title}** (${draft.block.date}, ${draft.block.startTime}–${draft.block.endTime}). Smart Timetable sẽ tự động tránh khung giờ này.',
            createdAt: DateTime.now(),
          ),
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _messages.add(
          AiChatMessage(
            id: 'busy_err_${DateTime.now().microsecondsSinceEpoch}',
            role: AiChatRole.assistant,
            content: '⚠️ Lỗi khi lưu khoảng bận: $e',
            createdAt: DateTime.now(),
            isError: true,
          ),
        );
      });
    }
    _scrollToBottom();
  }

  void _cancelDraft(int msgIndex) {
    setState(() {
      _messages[msgIndex] = _messages[msgIndex].copyWith(isCancelled: true);
    });
  }

  int? _parseHHmm(String value) {
    final parts = value.split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return h * 60 + m;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ExamPilot AI – Trợ lý học tập'),
        actions: [
          if (_messages.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: 'Xóa đoạn chat',
              onPressed: _isSending ? null : _clearChat,
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty
                ? _buildEmptyState(context)
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(16),
                    itemCount: _messages.length + (_isSending ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _messages.length) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                              SizedBox(width: 10),
                              Text('Đang phân tích yêu cầu và sắp xếp lịch học...'),
                            ],
                          ),
                        );
                      }
                      return _buildMessageBubble(context, index);
                    },
                  ),
          ),
          _buildInputBar(context),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.primaryContainerColor,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.auto_awesome_rounded,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Xin chào! Mình là ExamPilot AI',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: context.textPrimaryColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Mình giúp bạn tra cứu công việc chưa xong, lịch học, mục tiêu tuần, thêm khoảng bận cá nhân và tạo đề xuất Smart Timetable (luôn chờ bạn xác nhận trước khi lưu).',
                style: TextStyle(
                  fontSize: 13,
                  color: context.textSecondaryColor,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Gợi ý nhanh',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: context.textSecondaryColor,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: AiAssistantConfig.quickSuggestions.map((prompt) {
            return ActionChip(
              label: Text(prompt, style: const TextStyle(fontSize: 12)),
              onPressed: () => _sendText(prompt),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildMessageBubble(BuildContext context, int index) {
    final msg = _messages[index];
    final isUser = msg.role == AiChatRole.user;

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.86,
        ),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isUser
              ? AppColors.primary
              : msg.isError
                  ? AppColors.error.withValues(alpha: 0.08)
                  : context.surfaceColor,
          borderRadius: BorderRadius.circular(14),
          border: isUser
              ? null
              : Border.all(
                  color: msg.isError
                      ? AppColors.error.withValues(alpha: 0.4)
                      : context.borderColor,
                ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AiMarkdownText(
              data: msg.content,
              baseStyle: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: isUser ? Colors.white : context.textPrimaryColor,
              ),
            ),
            if (msg.proposal != null)
              AiProposalCard(
                proposal: msg.proposal!,
                pendingSubjectDraft: msg.pendingSubjectDraft,
                pendingTaskDraft: msg.pendingTaskDraft,
                isConfirmed: msg.isConfirmed,
                isCancelled: msg.isCancelled,
                isBusy: _isSending,
                onDeleteSession: (sIdx) => _deleteProposalSession(index, sIdx),
                onEditSession: (sIdx) => _editProposalSession(index, sIdx),
                onRegenerate: () => _regenerateProposal(index),
                onConfirm: () => _confirmProposal(index),
                onCancel: () => _cancelDraft(index),
              ),
            if (msg.busyBlockDraft != null)
              AiBusyBlockCard(
                draft: msg.busyBlockDraft!,
                isConfirmed: msg.isConfirmed,
                isCancelled: msg.isCancelled,
                isBusy: _isSending,
                onConfirm: () => _confirmBusyBlock(index),
                onCancel: () => _cancelDraft(index),
              ),
            if (msg.isError && !isUser) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed:
                      _isSending ? null : () => _retryFromErrorBubble(index),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Thử lại'),
                ),
              ),
            ],
            if (msg.suggestedReplies.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: msg.suggestedReplies.map((r) {
                  return ActionChip(
                    label: Text(r, style: const TextStyle(fontSize: 11)),
                    onPressed: _isSending ? null : () => _sendText(r),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInputBar(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: BoxDecoration(
          color: context.surfaceColor,
          border: Border(top: BorderSide(color: context.borderColor)),
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _inputController,
                enabled: !_isSending,
                minLines: 1,
                maxLines: 3,
                maxLength: AiAssistantConfig.maxUserMessageChars,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendText(),
                decoration: InputDecoration(
                  hintText: 'Hỏi về lịch học, deadline hoặc lập kế hoạch...',
                  counterText: '',
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _isSending ? null : () => _sendText(),
              icon: const Icon(Icons.send_rounded),
              tooltip: 'Gửi',
            ),
          ],
        ),
      ),
    );
  }
}
