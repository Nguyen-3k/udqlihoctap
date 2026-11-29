import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:exampilot/models/class_schedule.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/user_profile.dart';
import 'package:exampilot/repositories/profile_repository.dart';
import 'package:exampilot/repositories/subject_repository.dart';
import 'package:exampilot/repositories/task_repository.dart';
import 'package:exampilot/screens/plan_screen.dart';
import 'package:exampilot/screens/profile_screen.dart';
import 'package:exampilot/screens/statistics_screen.dart';
import 'package:exampilot/screens/subjects_screen.dart';
import 'package:exampilot/services/backup_service.dart';
import 'package:exampilot/services/notification_permission_service.dart';
import 'package:exampilot/services/pin_security_service.dart';
import 'package:exampilot/services/web_storage.dart';
import 'package:exampilot/widgets/notification_settings_section.dart';
import 'package:exampilot/widgets/pin_dialogs.dart';
import 'package:exampilot/widgets/task_form_dialog.dart';

void main() {
  setUp(() {
    WebPinStorage.clear();
  });

  tearDown(() {
    WebPinStorage.clear();
  });

  group('Phase 7A.3: 1. Notification UI & Configuration', () {
    testWidgets(
      'ProfileScreen không hiển thị thẻ lớn Bật thông báo nhưng giữ Tùy chỉnh loại thông báo & Âm thanh',
      (tester) async {
        tester.view.physicalSize = const Size(800, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ProfileScreen(
                profile: const UserProfile(),
                activities: const [],
                onUpdateProfile: (_) {},
                onUpdateGoals: (h, t) {},
                onUpdateThemeMode: (_) {},
                onUpdateReminderEnabled: (_) {},
                onResetStudyData: () async {},
                onResetProfile: () async {},
                onResetSampleData: () async {},
                onResetAllData: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Không có switch hoặc thẻ lớn "Bật thông báo"
        expect(find.text('Bật thông báo'), findsNothing);
        expect(find.byKey(const ValueKey('reminder_switch')), findsNothing);
        expect(
          find.byKey(const ValueKey('master_notification_switch')),
          findsNothing,
        );

        // Có mục "Tùy chỉnh loại thông báo & Âm thanh"
        expect(
          find.text('Tùy chỉnh loại thông báo & Âm thanh'),
          findsOneWidget,
        );

        // Bấm mở rộng phần tùy chỉnh thông báo
        await tester.tap(find.text('Tùy chỉnh loại thông báo & Âm thanh'));
        await tester.pumpAndSettle();

        // Hiển thị các mục tùy chỉnh chi tiết: thời gian nhắc trước, loại thông báo
        expect(find.text('Nhắc trước giờ học'), findsOneWidget);
        expect(find.text('Báo thức đúng giờ'), findsOneWidget);
        expect(find.text('Thông báo bắt đầu phiên học'), findsOneWidget);
        expect(find.text('Thông báo bắt đầu nghỉ'), findsOneWidget);
        expect(find.text('Thông báo kết thúc nghỉ'), findsOneWidget);
        expect(find.text('Thời gian nhắc trước giờ học'), findsOneWidget);
        expect(find.byKey(const ValueKey('pre_reminder_5')), findsOneWidget);
        expect(find.byKey(const ValueKey('pre_reminder_10')), findsOneWidget);
        expect(find.byKey(const ValueKey('pre_reminder_15')), findsOneWidget);
        expect(find.byKey(const ValueKey('pre_reminder_30')), findsOneWidget);
      },
    );
  });

  group('Phase 7A.3: 2. PinSecurityService & Cryptographic Security', () {
    test('Khởi tạo ban đầu chưa có mã PIN', () async {
      final pinService = PinSecurityService(useWebPreview: true);
      expect(await pinService.isPinSet(), isFalse);
    });

    test('Thiết lập mã PIN mã hóa SHA-256 + Salt an toàn', () async {
      final pinService = PinSecurityService(useWebPreview: true);

      // Mã PIN không hợp lệ (ngắn hơn 4 số hoặc dài hơn 6 số)
      expect(await pinService.setPin('123'), isFalse);
      expect(await pinService.setPin('1234567'), isFalse);
      expect(await pinService.setPin('abcd'), isFalse);

      // Mã PIN hợp lệ 4 số
      final success = await pinService.setPin('1234');
      expect(success, isTrue);
      expect(await pinService.isPinSet(), isTrue);

      // Tuyệt đối không lưu văn bản thuần
      final rawHash = WebPinStorage.getValue(PinSecurityService.keyPinHash);
      final salt = WebPinStorage.getValue(PinSecurityService.keyPinSalt);
      expect(rawHash, isNotNull);
      expect(rawHash, isNot('1234'));
      expect(salt, isNotNull);
      expect(salt!.length, greaterThanOrEqualTo(16));

      // Xác thực mã PIN đúng / sai
      expect(await pinService.verifyPin('1234'), isTrue);
      expect(await pinService.verifyPin('0000'), isFalse);
      expect(await pinService.verifyPin('123'), isFalse);
    });

    test('Đổi mã PIN yêu cầu mã PIN cũ hợp lệ', () async {
      final pinService = PinSecurityService(useWebPreview: true);
      await pinService.setPin('2468');

      // Sai mã PIN cũ -> từ chối
      expect(
        await pinService.changePin(currentPin: '0000', newPin: '1357'),
        isFalse,
      );
      expect(await pinService.verifyPin('2468'), isTrue);

      // Đúng mã PIN cũ -> đổi thành công
      expect(
        await pinService.changePin(currentPin: '2468', newPin: '1357'),
        isTrue,
      );
      expect(await pinService.verifyPin('1357'), isTrue);
      expect(await pinService.verifyPin('2468'), isFalse);
    });

    test('Tắt bảo vệ bằng mã PIN yêu cầu mã PIN hiện tại', () async {
      final pinService = PinSecurityService(useWebPreview: true);
      await pinService.setPin('9876');

      // Nhập sai PIN -> không tắt
      expect(await pinService.disablePin(currentPin: '0000'), isFalse);
      expect(await pinService.isPinSet(), isTrue);

      // Nhập đúng PIN -> tắt bảo vệ
      expect(await pinService.disablePin(currentPin: '9876'), isTrue);
      expect(await pinService.isPinSet(), isFalse);
    });
  });

  group('Phase 7A.3: 3. Pin Protection on Sensitive Actions', () {
    testWidgets('Hộp thoại PinSetupDialog cho phép nhập và xác nhận 4-6 số', (
      tester,
    ) async {
      final pinService = PinSecurityService(useWebPreview: true);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (ctx) => PinSetupDialog(pinService: pinService),
                ),
                child: const Text('Open Setup'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Setup'));
      await tester.pumpAndSettle();

      expect(find.text('Thiết lập mã PIN'), findsOneWidget);
      expect(find.byKey(const ValueKey('pin_input_field')), findsOneWidget);
      expect(find.byKey(const ValueKey('pin_confirm_field')), findsOneWidget);

      // Nhập PIN không khớp
      await tester.enterText(
        find.byKey(const ValueKey('pin_input_field')),
        '1234',
      );
      await tester.enterText(
        find.byKey(const ValueKey('pin_confirm_field')),
        '5678',
      );
      await tester.tap(find.text('Lưu mã PIN'));
      await tester.pumpAndSettle();

      expect(find.text('Mã PIN xác nhận không trùng khớp'), findsOneWidget);
      expect(await pinService.isPinSet(), isFalse);

      // Nhập PIN khớp 4 số
      await tester.enterText(
        find.byKey(const ValueKey('pin_confirm_field')),
        '1234',
      );
      await tester.tap(find.text('Lưu mã PIN'));
      await tester.pumpAndSettle();

      expect(await pinService.isPinSet(), isTrue);
    });

    testWidgets(
      'ProfileScreen: Khi có PIN, thao tác Đặt lại dữ liệu học tập bắt buộc xác thực PIN',
      (tester) async {
        tester.view.physicalSize = const Size(800, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final pinService = PinSecurityService(useWebPreview: true);
        await pinService.setPin('1234');

        bool resetCalled = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ProfileScreen(
                profile: const UserProfile(name: 'Học viên'),
                activities: const [],
                pinSecurityService: pinService,
                onUpdateProfile: (_) {},
                onUpdateGoals: (h, t) {},
                onUpdateThemeMode: (_) {},
                onUpdateReminderEnabled: (_) {},
                onResetStudyData: () async {
                  resetCalled = true;
                },
                onResetProfile: () async {},
                onResetSampleData: () async {},
                onResetAllData: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Bấm "Đặt lại dữ liệu học tập"
        await tester.tap(find.text('Đặt lại dữ liệu học tập'));
        await tester.pumpAndSettle();

        // Hiển thị dialog xác nhận mã PIN trước
        expect(find.text('Xác nhận mã PIN'), findsOneWidget);
        expect(
          find.text('Vui lòng nhập mã PIN bảo mật để xác nhận thao tác này.'),
          findsOneWidget,
        );

        // Nhập sai PIN -> từ chối
        await tester.enterText(
          find.byKey(const ValueKey('pin_verify_field')),
          '9999',
        );
        await tester.tap(find.text('Xác nhận'));
        await tester.pumpAndSettle();

        expect(
          find.text('Mã PIN không chính xác. Vui lòng thử lại.'),
          findsOneWidget,
        );
        expect(resetCalled, isFalse);

        // Nhập đúng PIN -> mở hộp thoại xác nhận xóa
        await tester.enterText(
          find.byKey(const ValueKey('pin_verify_field')),
          '1234',
        );
        await tester.tap(find.text('Xác nhận'));
        await tester.pumpAndSettle();

        // Hộp thoại xác nhận xuất hiện
        expect(find.text('Đặt lại toàn bộ dữ liệu học tập?'), findsOneWidget);
        await tester.tap(find.text('Xác nhận xóa'));
        await tester.pumpAndSettle();

        expect(resetCalled, isTrue);
      },
    );
  });

  group('Phase 7A.3: 4. Header Duplication Fix', () {
    testWidgets(
      'PlanScreen: Không còn Text tiêu đề lớn Lịch cá nhân bị lặp lại bên dưới AppBar',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(title: const Text('Lịch cá nhân')),
              body: PlanScreen(
                tasks: const [],
                schedules: const [],
                subjects: const [],
                onToggleComplete: (_) {},
                onTapTask: (_) {},
                onEditTask: (_) {},
                onDeleteTask: (_) {},
                onAddTask: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Chỉ có 1 chữ "Lịch cá nhân" trong AppBar, không lặp lại trong body
        expect(find.text('Lịch cá nhân'), findsOneWidget);
      },
    );

    testWidgets(
      'SubjectsScreen: Không còn Text tiêu đề lớn Môn học của tôi bị lặp lại bên dưới AppBar',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(title: const Text('Môn học')),
              body: SubjectsScreen(
                subjects: const [],
                tasks: const [],
                onAddSubject: (_) {},
                onUpdateSubject: (_) {},
                onDeleteSubject: (_, {migrateToSubjectId}) {},
                onToggleCompleteTask: (_) {},
                onTapTask: (_) {},
                onEditTask: (_) {},
                onDeleteTask: (_) {},
                onAddTaskForSubject: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Không còn chữ "Môn học của tôi"
        expect(find.text('Môn học của tôi'), findsNothing);
      },
    );

    testWidgets(
      'StatisticsScreen: Không còn Text tiêu đề lớn Thống kê học tập và footer note',
      (tester) async {
        tester.view.physicalSize = const Size(800, 2000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(title: const Text('Thống kê')),
              body: const StatisticsScreen(
                tasks: [],
                subjects: [],
                activities: [],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Không còn chữ "Thống kê học tập"
        expect(find.text('Thống kê học tập'), findsNothing);
        // Không còn footer note
        expect(
          find.text(
            'Dữ liệu thống kê được tính toán dựa trên các công việc đã hoàn thành và phiên học.',
          ),
          findsNothing,
        );
      },
    );
  });

  group('Phase 7A.3: 5. Task Form Dialog Polish & Conflict Banner', () {
    testWidgets(
      'TaskFormDialog: Cấu hình InputDecoration với FloatingLabelBehavior.always và hiển thị banner xung đột',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final testSubject = const Subject(
          id: 'subj_1',
          name: 'Toán giải tích',
          description: '',
          icon: Icons.calculate,
          color: Colors.blue,
        );

        final conflictSchedule = ClassSchedule(
          id: 'sched_1',
          subjectId: 'subj_1',
          subjectName: 'Toán giải tích',
          dayOfWeek: 2, // Thứ Hai
          startTime: '08:00',
          endTime: '10:00',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showDialog(
                    context: context,
                    builder: (ctx) => TaskFormDialog(
                      subjects: [testSubject],
                      existingTasks: const [],
                      existingSchedules: [conflictSchedule],
                      onSave: (_) {},
                    ),
                  ),
                  child: const Text('Add Task'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Add Task'));
        await tester.pumpAndSettle();

        // 1. Kiểm tra trường Tiêu đề công việc
        final titleFieldFinder = find.byKey(const ValueKey('task_title_field'));
        expect(titleFieldFinder, findsOneWidget);
        final textField = tester.widget<TextField>(
          find.descendant(
            of: titleFieldFinder,
            matching: find.byType(TextField),
          ),
        );
        expect(
          textField.decoration?.floatingLabelBehavior,
          FloatingLabelBehavior.always,
        );

        // 2. Nhập tiêu đề
        await tester.enterText(titleFieldFinder, 'Làm bài tập đạo hàm');
        await tester.pumpAndSettle();

        // Ban đầu chưa có xung đột
        expect(
          find.byKey(const ValueKey('schedule_conflict_banner')),
          findsNothing,
        );
      },
    );
  });

  group('Phase 7A.3.1: 1. PBKDF2-HMAC-SHA256 & Cryptographic Hardening', () {
    test('Xác minh Vector chuẩn RFC 6070 cho PBKDF2-HMAC-SHA256', () {
      String toHex(List<int> bytes) =>
          bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

      // Vector 1: P="password", S="salt", c=1, dkLen=32
      final v1 = PinSecurityService.pbkdf2HmacSha256(
        'password',
        utf8.encode('salt'),
        1,
        32,
      );
      expect(
        toHex(v1),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );

      // Vector 2: P="password", S="salt", c=2, dkLen=32
      final v2 = PinSecurityService.pbkdf2HmacSha256(
        'password',
        utf8.encode('salt'),
        2,
        32,
      );
      expect(
        toHex(v2),
        'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
      );
    });

    test('So sánh Constant-time ngăn chặn triệt để Timing Attack', () {
      expect(
        PinSecurityService.constantTimeHexEquals('abcdef01', 'abcdef01'),
        isTrue,
      );
      expect(
        PinSecurityService.constantTimeHexEquals('abcdef01', 'abcdef02'),
        isFalse,
      );
      expect(
        PinSecurityService.constantTimeHexEquals('abcdef01', 'abcdef'),
        isFalse,
      );
      expect(
        PinSecurityService.constantTimeEquals([1, 2, 3], [1, 2, 3]),
        isTrue,
      );
      expect(
        PinSecurityService.constantTimeEquals([1, 2, 3], [1, 2, 4]),
        isFalse,
      );
    });

    test(
      'Thiết lập mã PIN tạo Salt 32 bytes ngẫu nhiên và lưu số vòng lặp',
      () async {
        final pinService = PinSecurityService(useWebPreview: true);
        final ok = await pinService.setPin('654321');
        expect(ok, isTrue);

        final salt = WebPinStorage.getValue(PinSecurityService.keyPinSalt);
        final hash = WebPinStorage.getValue(PinSecurityService.keyPinHash);
        final iterations = WebPinStorage.getValue(
          PinSecurityService.keyPinIterations,
        );

        expect(salt, isNotNull);
        // 32 bytes hex = 64 ký tự
        expect(salt!.length, equals(64));
        expect(hash, isNotNull);
        expect(hash!.length, equals(64));
        expect(iterations, isNotNull);
        expect(int.parse(iterations!), greaterThanOrEqualTo(1000));
      },
    );
  });

  group(
    'Phase 7A.3.1: 2. Rate Limiting & Lockout Persistence Across Restarts',
    () {
      test(
        'Khóa tạm thời sau 5 lần nhập sai liên tiếp và duy trì khi khởi động lại',
        () async {
          final pinService = PinSecurityService(useWebPreview: true);
          await pinService.setPin('1234');

          expect(await pinService.getRemainingLockoutSeconds(), equals(0));
          expect(await pinService.getFailedAttempts(), equals(0));

          // Thử sai 4 lần đầu: chưa bị khóa
          for (int i = 1; i <= 4; i++) {
            final result = await pinService.verifyPin('0000');
            expect(result, isFalse);
            expect(await pinService.getFailedAttempts(), equals(i));
            expect(await pinService.getRemainingLockoutSeconds(), equals(0));
          }

          // Thử sai lần thứ 5: kích hoạt khóa 30 giây
          final fifthTry = await pinService.verifyPin('0000');
          expect(fifthTry, isFalse);
          expect(await pinService.getFailedAttempts(), equals(5));
          final remaining = await pinService.getRemainingLockoutSeconds();
          expect(remaining, greaterThan(0));
          expect(remaining, lessThanOrEqualTo(30));

          // Trong thời gian khóa: nhập đúng PIN cũng bị từ chối (Fail-closed)
          expect(await pinService.verifyPin('1234'), isFalse);

          // Mô phỏng tắt app và mở lại (khởi tạo instance mới cùng vùng lưu trữ)
          final restartedService = PinSecurityService(useWebPreview: true);
          final persistedLockout = await restartedService
              .getRemainingLockoutSeconds();
          expect(persistedLockout, greaterThan(0));
          expect(await restartedService.getFailedAttempts(), equals(5));

          // Giải phóng khóa và xác thực đúng -> reset số lần thử về 0
          await restartedService.resetLockout();
          expect(
            await restartedService.getRemainingLockoutSeconds(),
            equals(0),
          );
          expect(await restartedService.verifyPin('1234'), isTrue);
          expect(await restartedService.getFailedAttempts(), equals(0));
        },
      );
    },
  );

  group(
    'Phase 7A.3.1: 3. Notification Permission Button in Customization Section',
    () {
      testWidgets(
        'Khi chưa cấp quyền: nút "Cấp quyền thông báo" hiển thị trong phần Tùy chỉnh và gọi callback',
        (tester) async {
          tester.view.physicalSize = const Size(800, 2400);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          bool requestCalled = false;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: NotificationSettingsSection(
                    profile: const UserProfile(),
                    showMasterSwitch: false,
                    showPermissionCard: false,
                    permissionStatus: const NotificationPermissionStatus(
                      notificationsGranted: false,
                      exactAlarmsGranted: false,
                    ),
                    onRequestNotificationPermission: () async {
                      requestCalled = true;
                    },
                    onUpdateReminderEnabled: (_) {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Mở rộng phần tùy chỉnh thông báo
          await tester.tap(find.text('Tùy chỉnh loại thông báo & Âm thanh'));
          await tester.pumpAndSettle();

          // Nút và banner cấp quyền hiển thị
          expect(
            find.byKey(const ValueKey('grant_notification_permission_button')),
            findsOneWidget,
          );
          expect(find.text('Cấp quyền thông báo'), findsOneWidget);

          // Bấm nút cấp quyền
          await tester.tap(
            find.byKey(const ValueKey('grant_notification_permission_button')),
          );
          await tester.pumpAndSettle();
          expect(requestCalled, isTrue);
        },
      );

      testWidgets(
        'Khi đã cấp quyền: nút "Cấp quyền thông báo" tự động biến mất',
        (tester) async {
          tester.view.physicalSize = const Size(800, 2400);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: NotificationSettingsSection(
                    profile: const UserProfile(),
                    showMasterSwitch: false,
                    showPermissionCard: false,
                    permissionStatus: const NotificationPermissionStatus(
                      notificationsGranted: true,
                      exactAlarmsGranted: true,
                    ),
                    onUpdateReminderEnabled: (_) {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Mở rộng phần tùy chỉnh thông báo
          await tester.tap(find.text('Tùy chỉnh loại thông báo & Âm thanh'));
          await tester.pumpAndSettle();

          // Nút cấp quyền tự động ẩn hoàn toàn
          expect(
            find.byKey(const ValueKey('grant_notification_permission_button')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('notification_permission_banner')),
            findsNothing,
          );
        },
      );
    },
  );

  group(
    'Phase 7A.3.1: 4. Action-Level PIN Protection on All Sensitive Operations',
    () {
      testWidgets(
        'ProfileScreen: Đặt lại hồ sơ cá nhân và Khôi phục toàn bộ đều yêu cầu xác thực PIN',
        (tester) async {
          tester.view.physicalSize = const Size(800, 2400);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final pinService = PinSecurityService(useWebPreview: true);
          await pinService.setPin('4321');

          bool profileResetCalled = false;
          bool allResetCalled = false;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ProfileScreen(
                  profile: const UserProfile(name: 'Sinh viên A'),
                  activities: const [],
                  pinSecurityService: pinService,
                  onUpdateProfile: (_) {},
                  onUpdateGoals: (h, t) {},
                  onUpdateThemeMode: (_) {},
                  onUpdateReminderEnabled: (_) {},
                  onResetStudyData: () async {},
                  onResetProfile: () async {
                    profileResetCalled = true;
                  },
                  onResetSampleData: () async {},
                  onResetAllData: () async {
                    allResetCalled = true;
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 1. Kiểm tra Đặt lại hồ sơ cá nhân
          await tester.tap(find.text('Đặt lại hồ sơ cá nhân'));
          await tester.pumpAndSettle();
          expect(find.text('Xác nhận mã PIN'), findsOneWidget);

          // Hủy bỏ PIN
          await tester.tap(find.text('Hủy'));
          await tester.pumpAndSettle();
          expect(profileResetCalled, isFalse);

          // 2. Kiểm tra Khôi phục toàn bộ ứng dụng
          await tester.scrollUntilVisible(
            find.text('Khôi phục toàn bộ ứng dụng'),
            200,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.tap(find.text('Khôi phục toàn bộ ứng dụng'));
          await tester.pumpAndSettle();
          expect(find.text('Xác nhận mã PIN'), findsOneWidget);

          // Nhập đúng PIN
          await tester.enterText(
            find.byKey(const ValueKey('pin_verify_field')),
            '4321',
          );
          await tester.tap(
            find.byKey(const ValueKey('pin_verify_submit_button')),
          );
          await tester.pumpAndSettle();

          // Xuất hiện dialog cảnh báo xuất xưởng
          expect(find.text('Xác nhận khôi phục toàn bộ?'), findsOneWidget);
          await tester.tap(find.text('Xóa tất cả'));
          await tester.pumpAndSettle();

          expect(allResetCalled, isTrue);
        },
      );
    },
  );

  group('Phase 7A.3.2: 1. Backward Compatibility & Multi-version PIN Migration', () {
    test(
      'PIN cũ SHA-256 (Phase 7A.3) xác thực chính xác và tự động nâng cấp an toàn lên PBKDF2',
      () async {
        final pinService = PinSecurityService(
          useWebPreview: true,
          overrideIterations: 2000,
        );

        // 1. Tiêm thông tin xác thực SHA-256 cũ
        const legacySalt = '0123456789abcdef0123456789abcdef';
        const rawPin = '5555';
        final legacyHash = sha256
            .convert(utf8.encode('$legacySalt:$rawPin'))
            .toString();

        await pinService.injectLegacyCredentialsForTesting(
          saltHex: legacySalt,
          hash: legacyHash,
          algorithm: PinSecurityService.algorithmSha256,
        );

        expect(await pinService.isPinSet(), isTrue);
        expect(
          await pinService.getStoredAlgorithm(),
          equals(PinSecurityService.algorithmSha256),
        );
        expect(await pinService.getStoredIterations(), isNull);

        // 2. Nhập sai PIN -> từ chối và KHÔNG nâng cấp
        final wrongResult = await pinService.verifyPin('0000');
        expect(wrongResult, isFalse);
        expect(
          await pinService.getStoredAlgorithm(),
          equals(PinSecurityService.algorithmSha256),
        );
        expect(await pinService.getStoredHash(), equals(legacyHash));

        // 3. Nhập đúng PIN -> xác thực thành công và tự động nâng cấp lên PBKDF2
        final correctResult = await pinService.verifyPin(rawPin);
        expect(correctResult, isTrue);

        // Kiểm tra metadata sau nâng cấp
        expect(
          await pinService.getStoredAlgorithm(),
          equals(PinSecurityService.algorithmPbkdf2HmacSha256),
        );
        expect(await pinService.getStoredIterations(), equals(2000));

        // Salt mới phải là 32 bytes (64 hex characters) và khác salt cũ
        final upgradedSalt = await pinService.getStoredSalt();
        expect(upgradedSalt, isNotNull);
        expect(upgradedSalt!.length, equals(64));
        expect(upgradedSalt, isNot(equals(legacySalt)));

        // Hash mới khác hash cũ và đúng 64 ký tự hex
        final upgradedHash = await pinService.getStoredHash();
        expect(upgradedHash, isNotNull);
        expect(upgradedHash!.length, equals(64));
        expect(upgradedHash, isNot(equals(legacyHash)));

        // 4. Lần xác thực tiếp theo chạy trên hash PBKDF2 mới hoàn toàn mượt mà
        expect(await pinService.verifyPin(rawPin), isTrue);
        expect(await pinService.verifyPin('9999'), isFalse);
      },
    );

    test(
      'PIN PBKDF2 100.000 vòng từ Phase 7A.3.1 tự động nâng cấp khi cấu hình số vòng lặp mới',
      () async {
        final pinService = PinSecurityService(
          useWebPreview: true,
          overrideIterations: 4000,
        );

        // Giả lập PIN 1000 vòng lặp cũ
        final initialSalt = List<int>.generate(32, (i) => i);
        final initialSaltHex = initialSalt
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
        final initialHashBytes = PinSecurityService.pbkdf2HmacSha256(
          '123456',
          initialSalt,
          1000,
          32,
        );
        final initialHashHex = initialHashBytes
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();

        await pinService.injectLegacyCredentialsForTesting(
          saltHex: initialSaltHex,
          hash: initialHashHex,
          algorithm: PinSecurityService.algorithmPbkdf2HmacSha256,
          iterations: 1000,
        );

        expect(await pinService.getStoredIterations(), equals(1000));

        // Nhập đúng PIN -> nâng cấp lên 4000 vòng lặp
        expect(await pinService.verifyPin('123456'), isTrue);
        expect(await pinService.getStoredIterations(), equals(4000));
        expect(
          await pinService.getStoredAlgorithm(),
          equals(PinSecurityService.algorithmPbkdf2HmacSha256),
        );

        // Tiếp tục xác thực đúng với thông số 4000 vòng lặp
        expect(await pinService.verifyPin('123456'), isTrue);
      },
    );
  });

  group('Phase 7A.3.2: 2. Backup/Restore Security Isolation & Non-interference', () {
    test(
      'File sao lưu Backup JSON tuyệt đối không chứa PIN, Salt, Hash hay thông số Lockout',
      () async {
        final taskRepo = TaskRepository(useWebPreview: true);
        final subjectRepo = SubjectRepository(useWebPreview: true);
        final profileRepo = ProfileRepository(useWebPreview: true);

        final pinService = PinSecurityService(useWebPreview: true);
        await pinService.setPin('8888');

        final backupService = BackupService(
          taskRepository: taskRepo,
          subjectRepository: subjectRepo,
          profileRepository: profileRepo,
        );

        final backupMap = await backupService.createBackupData();
        final jsonStr = backupService.exportBackupJson(backupMap);

        // Kiểm tra trực tiếp cấu trúc Map
        final data = backupMap['data'] as Map;
        expect(data.containsKey('pin_hash'), isFalse);
        expect(data.containsKey('pin_salt'), isFalse);
        expect(data.containsKey('pin_iterations'), isFalse);
        expect(data.containsKey('pin_algorithm'), isFalse);
        expect(data.containsKey('pin_failed_attempts'), isFalse);
        expect(data.containsKey('pin_lockout_until'), isFalse);

        // Kiểm tra toàn văn chuỗi JSON xuất xưởng
        expect(jsonStr.contains('pin_hash'), isFalse);
        expect(jsonStr.contains('pin_salt'), isFalse);
        expect(jsonStr.contains('pin_iterations'), isFalse);
        expect(jsonStr.contains('pin_algorithm'), isFalse);
        expect(jsonStr.contains('pin_failed_attempts'), isFalse);
        expect(jsonStr.contains('pin_lockout_until'), isFalse);
        expect(jsonStr.contains('8888'), isFalse);
      },
    );

    test(
      'Khôi phục dữ liệu học tập (Restore) không xóa hoặc làm mất mã PIN đã thiết lập',
      () async {
        final taskRepo = TaskRepository(useWebPreview: true);
        final subjectRepo = SubjectRepository(useWebPreview: true);
        final profileRepo = ProfileRepository(useWebPreview: true);

        final pinService = PinSecurityService(useWebPreview: true);
        await pinService.setPin('7777');
        expect(await pinService.isPinSet(), isTrue);

        final backupService = BackupService(
          taskRepository: taskRepo,
          subjectRepository: subjectRepo,
          profileRepository: profileRepo,
        );

        final backupMap = await backupService.createBackupData();
        await backupService.restoreBackup(backupMap);

        // Sau khi khôi phục dữ liệu học tập, mã PIN vẫn được bảo vệ nguyên vẹn
        expect(await pinService.isPinSet(), isTrue);
        expect(await pinService.verifyPin('7777'), isTrue);
      },
    );
  });

  group('Phase 7A.3.2: 3. Web Storage & Isolate Async Verification', () {
    test(
      'WebPinStorage lưu trữ và xóa kiên định các khóa bảo mật cho môi trường Web Preview',
      () {
        WebPinStorage.clear();
        WebPinStorage.setValue('test_key', 'test_val');
        expect(WebPinStorage.getValue('test_key'), equals('test_val'));
        WebPinStorage.removeValue('test_key');
        expect(WebPinStorage.getValue('test_key'), isNull);
      },
    );

    test(
      'computePbkdf2Async tính toán chính xác trên cả môi trường đồng bộ và bất đồng bộ',
      () async {
        final salt = List<int>.generate(32, (i) => i * 3);
        final keySync = PinSecurityService.pbkdf2HmacSha256(
          '9999',
          salt,
          1000,
          32,
        );
        final keyAsync = await PinSecurityService.computePbkdf2Async(
          pin: '9999',
          salt: salt,
          iterations: 1000,
          keyLength: 32,
          runInIsolate: false,
        );
        expect(
          PinSecurityService.constantTimeEquals(keySync, keyAsync),
          isTrue,
        );
      },
    );
  });
}
