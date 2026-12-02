import 'package:flutter/material.dart';

import '../models/ai_exam_model.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/subject.dart';
import '../services/ai/timetable_ai_service.dart';
import '../services/device_identity_service.dart';
import '../services/image_timetable_importer.dart';
import '../theme/app_colors.dart';

/// Hộp thoại Nhập lịch thi từ ảnh bằng Gemini Vision & Supabase Edge Functions (Phase 7B.1)
/// Cho phép sinh viên chụp ảnh hoặc chọn ảnh lịch thi / thông báo thi từ thư viện,
/// Gemini AI bóc tách môn thi, ngày thi, giờ thi, phòng thi và hình thức thi.
/// Người dùng được xem trước, chỉnh sửa từng buổi thi trước khi xác nhận lưu vào Lịch cá nhân.
class ImageExamImportDialog extends StatefulWidget {
  final List<Subject> subjects;
  final TimetableImagePicker? imagePicker;
  final TimetableAiService? aiService;
  final Future<void> Function({
    required List<ClassScheduleOccurrence> occurrences,
    required List<Subject> newSubjects,
  })
  onImportOccurrences;

  const ImageExamImportDialog({
    super.key,
    required this.subjects,
    this.imagePicker,
    this.aiService,
    required this.onImportOccurrences,
  });

  @override
  State<ImageExamImportDialog> createState() => _ImageExamImportDialogState();
}

class _ImageExamImportDialogState extends State<ImageExamImportDialog> {
  late final TimetableImagePicker _imagePicker;
  late final TimetableAiService _aiService;

  TimetableImage? _selectedImage;
  bool _isAnalyzing = false;
  String? _errorMessage;
  String? _errorCode;
  bool _showImagePreview = false;
  bool _hasAnalyzed = false;

  // Danh sách các dòng lịch thi đang chỉnh sửa
  final List<AiExamScheduleItem> _examItems = [];

  // Bảng màu cho môn học mới
  static const List<Color> _palette = [
    Color(0xFF3B5BDB),
    Color(0xFF0284C7),
    Color(0xFFD97706),
    Color(0xFF10B981),
    Color(0xFF8B5CF6),
    Color(0xFFEC4899),
  ];

  @override
  void initState() {
    super.initState();
    _imagePicker = widget.imagePicker ?? DeviceTimetableImagePicker();
    _aiService = widget.aiService ?? SupabaseTimetableAiService();
  }

