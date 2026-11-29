import 'package:flutter/material.dart';

import '../models/ai_subject_model.dart';
import '../models/subject.dart';
import '../services/ai/timetable_ai_service.dart';
import '../services/device_identity_service.dart';
import '../services/image_timetable_importer.dart';
import '../theme/app_colors.dart';

/// Hộp thoại Nhập danh sách môn học từ ảnh bằng Gemini Vision & Supabase Edge Functions (Phase 7B.1)
/// Bóc tách CHỈ tên các môn học từ chương trình đào tạo, phiếu đăng ký môn, bảng điểm,
/// tự động lọc bỏ mã môn, số tín chỉ, giảng viên, và phát hiện các môn đã có trong hệ thống.
class ImageSubjectImportDialog extends StatefulWidget {
  final List<Subject> existingSubjects;
  final TimetableImagePicker? imagePicker;
  final TimetableAiService? aiService;
  final Future<void> Function(List<Subject> newSubjects) onImportSubjects;

  const ImageSubjectImportDialog({
    super.key,
    required this.existingSubjects,
    this.imagePicker,
    this.aiService,
    required this.onImportSubjects,
  });

  @override
  State<ImageSubjectImportDialog> createState() =>
      _ImageSubjectImportDialogState();
}

class _ImageSubjectImportDialogState extends State<ImageSubjectImportDialog> {
  late final TimetableImagePicker _imagePicker;
  late final TimetableAiService _aiService;

  TimetableImage? _selectedImage;
  bool _isAnalyzing = false;
  String? _errorMessage;
  String? _errorCode;
  bool _showImagePreview = false;
  bool _hasAnalyzed = false;

  // Hạn mức AI hàng ngày của thiết bị
  int? _remainingDailyQuota;
  int _totalDailyLimit = 2;
  String? _quotaResetAt;

  // Danh sách các môn học đang chỉnh sửa
  final List<AiSubjectItem> _subjectItems = [];

  // Bảng màu cho môn học mới
  static const List<Color> _palette = [
    Color(0xFF3B5BDB), // Indigo
    Color(0xFF0284C7), // Sky Blue
    Color(0xFF009688), // Teal
    Color(0xFFD97706), // Amber
    Color(0xFFE11D48), // Rose
    Color(0xFF7C3AED), // Purple
  ];

  static const List<IconData> _icons = [
    Icons.menu_book_rounded,
    Icons.code_rounded,
    Icons.functions_rounded,
    Icons.storage_rounded,
    Icons.language_rounded,
    Icons.science_rounded,
  ];

  @override
  void initState() {
    super.initState();
    _imagePicker = widget.imagePicker ?? DeviceTimetableImagePicker();
    _aiService = widget.aiService ?? SupabaseTimetableAiService();
    _loadQuotaInfo();
  }

