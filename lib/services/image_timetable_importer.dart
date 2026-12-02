import 'dart:io' as io;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../models/class_schedule.dart';
import '../models/subject.dart';
import '../models/timetable_import_model.dart';
import 'class_period_time_mapper.dart';
import 'ocr/ocr_recognizer_platform.dart';

/// Dữ liệu hình ảnh thời khóa biểu được chọn từ thiết bị
class TimetableImage {
  final String name;
  final Uint8List bytes;
  final String? path;

  const TimetableImage({required this.name, required this.bytes, this.path});

  double get sizeInKb => bytes.lengthInBytes / 1024.0;
  double get sizeInMb => sizeInKb / 1024.0;

  String get mimeType {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.heic')) return 'image/heic';
    return 'image/jpeg';
  }
}

/// Dòng chữ trong một khối chữ OCR kèm tọa độ
class OcrTextLine {
  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  const OcrTextLine({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  double get width => right - left;
  double get height => bottom - top;
}

/// Khối chữ OCR kèm tọa độ Bounding Box phục vụ phân tích ma trận/bảng
class OcrTextBlock {
  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final List<OcrTextLine> lines;

  double get width => right - left;
  double get height => bottom - top;
  double get centerX => left + width / 2;
  double get centerY => top + height / 2;

  const OcrTextBlock({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.lines = const [],
  });
}

/// Trạng thái của tiến trình nhận diện OCR
enum OcrEngineStatus {
  /// Chưa xử lý (ảnh mới được chọn)
  idle,

  /// Đang trong quá trình quét và nhận diện ảnh
  processing,

  /// Chưa hỗ trợ nhận diện (ví dụ trên nền tảng Web Preview)
  unsupported,

  /// Đã nhận diện thành công
  success,

  /// Có lỗi trong quá trình xử lý
  error,
}

/// Kết quả đầu ra từ bộ nhận diện văn bản OCR
class OcrRecognitionResult {
  final String rawText;
  final List<String> textBlocks;
  final List<OcrTextBlock> structuredBlocks;
  final bool isSuccess;
  final String? errorMessage;
  final OcrEngineStatus status;

  const OcrRecognitionResult({
    required this.rawText,
    this.textBlocks = const [],
    this.structuredBlocks = const [],
    required this.isSuccess,
    this.errorMessage,
    required this.status,
  });

  /// Khởi tạo trạng thái chưa hỗ trợ nền tảng
  const OcrRecognitionResult.unsupported({
    String message =
        'Google ML Kit On-Device OCR chỉ khả dụng trên thiết bị di động (Android / iOS).',
  }) : rawText = '',
       textBlocks = const [],
       structuredBlocks = const [],
       isSuccess = false,
       errorMessage = message,
       status = OcrEngineStatus.unsupported;

  /// Khởi tạo lỗi
  const OcrRecognitionResult.error(String message)
    : rawText = '',
      textBlocks = const [],
      structuredBlocks = const [],
      isSuccess = false,
      errorMessage = message,
      status = OcrEngineStatus.error;
}

/// Nguồn cấp ảnh: Camera trực tiếp hoặc Thư viện ảnh thiết bị
enum TimetableImageSource { camera, gallery }

// ============================================================================
// 1. GIAO DIỆN CHỌN VÀ QUẢN LÝ ẢNH (IMAGE PICKER ABSTRACTION)
// ============================================================================

abstract class TimetableImagePicker {
  /// Mở trình chọn ảnh từ thiết bị qua Camera hoặc Thư viện ảnh
  Future<TimetableImage?> pickImage({
    TimetableImageSource source = TimetableImageSource.gallery,
  });
}

/// Cài đặt chọn ảnh và chụp ảnh từ thiết bị qua ImagePicker & FilePicker fallback
class DeviceTimetableImagePicker implements TimetableImagePicker {
  final ImagePicker _imagePicker = ImagePicker();

  @override
  Future<TimetableImage?> pickImage({
    TimetableImageSource source = TimetableImageSource.gallery,
  }) async {
    try {
      final imgSource = source == TimetableImageSource.camera
          ? ImageSource.camera
          : ImageSource.gallery;

      final xFile = await _imagePicker.pickImage(
        source: imgSource,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 90,
      );

      if (xFile != null) {
        final bytes = await xFile.readAsBytes();
        if (bytes.isNotEmpty) {
          final timestamp = DateTime.now().millisecondsSinceEpoch;
          final fallbackName = source == TimetableImageSource.camera
              ? 'camera_$timestamp.jpg'
              : 'gallery_$timestamp.jpg';

          return TimetableImage(
            name: xFile.name.isNotEmpty ? xFile.name : fallbackName,
            bytes: bytes,
            path: xFile.path,
          );
        }
      }
    } catch (_) {
      // Khi gặp lỗi với ImagePicker (ví dụ trên môi trường test hoặc thiết bị đặc thù),
      // tiếp tục thử fallback với FilePicker nếu đang chọn từ thư viện.
    }

    if (source == TimetableImageSource.gallery) {
      try {
        final result = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['jpg', 'jpeg', 'png'],
        );

        if (result.isEmpty) return null;

        final file = result.first;
        Uint8List? bytes;
        try {
          bytes = await file.readAsBytes();
        } catch (_) {}

        if ((bytes == null || bytes.isEmpty) && !kIsWeb && file.path != null) {
          final f = io.File(file.path!);
          if (await f.exists()) {
            bytes = await f.readAsBytes();
          }
        }

        if (bytes != null && bytes.isNotEmpty) {
          return TimetableImage(name: file.name, bytes: bytes, path: file.path);
        }
      } catch (_) {}
    }

    return null;
  }
}

// ============================================================================
// 2. GIAO DIỆN NHẬN DIỆN VĂN BẢN (TEXT RECOGNIZER ABSTRACTION)
// ============================================================================

abstract class ImageTextRecognizer {
  /// Tên định danh của bộ nhận diện OCR
  String get engineName;

  /// Động cơ OCR có khả dụng trên thiết bị hiện tại không
  bool get isAvailable;

  /// Nhận diện văn bản từ hình ảnh
  Future<OcrRecognitionResult> recognizeText(TimetableImage image);
}

// ============================================================================
// 3. GIAO DIỆN PHÂN TÍCH VĂN BẢN THỜI KHÓA BIỂU (PARSER ABSTRACTION)
// ============================================================================

abstract class ImageTimetableTextParser {
  /// Phân tích các khối văn bản thô và bounding box từ OCR thành danh sách các mục thời khóa biểu
  List<ImportedScheduleItem> parseTextToSchedules({
    required String rawText,
    required List<String> textBlocks,
    List<OcrTextBlock> structuredBlocks = const [],
    required List<Subject> existingSubjects,
    required List<ClassSchedule> existingSchedules,
  });
}

/// Trình phân tích văn bản thời khóa biểu thông minh kết hợp cả hai cơ chế:
/// 1. Nhóm theo Bounding Box không gian (Spatial Grid/Matrix clustering)
/// 2. Phân tích cụm khối văn bản và Regex chuyên sâu (Card/List parsing)
class PatternBasedTimetableTextParser implements ImageTimetableTextParser {
  // Regex nhận diện khung giờ học chuẩn (ví dụ: "07:00 - 09:30", "7h30 - 9h45", "07h00-09h30", "7h - 9h30")
  static final RegExp _clockTimeRangeRegex = RegExp(
    r'(\d{1,2}(?:[:hH]\d{1,2}|[hH]))\s*[-~–—/đến]+\s*(\d{1,2}(?:[:hH]\d{1,2}|[hH]))',
  );

  // Regex nhận diện tiết học dạng khoảng (ví dụ: "Tiết 1-3", "Tiết 4 - 6", "tiet 7-9", "T. 1-3")
  static final RegExp _lessonPeriodRangeRegex = RegExp(
    r'(?:Tiết|Tiet|T\.)\s*(\d{1,2})\s*[-~–—/đến]+\s*(\d{1,2})',
    caseSensitive: false,
  );

  // Regex nhận diện tiết học đơn hoặc khoảng (ví dụ: "Tiết 1", "Tiết 1-3", "tiet 2")
  static final RegExp _lessonPeriodRegex = RegExp(
    r'(?:Tiết|Tiet|T\.)\s*(\d{1,2})(?:\s*[-~–—/đến]+\s*(\d{1,2}))?',
    caseSensitive: false,
  );

  // Regex nhận diện tiết học trong dấu ngoặc (ví dụ: "(1-4)", "(7-10)")
  static final RegExp _parenthesizedPeriodRegex = RegExp(
    r'\(\s*(\d{1,2})\s*[-~–—/đến]+\s*(\d{1,2})\s*\)',
  );

  static final RegExp _teacherRegex = RegExp(
    r'(?:GV|Giảng\s*viên|Giang\s*vien|ThS|TS|PGS|GS|Thầy|Cô)[:\.\s]+([^\n,;]+)',
    caseSensitive: false,
  );

  static final RegExp _roomRegex = RegExp(
    r'(?:Phòng|Phong|P\.|Room|Lab|Giảng\s*đường)[:\.\s]*([A-Za-z0-9\.\-_]+)',
    caseSensitive: false,
  );