  Future<void> _pickImage(TimetableImageSource source) async {
    try {
      final img = await _imagePicker.pickImage(source: source);
      if (img == null || !mounted) return;

      setState(() {
        _selectedImage = img;
        _errorMessage = null;
        _errorCode = null;
        _hasAnalyzed = false;
        _examItems.clear();
      });

      // Tự động phân tích ngay sau khi chọn ảnh
      await _analyzeExamImage();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Không thể mở ảnh từ thiết bị: $e';
      });
    }
  }

  Future<void> _analyzeExamImage() async {
    if (_selectedImage == null) return;

    setState(() {
      _isAnalyzing = true;
      _errorMessage = null;
      _errorCode = null;
    });

    try {
      final result = await _aiService.analyzeExamScheduleImage(
        imageBytes: _selectedImage!.bytes,
        mimeType: _selectedImage!.mimeType,
      );

      if (!mounted) return;

      setState(() {
        _isAnalyzing = false;
        _hasAnalyzed = true;

        if (result.success && result.exams.isNotEmpty) {
          _examItems.clear();
          _examItems.addAll(result.exams);
        } else if (result.success && result.exams.isEmpty) {
          _errorMessage =
              'Không tìm thấy thông tin lịch thi nào trong hình ảnh. Bạn có thể thêm thủ công bên dưới.';
        } else {
          _errorMessage = result.message ?? 'Không thể phân tích ảnh lịch thi.';
          _errorCode = result.errorCode;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        _errorMessage = 'Đã xảy ra sự cố khi gọi AI: $e';
      });
    }
  }

  void _addManualExamItem() {
    setState(() {
      final now = DateTime.now();
      final dateStr =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      _examItems.add(
        AiExamScheduleItem(
          subjectName: '',
          examDate: dateStr,
          startTime: '07:30',
          endTime: '09:30',
          location: '',
          format: 'Tự luận',
          needsReview: true,
          reviewReasons: const ['Nhập thủ công'],
        ),
      );
    });
  }

  void _removeExamItem(int index) {
    setState(() {
      _examItems.removeAt(index);
    });
  }

  void _updateExamItem(int index, AiExamScheduleItem updated) {
    setState(() {
      _examItems[index] = updated;
    });
  }

  Future<void> _selectDateForItem(BuildContext context, int index) async {
    final current = _examItems[index];
    DateTime initial = DateTime.now();
    if (current.examDate.isNotEmpty) {
      final parts = current.examDate.split('-');
      if (parts.length == 3) {
        final y = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final d = int.tryParse(parts[2]);
        if (y != null && m != null && d != null) {
          initial = DateTime(y, m, d);
        }
      }
    }

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      locale: const Locale('vi', 'VN'),
    );

    if (picked != null) {
      final formatted =
          '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
      _updateExamItem(
        index,
        current.copyWith(
          examDate: formatted,
          needsReview: formatted.isEmpty || current.startTime.isEmpty,
        ),
      );
    }
  }

  Future<void> _selectTimeForItem(
    BuildContext context,
    int index, {
    required bool isStart,
  }) async {
    final current = _examItems[index];
    final timeStr = isStart ? current.startTime : (current.endTime ?? '');
    TimeOfDay initial = const TimeOfDay(hour: 7, minute: 30);
    if (timeStr.isNotEmpty) {
      final parts = timeStr.split(':');
      if (parts.length >= 2) {
        final h = int.tryParse(parts[0]) ?? 7;
        final m = int.tryParse(parts[1]) ?? 0;
        initial = TimeOfDay(hour: h, minute: m);
      }
    }

    final picked = await showTimePicker(context: context, initialTime: initial);

    if (picked != null) {
      final formatted =
          '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
      if (isStart) {
        _updateExamItem(
          index,
          current.copyWith(
            startTime: formatted,
            needsReview: current.examDate.isEmpty || formatted.isEmpty,
          ),
        );
      } else {
        _updateExamItem(index, current.copyWith(endTime: formatted));
      }
    }
  }

  bool get _hasInvalidSelectedItems {
    final selected = _examItems.where((e) => e.isSelected);
    for (final e in selected) {
      if (e.subjectName.trim().isEmpty ||
          e.examDate.trim().isEmpty ||
          e.startTime.trim().isEmpty) {
        return true;
      }
    }
    return false;
  }

  Future<void> _confirmAndSave() async {
    final selected = _examItems.where((e) => e.isSelected).toList();
    if (selected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vui lòng chọn ít nhất một buổi thi để lưu.'),
        ),
      );
      return;
    }

    if (_hasInvalidSelectedItems) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Một số buổi thi được chọn đang thiếu tên môn, ngày thi hoặc giờ thi. Vui lòng kiểm tra lại.',
          ),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    // Đối chiếu môn học và gom danh sách lưu
    final existingSubjects = List<Subject>.from(widget.subjects);
    final newSubjects = <Subject>[];
    final occurrences = <ClassScheduleOccurrence>[];

    for (int i = 0; i < selected.length; i++) {
      final item = selected[i];
      final trimmedName = item.subjectName.trim();

      // Tìm môn học đã có theo tên
      Subject? matchedSubject;
      for (final s in existingSubjects) {
        if (s.name.trim().toLowerCase() == trimmedName.toLowerCase()) {
          matchedSubject = s;
          break;
        }
      }

      // Nếu chưa có môn, tạo môn mới
      if (matchedSubject == null) {
        final newColor =
            _palette[(existingSubjects.length + newSubjects.length) %
                _palette.length];
        final newSub = Subject(
          id: DeviceIdentityService.generateUuidV4(),
          name: trimmedName,
          description: 'Môn học từ lịch thi',
          color: newColor,
          icon: Icons.school_rounded,
        );
        newSubjects.add(newSub);
        existingSubjects.add(newSub);
        matchedSubject = newSub;
      }

      // Xây dựng ghi chú hình thức thi
      String combinedNotes = '';
      if (item.format != null && item.format!.trim().isNotEmpty) {
        combinedNotes = '[Hình thức: ${item.format!.trim()}]';
      }
      if (item.notes != null && item.notes!.trim().isNotEmpty) {
        combinedNotes = combinedNotes.isNotEmpty
            ? '$combinedNotes ${item.notes!.trim()}'
            : item.notes!.trim();
      }

      final nowIso = DateTime.now().toIso8601String();
      occurrences.add(
        ClassScheduleOccurrence(
          id: DeviceIdentityService.generateUuidV4(),
          scheduleId: null, // Không gắn với TKB cố định
          subjectId: matchedSubject.id,
          subjectName: matchedSubject.name,
          classDate: item.examDate.trim(),
          startTime: item.startTime.trim(),
          endTime: item.endTime?.trim() ?? '',
          location: item.location?.trim() ?? '',
          teacher: '',
          notes: combinedNotes,
          source: 'exam', // Nhãn phân biệt lịch thi
          status: 'scheduled',
          createdAt: nowIso,
          updatedAt: nowIso,
        ),
      );
    }

    try {
      await widget.onImportOccurrences(
        occurrences: occurrences,
        newSubjects: newSubjects,
      );

      if (!mounted) return;
      Navigator.of(context).pop();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã lưu thành công ${occurrences.length} lịch thi vào Lịch cá nhân!',
          ),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Lỗi khi lưu lịch thi: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = Theme.of(context).primaryColor;
    final selectedCount = _examItems.where((e) => e.isSelected).length;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Container(
        width: 650,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // HEADER
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.assignment_turned_in_rounded,
                    color: Colors.amber,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Nhập lịch thi từ ảnh',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'Trích xuất tự động bằng Gemma 4 31B AI',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ],
                  ),
                ),

                const SizedBox(width: 6),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
            const Divider(height: 20),

            // NỘI DUNG CHÍNH (SCROLLABLE)
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // KHU VỰC CHỌN ẢNH NẾU CHƯA CÓ HOẶC CẦN ĐỔI
                    if (_selectedImage == null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: 28,
                          horizontal: 16,
                        ),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.grey[850] : Colors.grey[100],
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isDark
                                ? Colors.grey[700]!
                                : Colors.grey[300]!,
                            style: BorderStyle.solid,
                          ),
                        ),
                        child: Column(
                          children: [
                            const Icon(
                              Icons.document_scanner_rounded,
                              size: 48,
                              color: Colors.amber,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Chụp hoặc chọn ảnh lịch thi',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Chấp nhận ảnh giấy báo thi, thông báo lịch thi cổng đào tạo (JPG, PNG, WEBP tối đa 8MB).',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              alignment: WrapAlignment.center,
                              children: [
                                OutlinedButton.icon(
                                  key: const ValueKey(
                                    'pick_camera_exam_button',
                                  ),
                                  onPressed: () =>
                                      _pickImage(TimetableImageSource.camera),
                                  icon: const Icon(
                                    Icons.camera_alt_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Chụp từ Camera'),
                                ),
                                FilledButton.icon(
                                  key: const ValueKey(
                                    'pick_gallery_exam_button',
                                  ),
                                  onPressed: () =>
                                      _pickImage(TimetableImageSource.gallery),
                                  icon: const Icon(
                                    Icons.photo_library_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Chọn từ Thư viện'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      // ĐÃ CHỌN ẢNH: HIỂN THỊ THANH ĐIỀU HƯỚNG ẢNH
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.grey[850] : Colors.grey[100],
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark
                                ? Colors.grey[700]!
                                : Colors.grey[300]!,
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.image_outlined,
                              size: 20,
                              color: Colors.amber,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _selectedImage!.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                setState(() {
                                  _showImagePreview = !_showImagePreview;
                                });
                              },
                              icon: Icon(
                                _showImagePreview
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                size: 16,
                              ),
                              label: Text(
                                _showImagePreview ? 'Ẩn ảnh' : 'Xem ảnh',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Chọn ảnh khác',
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              onPressed: () =>
                                  _pickImage(TimetableImageSource.gallery),
                            ),
                          ],
                        ),
                      ),
                      if (_showImagePreview) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            constraints: const BoxConstraints(maxHeight: 220),
                            width: double.infinity,
                            color: Colors.black12,
                            child: Image.memory(
                              _selectedImage!.bytes,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      ],
                    ],

                    const SizedBox(height: 12),

                    // TRẠNG THÁI ĐANG PHÂN TÍCH
                    if (_isAnalyzing) ...[
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: primaryColor.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          children: [
                            const SizedBox(
                              width: 28,
                              height: 28,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.8,
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Gemma AI đang phân tích lịch thi...',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Đang bóc tách môn thi, ngày thi, giờ thi và phòng thi...',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey[600],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // THÔNG BÁO LỖI NẾU CÓ
                    if (_errorMessage != null && !_isAnalyzing) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.red.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: Colors.red,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _errorMessage!,
                                    style: const TextStyle(
                                      color: Colors.red,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (_errorCode == 'RATE_LIMITED' ||
                                _errorCode == 'QUOTA_EXCEEDED') ...[
                              const SizedBox(height: 6),
                              const Text(
                                'Bạn đã hết lượt gọi AI miễn phí hôm nay. Bạn vẫn có thể thêm lịch thi thủ công bằng nút bên dưới.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.redAccent,
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (_selectedImage != null)
                                  TextButton.icon(
                                    onPressed: _analyzeExamImage,
                                    icon: const Icon(
                                      Icons.refresh_rounded,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Thử lại AI',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                  ),
                                TextButton.icon(
                                  onPressed: _addManualExamItem,
                                  icon: const Icon(Icons.add_rounded, size: 16),
                                  label: const Text(
                                    'Thêm thủ công',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // DANH SÁCH CÁC BUỔI THI ĐÃ TRÍCH XUẤT ĐỂ XEM TRƯỚC VÀ CHỈNH SỬA
                    if (_examItems.isNotEmpty) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              'Danh sách buổi thi (${_examItems.length} môn):',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Row(
                            children: [
                              TextButton(
                                onPressed: () {
                                  setState(() {
                                    final allSelected = _examItems.every(
                                      (e) => e.isSelected,
                                    );
                                    for (
                                      int i = 0;
                                      i < _examItems.length;
                                      i++
                                    ) {
                                      _examItems[i] = _examItems[i].copyWith(
                                        isSelected: !allSelected,
                                      );
                                    }
                                  });
                                },
                                child: Text(
                                  _examItems.every((e) => e.isSelected)
                                      ? 'Bỏ chọn hết'
                                      : 'Chọn tất cả',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Thêm buổi thi thủ công',
                                icon: const Icon(
                                  Icons.add_circle_outline_rounded,
                                  color: AppColors.primary,
                                ),
                                onPressed: _addManualExamItem,
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),

                      // CẢNH BÁO NẾU DỮ LIỆU ĐANG THIẾU
                      if (_hasInvalidSelectedItems) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.orange.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.orange.withValues(alpha: 0.4),
                            ),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                color: Colors.orange,
                                size: 18,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Một số mục được chọn còn thiếu tên môn, ngày thi hoặc giờ thi. Hãy bấm vào để bổ sung.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.orange,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _examItems.length,
                        itemBuilder: (ctx, index) {
                          return _buildExamCard(context, index);
                        },
                      ),
                    ] else if (_hasAnalyzed &&
                        !_isAnalyzing &&
                        _errorMessage == null) ...[
                      Center(
                        child: Column(
                          children: [
                            const Text(
                              'Chưa có buổi thi nào.',
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.grey,
                              ),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed: _addManualExamItem,
                              icon: const Icon(Icons.add_rounded, size: 16),
                              label: const Text('Thêm buổi thi thủ công'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),

            // FOOTER NÚT HÀNH ĐỘNG
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Hủy bỏ'),
                ),
                FilledButton.icon(
                  key: const ValueKey('save_exam_import_button'),
                  onPressed:
                      _examItems.any((e) => e.isSelected) && !_isAnalyzing
                      ? _confirmAndSave
                      : null,
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: Text('Lưu $selectedCount lịch thi'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.amber[800],
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExamCard(BuildContext context, int index) {
    final item = _examItems[index];
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasIssue = item.needsReview || !item.isValid;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: hasIssue
              ? Colors.orange.withValues(alpha: 0.6)
              : (isDark ? Colors.grey[800]! : Colors.grey[300]!),
          width: hasIssue ? 1.5 : 1,
        ),
      ),
      color: isDark ? Colors.grey[900] : Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // DÒNG 1: Checkbox + Tên môn học + Nút xóa
            Row(
              children: [
                Checkbox(
                  value: item.isSelected,
                  onChanged: (val) {
                    _updateExamItem(
                      index,
                      item.copyWith(isSelected: val ?? false),
                    );
                  },
                ),
                Expanded(
                  child: TextFormField(
                    initialValue: item.subjectName,
                    decoration: InputDecoration(
                      hintText: 'Tên môn thi *',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      errorText: item.subjectName.trim().isEmpty
                          ? 'Bắt buộc'
                          : null,
                    ),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                    onChanged: (val) {
                      _updateExamItem(index, item.copyWith(subjectName: val));
                    },
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Xóa buổi thi này',
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    color: Colors.red,
                    size: 20,
                  ),
                  onPressed: () => _removeExamItem(index),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // DÒNG 2: Ngày thi + Giờ bắt đầu + Giờ kết thúc
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // Ngày thi
                OutlinedButton.icon(
                  onPressed: () => _selectDateForItem(context, index),
                  icon: const Icon(Icons.calendar_today_rounded, size: 14),
                  label: Text(
                    item.examDate.isNotEmpty
                        ? item.examDate
                        : 'Chọn ngày thi *',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: item.examDate.isEmpty ? Colors.red : null,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                ),

                // Giờ bắt đầu
                OutlinedButton.icon(
                  onPressed: () =>
                      _selectTimeForItem(context, index, isStart: true),
                  icon: const Icon(Icons.access_time_rounded, size: 14),
                  label: Text(
                    item.startTime.isNotEmpty
                        ? 'Từ: ${item.startTime}'
                        : 'Giờ bắt đầu *',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: item.startTime.isEmpty ? Colors.red : null,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                ),

                // Giờ kết thúc (tùy chọn)
                OutlinedButton.icon(
                  onPressed: () =>
                      _selectTimeForItem(context, index, isStart: false),
                  icon: const Icon(Icons.timer_off_outlined, size: 14),
                  label: Text(
                    (item.endTime != null && item.endTime!.isNotEmpty)
                        ? 'Đến: ${item.endTime}'
                        : 'Giờ kết thúc',
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // DÒNG 3: Phòng thi + Hình thức thi + Ghi chú
            Row(
              children: [
                // Phòng thi
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    initialValue: item.location ?? '',
                    decoration: InputDecoration(
                      hintText: 'Phòng thi',
                      isDense: true,
                      prefixIcon: const Icon(
                        Icons.location_on_outlined,
                        size: 16,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (val) {
                      _updateExamItem(index, item.copyWith(location: val));
                    },
                  ),
                ),
                const SizedBox(width: 6),

                // Hình thức thi
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    initialValue: item.format ?? '',
                    decoration: InputDecoration(
                      hintText: 'Hình thức (Tự luận...)',
                      isDense: true,
                      prefixIcon: const Icon(Icons.edit_note_rounded, size: 16),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (val) {
                      _updateExamItem(index, item.copyWith(format: val));
                    },
                  ),
                ),
                const SizedBox(width: 6),

                // Ghi chú
                Expanded(
                  flex: 4,
                  child: TextFormField(
                    initialValue: item.notes ?? '',
                    decoration: InputDecoration(
                      hintText: 'Ghi chú, SBD...',
                      isDense: true,
                      prefixIcon: const Icon(Icons.note_alt_outlined, size: 16),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (val) {
                      _updateExamItem(index, item.copyWith(notes: val));
                    },
                  ),
                ),
              ],
            ),

            // Cảnh báo needsReview
            if (item.needsReview && item.reviewReasons.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(
                    Icons.info_outline_rounded,
                    color: Colors.orange,
                    size: 14,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Lưu ý: ${item.reviewReasons.join(", ")}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.orange,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
