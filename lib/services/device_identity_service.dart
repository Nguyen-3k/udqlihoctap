import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'web_storage.dart';

/// Dịch vụ quản lý định danh thiết bị độc lập (Installation ID) cho ExamPilot (Phase 7B.0).
///
/// Nguyên tắc bảo mật & Quản lý danh tính:
/// - Tạo mã định danh UUIDv4 ngẫu nhiên độc lập khi ứng dụng được cài đặt lần đầu.
/// - Lưu trữ kiên định trong Android Keystore / Keychain thông qua FlutterSecureStorage
///   (kèm fallback WebPinStorage trên Web Preview và Test environment).
/// - Giúp Edge Function theo dõi số lượt phân tích AI trong ngày và kiểm soát tốc độ gọi (Rate Limiting).
/// - Tuyệt đối không coi installation_id là cơ chế bảo mật xác thực danh tính hoàn hảo (vì không có đăng nhập),
///   mà kết hợp cùng IP rate limit, concurrency locking và hạn mức toàn hệ thống (Global Cap).
class DeviceIdentityService {
  static const String keyInstallationId = 'exampilot_installation_id';

  static final DeviceIdentityService instance = DeviceIdentityService._();
  factory DeviceIdentityService() => instance;

  final FlutterSecureStorage _secureStorage;
  final bool isWebPreview;
  String? _cachedId;

  DeviceIdentityService.withStorage({
    FlutterSecureStorage? secureStorage,
    bool useWebPreview = false,
  }) : _secureStorage =
           secureStorage ??
           const FlutterSecureStorage(aOptions: AndroidOptions.defaultOptions),
       isWebPreview = useWebPreview || kIsWeb;

  DeviceIdentityService._()
    : _secureStorage = const FlutterSecureStorage(
        aOptions: AndroidOptions.defaultOptions,
      ),
      isWebPreview = kIsWeb;

  bool get _isTestEnvironment {
    final binding = WidgetsBinding.instance.runtimeType.toString();
    return binding.contains('Test');
  }

  bool get _shouldUseWebStorage {
    if (isWebPreview || _isTestEnvironment) return true;
    return false;
  }

  /// Lấy installation_id hiện tại (nếu đã cache trong memory)
  String? get cachedInstallationId => _cachedId;

  /// Lấy hoặc khởi tạo installation_id duy nhất cho thiết bị
  Future<String> getInstallationId() async {
    if (_cachedId != null && _cachedId!.isNotEmpty) {
      return _cachedId!;
    }

    try {
      String? storedId;
      if (_shouldUseWebStorage) {
        storedId = WebPinStorage.getValue(keyInstallationId);
      } else {
        try {
          storedId = await _secureStorage.read(key: keyInstallationId);
        } catch (_) {
          storedId = WebPinStorage.getValue(keyInstallationId);
        }
      }

      if (storedId != null && storedId.trim().isNotEmpty) {
        _cachedId = storedId.trim();
        return _cachedId!;
      }

      // Tạo UUIDv4 mới
      final newId = generateUuidV4();
      await setInstallationId(newId);
      return newId;
    } catch (_) {
      // Fallback an toàn nếu có lỗi storage
      final fallbackId = generateUuidV4();
      _cachedId = fallbackId;
      return fallbackId;
    }
  }

  /// Thiết lập hoặc ghi đè installation_id (hữu ích cho testing)
  Future<void> setInstallationId(String id) async {
    _cachedId = id.trim();
    if (_shouldUseWebStorage) {
      WebPinStorage.setValue(keyInstallationId, _cachedId!);
    } else {
      try {
        await _secureStorage.write(key: keyInstallationId, value: _cachedId!);
      } catch (_) {
        WebPinStorage.setValue(keyInstallationId, _cachedId!);
      }
    }
  }

  /// Xóa cache và reset installation_id
  Future<void> resetForTesting() async {
    _cachedId = null;
    if (_shouldUseWebStorage) {
      WebPinStorage.removeValue(keyInstallationId);
    } else {
      try {
        await _secureStorage.delete(key: keyInstallationId);
      } catch (_) {
        WebPinStorage.removeValue(keyInstallationId);
      }
    }
  }

  /// Hàm tạo UUIDv4 độc lập bằng CSPRNG (Random.secure)
  static String generateUuidV4() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));

    // Đặt version = 4 (0100xxxx)
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    // Đặt variant = 1 (10xxxxxx)
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join('');
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20, 32)}';
  }
}
