import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';

/// Lỗi xác thực ảnh thời khóa biểu
class ImageValidationException implements Exception {
  final String message;
  final String errorCode;

  ImageValidationException(this.message, {this.errorCode = 'INVALID_IMAGE'});

  @override
  String toString() => message;
}

/// Tiện ích kiểm tra tính hợp lệ và tối ưu hóa ảnh trước khi gửi tới Gemini Vision (Phase 7B.0).
///
/// Hạn mức & Tiêu chuẩn:
/// - Dung lượng ảnh tối đa: 8 MB.
/// - Kích thước cạnh dài tối đa: 2,048 px (vừa đủ nhận diện chữ rõ nét, vừa tiết kiệm băng thông và token).
/// - Định dạng hợp lệ: JPG, JPEG, PNG, WEBP.
class ImageOptimizer {
  static const int maxFileSizeBytes = 8 * 1024 * 1024; // 8 MB
  static const int maxLongEdgePixels = 2048; // 2,048 px

  /// Kiểm tra sơ bộ định dạng ảnh dựa trên magic bytes
  static bool isValidImageFormat(Uint8List bytes) {
    if (bytes.length < 4) return false;
    // JPEG magic bytes: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return true;
    }
    // PNG magic bytes: 89 50 4E 47
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    // WEBP magic bytes: RIFF....WEBP
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    return false;
  }

  /// Kiểm tra dung lượng và kích thước ảnh, tự động scale nhỏ nếu cạnh dài vượt 2,048 px
  static Future<Uint8List> validateAndOptimizeImage({
    required Uint8List bytes,
    int maxSizeBytes = maxFileSizeBytes,
    int maxLongEdge = maxLongEdgePixels,
  }) async {
    if (bytes.isEmpty) {
      throw ImageValidationException(
        'Tệp ảnh rỗng, không có dữ liệu để phân tích.',
        errorCode: 'EMPTY_IMAGE',
      );
    }

    if (bytes.lengthInBytes > maxSizeBytes) {
      throw ImageValidationException(
        'Dung lượng ảnh (${(bytes.lengthInBytes / (1024 * 1024)).toStringAsFixed(1)} MB) '
        'vượt quá giới hạn tối đa 8 MB. Vui lòng chọn ảnh có độ phân giải vừa phải.',
        errorCode: 'IMAGE_TOO_LARGE',
      );
    }

    // Nếu không thể instantiate codec (ví dụ test môi trường không có UI), trả về bytes gốc
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final width = image.width;
      final height = image.height;
      final longEdge = max(width, height);

      // Nếu ảnh đã nằm trong giới hạn 2,048 px, giữ nguyên để đảm bảo chất lượng nét nhất
      if (longEdge <= maxLongEdge) {
        return bytes;
      }

      // Tính toán kích thước mới giữ nguyên tỷ lệ khung hình
      final scale = maxLongEdge / longEdge;
      final targetWidth = max(1, (width * scale).round());
      final targetHeight = max(1, (height * scale).round());

      final resizedCodec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      final resizedFrame = await resizedCodec.getNextFrame();
      final resizedImage = resizedFrame.image;

      final byteData = await resizedImage.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (byteData != null) {
        final resizedBytes = byteData.buffer.asUint8List();
        if (resizedBytes.isNotEmpty) {
          return resizedBytes;
        }
      }
      return bytes;
    } catch (e) {
      // Trong môi trường Headless Unit Test hoặc định dạng mock, không ném lỗi nếu bytes <= maxSizeBytes
      if (kDebugMode) {
        debugPrint('[ImageOptimizer] instantiateImageCodec skipped/failed: $e');
      }
      return bytes;
    }
  }
}
