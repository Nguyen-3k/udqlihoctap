import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/pin_security_service.dart';
import '../theme/app_colors.dart';

/// Hộp thoại thiết lập mã PIN bảo mật lần đầu (Phase 7A.3).
class PinSetupDialog extends StatefulWidget {
  final PinSecurityService pinService;

  const PinSetupDialog({super.key, required this.pinService});

  @override
  State<PinSetupDialog> createState() => _PinSetupDialogState();
}

class _PinSetupDialogState extends State<PinSetupDialog> {
  final _pinController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscurePin = true;
  bool _obscureConfirm = true;
  String? _errorMessage;
  bool _isLoading = false;

  @override
  void dispose() {
    _pinController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pin = _pinController.text.trim();
    final confirm = _confirmController.text.trim();

    if (pin.length < 4 || pin.length > 6) {
      setState(() {
        _errorMessage = 'Mã PIN phải từ 4 đến 6 chữ số';
      });
      return;
    }

    if (pin != confirm) {
      setState(() {
        _errorMessage = 'Mã PIN xác nhận không trùng khớp';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final success = await widget.pinService.setPin(pin);
    if (!mounted) return;

    if (success) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _isLoading = false;
        _errorMessage = 'Không thể thiết lập mã PIN. Vui lòng thử lại.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: context.surfaceColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(
        children: [
          const Icon(
            Icons.lock_outline_rounded,
            color: AppColors.primary,
            size: 24,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Thiết lập mã PIN',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: context.textPrimaryColor,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Mã PIN gồm 4-6 chữ số dùng để bảo vệ trước các thao tác nhạy cảm như đặt lại hoặc khôi phục dữ liệu.',
              style: TextStyle(
                fontSize: 13,
                color: context.textSecondaryColor,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('pin_input_field'),
              controller: _pinController,
              keyboardType: TextInputType.number,
              obscureText: _obscurePin,
              maxLength: 6,
              autofocus: true,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Mã PIN mới *',
                hintText: 'Nhập 4-6 số',
                counterText: '',
                prefixIcon: const Icon(Icons.pin_rounded, size: 20),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePin
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 20,
                  ),
                  onPressed: () => setState(() => _obscurePin = !_obscurePin),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('pin_confirm_field'),
              controller: _confirmController,
              keyboardType: TextInputType.number,
              obscureText: _obscureConfirm,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Xác nhận mã PIN *',
                hintText: 'Nhập lại mã PIN',
                counterText: '',
                prefixIcon: const Icon(
                  Icons.check_circle_outline_rounded,
                  size: 20,
                ),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureConfirm
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 20,
                  ),
                  onPressed: () =>
                      setState(() => _obscureConfirm = !_obscureConfirm),
                ),
              ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: AppColors.error,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: const TextStyle(
                        color: AppColors.error,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isLoading ? null : () => Navigator.of(context).pop(null),
          child: const Text('Hủy'),
        ),
        FilledButton(
          key: const ValueKey('pin_setup_submit_button'),
          onPressed: _isLoading ? null : _submit,
          child: _isLoading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Lưu mã PIN'),
        ),
      ],
    );
  }
}

/// Hộp thoại xác nhận mã PIN trước khi thực hiện thao tác nhạy cảm (Phase 7A.3).
class PinVerifyDialog extends StatefulWidget {
  final PinSecurityService pinService;
  final String title;
  final String subtitle;

  const PinVerifyDialog({
    super.key,
    required this.pinService,
    this.title = 'Xác nhận mã PIN',
    this.subtitle = 'Vui lòng nhập mã PIN bảo mật để xác nhận thao tác này.',
  });

  @override
  State<PinVerifyDialog> createState() => _PinVerifyDialogState();
}

class _PinVerifyDialogState extends State<PinVerifyDialog> {
  final _pinController = TextEditingController();
  bool _obscurePin = true;
  String? _errorMessage;
  bool _isLoading = false;
  Timer? _countdownTimer;
  int _remainingSeconds = 0;
  int _failedAttempts = 0;

  @override
  void initState() {
    super.initState();
    _checkInitialLockout();
  }