  static final RegExp _onlineRegex = RegExp(
    r'(?:PM|Phần\s*mềm|Hình\s*thức|Meet|Zoom|Teams)[:\.\s]+([^\n]+)',
    caseSensitive: false,
  );

  static final RegExp _hpRegex = RegExp(
    r'(?:HP|Học\s*phần|Tên\s*HP|Môn\s*học|Môn)\s*[:\.\-]\s*([^\n\(\)]+)',
    caseSensitive: false,
  );

  @override
  List<ImportedScheduleItem> parseTextToSchedules({
    required String rawText,
    required List<String> textBlocks,
    List<OcrTextBlock> structuredBlocks = const [],
    required List<Subject> existingSubjects,
    required List<ClassSchedule> existingSchedules,
  }) {
    if (rawText.trim().isEmpty &&
        textBlocks.isEmpty &&
        structuredBlocks.isEmpty) {
      return const [];
    }

    final expandedBlocks = _expandBlocksUsingLines(structuredBlocks);

    // Ưu tiên 1: Thử phân tích dạng Bảng Ma trận (Grid Matrix) nếu có Bounding Box
    if (expandedBlocks.length >= 3) {
      final gridResult = _parseSpatialGrid(
        blocks: expandedBlocks,
        existingSubjects: existingSubjects,
        existingSchedules: existingSchedules,
      );
      if (gridResult.isNotEmpty) {
        return gridResult;
      }
    }

    // Ưu tiên 2: Phân tích dạng danh sách / cụm khối tuần tự (Card/List blocks)
    return _parseSequentialBlocks(
      rawText: rawText,
      textBlocks: textBlocks,
      structuredBlocks: expandedBlocks,
      existingSubjects: existingSubjects,
      existingSchedules: existingSchedules,
    );
  }

  /// Tận dụng tọa độ của từng `OcrTextLine` khi ML Kit gộp nhiều cột hoặc nhiều ô
  /// cách xa nhau vào chung một `OcrTextBlock`.
  List<OcrTextBlock> _expandBlocksUsingLines(List<OcrTextBlock> blocks) {
    if (blocks.isEmpty) return blocks;
    final List<OcrTextBlock> result = [];

    for (final b in blocks) {
      if (b.lines.length < 2) {
        result.add(b);
        continue;
      }

      // Kiểm tra xem các line có nằm ở các cột X tách biệt hoặc cách xa nhau theo Y không
      bool shouldSplit = false;
      final sortedByY = List<OcrTextLine>.from(b.lines)
        ..sort((a, c) => a.top.compareTo(c.top));

      for (int i = 1; i < sortedByY.length; i++) {
        final prev = sortedByY[i - 1];
        final curr = sortedByY[i];
        final lineH = prev.height > 8 ? prev.height : 18.0;
        final vGap = curr.top - prev.bottom;
        final hSeparated =
            curr.left > prev.right + 18 || prev.left > curr.right + 18;
        if (hSeparated || vGap > lineH * 1.4) {
          shouldSplit = true;
          break;
        }
      }

      if (!shouldSplit) {
        result.add(b);
        continue;
      }

      for (final line in b.lines) {
        final t = line.text.trim();
        if (t.isEmpty) continue;
        result.add(
          OcrTextBlock(
            text: t,
            left: line.left,
            top: line.top,
            right: line.right,
            bottom: line.bottom,
            lines: [line],
          ),
        );
      }
    }

    return result;
  }

  // --- 1. PHÂN TÍCH THEO TỌA ĐỘ BOUNDING BOX (SPATIAL GRID CLUSTERING) ---

  List<ImportedScheduleItem> _parseSpatialGrid({
    required List<OcrTextBlock> blocks,
    required List<Subject> existingSubjects,
    required List<ClassSchedule> existingSchedules,
  }) {
    // 1. Phân vùng các bảng theo tuần (nếu có nhiều bảng xếp chồng theo trục Y)
    final sections = _partitionIntoTableSections(blocks);
    if (sections.isEmpty) return [];

    final List<ImportedScheduleItem> allItems = [];
    int rowIndex = 1;

    for (final section in sections) {
      final sectionItems = _parseSingleTableSection(
        sectionBlocks: section,
        existingSubjects: existingSubjects,
        existingSchedules: existingSchedules,
        startRowIndex: rowIndex,
      );
      allItems.addAll(sectionItems);
      rowIndex += sectionItems.length;
    }

    _detectIntraBatchConflicts(allItems);
    return allItems;
  }

  /// Phân vùng các khối OCR thành từng bảng tuần riêng biệt dựa vào các hàng tiêu đề thứ
  List<List<OcrTextBlock>> _partitionIntoTableSections(
    List<OcrTextBlock> blocks,
  ) {
    if (blocks.isEmpty) return [];

    final List<OcrTextBlock> dayHeaderBlocks = [];
    for (final b in blocks) {
      if (_isDayHeaderBlock(b)) {
        dayHeaderBlocks.add(b);
      }
    }

    if (dayHeaderBlocks.length < 2) {
      return [blocks];
    }

    // Kiểm tra xem tiêu đề Thứ được xếp theo HÀNG NGANG (cột Thứ) hay CỘT DỌC (hàng Thứ)
    final horizontalRows = _clusterDayHeadersHorizontally(dayHeaderBlocks);
    if (horizontalRows.isEmpty) {
      // Bố cục Thứ xếp theo chiều dọc -> coi toàn bộ là 1 bảng để _parseRowDayTableSection xử lý
      return [blocks];
    }

    if (horizontalRows.length == 1) {
      return [blocks];
    }

    // Có nhiều bảng tuần xếp chồng (Multi-week tables) -> Tính các ranh giới cắt Y
    final List<double> splitY = [];
    for (int k = 0; k < horizontalRows.length - 1; k++) {
      final rowK = horizontalRows[k];
      final rowNext = horizontalRows[k + 1];
      final maxBottomK = rowK
          .map((b) => b.bottom)
          .reduce((a, b) => a > b ? a : b);
      final minTopNext = rowNext
          .map((b) => b.top)
          .reduce((a, b) => a < b ? a : b);
      splitY.add((maxBottomK + minTopNext) / 2);
    }

    final List<List<OcrTextBlock>> resultSections = List.generate(
      horizontalRows.length,
      (_) => [],
    );

    for (final b in blocks) {
      int targetSec = 0;
      for (int k = 0; k < splitY.length; k++) {
        if (b.centerY >= splitY[k]) {
          targetSec = k + 1;
        }
      }
      resultSections[targetSec].add(b);
    }

    return resultSections;
  }

  /// Nhóm các tiêu đề Thứ theo hàng ngang (Y gần nhau)
  List<List<OcrTextBlock>> _clusterDayHeadersHorizontally(
    List<OcrTextBlock> dayHeaderBlocks,
  ) {
    final sorted = List<OcrTextBlock>.from(dayHeaderBlocks)
      ..sort((a, b) => a.top.compareTo(b.top));

    final List<List<OcrTextBlock>> headerRows = [];
    List<OcrTextBlock> currentRow = [sorted.first];

    for (int i = 1; i < sorted.length; i++) {
      final prev = currentRow.last;
      final curr = sorted[i];
      final yDiff = (curr.centerY - prev.centerY).abs();
      final threshold = (prev.height > 0 ? prev.height * 1.5 : 35.0).clamp(
        25.0,
        60.0,
      );

      if (yDiff <= threshold) {
        currentRow.add(curr);
      } else {
        if (currentRow.length >= 2) {
          headerRows.add(currentRow);
        }
        currentRow = [curr];
      }
    }
    if (currentRow.length >= 2) {
      headerRows.add(currentRow);
    }
    return headerRows;
  }

  /// Phân tích một bảng tuần đơn lẻ (tự động nhận diện bố cục Thứ theo Cột hoặc Thứ theo Hàng)
  List<ImportedScheduleItem> _parseSingleTableSection({
    required List<OcrTextBlock> sectionBlocks,
    required List<Subject> existingSubjects,
    required List<ClassSchedule> existingSchedules,
    required int startRowIndex,
  }) {
    final dayBlocks = sectionBlocks.where(_isDayHeaderBlock).toList();
    if (dayBlocks.isEmpty) return [];

    // Ưu tiên kiểm tra xem các tiêu đề Thứ có nằm trên cùng 1 hàng ngang (Day-as-Column) không
    final horizontalRows = _clusterDayHeadersHorizontally(dayBlocks);
    if (horizontalRows.isNotEmpty) {
      final items = _parseColumnDayTableSection(
        sectionBlocks: sectionBlocks,
        dayHeaderCandidates: horizontalRows.first,
        existingSubjects: existingSubjects,
        existingSchedules: existingSchedules,
        startRowIndex: startRowIndex,
      );
      if (items.isNotEmpty) return items;
    }

    // Nếu không phải bảng Thứ theo Cột -> kiểm tra bảng Thứ theo Hàng (Day-as-Row)
    return _parseRowDayTableSection(
      sectionBlocks: sectionBlocks,
      dayBlocks: dayBlocks,
      existingSubjects: existingSubjects,
      existingSchedules: existingSchedules,
      startRowIndex: startRowIndex,
    );
  }

