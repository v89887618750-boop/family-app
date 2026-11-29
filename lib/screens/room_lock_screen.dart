import 'package:flutter/material.dart';

import '../sync/sync_service.dart';
import '../utils/app_settings.dart';

/// Состояние «домофона» на текущий запуск приложения.
class RoomLock {
  RoomLock._();

  /// Открыта ли квартира в этой сессии (сбрасывается при запуске).
  static bool unlocked = false;
}

/// Экран-домофон: просит 4-значный код квартиры.
class RoomLockScreen extends StatefulWidget {
  const RoomLockScreen({
    super.key,
    required this.roomSyncId,
    required this.roomName,
    this.popOnSuccess = true,
  });

  final String roomSyncId;
  final String roomName;
  final bool popOnSuccess;

  @override
  State<RoomLockScreen> createState() => _RoomLockScreenState();
}

class _RoomLockScreenState extends State<RoomLockScreen> {
  String _entered = '';
  String? _error;
  bool _checking = false;

  Future<void> _onDigit(String digit) async {
    if (_checking || _entered.length >= 4) return;

    setState(() {
      _entered += digit;
      _error = null;
    });

    if (_entered.length < 4) return;

    setState(() => _checking = true);
    final ok = await AppSettings.checkRoomPin(widget.roomSyncId, _entered);

    if (!mounted) return;
    if (ok) {
      RoomLock.unlocked = true;
      if (widget.popOnSuccess) {
        Navigator.pop(context, true);
      } else {
        setState(() => _entered = '');
      }
      return;
    }

    setState(() {
      _checking = false;
      _entered = '';
      _error = 'Неверный код';
    });
  }

  void _backspace() {
    if (_entered.isEmpty) return;
    setState(() => _entered = _entered.substring(0, _entered.length - 1));
  }

  Future<void> _forgotPin() async {
    final emailController = TextEditingController();
    final passController = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Забыли код?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Подтвердите пароль семьи — и домофон снимется с этой квартиры.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'E-mail семьи',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: passController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Пароль семьи',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Снять код'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _checking = true);
    try {
      final email = emailController.text.trim();
      final password = passController.text;
      if (email.isEmpty || password.isEmpty) {
        throw const SyncException('Введите e-mail и пароль семьи');
      }
      await SyncService.signIn(email, password);
      await AppSettings.setRoomPin(widget.roomSyncId, null);
      RoomLock.unlocked = true;

      if (!mounted) return;
      if (widget.popOnSuccess) {
        Navigator.pop(context, true);
      } else {
        setState(() => _entered = '');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = e is SyncException ? e.message : 'Не удалось проверить пароль';
      });
    }
  }

  Widget _dot(bool filled) {
    return Container(
      width: 16,
      height: 16,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? Colors.white : Colors.transparent,
        border: Border.all(color: Colors.white70, width: 2),
      ),
    );
  }

  Widget _key(String label, {VoidCallback? onTap, IconData? icon}) {
    return Padding(
      padding: const EdgeInsets.all(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 72,
          height: 60,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFF3A3F44),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF55595E)),
          ),
          child: icon != null
              ? Icon(icon, color: Colors.white70)
              : Text(
                  label,
                  style: const TextStyle(
                    fontSize: 24,
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
      backgroundColor: const Color(0xFF2B2F33),
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 24),
            const Icon(
              Icons.door_front_door_outlined,
              size: 48,
              color: Color(0xFFB71C1C),
            ),
            const SizedBox(height: 8),
            Text(
              widget.roomName,
              style: const TextStyle(
                fontSize: 20,
                color: Colors.white,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'ДОМОФОН · ВВЕДИТЕ КОД КВАРТИРЫ',
              style: TextStyle(fontSize: 11, color: Colors.white54, letterSpacing: 2),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                4,
                (index) => _dot(index < _entered.length),
              ),
            ),
            const SizedBox(height: 12),
            if (_checking)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
              )
            else
              SizedBox(
                height: 18,
                child: Text(
                  _error ?? '',
                  style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 13),
                ),
              ),
            const Spacer(),
            SizedBox(
              width: 264,
              child: Column(
                children: [
                  for (final row in const <List<String>>[
                    ['1', '2', '3'],
                    ['4', '5', '6'],
                    ['7', '8', '9'],
                  ])
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final digit in row)
                          _key(digit, onTap: () => _onDigit(digit)),
                      ],
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _key('', onTap: _forgotPin, icon: Icons.help_outline),
                      _key('0', onTap: () => _onDigit('0')),
                      _key('', onTap: _backspace, icon: Icons.backspace_outlined),
                    ],
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: _forgotPin,
              child: const Text(
                'Забыли код?',
                style: TextStyle(color: Colors.white54),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
      ),
    );
  }
}
