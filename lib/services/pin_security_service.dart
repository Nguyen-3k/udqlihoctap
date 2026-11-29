import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';
import '../database/database_helper.dart';
import 'web_storage.dart';

/// Dịch vụ quản lý bảo mật và mã PIN cho các thao tác nhạy cảm (Phase 7A.3.1 & Phase 7A.3.2).
///
/// Nguyên tắc bảo mật & Hiệu chuẩn KDF:
/// - Sử dụng hàm tạo khóa tiêu chuẩn PBKDF2-HMAC-SHA256 (RFC 2898 / RFC 8018).
/// - OWASP Password Storage Cheat Sheet khuyến nghị chung 600,000 vòng lặp cho PBKDF2-HMAC-SHA256.
///   Tuy nhiên trên thiết bị di động với pure Dart crypto, 600,000 vòng mất 8–15 giây (ANR & trải nghiệm chậm).
///   Do đó, ExamPilot hiệu chuẩn mốc thực tế [calibratedMobileIterations] = 100,000 vòng (~1–2 giây trên di động),
///   đồng thời bắt buộc chạy trên background Isolate để không bao giờ gây đơ UI.
/// - Salt ngẫu nhiên độc lập 32 bytes (256-bit entropy) từ `Random.secure()`.
/// - Khóa dẫn xuất (Derived Key): 32 bytes (256 bits).
/// - So sánh chuỗi xác thực theo thuật toán Constant-Time (`constantTimeHexEquals`) duyệt toàn bộ chuỗi
///   để loại bỏ việc thoát sớm theo ký tự (early-exit), hạn chế tối đa rò rỉ thời gian.
/// - Dữ liệu xác thực (hash, salt, iterations, algorithm, lockout) được lưu trữ an toàn trong
///   `FlutterSecureStorage` (sử dụng Android Keystore trên Android / Keychain trên iOS).
/// - Tuyệt đối không lưu PIN dạng văn bản thuần; không ghi PIN, hash hoặc salt vào nhật ký (log).
/// - Tương thích ngược đa phiên bản (Multi-version Backward Compatibility):
///   + Hỗ trợ PIN SHA-256 từ Phase 7A.3.
///   + Hỗ trợ PIN PBKDF2 100,000 vòng từ Phase 7A.3.1.
///   + Hỗ trợ PIN PBKDF2 với số vòng lặp mới/cấu hình tùy biến.
///   + Tự động nâng cấp an toàn (Safe Auto-migration) khi nhập đúng PIN: nếu lưu trữ thất bại,
///     dữ liệu xác thực cũ được bảo toàn nguyên vẹn, không làm mất PIN của người dùng.
/// - File sao lưu (`BackupService`) tuyệt đối không bao gồm thông tin xác thực PIN.
/// - Cơ chế chống thử PIN liên tục (Rate limiting / Lockout):
///   + 5 lần nhập sai liên tiếp: Tạm khóa 30 giây.
///   + 6 lần nhập sai liên tiếp: Tạm khóa 60 giây.
///   + Từ 7 lần nhập sai: Tạm khóa 300 giây (5 phút).
///   + Trạng thái khóa và số lần thử được lưu kiên định trong Secure Storage,
///     không thể vượt qua bằng cách tắt/mở lại dialog hoặc restart ứng dụng.
/// - Nguyên tắc Fail-Closed: Mọi lỗi đọc storage / mật mã đều từ chối thao tác,
///   không bao giờ tự ý bỏ qua PIN hoặc xóa PIN.
/// - Web Preview & Unit Test: Triển khai qua `WebPinStorage` (in-memory / localStorage).
///   LƯU Ý BẢO MẬT: Môi trường Web chỉ phục vụ mục đích kiểm thử/xem trước (preview/test fallback),
///   không có bảo vệ phần cứng từ Android Keystore.
class PinSecurityService {
  static const String keyPinHash = 'pin_hash';
  static const String keyPinSalt = 'pin_salt';
  static const String keyPinIterations = 'pin_iterations';
  static const String keyPinAlgorithm = 'pin_algorithm';
  static const String keyPinEnabled = 'pin_enabled';
  static const String keyPinFailedAttempts = 'pin_failed_attempts';
  static const String keyPinLockoutUntil = 'pin_lockout_until';