  /// Phân tích bảng có Thứ nằm ở hàng tiêu đề ngang (Day-as-Column)
  List<ImportedScheduleItem> _parseColumnDayTableSection({
    required List<OcrTextBlock> sectionBlocks,
    required List<OcrTextBlock> dayHeaderCandidates,
    required List<Subject> existingSubjects,
    required List<ClassSchedule> existingSchedules,
    required int startRowIndex,
  }) {
    final List<_DayColumn> dayColumns = [];
    final Set<int> seenDays = {};

    for (final b in dayHeaderCandidates) {
      final d = _detectDayOfWeek(b.text);
      if (d != null && !seenDays.contains(d)) {
        seenDays.add(d);
        dayColumns.add(_DayColumn(dayOfWeek: d, block: b));
      }
    }

    if (dayColumns.length < 2) return [];

    // Sắp xếp các cột thứ theo trục hoành X từ trái sang phải
    dayColumns.sort((a, b) => a.block.left.compareTo(b.block.left));

    final List<_ColumnBounds> colBounds = _buildAdaptiveColumnBounds(
      dayColumns,
    );
    final double firstDayLeft = colBounds.first.leftBound;

    // Tìm các hàng tiêu đề bên trái: Buổi (Sáng/Chiều/Tối), Tiết (Tiết 1, Tiết 1-2), hoặc Giờ (07:00-09:30)
    final List<_TableRowHeader> rowHeaders = _extractLeftRowHeaders(
      sectionBlocks: sectionBlocks,
      maxRightX: firstDayLeft + 15,
      minTopY:
          dayColumns
              .map((c) => c.block.bottom)
              .reduce((a, b) => a > b ? a : b) -
          5,
    );

    final Set<OcrTextBlock> headerBlocks = {
      ...dayColumns.map((c) => c.block),
      ...rowHeaders.map((r) => r.block),
    };

    final contentBlocks = sectionBlocks
        .where(
          (b) =>
              !headerBlocks.contains(b) &&
              !_isNoiseOrHeader(b.text) &&
              !_isEmptyCellMarker(b.text),
        )
        .toList();

    final List<ImportedScheduleItem> items = [];
    int rowIndex = startRowIndex;

    if (rowHeaders.isNotEmpty) {
      final maxDayHeaderBottom = dayColumns
          .map((c) => c.block.bottom)
          .reduce((a, b) => a > b ? a : b);

      final List<_RowBounds> rowBounds = [];
      for (int j = 0; j < rowHeaders.length; j++) {
        final curr = rowHeaders[j];
        final topB = j == 0
            ? maxDayHeaderBottom
            : (rowHeaders[j - 1].block.bottom + curr.block.top) / 2;
        final bottomB = j == rowHeaders.length - 1
            ? double.infinity
            : (curr.block.bottom + rowHeaders[j + 1].block.top) / 2;

        rowBounds.add(
          _RowBounds(
            sessionName: curr.sessionName,
            startPeriod: curr.startPeriod,
            endPeriod: curr.endPeriod,
            startTime: curr.startTime,
            endTime: curr.endTime,
            headerBlock: curr.block,
            topBound: topB,
            bottomBound: bottomB,
          ),
        );
      }

      // Xử lý từng hàng trước để hỗ trợ ô gộp nhiều cột (merged horizontal cells)
      for (final row in rowBounds) {
        final rowBlocks = contentBlocks
            .where(
              (b) => b.centerY >= row.topBound && b.centerY < row.bottomBound,
            )
            .toList();
        if (rowBlocks.isEmpty) continue;

        final Map<int, List<OcrTextBlock>> blocksByColIndex = {};
        final List<OcrTextBlock> mergedBlocks = [];

        for (final b in rowBlocks) {
          final spannedCols = _findSpannedColumnIndices(b, colBounds);
          if (spannedCols.length > 1) {
            mergedBlocks.add(b);
          } else if (spannedCols.length == 1) {
            blocksByColIndex.putIfAbsent(spannedCols.first, () => []).add(b);
          }
        }

        for (final entry in blocksByColIndex.entries) {
          final col = colBounds[entry.key];
          final cellBlocks = entry.value
            ..sort((a, b) => a.top.compareTo(b.top));
          final cellText = cellBlocks.map((b) => b.text.trim()).join('\n');

          final item = _parseCourseCellText(
            text: cellText,
            forcedDay: col.dayOfWeek,
            forcedStartPeriod: row.startPeriod,
            forcedEndPeriod: row.endPeriod,
            forcedStart: row.startTime,
            forcedEnd: row.endTime,
            sessionHint: row.sessionName,
            rowIndex: rowIndex,
            existingSubjects: existingSubjects,
            existingSchedules: existingSchedules,
          );
          if (item != null) {
            items.add(item);
            rowIndex++;
          }
        }

        // Các ô gộp ngang qua nhiều ngày -> tạo buổi học cho từng ngày tương ứng
        for (final mb in mergedBlocks) {
          final spannedCols = _findSpannedColumnIndices(mb, colBounds);
          for (final colIdx in spannedCols) {
            final col = colBounds[colIdx];
            final item = _parseCourseCellText(
              text: mb.text.trim(),
              forcedDay: col.dayOfWeek,
              forcedStartPeriod: row.startPeriod,
              forcedEndPeriod: row.endPeriod,
              forcedStart: row.startTime,
              forcedEnd: row.endTime,
              sessionHint: row.sessionName,
              rowIndex: rowIndex,
              existingSubjects: existingSubjects,
              existingSchedules: existingSchedules,
            );
            if (item != null) {
              items.add(item);
              rowIndex++;
            }
          }
        }
      }
    } else {
      // Không có tiêu đề hàng: gom theo từng cột Thứ rồi tách cụm theo trục Y
      for (final col in colBounds) {
        final colBlocks = contentBlocks.where((b) {
          return b.centerX >= col.leftBound &&
              b.centerX < col.rightBound &&
              b.centerY > col.headerBlock.bottom;
        }).toList();

        if (colBlocks.isEmpty) continue;
        colBlocks.sort((a, b) => a.top.compareTo(b.top));

        final cellGroups = _clusterBlocksVertically(colBlocks);
        for (final group in cellGroups) {
          final cellText = group.map((b) => b.text.trim()).join('\n');
          final item = _parseCourseCellText(
            text: cellText,
            forcedDay: col.dayOfWeek,
            rowIndex: rowIndex,
            existingSubjects: existingSubjects,
            existingSchedules: existingSchedules,
          );
          if (item != null) {
            items.add(item);
            rowIndex++;
          }
        }
      }
    }

    return items;
  }