  Future<void> _loadQuotaInfo() async {
    try {
      final quota = await _aiService.getQuotaInfo();
      if (!mounted) return;
      setState(() {
        _remainingDailyQuota =
            (quota['remaining_daily'] ?? quota['remainingDaily'] as num?)?.toInt() ?? 2;
        _totalDailyLimit =
            (quota['total_daily_limit'] ?? quota['totalDailyLimit'] as num?)?.toInt() ?? 2;
        _quotaResetAt = (quota['reset_at'] ?? quota['resetAt'])?.toString();
      });
    } catch (_) {}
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
        _subjectItems.clear();
      });

      // Tự động phân tích ngay sau khi chọn ảnh
      await _analyzeSubjectImage();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Không thể mở ảnh từ thiết bị: $e';
      });
    }
  }

  bool _isNameDuplicate(String name) {
    final clean = name.trim().toLowerCase();
    if (clean.isEmpty) return false;
    return widget.existingSubjects.any(
      (s) => s.name.trim().toLowerCase() == clean,
    );
  }

  Future<void> _analyzeSubjectImage() async {
    if (_selectedImage == null) return;

    setState(() {
      _isAnalyzing = true;
      _errorMessage = null;
      _errorCode = null;
    });

    try {
      final result = await _aiService.analyzeSubjectListImage(
        imageBytes: _selectedImage!.bytes,
        mimeType: _selectedImage!.mimeType,
      );

      if (!mounted) return;

      setState(() {
        _isAnalyzing = false;
        _hasAnalyzed = true;
        if (result.remainingDaily != null) {
          _remainingDailyQuota = result.remainingDaily;
        }
        if (result.totalDailyLimit != null) {
          _totalDailyLimit = result.totalDailyLimit!;
        }
        if (result.resetAt != null) {
          _quotaResetAt = result.resetAt;
        }

        if (result.success && result.subjects.isNotEmpty) {
          _subjectItems.clear();
          for (final s in result.subjects) {
            final isDup = _isNameDuplicate(s.name);
            _subjectItems.add(
              s.copyWith(
                isDuplicate: isDup,
                isSelected: !isDup, // Mặc định bỏ chọn các môn đã có
              ),
            );
          }
        } else if (result.success && result.subjects.isEmpty) {
          _errorMessage =
              'Không tìm thấy danh sách môn học nào trong hình ảnh. Bạn có thể thêm thủ công bên dưới.';
        } else {
          _errorMessage =
              result.message ?? 'Không thể phân tích danh sách môn học.';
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

  void _addManualSubject() {
    setState(() {
      _subjectItems.add(
        const AiSubjectItem(
          name: '',
          isSelected: true,
          isDuplicate: false,
        ),
      );
    });
  }

  void _removeSubject(int index) {
    setState(() {
      _subjectItems.removeAt(index);
    });
  }

  void _updateSubject(int index, AiSubjectItem updated) {
    setState(() {
      final isDup = _isNameDuplicate(updated.name);
      _subjectItems[index] = updated.copyWith(isDuplicate: isDup);
    });
  }

  Future<void> _confirmAndSave() async {
    final selected = _subjectItems
        .where((s) => s.isSelected && s.name.trim().isNotEmpty)
        .toList();

    if (selected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vui lòng chọn ít nhất một môn học hợp lệ để thêm.')),
      );
      return;
    }

    final newSubjects = <Subject>[];
    final existingCount = widget.existingSubjects.length;

    for (int i = 0; i < selected.length; i++) {
      final item = selected[i];
      final color = _palette[(existingCount + i) % _palette.length];
      final icon = _icons[(existingCount + i) % _icons.length];

      newSubjects.add(
        Subject(
          id: DeviceIdentityService.generateUuidV4(),
          name: item.name.trim(),
          description: 'Môn học từ ảnh',
          color: color,
          icon: icon,
        ),
      );
    }

    try {
      await widget.onImportSubjects(newSubjects);

      if (!mounted) return;
      Navigator.of(context).pop();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã thêm thành công ${newSubjects.length} môn học mới!'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Lỗi khi lưu môn học: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void _showQuotaInfoDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.shield_outlined, color: AppColors.primary, size: 22),
            SizedBox(width: 8),
            Text('Hạn mức AI Gemini', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Thiết bị của bạn còn ${_remainingDailyQuota ?? 2}/$_totalDailyLimit lượt phân tích AI miễn phí trong ngày.',
              style: const TextStyle(fontSize: 14, height: 1.4),
            ),
            if (_quotaResetAt != null) ...[
              const SizedBox(height: 6),
              Text(
                'Thời gian làm mới tiếp theo: $_quotaResetAt',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
            const SizedBox(height: 10),
            const Text(
              'Hạn mức được làm mới tự động mỗi ngày (00:00 UTC) nhằm đảm bảo hệ thống vận hành ổn định và tiết kiệm tài nguyên.',
              style: TextStyle(fontSize: 13, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Đã hiểu'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = Theme.of(context).primaryColor;
    final selectedCount = _subjectItems.where((s) => s.isSelected && s.name.trim().isNotEmpty).length;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Container(
        width: 600,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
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
                    color: AppColors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.school_rounded,
                    color: AppColors.primary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Nhập môn học từ ảnh',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        'Gemini AI chỉ trích xuất tên môn học',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ],
                  ),
                ),

                // QUOTA CHIP
                GestureDetector(
                  onTap: _showQuotaInfoDialog,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: (_remainingDailyQuota ?? 2) > 0
                          ? Colors.green.withValues(alpha: 0.12)
                          : Colors.red.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: (_remainingDailyQuota ?? 2) > 0 ? Colors.green : Colors.red,
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.bolt_rounded,
                          size: 14,
                          color: (_remainingDailyQuota ?? 2) > 0 ? Colors.green : Colors.red,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'AI: ${_remainingDailyQuota ?? 2}/$_totalDailyLimit lượt',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: (_remainingDailyQuota ?? 2) > 0 ? Colors.green : Colors.red,
                          ),
                        ),
                      ],
                    ),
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

            // NỘI DUNG SCROLLABLE
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // KHU VỰC CHỌN ẢNH
                    if (_selectedImage == null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 16),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.grey[850] : Colors.grey[100],
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
                          ),
                        ),
                        child: Column(
                          children: [
                            const Icon(
                              Icons.document_scanner_rounded,
                              size: 46,
                              color: AppColors.primary,
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'Chụp hoặc chọn ảnh danh sách môn học',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Chấp nhận ảnh chụp chương trình đào tạo, phiếu đăng ký môn, bảng điểm (JPG, PNG, WEBP tối đa 8MB).',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12, color: Colors.grey),
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              alignment: WrapAlignment.center,
                              children: [
                                OutlinedButton.icon(
                                  key: const ValueKey('pick_camera_subject_button'),
                                  onPressed: () => _pickImage(TimetableImageSource.camera),
                                  icon: const Icon(Icons.camera_alt_rounded, size: 18),
                                  label: const Text('Chụp từ Camera'),
                                ),
                                FilledButton.icon(
                                  key: const ValueKey('pick_gallery_subject_button'),
                                  onPressed: () => _pickImage(TimetableImageSource.gallery),
                                  icon: const Icon(Icons.photo_library_rounded, size: 18),
                                  label: const Text('Chọn từ Thư viện'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      // ĐÃ CHỌN ẢNH
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.grey[850] : Colors.grey[100],
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.image_outlined, size: 20, color: AppColors.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _selectedImage!.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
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
                              onPressed: () => _pickImage(TimetableImageSource.gallery),
                            ),
                          ],
                        ),
                      ),
                      if (_showImagePreview) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            constraints: const BoxConstraints(maxHeight: 200),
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

                    // ĐANG PHÂN TÍCH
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
                              child: CircularProgressIndicator(strokeWidth: 2.8),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Gemini AI đang nhận diện danh sách môn học...',
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Đang lọc bỏ mã môn, số tín chỉ và thông tin rác...',
                              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // BÁO LỖI
                    if (_errorMessage != null && !_isAnalyzing) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.error_outline_rounded, color: Colors.red, size: 20),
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
                            if (_errorCode == 'RATE_LIMITED' || _errorCode == 'QUOTA_EXCEEDED') ...[
                              const SizedBox(height: 6),
                              const Text(
                                'Bạn đã hết lượt gọi AI miễn phí hôm nay. Bạn vẫn có thể thêm môn học thủ công bằng nút bên dưới.',
                                style: TextStyle(fontSize: 12, color: Colors.redAccent),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (_selectedImage != null)
                                  TextButton.icon(
                                    onPressed: _analyzeSubjectImage,
                                    icon: const Icon(Icons.refresh_rounded, size: 16),
                                    label: const Text('Thử lại AI', style: TextStyle(fontSize: 12)),
                                  ),
                                TextButton.icon(
                                  onPressed: _addManualSubject,
                                  icon: const Icon(Icons.add_rounded, size: 16),
                                  label: const Text('Thêm thủ công', style: TextStyle(fontSize: 12)),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // DANH SÁCH MÔN HỌC BÓC TÁCH ĐƯỢC
                    if (_subjectItems.isNotEmpty) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              'Các môn nhận diện được (${_subjectItems.length}):',
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Row(
                            children: [
                              TextButton(
                                onPressed: () {
                                  setState(() {
                                    final allSelected = _subjectItems.every((s) => s.isSelected);
                                    for (int i = 0; i < _subjectItems.length; i++) {
                                      _subjectItems[i] = _subjectItems[i].copyWith(isSelected: !allSelected);
                                    }
                                  });
                                },
                                child: Text(
                                  _subjectItems.every((s) => s.isSelected)
                                      ? 'Bỏ chọn hết'
                                      : 'Chọn tất cả',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Thêm dòng môn học',
                                icon: const Icon(Icons.add_circle_outline_rounded, color: AppColors.primary),
                                onPressed: _addManualSubject,
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),

                      ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _subjectItems.length,
                        itemBuilder: (ctx, index) {
                          return _buildSubjectRow(context, index);
                        },
                      ),
                    ] else if (_hasAnalyzed && !_isAnalyzing && _errorMessage == null) ...[
                      Center(
                        child: Column(
                          children: [
                            const Text(
                              'Chưa có môn học nào.',
                              style: TextStyle(fontSize: 13, color: Colors.grey),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed: _addManualSubject,
                              icon: const Icon(Icons.add_rounded, size: 16),
                              label: const Text('Thêm môn thủ công'),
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

            // FOOTER BUTTONS
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Hủy bỏ'),
                ),
                FilledButton.icon(
                  key: const ValueKey('save_subject_import_button'),
                  onPressed: selectedCount > 0 && !_isAnalyzing ? _confirmAndSave : null,
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: Text('Thêm $selectedCount môn học'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSubjectRow(BuildContext context, int index) {
    final item = _subjectItems[index];
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[900] : Colors.grey[50],
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: item.isDuplicate
              ? Colors.amber.withValues(alpha: 0.5)
              : (isDark ? Colors.grey[800]! : Colors.grey[300]!),
        ),
      ),
      child: Row(
        children: [
          Checkbox(
            value: item.isSelected,
            onChanged: (val) {
              _updateSubject(index, item.copyWith(isSelected: val ?? false));
            },
          ),
          Expanded(
            child: TextFormField(
              initialValue: item.name,
              decoration: const InputDecoration(
                hintText: 'Tên môn học...',
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              ),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              onChanged: (val) {
                _updateSubject(index, item.copyWith(name: val));
              },
            ),
          ),
          if (item.isDuplicate) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text(
                'Đã có',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.amber,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          IconButton(
            tooltip: 'Xóa dòng này',
            icon: const Icon(Icons.delete_outline_rounded, color: Colors.red, size: 20),
            onPressed: () => _removeSubject(index),
          ),
        ],
      ),
    );
  }
}