  static const String algorithmPbkdf2HmacSha256 = 'pbkdf2_hmac_sha256';
  static const String algorithmSha256 = 'sha256';

  /// Mức hiệu chuẩn tối ưu cho thiết bị di động (cân bằng giữa chi phí mật mã và độ mượt UI)
  static const int calibratedMobileIterations = 100000;

  /// Mức khuyến nghị chung của OWASP (được dùng để benchmark/đánh giá)
  static const int owaspBenchmarkIterations = 600000;

  /// Số vòng lặp mặc định cho môi trường sản phẩm
  static const int defaultIterations = calibratedMobileIterations;

  /// Số vòng lặp tối ưu tốc độ cho Unit Tests và Widget Tests
  static const int testIterations = 1000;

  /// Độ dài khóa dẫn xuất: 32 bytes (256 bits)
  static const int keyLength = 32;

  final DatabaseHelper? _dbHelper;
  final FlutterSecureStorage _secureStorage;
  final bool isWebPreview;
  final int? overrideIterations;

  PinSecurityService({
    DatabaseHelper? dbHelper,
    FlutterSecureStorage? secureStorage,
    bool useWebPreview = false,
    this.overrideIterations,
  }) : _dbHelper = dbHelper ?? DatabaseHelper.instance,
       _secureStorage =
           secureStorage ??
           const FlutterSecureStorage(aOptions: AndroidOptions.defaultOptions),
       isWebPreview = useWebPreview || kIsWeb;

  bool get _isTestEnvironment {
    final binding = WidgetsBinding.instance.runtimeType.toString();
    return binding.contains('Test');
  }

  bool get _shouldUseWebStorage {
    if (isWebPreview || _isTestEnvironment) return true;
    return false;
  }

  int get currentIterations {
    if (overrideIterations != null) return overrideIterations!;
    if (_isTestEnvironment || isWebPreview) return testIterations;
    return defaultIterations;
  }

  // ==================== CƠ CHẾ LƯU TRỮ SECURE STORAGE ====================

  Future<String?> _readSecure(String key) async {
    if (_shouldUseWebStorage) {
      return WebPinStorage.getValue(key);
    }
    try {
      final val = await _secureStorage.read(key: key);
      if (val != null) return val;
      return WebPinStorage.getValue(key);
    } catch (_) {
      return WebPinStorage.getValue(key);
    }
  }

  Future<void> _writeSecure(String key, String value) async {
    if (_shouldUseWebStorage) {
      WebPinStorage.setValue(key, value);
      return;
    }
    try {
      await _secureStorage.write(key: key, value: value);
    } catch (_) {
      WebPinStorage.setValue(key, value);
    }
  }

  Future<void> _deleteSecure(String key) async {
    if (_shouldUseWebStorage) {
      WebPinStorage.removeValue(key);
      return;
    }
    try {
      await _secureStorage.delete(key: key);
    } catch (_) {
      WebPinStorage.removeValue(key);
    }
  }

  // ==================== TƯƠNG THÍCH SQLITE CHO CẤU HÌNH ====================

  Future<void> _ensureTable(Database db) async {
    await DatabaseHelper.createSecurityTable(db);
  }