  /// Phân tích bảng có Thứ nằm ở cột dọc bên trái (Day-as-Row):
  /// - Dạng ma trận: | Thứ | Tiết 1 | Tiết 2 | Tiết 3 |
  /// - Dạng danh sách theo hàng: | Thứ | Thời gian | Môn học | Phòng |
  List<ImportedScheduleItem> _parseRowDayTableSection({
    required List<OcrTextBlock> sectionBlocks,
    required List<OcrTextBlock> dayBlocks,
    required List<Subject> existingSubjects,
    required List<ClassSchedule> existingSchedules,
    required int startRowIndex,
  }) {
    // Sắp xếp các ô Thứ theo trục Y, lọc giữ lại cột Thứ chính bên trái nhất
    final sortedDays = List<OcrTextBlock>.from(dayBlocks)
      ..sort((a, b) => a.top.compareTo(b.top));
    final double anchorLeft = sortedDays
        .map((b) => b.left)
        .reduce((a, b) => a < b ? a : b);
    final double maxAnchorWidth = sortedDays
        .map((b) => b.width)
        .reduce((a, b) => a > b ? a : b);

    final List<_DayRowBounds> dayRows = [];
    final List<OcrTextBlock> leftDayBlocks = sortedDays
        .where((b) => b.left <= anchorLeft + maxAnchorWidth * 1.5 + 30)
        .toList();

    if (leftDayBlocks.isEmpty) return [];

    for (int i = 0; i < leftDayBlocks.length; i++) {
      final curr = leftDayBlocks[i];
      final day = _detectDayOfWeek(curr.text);
      if (day == null) continue;

      final double rowHeight = curr.height > 12 ? curr.height : 24.0;
      final double topB = i == 0
          ? curr.top - rowHeight * 0.6
          : (leftDayBlocks[i - 1].bottom + curr.top) / 2;
      final double bottomB = i == leftDayBlocks.length - 1
          ? double.infinity
          : (curr.bottom + leftDayBlocks[i + 1].top) / 2;

      dayRows.add(
        _DayRowBounds(
          dayOfWeek: day,
          headerBlock: curr,
          topBound: topB,
          bottomBound: bottomB,
        ),
      );
    }

    if (dayRows.isEmpty) return [];

    final double dayColRight = leftDayBlocks
        .map((b) => b.right)
        .reduce((a, b) => a > b ? a : b);
    final double firstRowTop = dayRows.first.topBound;

    // Tìm các tiêu đề cột Tiết hoặc Khung giờ phía trên hàng Thứ đầu tiên
    final List<_PeriodOrTimeColumn> periodCols = _extractPeriodOrTimeColumns(
      sectionBlocks: sectionBlocks,
      minLeftX: dayColRight - 10,
      maxBottomY: firstRowTop + 10,
    );

    if (dayRows.length < 2 && periodCols.length < 2) return [];

    final Set<OcrTextBlock> headerBlocks = {
      ...leftDayBlocks,
      ...periodCols.map((c) => c.block),
    };

    final contentBlocks = sectionBlocks
        .where(
          (b) =>
              !headerBlocks.contains(b) &&
              !_isNoiseOrHeader(b.text) &&
              !_isEmptyCellMarker(b.text) &&
              b.centerX > dayColRight - 5,
        )
        .toList();

    final List<ImportedScheduleItem> items = [];
    int rowIndex = startRowIndex;

    if (periodCols.length >= 2) {
      // Dạng 1: Ma trận | Thứ | Tiết 1 | Tiết 2 | Tiết 3 | (có thể gộp nhiều tiết)
      final colBounds = _buildPeriodColumnBounds(periodCols);

      for (final dayRow in dayRows) {
        final rowBlocks = contentBlocks
            .where(
              (b) =>
                  b.centerY >= dayRow.topBound &&
                  b.centerY < dayRow.bottomBound,
            )
            .toList();
        if (rowBlocks.isEmpty) continue;

        rowBlocks.sort((a, b) => a.left.compareTo(b.left));
        for (final b in rowBlocks) {
          final matchedCols = _findSpannedPeriodColumns(b, colBounds);
          if (matchedCols.isEmpty) continue;

          int? mergedStartPeriod;
          int? mergedEndPeriod;
          String? mergedStartTime;
          String? mergedEndTime;

          final starts = matchedCols
              .map((c) => c.startPeriod)
              .whereType<int>()
              .toList();
          final ends = matchedCols
              .map((c) => c.endPeriod)
              .whereType<int>()
              .toList();
          if (starts.isNotEmpty && ends.isNotEmpty) {
            mergedStartPeriod = starts.reduce((a, b) => a < b ? a : b);
            mergedEndPeriod = ends.reduce((a, b) => a > b ? a : b);
          } else {
            final timesStart = matchedCols
                .map((c) => c.startTime)
                .whereType<String>()
                .toList();
            final timesEnd = matchedCols
                .map((c) => c.endTime)
                .whereType<String>()
                .toList();
            if (timesStart.isNotEmpty && timesEnd.isNotEmpty) {
              mergedStartTime = timesStart.first;
              mergedEndTime = timesEnd.last;
            }
          }

          final item = _parseCourseCellText(
            text: b.text.trim(),
            forcedDay: dayRow.dayOfWeek,
            forcedStartPeriod: mergedStartPeriod,
            forcedEndPeriod: mergedEndPeriod,
            forcedStart: mergedStartTime,
            forcedEnd: mergedEndTime,
            rowIndex: rowIndex,
            existingSubjects: existingSubjects,
            existingSchedules: existingSchedules,
          );
          if (item != null) {
            items.add(item);
            rowIndex++;
          }
        }
      }
      return items;
    }

    // Dạng 2: Bảng theo hàng | Thứ | Thời gian | Môn học | (mỗi hàng 1 hoặc nhiều buổi)
    for (final dayRow in dayRows) {
      final rowBlocks = contentBlocks
          .where(
            (b) =>
                b.centerY >= dayRow.topBound && b.centerY < dayRow.bottomBound,
          )
          .toList();
      if (rowBlocks.isEmpty) continue;

      // Nhóm các block có cùng hàng ngang (tránh gộp nhầm nhiều buổi trong cùng 1 thứ nếu xuống hàng)
      final visualSubRows = _clusterBlocksIntoVisualRows(rowBlocks);
      if (visualSubRows.length <= 1) {
        rowBlocks.sort((a, b) => a.left.compareTo(b.left));
        final rowText = rowBlocks.map((b) => b.text.trim()).join('\n');
        final item = _parseCourseCellText(
          text: rowText,
          forcedDay: dayRow.dayOfWeek,
          rowIndex: rowIndex,
          existingSubjects: existingSubjects,
          existingSchedules: existingSchedules,
        );
        if (item != null) {
          items.add(item);
          rowIndex++;
        }
      } else {
        // Thử parse từng sub-row; nếu sub-row chỉ là dòng thứ 2 của cùng 1 môn (không có giờ mới), gộp lại
        for (final subRow in visualSubRows) {
          subRow.sort((a, b) => a.left.compareTo(b.left));
          final subText = subRow.map((b) => b.text.trim()).join('\n');
          final item = _parseCourseCellText(
            text: subText,
            forcedDay: dayRow.dayOfWeek,
            rowIndex: rowIndex,
            existingSubjects: existingSubjects,
            existingSchedules: existingSchedules,
          );
          if (item != null) {
            items.add(item);
            rowIndex++;
          }
        }
      }
    }

    return items;
  }

  List<_ColumnBounds> _buildAdaptiveColumnBounds(List<_DayColumn> dayColumns) {
    final List<_ColumnBounds> colBounds = [];
    for (int i = 0; i < dayColumns.length; i++) {
      final curr = dayColumns[i];
      final double leftB = i == 0
          ? curr.block.left - curr.block.width * 0.4
          : (dayColumns[i - 1].block.right + curr.block.left) / 2;
      final double rightB = i == dayColumns.length - 1
          ? curr.block.right + curr.block.width * 0.4
          : (curr.block.right + dayColumns[i + 1].block.left) / 2;

      colBounds.add(
        _ColumnBounds(
          dayOfWeek: curr.dayOfWeek,
          headerBlock: curr.block,
          leftBound: leftB,
          rightBound: rightB,
        ),
      );
    }
    return colBounds;
  }

  List<int> _findSpannedColumnIndices(
    OcrTextBlock block,
    List<_ColumnBounds> colBounds,
  ) {
    final List<int> indices = [];
    for (int i = 0; i < colBounds.length; i++) {
      final col = colBounds[i];
      final colCenter = (col.leftBound + col.rightBound) / 2;
      final overlapLeft = block.left > col.leftBound
          ? block.left
          : col.leftBound;
      final overlapRight = block.right < col.rightBound
          ? block.right
          : col.rightBound;
      final overlapWidth = overlapRight - overlapLeft;
      final colWidth = col.rightBound - col.leftBound;

      final coversCenter = block.left <= colCenter && block.right >= colCenter;
      final significantOverlap =
          colWidth > 0 && overlapWidth >= colWidth * 0.45;
      if (coversCenter || significantOverlap) {
        indices.add(i);
      }
    }
    if (indices.isEmpty) {
      for (int i = 0; i < colBounds.length; i++) {
        if (block.centerX >= colBounds[i].leftBound &&
            block.centerX < colBounds[i].rightBound) {
          indices.add(i);
          break;
        }
      }
    }
    return indices;
  }

  List<_TableRowHeader> _extractLeftRowHeaders({
    required List<OcrTextBlock> sectionBlocks,
    required double maxRightX,
    required double minTopY,
  }) {
    final List<_TableRowHeader> headers = [];
    for (final b in sectionBlocks) {
      if (b.centerY < minTopY || b.left > maxRightX) continue;
      final text = b.text.trim();
      final session = _detectSessionName(text);
      if (session != null) {
        headers.add(_TableRowHeader(block: b, sessionName: session));
        continue;
      }
      final periodPair = _extractPeriodRange(text);
      if (periodPair != null && _isPurePeriodOrTimeHeader(text)) {
        headers.add(
          _TableRowHeader(
            block: b,
            startPeriod: periodPair.$1,
            endPeriod: periodPair.$2,
          ),
        );
        continue;
      }
      final timePair = _extractTimeRange(text);
      if (timePair != null && _isPurePeriodOrTimeHeader(text)) {
        headers.add(
          _TableRowHeader(
            block: b,
            startTime: timePair.$1,
            endTime: timePair.$2,
          ),
        );
      }
    }
    headers.sort((a, b) => a.block.top.compareTo(b.block.top));
    return headers;
  }

  List<_PeriodOrTimeColumn> _extractPeriodOrTimeColumns({
    required List<OcrTextBlock> sectionBlocks,
    required double minLeftX,
    required double maxBottomY,
  }) {
    final List<_PeriodOrTimeColumn> cols = [];
    for (final b in sectionBlocks) {
      if (b.centerX < minLeftX || b.top > maxBottomY) continue;
      final text = b.text.trim();
      final periodPair = _extractPeriodRange(text);
      if (periodPair != null && _isPurePeriodOrTimeHeader(text)) {
        cols.add(
          _PeriodOrTimeColumn(
            block: b,
            startPeriod: periodPair.$1,
            endPeriod: periodPair.$2,
          ),
        );
        continue;
      }
      final timePair = _extractTimeRange(text);
      if (timePair != null && _isPurePeriodOrTimeHeader(text)) {
        cols.add(
          _PeriodOrTimeColumn(
            block: b,
            startTime: timePair.$1,
            endTime: timePair.$2,
          ),
        );
      }
    }
    cols.sort((a, b) => a.block.left.compareTo(b.block.left));
    return cols;
  }