  Future<void> _checkInitialLockout() async {
    final remaining = await widget.pinService.getRemainingLockoutSeconds();
    final attempts = await widget.pinService.getFailedAttempts();
    if (!mounted) return;
    setState(() {
      _remainingSeconds = remaining;
      _failedAttempts = attempts;
    });
    if (remaining > 0) {
      _startCountdown(remaining);
    }
  }

  void _startCountdown(int seconds) {
    _countdownTimer?.cancel();
    setState(() {
      _remainingSeconds = seconds;
    });
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_remainingSeconds <= 1) {
        timer.cancel();
        setState(() {
          _remainingSeconds = 0;
          _errorMessage = null;
        });
      } else {
        setState(() {
          _remainingSeconds--;
        });
      }
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_remainingSeconds > 0) return;
    final pin = _pinController.text.trim();
    if (pin.isEmpty) {
      setState(() {
        _errorMessage = 'Vui lòng nhập mã PIN';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final isValid = await widget.pinService.verifyPin(pin);
    if (!mounted) return;

    if (isValid) {
      Navigator.of(context).pop(pin);
    } else {
      final remaining = await widget.pinService.getRemainingLockoutSeconds();
      final attempts = await widget.pinService.getFailedAttempts();
      setState(() {
        _isLoading = false;
        _failedAttempts = attempts;
      });

      if (remaining > 0) {
        _startCountdown(remaining);
        setState(() {
          _errorMessage =
              'Bạn đã nhập sai quá nhiều lần. Tạm khóa trong $remaining giây.';
        });
      } else {
        setState(() {
          _errorMessage = 'Mã PIN không chính xác. Vui lòng thử lại.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLocked = _remainingSeconds > 0;

    return AlertDialog(
      backgroundColor: context.surfaceColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(
        children: [
          Icon(
            isLocked ? Icons.lock_clock_rounded : Icons.shield_outlined,
            color: isLocked ? AppColors.error : AppColors.primary,
            size: 24,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              widget.title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: context.textPrimaryColor,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.subtitle,
              style: TextStyle(
                fontSize: 13,
                color: context.textSecondaryColor,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            if (isLocked) ...[
              Container(
                key: const ValueKey('pin_lockout_banner'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: AppColors.errorContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.timer_outlined,
                      color: AppColors.error,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Tạm khóa do nhập sai nhiều lần.\nVui lòng thử lại sau $_remainingSeconds giây.',
                        style: const TextStyle(
                          color: AppColors.error,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (_failedAttempts > 0 && _errorMessage == null) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'Lưu ý: Bạn đã nhập sai $_failedAttempts lần. Nhập sai 5 lần sẽ tạm khóa.',
                  style: const TextStyle(
                    color: AppColors.priorityMedium,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
            TextField(
              key: const ValueKey('pin_verify_field'),
              controller: _pinController,
              enabled: !isLocked && !_isLoading,
              keyboardType: TextInputType.number,
              obscureText: _obscurePin,
              maxLength: 6,
              autofocus: !isLocked,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Mã PIN *',
                hintText: isLocked ? 'Đang tạm khóa' : 'Nhập mã PIN',
                counterText: '',
                prefixIcon: const Icon(Icons.pin_rounded, size: 20),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePin
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 20,
                  ),
                  onPressed: isLocked
                      ? null
                      : () => setState(() => _obscurePin = !_obscurePin),
                ),
              ),
              onSubmitted: (_) => isLocked ? null : _verify(),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: AppColors.error,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: const TextStyle(
                        color: AppColors.error,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isLoading ? null : () => Navigator.of(context).pop(null),
          child: const Text('Hủy'),
        ),
        FilledButton(
          key: const ValueKey('pin_verify_submit_button'),
          onPressed: (_isLoading || isLocked) ? null : _verify,
          child: _isLoading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Xác nhận'),
        ),
      ],
    );
  }
}

/// Hộp thoại đổi mã PIN (Phase 7A.3).
class PinChangeDialog extends StatefulWidget {
  final PinSecurityService pinService;

  const PinChangeDialog({super.key, required this.pinService});

  @override
  State<PinChangeDialog> createState() => _PinChangeDialogState();
}

class _PinChangeDialogState extends State<PinChangeDialog> {
  final _oldPinController = TextEditingController();
  final _newPinController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscureOld = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  String? _errorMessage;
  bool _isLoading = false;

  @override
  void dispose() {
    _oldPinController.dispose();
    _newPinController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final oldPin = _oldPinController.text.trim();
    final newPin = _newPinController.text.trim();
    final confirm = _confirmController.text.trim();

    if (oldPin.isEmpty) {
      setState(() => _errorMessage = 'Vui lòng nhập mã PIN hiện tại');
      return;
    }
    if (newPin.length < 4 || newPin.length > 6) {
      setState(() => _errorMessage = 'Mã PIN mới phải từ 4 đến 6 chữ số');
      return;
    }
    if (newPin != confirm) {
      setState(() => _errorMessage = 'Mã PIN mới xác nhận không trùng khớp');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final remainingBefore = await widget.pinService
        .getRemainingLockoutSeconds();
    if (remainingBefore > 0) {
      setState(() {
        _isLoading = false;
        _errorMessage =
            'Tạm khóa do nhập sai nhiều lần. Thử lại sau $remainingBefore giây.';
      });
      return;
    }

    final success = await widget.pinService.changePin(
      currentPin: oldPin,
      newPin: newPin,
    );
    if (!mounted) return;

    if (success) {
      Navigator.of(context).pop(true);
    } else {
      final remaining = await widget.pinService.getRemainingLockoutSeconds();
      final attempts = await widget.pinService.getFailedAttempts();
      setState(() {
        _isLoading = false;
        if (remaining > 0) {
          _errorMessage =
              'Tạm khóa do nhập sai nhiều lần. Thử lại sau $remaining giây.';
        } else {
          final remainingChances = 5 - (attempts % 5);
          _errorMessage =
              'Mã PIN hiện tại không chính xác. Còn $remainingChances lần thử trước khi tạm khóa.';
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: context.surfaceColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(
        children: [
          const Icon(
            Icons.password_rounded,
            color: AppColors.primary,
            size: 24,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Đổi mã PIN',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: context.textPrimaryColor,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('pin_old_field'),
              controller: _oldPinController,
              keyboardType: TextInputType.number,
              obscureText: _obscureOld,
              maxLength: 6,
              autofocus: true,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Mã PIN hiện tại *',
                hintText: 'Nhập mã PIN cũ',
                counterText: '',
                prefixIcon: const Icon(Icons.lock_clock_outlined, size: 20),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureOld
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 20,
                  ),
                  onPressed: () => setState(() => _obscureOld = !_obscureOld),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('pin_new_field'),
              controller: _newPinController,
              keyboardType: TextInputType.number,
              obscureText: _obscureNew,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Mã PIN mới *',
                hintText: 'Nhập 4-6 số',
                counterText: '',
                prefixIcon: const Icon(Icons.pin_rounded, size: 20),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureNew
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 20,
                  ),
                  onPressed: () => setState(() => _obscureNew = !_obscureNew),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('pin_confirm_new_field'),
              controller: _confirmController,
              keyboardType: TextInputType.number,
              obscureText: _obscureConfirm,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Xác nhận mã PIN mới *',
                hintText: 'Nhập lại mã PIN mới',
                counterText: '',
                prefixIcon: const Icon(
                  Icons.check_circle_outline_rounded,
                  size: 20,
                ),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureConfirm
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 20,
                  ),
                  onPressed: () =>
                      setState(() => _obscureConfirm = !_obscureConfirm),
                ),
              ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: AppColors.error,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: const TextStyle(
                        color: AppColors.error,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isLoading ? null : () => Navigator.of(context).pop(null),
          child: const Text('Hủy'),
        ),
        FilledButton(
          key: const ValueKey('pin_change_submit_button'),
          onPressed: _isLoading ? null : _submit,
          child: _isLoading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Cập nhật PIN'),
        ),
      ],
    );
  }
}