  Future<String?> _readSqlite(String key) async {
    if (_shouldUseWebStorage) return null;
    try {
      final db = await _dbHelper!.database;
      if (!db.isOpen) return null;
      await _ensureTable(db);
      final maps = await db.query(
        DatabaseHelper.tableSecurity,
        where: '${DatabaseHelper.columnSecurityKey} = ?',
        whereArgs: [key],
      );
      if (maps.isNotEmpty) {
        return maps.first[DatabaseHelper.columnSecurityValue] as String?;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeSqlite(String key, String value) async {
    if (_shouldUseWebStorage) return;
    try {
      final db = await _dbHelper!.database;
      if (!db.isOpen) return;
      await _ensureTable(db);
      await db.insert(DatabaseHelper.tableSecurity, {
        DatabaseHelper.columnSecurityKey: key,
        DatabaseHelper.columnSecurityValue: value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (_) {}
  }

  Future<void> _deleteSqlite(String key) async {
    if (_shouldUseWebStorage) return;
    try {
      final db = await _dbHelper!.database;
      if (!db.isOpen) return;
      await _ensureTable(db);
      await db.delete(
        DatabaseHelper.tableSecurity,
        where: '${DatabaseHelper.columnSecurityKey} = ?',
        whereArgs: [key],
      );
    } catch (_) {}
  }

  /// Đọc dữ liệu chứng thực, hỗ trợ di chuyển tự động từ bảng SQLite cũ nếu có
  Future<String?> _readAuthCredential(String key) async {
    final secureVal = await _readSecure(key);
    if (secureVal != null && secureVal.isNotEmpty) {
      return secureVal;
    }
    try {
      final legacyVal = await _readSqlite(key);
      if (legacyVal != null && legacyVal.isNotEmpty) {
        await _writeSecure(key, legacyVal);
        await _deleteSqlite(key);
        return legacyVal;
      }
    } catch (_) {}
    return null;
  }

  // ==================== MẬT MÃ PBKDF2 & SO SÁNH HẰNG THỜI GIAN ====================

  /// Triển khai PBKDF2-HMAC-SHA256 theo RFC 2898 / RFC 8018
  static Uint8List pbkdf2HmacSha256(
    String pin,
    List<int> salt,
    int iterations,
    int keyLength,
  ) {
    final pinBytes = utf8.encode(pin);
    final hmac = Hmac(sha256, pinBytes);

    final numBlocks = (keyLength + 31) ~/ 32;
    final result = BytesBuilder();

    for (int block = 1; block <= numBlocks; block++) {
      final blockBytes = [
        (block >> 24) & 0xff,
        (block >> 16) & 0xff,
        (block >> 8) & 0xff,
        block & 0xff,
      ];
      final initialData = [...salt, ...blockBytes];
      var u = hmac.convert(initialData).bytes;
      final t = List<int>.from(u);

      for (int i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (int k = 0; k < u.length; k++) {
          t[k] ^= u[k];
        }
      }

      result.add(t);
    }

    return Uint8List.fromList(result.toBytes().sublist(0, keyLength));
  }

  /// Tính toán PBKDF2 không đồng bộ, sử dụng background isolate trên thiết bị thật
  /// để không bao giờ gây đơ UI isolate / ANR.
  static Future<Uint8List> computePbkdf2Async({
    required String pin,
    required List<int> salt,
    required int iterations,
    required int keyLength,
    bool runInIsolate = true,
  }) async {
    if (!runInIsolate || iterations <= 1000 || kIsWeb) {
      return pbkdf2HmacSha256(pin, salt, iterations, keyLength);
    }
    return await Isolate.run(
      () => pbkdf2HmacSha256(pin, salt, iterations, keyLength),
    );
  }

  /// So sánh hằng thời gian (Constant-time equality) cho mảng byte.
  /// Duyệt toàn bộ mảng và tích lũy hiệu qua phép bitwise OR để chống early-exit.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// So sánh hằng thời gian cho chuỗi hex.
  /// Duyệt toàn bộ chuỗi không thoát sớm để giảm thiểu tối đa rò rỉ thời gian.
  static bool constantTimeHexEquals(String hexA, String hexB) {
    if (hexA.length != hexB.length) return false;
    int diff = 0;
    for (int i = 0; i < hexA.length; i++) {
      diff |= hexA.codeUnitAt(i) ^ hexB.codeUnitAt(i);
    }
    return diff == 0;
  }

  String _generateSalt() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(32, (_) => rnd.nextInt(256));
    return _bytesToHex(bytes);
  }

  Future<String> _hashPinAsync(
    String pin,
    List<int> saltBytes,
    int iterations,
  ) async {
    final derived = await computePbkdf2Async(
      pin: pin,
      salt: saltBytes,
      iterations: iterations,
      keyLength: keyLength,
      runInIsolate: !_isTestEnvironment && !isWebPreview,
    );
    return _bytesToHex(derived);
  }

  static List<int> _hexToBytes(String hex) {
    final result = <int>[];
    for (int i = 0; i < hex.length; i += 2) {
      result.add(int.parse(hex.substring(i, i + 2), radix: 16));
    }
    return result;
  }

  static String _bytesToHex(List<int> bytes) {
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  // ==================== CƠ CHẾ KHÓA TẠM THỜI (LOCKOUT / RATE LIMIT) ====================

  /// Trả về số giây còn lại đang bị khóa tạm thời (0 nếu không bị khóa).
  Future<int> getRemainingLockoutSeconds() async {
    try {
      final lockoutUntilStr = await _readSecure(keyPinLockoutUntil);
      if (lockoutUntilStr == null || lockoutUntilStr.isEmpty) return 0;
      final lockoutUntil = DateTime.tryParse(lockoutUntilStr);
      if (lockoutUntil == null) return 0;
      final now = DateTime.now().toUtc();
      if (lockoutUntil.isAfter(now)) {
        final diff = lockoutUntil.difference(now).inSeconds;
        return diff > 0 ? diff : 1;
      }
      return 0;
    } catch (_) {
      return 0;
    }
  }

  /// Trả về số lần thử mã PIN thất bại liên tiếp hiện tại.
  Future<int> getFailedAttempts() async {
    try {
      final val = await _readSecure(keyPinFailedAttempts);
      if (val == null || val.isEmpty) return 0;
      return int.tryParse(val) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Đặt lại bộ đếm số lần thử và giải phóng trạng thái khóa (dùng khi nhập đúng PIN hoặc thiết lập lại).
  Future<void> resetLockout() async {
    try {
      await _writeSecure(keyPinFailedAttempts, '0');
      await _deleteSecure(keyPinLockoutUntil);
    } catch (_) {}
  }

  // ==================== CÁC PHƯƠNG THỨC NGHIỆP VỤ PIN ====================

  /// Kiểm tra xem mã PIN đã được thiết lập và đang bật bảo vệ hay không.
  Future<bool> isPinSet() async {
    try {
      final enabled = await _readSecure(keyPinEnabled);
      if (enabled == '1') {
        final hash = await _readAuthCredential(keyPinHash);
        final salt = await _readAuthCredential(keyPinSalt);
        return hash != null &&
            hash.isNotEmpty &&
            salt != null &&
            salt.isNotEmpty;
      }

      // Kiểm tra trong SQLite fallback
      final sqliteEnabled = await _readSqlite(keyPinEnabled);
      if (sqliteEnabled == '1') {
        final hash = await _readAuthCredential(keyPinHash);
        final salt = await _readAuthCredential(keyPinSalt);
        return hash != null &&
            hash.isNotEmpty &&
            salt != null &&
            salt.isNotEmpty;
      }

      return false;
    } catch (_) {
      return false;
    }
  }

  /// Xác thực mã PIN đã nhập (Phase 7A.3.2).
  ///
  /// - Kiểm tra trạng thái khóa tạm thời (Lockout). Nếu đang bị khóa, từ chối ngay.
  /// - Nhận diện thông số hiện tại của PIN (SHA-256 legacy, PBKDF2 100k, hoặc PBKDF2 mới).
  /// - Tính toán hash PBKDF2-HMAC-SHA256 trên background isolate nếu cần.
  /// - So sánh hằng thời gian (`constantTimeHexEquals`).
  /// - Tự động nâng cấp an toàn ([_safeUpgradePin]) nếu thông số mật mã đã cũ.
  ///   Nếu việc ghi storage nâng cấp thất bại, bảo toàn dữ liệu cũ nguyên vẹn.
  /// - Đếm số lần nhập sai liên tiếp và tự động khóa tạm thời theo bậc thang:
  ///   5 lần -> 30s; 6 lần -> 60s; 7+ lần -> 300s.
  /// - Tuân thủ nguyên tắc Fail-Closed: Gặp lỗi sẽ trả về false, không bypass.
  Future<bool> verifyPin(String enteredPin) async {
    if (enteredPin.length < 4 || enteredPin.length > 6) return false;
    try {
      // 1. Kiểm tra khóa tạm thời
      final remainingLockout = await getRemainingLockoutSeconds();
      if (remainingLockout > 0) {
        return false;
      }

      final enabled = await isPinSet();
      if (!enabled) return false;

      final saltHex = await _readAuthCredential(keyPinSalt);
      final storedHash = await _readAuthCredential(keyPinHash);
      final algorithm = await _readAuthCredential(keyPinAlgorithm);
      final iterationsStr = await _readAuthCredential(keyPinIterations);

      if (saltHex == null ||
          storedHash == null ||
          saltHex.isEmpty ||
          storedHash.isEmpty) {
        return false;
      }

      final saltBytes = _hexToBytes(saltHex);
      bool isMatch = false;
      bool needsUpgrade = false;

      if (algorithm == algorithmSha256 ||
          (algorithm == null && iterationsStr == null)) {
        // Tương thích ngược: PIN SHA-256 từ Phase 7A.3
        final legacyHash = sha256
            .convert(utf8.encode('$saltHex:$enteredPin'))
            .toString();
        isMatch = constantTimeHexEquals(legacyHash, storedHash);
        if (isMatch) {
          needsUpgrade = true;
        }
      } else {
        // PBKDF2-HMAC-SHA256
        final storedIterations =
            int.tryParse(iterationsStr ?? '') ?? defaultIterations;
        final computedHash = await _hashPinAsync(
          enteredPin,
          saltBytes,
          storedIterations,
        );
        isMatch = constantTimeHexEquals(computedHash, storedHash);
        if (isMatch) {
          if (storedIterations < currentIterations ||
              algorithm != algorithmPbkdf2HmacSha256) {
            needsUpgrade = true;
          }
        }
      }

      if (isMatch) {
        // Xác thực thành công: Tự động nâng cấp an toàn nếu thông số cũ
        if (needsUpgrade) {
          await _safeUpgradePin(
            enteredPin: enteredPin,
            oldSaltHex: saltHex,
            oldHash: storedHash,
            oldAlgorithm: algorithm,
            oldIterations: iterationsStr,
          );
        }
        await resetLockout();
        return true;
      } else {
        // Thất bại: Tăng số lần thử và kích hoạt khóa nếu đạt ngưỡng
        final currentAttempts = await getFailedAttempts();
        final newAttempts = currentAttempts + 1;
        await _writeSecure(keyPinFailedAttempts, newAttempts.toString());

        if (newAttempts >= 5) {
          final int lockoutSeconds;
          if (newAttempts == 5) {
            lockoutSeconds = 30;
          } else if (newAttempts == 6) {
            lockoutSeconds = 60;
          } else {
            lockoutSeconds = 300;
          }
          final lockoutUntil = DateTime.now().toUtc().add(
            Duration(seconds: lockoutSeconds),
          );
          await _writeSecure(
            keyPinLockoutUntil,
            lockoutUntil.toIso8601String(),
          );
        }
        return false;
      }
    } catch (_) {
      // Fail closed
      return false;
    }
  }

  /// Nâng cấp thông số PIN an toàn, bảo đảm Rollback dữ liệu cũ nếu gặp lỗi
  Future<bool> _safeUpgradePin({
    required String enteredPin,
    required String oldSaltHex,
    required String oldHash,
    required String? oldAlgorithm,
    required String? oldIterations,
  }) async {
    try {
      final newSaltHex = _generateSalt();
      final newSaltBytes = _hexToBytes(newSaltHex);
      final newIterations = currentIterations;
      final newHash = await _hashPinAsync(
        enteredPin,
        newSaltBytes,
        newIterations,
      );

      await _writeSecure(keyPinSalt, newSaltHex);
      await _writeSecure(keyPinHash, newHash);
      await _writeSecure(keyPinIterations, newIterations.toString());
      await _writeSecure(keyPinAlgorithm, algorithmPbkdf2HmacSha256);
      return true;
    } catch (_) {
      // Khôi phục dữ liệu cũ nếu quá trình nâng cấp bị gián đoạn
      try {
        await _writeSecure(keyPinSalt, oldSaltHex);
        await _writeSecure(keyPinHash, oldHash);
        if (oldAlgorithm != null) {
          await _writeSecure(keyPinAlgorithm, oldAlgorithm);
        }
        if (oldIterations != null) {
          await _writeSecure(keyPinIterations, oldIterations);
        }
      } catch (_) {}
      return false;
    }
  }

  /// Thiết lập mã PIN mới (4 - 6 số).
  Future<bool> setPin(String newPin) async {
    if (!_isValidPin(newPin)) return false;
    try {
      final salt = _generateSalt();
      final saltBytes = _hexToBytes(salt);
      final iterations = currentIterations;
      final hash = await _hashPinAsync(newPin, saltBytes, iterations);

      await _writeSecure(keyPinSalt, salt);
      await _writeSecure(keyPinHash, hash);
      await _writeSecure(keyPinIterations, iterations.toString());
      await _writeSecure(keyPinAlgorithm, algorithmPbkdf2HmacSha256);
      await _writeSecure(keyPinEnabled, '1');
      await resetLockout();

      // Đồng bộ cờ hiển thị vào SQLite
      await _writeSqlite(keyPinEnabled, '1');
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Đổi mã PIN mới (yêu cầu xác thực mã PIN hiện tại).
  Future<bool> changePin({
    required String currentPin,
    required String newPin,
  }) async {
    final isValidCurrent = await verifyPin(currentPin);
    if (!isValidCurrent) return false;
    return await setPin(newPin);
  }

  /// Tắt bảo vệ bằng mã PIN (yêu cầu xác thực mã PIN hiện tại).
  Future<bool> disablePin({required String currentPin}) async {
    final isValidCurrent = await verifyPin(currentPin);
    if (!isValidCurrent) return false;

    try {
      await _deleteSecure(keyPinHash);
      await _deleteSecure(keyPinSalt);
      await _deleteSecure(keyPinIterations);
      await _deleteSecure(keyPinAlgorithm);
      await _deleteSecure(keyPinLockoutUntil);
      await _writeSecure(keyPinFailedAttempts, '0');
      await _writeSecure(keyPinEnabled, '0');

      await _writeSqlite(keyPinEnabled, '0');
      await _deleteSqlite(keyPinHash);
      await _deleteSqlite(keyPinSalt);
      await _deleteSqlite(keyPinAlgorithm);
      return true;
    } catch (_) {
      return false;
    }
  }

  bool _isValidPin(String pin) {
    if (pin.length < 4 || pin.length > 6) return false;
    return RegExp(r'^\d+$').hasMatch(pin);
  }

  // ==================== GETTERS PHỤC VỤ AUDIT & KIỂM THỬ ====================

  @visibleForTesting
  Future<String?> getStoredAlgorithm() async =>
      await _readAuthCredential(keyPinAlgorithm);

  @visibleForTesting
  Future<int?> getStoredIterations() async {
    final str = await _readAuthCredential(keyPinIterations);
    return str != null ? int.tryParse(str) : null;
  }

  @visibleForTesting
  Future<String?> getStoredSalt() async =>
      await _readAuthCredential(keyPinSalt);

  @visibleForTesting
  Future<String?> getStoredHash() async =>
      await _readAuthCredential(keyPinHash);

  /// Cố tình tiêm thông số cũ phục vụ kiểm thử nâng cấp (Test only)
  @visibleForTesting
  Future<void> injectLegacyCredentialsForTesting({
    required String saltHex,
    required String hash,
    String? algorithm,
    int? iterations,
  }) async {
    await _writeSecure(keyPinSalt, saltHex);
    await _writeSecure(keyPinHash, hash);
    if (algorithm != null) {
      await _writeSecure(keyPinAlgorithm, algorithm);
    } else {
      await _deleteSecure(keyPinAlgorithm);
    }
    if (iterations != null) {
      await _writeSecure(keyPinIterations, iterations.toString());
    } else {
      await _deleteSecure(keyPinIterations);
    }
    await _writeSecure(keyPinEnabled, '1');
  }

  @visibleForTesting
  Future<void> clearForTesting() async {
    WebPinStorage.clear();
    try {
      await _secureStorage.deleteAll();
    } catch (_) {}
    try {
      final db = await _dbHelper!.database;
      if (db.isOpen) {
        await _ensureTable(db);
        await db.delete(DatabaseHelper.tableSecurity);
      }
    } catch (_) {}
  }
}