  List<_PeriodColBounds> _buildPeriodColumnBounds(
    List<_PeriodOrTimeColumn> cols,
  ) {
    final List<_PeriodColBounds> bounds = [];
    for (int i = 0; i < cols.length; i++) {
      final curr = cols[i];
      final double leftB = i == 0
          ? curr.block.left - curr.block.width * 0.4
          : (cols[i - 1].block.right + curr.block.left) / 2;
      final double rightB = i == cols.length - 1
          ? double.infinity
          : (curr.block.right + cols[i + 1].block.left) / 2;

      bounds.add(
        _PeriodColBounds(
          startPeriod: curr.startPeriod,
          endPeriod: curr.endPeriod,
          startTime: curr.startTime,
          endTime: curr.endTime,
          leftBound: leftB,
          rightBound: rightB,
        ),
      );
    }
    return bounds;
  }

  List<_PeriodColBounds> _findSpannedPeriodColumns(
    OcrTextBlock block,
    List<_PeriodColBounds> colBounds,
  ) {
    final List<_PeriodColBounds> matched = [];
    for (final col in colBounds) {
      if (col.rightBound == double.infinity) {
        if (block.centerX >= col.leftBound ||
            block.right >= col.leftBound + 15) {
          matched.add(col);
        }
        continue;
      }
      final colCenter = (col.leftBound + col.rightBound) / 2;
      final overlapLeft = block.left > col.leftBound
          ? block.left
          : col.leftBound;
      final overlapRight = block.right < col.rightBound
          ? block.right
          : col.rightBound;
      final overlapWidth = overlapRight - overlapLeft;
      final colWidth = col.rightBound - col.leftBound;

      if ((block.left <= colCenter && block.right >= colCenter) ||
          (colWidth > 0 && overlapWidth >= colWidth * 0.45)) {
        matched.add(col);
      }
    }
    if (matched.isEmpty) {
      for (final col in colBounds) {
        if (block.centerX >= col.leftBound && block.centerX < col.rightBound) {
          matched.add(col);
          break;
        }
      }
    }
    return matched;
  }

  List<List<OcrTextBlock>> _clusterBlocksIntoVisualRows(
    List<OcrTextBlock> blocks,
  ) {
    if (blocks.isEmpty) return [];
    final sorted = List<OcrTextBlock>.from(blocks)
      ..sort((a, b) => a.centerY.compareTo(b.centerY));
    final List<List<OcrTextBlock>> rows = [];
    for (final b in sorted) {
      if (rows.isEmpty) {
        rows.add([b]);
        continue;
      }
      final lastRow = rows.last;
      final avgY =
          lastRow.map((e) => e.centerY).reduce((x, y) => x + y) /
          lastRow.length;
      final tolerance = (b.height > 20 ? b.height : 20.0) * 0.85;
      if ((b.centerY - avgY).abs() <= tolerance) {
        lastRow.add(b);
      } else {
        rows.add([b]);
      }
    }
    return rows;
  }

  (int, int)? _extractPeriodRange(String text) {
    final paren = _parenthesizedPeriodRegex.firstMatch(text);
    if (paren != null) {
      final s = int.tryParse(paren.group(1)!);
      final e = int.tryParse(paren.group(2)!);
      if (s != null && e != null) return (s, e);
    }
    final match = _lessonPeriodRegex.firstMatch(text);
    if (match != null) {
      final s = int.tryParse(match.group(1)!);
      final e = int.tryParse(match.group(2) ?? match.group(1)!);
      if (s != null && e != null) return (s, e);
    }
    return null;
  }

  (String, String)? _extractTimeRange(String text) {
    final m = _clockTimeRangeRegex.firstMatch(text);
    if (m == null) return null;
    final s = _normalizeTime(m.group(1));
    final e = _normalizeTime(m.group(2));
    if (s != null && e != null) return (s, e);
    return null;
  }

  bool _isPurePeriodOrTimeHeader(String text) {
    final cleaned = text
        .replaceAll(_clockTimeRangeRegex, '')
        .replaceAll(_lessonPeriodRegex, '')
        .replaceAll(_parenthesizedPeriodRegex, '')
        .replaceAll(RegExp(r'[\s\(\)\[\]\-:;,\.]+'), '');
    return cleaned.isEmpty;
  }

  // --- 2. PHÂN TÍCH TUẦN TỰ THEO CỤM KHỐI (SEQUENTIAL CLUSTERS FALLBACK) ---

  List<ImportedScheduleItem> _parseSequentialBlocks({
    required String rawText,
    required List<String> textBlocks,
    required List<OcrTextBlock> structuredBlocks,
    required List<Subject> existingSubjects,
    required List<ClassSchedule> existingSchedules,
  }) {
    final List<ImportedScheduleItem> result = [];

    final blocks = textBlocks.isNotEmpty
        ? textBlocks
        : (structuredBlocks.isNotEmpty
              ? structuredBlocks.map((b) => b.text).toList()
              : rawText.split(RegExp(r'\n{2,}')));

    // Nếu rawText chỉ có 1 đoạn nhưng chứa nhiều dòng có giờ/tiết riêng biệt, bỏ qua gom 1 cục để Fallback B tách từng dòng
    final bool singleBlobWithMultipleSessions =
        textBlocks.isEmpty &&
        structuredBlocks.isEmpty &&
        blocks.length == 1 &&
        (_clockTimeRangeRegex.allMatches(blocks.first).length > 1 ||
            _lessonPeriodRegex.allMatches(blocks.first).length > 1);

    final chunks = <String>[];
    if (!singleBlobWithMultipleSessions) {
      for (final b in blocks) {
        final trimmed = b.trim();
        if (trimmed.isEmpty) continue;
        if (_isNoiseOrHeader(trimmed)) continue;

        // Nếu khối này chứa nhiều HP:, tách theo HP:
        if (RegExp(
              r'(?:^|\n)(?:HP|Học\s*phần)[:\.\s]+',
              caseSensitive: false,
            ).allMatches(trimmed).length >
            1) {
          final subChunks = trimmed.split(
            RegExp(
              r'(?=(?:^|\n)(?:HP|Học\s*phần)[:\.\s]+)',
              caseSensitive: false,
            ),
          );
          for (final sc in subChunks) {
            if (sc.trim().isNotEmpty && !_isNoiseOrHeader(sc.trim())) {
              chunks.add(sc.trim());
            }
          }
        } else {
          chunks.add(trimmed);
        }
      }
    }

    int rowIndex = 1;
    for (final chunk in chunks) {
      final item = _parseCourseCellText(
        text: chunk,
        rowIndex: rowIndex,
        existingSubjects: existingSubjects,
        existingSchedules: existingSchedules,
      );
      if (item != null) {
        result.add(item);
        rowIndex++;
      }
    }

    // Fallback A: Khi ML Kit tách từng ô thành nhiều block rời trên cùng 1 hàng ngang,
    // gom các block theo tọa độ Y (centerY) rồi sắp xếp trái->phải.
    if (result.isEmpty && structuredBlocks.isNotEmpty) {
      final sorted = List<OcrTextBlock>.from(structuredBlocks)
        ..sort((a, b) => a.centerY.compareTo(b.centerY));
      final visualRows = <List<OcrTextBlock>>[];
      for (final b in sorted) {
        if (b.text.trim().isEmpty) continue;
        if (visualRows.isEmpty) {
          visualRows.add([b]);
          continue;
        }
        final lastRow = visualRows.last;
        final avgY =
            lastRow.map((e) => e.centerY).reduce((x, y) => x + y) /
            lastRow.length;
        final tolerance = (b.height > 20 ? b.height : 20.0) * 0.85;
        if ((b.centerY - avgY).abs() <= tolerance) {
          lastRow.add(b);
        } else {
          visualRows.add([b]);
        }
      }

      int? contextDay;
      String? contextSession;
      for (final row in visualRows) {
        row.sort((a, b) => a.left.compareTo(b.left));
        final rowText = row.map((e) => e.text.trim()).join('\n');
        final detectedDay = _detectDayOfWeek(rowText);
        if (detectedDay != null) contextDay = detectedDay;
        final detectedSession = _detectSessionName(rowText);
        if (detectedSession != null) contextSession = detectedSession;

        if (_isNoiseOrHeader(rowText)) continue;
        final item = _parseCourseCellText(
          text: rowText,
          forcedDay: detectedDay ?? contextDay,
          sessionHint: detectedSession ?? contextSession,
          rowIndex: rowIndex,
          existingSubjects: existingSubjects,
          existingSchedules: existingSchedules,
        );
        if (item != null) {
          result.add(item);
          rowIndex++;
        }
      }
    }

    // Fallback B: Quét từng dòng rawText với ngữ cảnh Thứ/Buổi trượt (cho ảnh chụp danh sách)
    if (result.isEmpty && rawText.trim().isNotEmpty) {
      final lines = rawText
          .split(RegExp(r'\r?\n'))
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      int? contextDay;
      String? contextSession;
      for (int i = 0; i < lines.length; i++) {
        final line = lines[i];
        final d = _detectDayOfWeek(line);
        if (d != null) contextDay = d;
        final s = _detectSessionName(line);
        if (s != null) contextSession = s;

        final hasTimeOrPeriod =
            _clockTimeRangeRegex.hasMatch(line) ||
            _lessonPeriodRegex.hasMatch(line) ||
            _parenthesizedPeriodRegex.hasMatch(line);
        if (!hasTimeOrPeriod) continue;

        final bool prevHasOwnSchedule =
            i > 0 &&
            (_clockTimeRangeRegex.hasMatch(lines[i - 1]) ||
                _lessonPeriodRegex.hasMatch(lines[i - 1]) ||
                _parenthesizedPeriodRegex.hasMatch(lines[i - 1]));
        final prevLine =
            (i > 0 && !prevHasOwnSchedule && !_isNoiseOrHeader(lines[i - 1]))
            ? lines[i - 1]
            : '';
        final bool nextHasOwnSchedule =
            i + 1 < lines.length &&
            (_clockTimeRangeRegex.hasMatch(lines[i + 1]) ||
                _lessonPeriodRegex.hasMatch(lines[i + 1]) ||
                _parenthesizedPeriodRegex.hasMatch(lines[i + 1]));
        final nextLine =
            (i + 1 < lines.length &&
                !nextHasOwnSchedule &&
                !_isNoiseOrHeader(lines[i + 1]))
            ? lines[i + 1]
            : '';
        final combined = [
          if (prevLine.isNotEmpty) prevLine,
          line,
          if (nextLine.isNotEmpty) nextLine,
        ].join('\n');

        final item = _parseCourseCellText(
          text: combined,
          forcedDay: d ?? contextDay,
          sessionHint: s ?? contextSession,
          rowIndex: rowIndex,
          existingSubjects: existingSubjects,
          existingSchedules: existingSchedules,
        );
        if (item != null) {
          result.add(item);
          rowIndex++;
        }
      }
    }

    _detectIntraBatchConflicts(result);
    return result;
  }

  // --- 3. BÓC TÁCH CÁC TRƯỜNG THÔNG TIN TỪ MỘT Ô HỌC PHẦN (COURSE CELL) ---

  ImportedScheduleItem? _parseCourseCellText({
    required String text,
    int? forcedDay,
    int? forcedStartPeriod,
    int? forcedEndPeriod,
    String? forcedStart,
    String? forcedEnd,
    String? sessionHint,
    required int rowIndex,
    required List<Subject> existingSubjects,
    required List<ClassSchedule> existingSchedules,
  }) {
    if (text.trim().isEmpty) return null;
    if (_isNoiseOrHeader(text) || _isEmptyCellMarker(text)) return null;

    // 1. Thứ trong tuần
    final dayOfWeek = forcedDay ?? _detectDayOfWeek(text);

    // 2. Tìm thông tin tiết học (Period) ví dụ: "(1-4)", "Tiết 1-4", "Tiết 1", "(7-10)"
    int? pStart = forcedStartPeriod;
    int? pEnd = forcedEndPeriod;
    String? periodText;

    final parenMatch = _parenthesizedPeriodRegex.firstMatch(text);
    if (parenMatch != null) {
      pStart = int.tryParse(parenMatch.group(1)!);
      pEnd = int.tryParse(parenMatch.group(2)!);
    } else {
      final rangeMatch = _lessonPeriodRangeRegex.firstMatch(text);
      if (rangeMatch != null) {
        pStart = int.tryParse(rangeMatch.group(1)!);
        pEnd = int.tryParse(rangeMatch.group(2)!);
      } else {
        final singleMatch = _lessonPeriodRegex.firstMatch(text);
        if (singleMatch != null) {
          pStart = int.tryParse(singleMatch.group(1)!);
          pEnd = int.tryParse(singleMatch.group(2) ?? singleMatch.group(1)!);
        }
      }
    }

    if (pStart != null && pEnd != null) {
      periodText = pStart == pEnd ? 'Tiết $pStart' : 'Tiết $pStart-$pEnd';
    }

    // 3. Khung giờ học
    String? startTime = forcedStart;
    String? endTime = forcedEnd;

    // Thử trích xuất giờ đồng hồ nếu có trong text
    final timeMatch = _clockTimeRangeRegex.firstMatch(text);
    if (timeMatch != null) {
      final s = _normalizeTime(timeMatch.group(1));
      final e = _normalizeTime(timeMatch.group(2));
      if (s != null && e != null) {
        startTime ??= s;
        endTime ??= e;
      }
    }

    // Nếu chưa có giờ đồng hồ nhưng có tiết học, thực hiện mapping giờ chuẩn đại học
    if ((startTime == null || endTime == null) &&
        pStart != null &&
        pEnd != null) {
      final mapped = _mapPeriodsToTime(pStart, pEnd, sessionHint: sessionHint);
      if (mapped != null) {
        startTime = mapped.start;
        endTime = mapped.end;
      }
    }

    // 4. Giảng viên
    String teacher = '';
    final teacherMatch = _teacherRegex.firstMatch(text);
    if (teacherMatch != null) {
      teacher = teacherMatch.group(1)?.trim() ?? '';
      teacher = teacher
          .split(
            RegExp(
              r'(?:Phòng|Phong|P\.|PM|Room|Meet|Zoom)',
              caseSensitive: false,
            ),
          )
          .first
          .trim();
    }

    // 5. Phòng học
    String location = '';
    final roomMatch = _roomRegex.firstMatch(text);
    if (roomMatch != null) {
      location = roomMatch.group(1)?.trim() ?? '';
    }

    // 6. Thông tin học trực tuyến (PM: Google Meet, ...)
    String? onlineInfo;
    final onlineMatch = _onlineRegex.firstMatch(text);
    if (onlineMatch != null) {
      onlineInfo = onlineMatch.group(0)?.trim();
    }

    // 7. Tên môn học
    String rawSubject = '';
    String? matchedId;
    String matchedName = '';
    bool isNewSubject = true;

    // Ưu tiên dòng có HP: hoặc Học phần:
    final hpMatch = _hpRegex.firstMatch(text);
    if (hpMatch != null) {
      rawSubject = hpMatch.group(1)?.trim() ?? '';
    }

    // Kiểm tra khớp với môn học có sẵn
    if (rawSubject.isNotEmpty) {
      for (final sub in existingSubjects) {
        if (sub.name.trim().toLowerCase() == rawSubject.trim().toLowerCase()) {
          matchedId = sub.id;
          matchedName = sub.name;
          isNewSubject = false;
          break;
        }
      }
    } else {
      for (final sub in existingSubjects) {
        if (text.toLowerCase().contains(sub.name.toLowerCase())) {
          rawSubject = sub.name;
          matchedId = sub.id;
          matchedName = sub.name;
          isNewSubject = false;
          break;
        }
      }
    }

    // Nếu chưa tìm thấy, trích xuất từ các dòng không phải header/rác (hỗ trợ cả dòng ghép tên môn + giờ/thứ)
    if (rawSubject.isEmpty) {
      rawSubject = _extractSubjectNameFromLines(text);
    }

    rawSubject = _cleanSubjectName(rawSubject);
    if (matchedName.isEmpty) {
      matchedName = rawSubject;
    }

    // Kiểm tra tính hợp lệ của tên môn (từ chối từ khóa rác hoặc tiêu đề bảng)
    if (rawSubject.isEmpty || isProhibitedSubjectName(rawSubject)) {
      return null;
    }

    // Phải có ít nhất 1 thuộc tính thời khóa biểu (thứ, giờ, tiết, giảng viên, phòng, hoặc là môn có sẵn)
    final hasAnyTimetableInfo =
        dayOfWeek != null ||
        startTime != null ||
        endTime != null ||
        pStart != null ||
        teacher.isNotEmpty ||
        location.isNotEmpty ||
        !isNewSubject;
    if (!hasAnyTimetableInfo) {
      return null;
    }

    // 8. Ghi chú tổng hợp
    final notesParts = <String>[];
    if (periodText != null) notesParts.add(periodText);
    if (onlineInfo != null) notesParts.add(onlineInfo);
    final notes = notesParts.join('; ');

    // 9. Đánh giá trạng thái và tính hợp lệ
    ImportItemStatus status = ImportItemStatus.valid;
    String? errorMsg;
    String? warningMsg;
    ClassSchedule? overlapping;

    if (dayOfWeek == null) {
      status = ImportItemStatus.errorMissingField;
      errorMsg = 'Chưa nhận diện được Thứ trong tuần';
    } else if (startTime == null || endTime == null) {
      status = ImportItemStatus.errorMissingField;
      errorMsg = periodText != null
          ? 'Chưa có giờ cụ thể ($periodText) - Vui lòng chọn giờ học'
          : 'Thiếu giờ bắt đầu / kết thúc';
    } else if (!isValidTimeString(startTime) || !isValidTimeString(endTime)) {
      status = ImportItemStatus.errorInvalidTime;
      errorMsg = 'Định dạng giờ không hợp lệ ($startTime - $endTime)';
    } else {
      final startMin = timeStringToMinutes(startTime)!;
      final endMin = timeStringToMinutes(endTime)!;
      if (startMin >= endMin) {
        status = ImportItemStatus.errorInvalidTime;
        errorMsg =
            'Giờ bắt đầu phải trước giờ kết thúc ($startTime - $endTime)';
      } else {
        overlapping = _findOverlapping(
          existingSchedules,
          dayOfWeek,
          startTime,
          endTime,
        );
        if (overlapping != null) {
          status = ImportItemStatus.warningOverlap;
          warningMsg =
              'Trùng giờ với ${overlapping.subjectName} (${overlapping.timeRangeText})';
        } else if (isNewSubject) {
          status = ImportItemStatus.newSubject;
        }
      }
    }

    return ImportedScheduleItem(
      rowIndex: rowIndex,
      rawSubjectName: rawSubject,
      matchedSubjectId: matchedId,
      matchedSubjectName: matchedName,
      isNewSubject: isNewSubject,
      dayOfWeek: dayOfWeek,
      startTime: startTime,
      endTime: endTime,
      location: location,
      teacher: teacher,
      notes: notes,
      isSelected: !status.hasError,
      status: status,
      errorMessage: errorMsg,
      warningMessage: warningMsg,
      overlappingSchedule: overlapping,
    );
  }

  // --- 4. CÁC HÀM TIỆN ÍCH HỖ TRỢ XỬ LÝ DỮ LIỆU ---

  bool _isNoiseOrHeader(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return true;

    // Không chứa bất kỳ chữ cái Unicode nào (chỉ toàn số, dấu câu, ký hiệu)
    // Ngoại lệ: khối chỉ chứa khung giờ học (VD: "07:00–09:30") không phải nhiễu!
    if (_clockTimeRangeRegex.hasMatch(clean)) {
      return false;
    }
    if (!RegExp(r'\p{L}', unicode: true).hasMatch(clean)) {
      return true;
    }

    final lower = clean.toLowerCase();

    // Dải ngày hoặc tiêu đề thời khóa biểu
    if (lower.contains('thời khóa biểu') ||
        lower.contains('từ ngày') ||
        lower.contains('đến ngày') ||
        RegExp(r'^tuần\s*\d+', caseSensitive: false).hasMatch(clean)) {
      return true;
    }

    // Tiêu đề ngày trong tuần đứng riêng
    if (RegExp(
      r'^(?:thứ\s*[2-7]|thứ\s*(?:hai|ba|tư|năm|sáu|bảy)|chủ\s*nhật|t[2-7]|cn|mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)(?:\s*[\(\[]?\s*\d{1,2}[/-]\d{1,2}[\)\]]?)?$',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return true;
    }

    // Tiêu đề cột/hàng buổi học hoặc nhãn siêu dữ liệu đứng riêng
    const noiseWords = {
      'buổi',
      'sáng',
      'chiều',
      'tối',
      'tiết',
      'tiết học',
      'tiet hoc',
      'stt',
      'ca',
      'ca học',
      'học kỳ',
      'năm học',
      'thời gian',
      'thoi gian',
      'giờ',
      'gio',
      'giờ học',
      'gio hoc',
      'ngày',
      'ngay',
      'hp',
      'mã hp',
      'tên hp',
      'học phần',
      'môn',
      'môn học',
      'giảng viên',
      'gv',
      'phòng',
      'phòng học',
      'hình thức',
      'ghi chú',
      'lớp',
      'lớp học phần',
    };
    if (noiseWords.contains(lower)) {
      return true;
    }

    // Tiêu đề tiết học đứng riêng: "Tiết 1", "Tiết 1-2", "T. 1"
    if (RegExp(
      r'^(?:tiết|tiet|t\.)\s*\d{1,2}(?:\s*[-~–—/đến]+\s*\d{1,2})?$',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return true;
    }

    if (RegExp(r'^[-—–_\|\s]+$').hasMatch(clean)) {
      return true;
    }

    return false;
  }

  bool _isEmptyCellMarker(String text) {
    final clean = text.trim().toLowerCase();
    if (clean.isEmpty) return true;
    const emptyMarkers = {
      'trống',
      'trong',
      'nghỉ',
      'nghi',
      'rảnh',
      'none',
      'empty',
      'n/a',
      'x',
      '-',
      '--',
      '---',
      '—',
    };
    return emptyMarkers.contains(clean);
  }

  String _extractSubjectNameFromLines(String text) {
    final lines = text.split('\n');
    final List<String> plainCandidates = [];
    for (final l in lines) {
      final cl = l.trim();
      if (cl.isEmpty) continue;
      if (_isNoiseOrHeader(cl) || _isEmptyCellMarker(cl)) continue;
      if (!_isMetadataLine(cl)) {
        plainCandidates.add(cl);
        continue;
      }
      // Nếu dòng có chứa metadata (VD: "Thứ 2 07:00-09:30 Lập trình Flutter (P.A101)"),
      // tách phần metadata ra để giữ lại tên môn học nếu có.
      final stripped = _stripMetadataTokens(cl);
      if (stripped.isNotEmpty &&
          !_isNoiseOrHeader(stripped) &&
          !_isEmptyCellMarker(stripped) &&
          !isProhibitedSubjectName(stripped)) {
        return stripped;
      }
    }
    if (plainCandidates.isNotEmpty) {
      // Nếu tên môn học bị xuống dòng thành 2 dòng liên tiếp (không có metadata ở giữa), ghép lại
      return plainCandidates.take(2).join(' ').trim();
    }
    return '';
  }

  String _stripMetadataTokens(String line) {
    var s = line;
    s = s.replaceAll(_clockTimeRangeRegex, ' ');
    s = s.replaceAll(_lessonPeriodRangeRegex, ' ');
    s = s.replaceAll(_lessonPeriodRegex, ' ');
    s = s.replaceAll(_parenthesizedPeriodRegex, ' ');
    s = s.replaceAll(_teacherRegex, ' ');
    s = s.replaceAll(_roomRegex, ' ');
    s = s.replaceAll(_onlineRegex, ' ');
    s = s.replaceAll(
      RegExp(
        r'\b(?:thứ\s*[2-7]|thứ\s*(?:hai|ba|tư|năm|sáu|bảy)|chủ\s*nhật|t[2-7]|cn)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    s = s.replaceAll(RegExp(r'[\(\)\[\],;]+'), ' ');
    s = s.replaceAll(RegExp(r'^[\s\-–—:|/]+|[\s\-–—:|/]+$'), '');
    s = s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    return s;
  }

  bool _isDayHeaderBlock(OcrTextBlock b) {
    final text = b.text.trim();
    if (text.isEmpty) return false;
    if (_hpRegex.hasMatch(text) ||
        _teacherRegex.hasMatch(text) ||
        _roomRegex.hasMatch(text) ||
        _clockTimeRangeRegex.hasMatch(text) ||
        _lessonPeriodRegex.hasMatch(text) ||
        _parenthesizedPeriodRegex.hasMatch(text)) {
      return false;
    }
    return _detectDayOfWeek(text) != null;
  }

  String? _detectSessionName(String text) {
    final lower = text.trim().toLowerCase();
    if (RegExp(r'^(?:buổi\s*)?sáng$').hasMatch(lower)) return 'Sáng';
    if (RegExp(r'^(?:buổi\s*)?chiều$').hasMatch(lower)) return 'Chiều';
    if (RegExp(r'^(?:buổi\s*)?tối$').hasMatch(lower)) return 'Tối';
    return null;
  }

  List<List<OcrTextBlock>> _clusterBlocksVertically(List<OcrTextBlock> blocks) {
    if (blocks.isEmpty) return [];
    final List<List<OcrTextBlock>> clusters = [];
    List<OcrTextBlock> currentCluster = [blocks.first];

    for (int i = 1; i < blocks.length; i++) {
      final prev = currentCluster.last;
      final curr = blocks[i];
      final gap = curr.top - prev.bottom;
      final isNewCourseStart = RegExp(
        r'^(?:HP|Học\s*phần)[:\.\s]+',
        caseSensitive: false,
      ).hasMatch(curr.text.trim());

      if (isNewCourseStart || gap > 40) {
        clusters.add(currentCluster);
        currentCluster = [curr];
      } else {
        currentCluster.add(curr);
      }
    }
    clusters.add(currentCluster);
    return clusters;
  }

  int? _detectDayOfWeek(String text) {
    final lower = text.toLowerCase().trim();
    if (lower.isEmpty) return null;

    final tokens = lower
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return null;

    for (int i = 0; i < tokens.length; i++) {
      final t = tokens[i];

      // Chủ nhật: "chủ" + "nhật" hoặc "cn" hoặc "sun" / "sunday"
      if (t == 'cn' || t == 'sun' || t == 'sunday') return 7;
      if (t == 'chủ' && i + 1 < tokens.length && tokens[i + 1] == 'nhật') {
        return 7;
      }
      if (t == 'chu' && i + 1 < tokens.length && tokens[i + 1] == 'nhat') {
        return 7;
      }

      // Thứ hai / Thứ 2 / T2 / Mon / Monday
      if (t == 't2' ||
          t == 'thứ2' ||
          t == 'thu2' ||
          t == 'mon' ||
          t == 'monday') {
        return 1;
      }
      if (t == 't3' || t == 'thứ3' || t == 'thu3') return 2;
      if (t == 't4' || t == 'thứ4' || t == 'thu4') return 3;
      if (t == 't5' || t == 'thứ5' || t == 'thu5') return 4;
      if (t == 't6' || t == 'thứ6' || t == 'thu6') return 5;
      if (t == 't7' || t == 'thứ7' || t == 'thu7') return 6;
      if ((t == 'thứ' || t == 'thu') && i + 1 < tokens.length) {
        final next = tokens[i + 1];
        if (next == '2' || next == 'hai') return 1;
        if (next == '3' || next == 'ba') return 2;
        if (next == '4' || next == 'tư' || next == 'tu') return 3;
        if (next == '5' || next == 'năm' || next == 'nam') return 4;
        if (next == '6' || next == 'sáu' || next == 'sau') return 5;
        if (next == '7' || next == 'bảy' || next == 'bay') return 6;
      }

      // Thứ ba / T3 / Tue / Tuesday
      if (t == 't3' || t == 'tue' || t == 'tuesday') return 2;

      // Thứ tư / T4 / Wed / Wednesday
      if (t == 't4' || t == 'wed' || t == 'wednesday') return 3;

      // Thứ năm / T5 / Thu / Thursday (lưu ý: chỉ khi token đứng riêng là "thu" hoặc "t5" hoặc "thursday")
      if (t == 't5' || t == 'thursday' || t == 'thu') return 4;

      // Thứ sáu / T6 / Fri / Friday
      if (t == 't6' || t == 'fri' || t == 'friday') return 5;

      // Thứ bảy / T7 / Sat / Saturday
      if (t == 't7' || t == 'sat' || t == 'saturday') return 6;
    }

    return null;
  }

  String? _normalizeTime(String? input) {
    if (input == null) return null;
    var cleaned = input.replaceAll('h', ':').replaceAll('H', ':').trim();
    if (cleaned.endsWith(':')) {
      cleaned = '${cleaned}00';
    }
    final match = RegExp(r'^(\d{1,2}):(\d{1,2})$').firstMatch(cleaned);
    if (match == null) return null;
    final hour = int.tryParse(match.group(1)!);
    final minute = int.tryParse(match.group(2)!);
    if (hour == null || hour < 0 || hour > 23) return null;
    if (minute == null || minute < 0 || minute > 59) return null;
    return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
  }

  _MappedTime? _mapPeriodsToTime(int pStart, int pEnd, {String? sessionHint}) {
    if (pStart <= 0 || pEnd <= 0 || pStart > pEnd) return null;

    final hint = sessionHint?.toLowerCase() ?? '';

    // Nếu sessionHint chỉ định rõ 'chiều' nhưng tiết được ghi theo ca sáng (1..4), quy đổi sang 7..10
    int effStart = pStart;
    int effEnd = pEnd;
    if (hint.contains('chiều') && pStart <= 4 && pEnd <= 4) {
      effStart = pStart + 6;
      effEnd = pEnd + 6;
    }

    // Sử dụng bảng quy đổi giờ học chính thức từ ClassPeriodTimeMapper (Phase 6D.2)
    final mapping = ClassPeriodTimeMapper.mapPeriodsToTime(effStart, effEnd);
    if (mapping != null) {
      return _MappedTime(mapping.startTime, mapping.endTime);
    }

    // Không tự bịa giờ cho các tiết chưa có cấu hình chính thức (ví dụ tiết 5, 6 hoặc ngoài bảng)
    return null;
  }

  String _cleanSubjectName(String raw) {
    var s = raw.trim();
    s = s
        .replaceAll(
          RegExp(
            r'^(?:(?:HP|Học\s*phần|Tên\s*HP|Mã\s*HP|Môn\s*học|Môn)\s*[:\.\-]\s*|HP\s+)',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    s = s.replaceAll(RegExp(r'^[A-Za-z0-9\._\-]{3,10}\s*[-–—:]\s*'), '').trim();
    s = s.replaceAll(RegExp(r'^[\[\(\{"\x27]+|[\]\)\}"\x27]+$'), '').trim();
    return s;
  }

  bool _isMetadataLine(String line) {
    if (_clockTimeRangeRegex.hasMatch(line)) return true;
    if (_lessonPeriodRegex.hasMatch(line)) return true;
    if (_parenthesizedPeriodRegex.hasMatch(line)) return true;
    if (_teacherRegex.hasMatch(line)) return true;
    if (_roomRegex.hasMatch(line)) return true;
    if (_onlineRegex.hasMatch(line)) return true;
    if (_detectDayOfWeek(line) != null) return true;
    return false;
  }

  void _detectIntraBatchConflicts(List<ImportedScheduleItem> items) {
    for (int i = 0; i < items.length; i++) {
      final a = items[i];
      if (a.hasError ||
          a.dayOfWeek == null ||
          a.startTime == null ||
          a.endTime == null) {
        continue;
      }
      final aStart = timeStringToMinutes(a.startTime);
      final aEnd = timeStringToMinutes(a.endTime);
      if (aStart == null || aEnd == null || aStart >= aEnd) continue;

      for (int j = i + 1; j < items.length; j++) {
        final b = items[j];
        if (b.hasError ||
            b.dayOfWeek == null ||
            b.startTime == null ||
            b.endTime == null) {
          continue;
        }
        if (a.dayOfWeek != b.dayOfWeek) continue;

        final bStart = timeStringToMinutes(b.startTime);
        final bEnd = timeStringToMinutes(b.endTime);
        if (bStart == null || bEnd == null || bStart >= bEnd) continue;

        if (aStart < bEnd && bStart < aEnd) {
          b.status = ImportItemStatus.warningOverlap;
          b.warningMessage =
              'Trùng giờ với ${a.matchedSubjectName} (${a.startTime} - ${a.endTime}) trong cùng file';
          if (a.status != ImportItemStatus.warningOverlap) {
            a.status = ImportItemStatus.warningOverlap;
            a.warningMessage =
                'Trùng giờ với ${b.matchedSubjectName} (${b.startTime} - ${b.endTime}) trong cùng file';
          }
        }
      }
    }
  }

  ClassSchedule? _findOverlapping(
    List<ClassSchedule> existing,
    int dayOfWeek,
    String start,
    String end,
  ) {
    final startMin = timeStringToMinutes(start);
    final endMin = timeStringToMinutes(end);
    if (startMin == null || endMin == null || startMin >= endMin) return null;

    for (final s in existing) {
      if (s.dayOfWeek == dayOfWeek && s.isActive) {
        if (startMin < s.endMinutesSinceMidnight &&
            s.startMinutesSinceMidnight < endMin) {
          return s;
        }
      }
    }
    return null;
  }
}

class _DayColumn {
  final int dayOfWeek;
  final OcrTextBlock block;
  const _DayColumn({required this.dayOfWeek, required this.block});
}

class _ColumnBounds {
  final int dayOfWeek;
  final OcrTextBlock headerBlock;
  final double leftBound;
  final double rightBound;
  const _ColumnBounds({
    required this.dayOfWeek,
    required this.headerBlock,
    required this.leftBound,
    required this.rightBound,
  });
}

class _RowBounds {
  final String? sessionName;
  final int? startPeriod;
  final int? endPeriod;
  final String? startTime;
  final String? endTime;
  final OcrTextBlock headerBlock;
  final double topBound;
  final double bottomBound;
  const _RowBounds({
    this.sessionName,
    this.startPeriod,
    this.endPeriod,
    this.startTime,
    this.endTime,
    required this.headerBlock,
    required this.topBound,
    required this.bottomBound,
  });
}

class _TableRowHeader {
  final OcrTextBlock block;
  final String? sessionName;
  final int? startPeriod;
  final int? endPeriod;
  final String? startTime;
  final String? endTime;
  const _TableRowHeader({
    required this.block,
    this.sessionName,
    this.startPeriod,
    this.endPeriod,
    this.startTime,
    this.endTime,
  });
}

class _DayRowBounds {
  final int dayOfWeek;
  final OcrTextBlock headerBlock;
  final double topBound;
  final double bottomBound;
  const _DayRowBounds({
    required this.dayOfWeek,
    required this.headerBlock,
    required this.topBound,
    required this.bottomBound,
  });
}

class _PeriodOrTimeColumn {
  final OcrTextBlock block;
  final int? startPeriod;
  final int? endPeriod;
  final String? startTime;
  final String? endTime;
  const _PeriodOrTimeColumn({
    required this.block,
    this.startPeriod,
    this.endPeriod,
    this.startTime,
    this.endTime,
  });
}

class _PeriodColBounds {
  final int? startPeriod;
  final int? endPeriod;
  final String? startTime;
  final String? endTime;
  final double leftBound;
  final double rightBound;
  const _PeriodColBounds({
    this.startPeriod,
    this.endPeriod,
    this.startTime,
    this.endTime,
    required this.leftBound,
    required this.rightBound,
  });
}

class _MappedTime {
  final String start;
  final String end;
  const _MappedTime(this.start, this.end);
}

// ============================================================================
// 4. BỘ ĐIỀU PHỐI QUY TRÌNH NHẬP ẢNH (COORDINATOR)
// ============================================================================

class ImageTimetableCoordinator {
  final TimetableImagePicker imagePicker;
  final ImageTextRecognizer textRecognizer;
  final ImageTimetableTextParser textParser;

  ImageTimetableCoordinator({
    TimetableImagePicker? imagePicker,
    ImageTextRecognizer? textRecognizer,
    ImageTimetableTextParser? textParser,
  }) : imagePicker = imagePicker ?? DeviceTimetableImagePicker(),
       textRecognizer = textRecognizer ?? GoogleMlKitTextRecognizer(),
       textParser = textParser ?? PatternBasedTimetableTextParser();
}
