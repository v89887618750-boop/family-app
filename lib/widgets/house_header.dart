import 'package:flutter/material.dart';

import '../db/database_helper.dart';
import '../utils/app_settings.dart';

/// Шапка «панельки»: бетонная плита, швы, сетка окон и номер квартиры.
///
/// Данные подтягивает сам: название текущей квартиры и их количество.
class HouseHeader extends StatelessWidget {
  const HouseHeader({super.key});

  static const Color _rust = Color(0xFFB71C1C);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final concrete = isDark ? const Color(0xFF2C3034) : const Color(0xFFDDD8CE);
    final plate = isDark ? const Color(0xFF3A4045) : const Color(0xFFC9C3B8);

    return FutureBuilder<List<Object?>>(
      future: _loadInfo(),
      builder: (context, snapshot) {
        final data = snapshot.data;
        final roomName = data != null && data.isNotEmpty
            ? (data[0] as String? ?? 'Квартира')
            : 'Квартира';
        final roomsCount =
            data != null && data.length > 1 ? (data[1] as int? ?? 1) : 1;

        return Container(
          decoration: BoxDecoration(
            color: concrete,
            border: Border.all(color: const Color(0xFF8E877B), width: 1),
            boxShadow: const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 3,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              // Шов между плитами перекрытия.
              Container(height: 6, color: const Color(0xFFB6AFA3)),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Facade(isDark: isDark),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'ДОМ № 1',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 3,
                              color: Color(0xFF3A3A3A),
                              height: 1,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'ПОДЪЕЗД · КВАРТИР: $roomsCount',
                            style: const TextStyle(
                              fontSize: 10,
                              letterSpacing: 2,
                              color: Color(0xFF6B6558),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: plate,
                              border: Border.all(
                                color: const Color(0xFF8E877B),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  color: _rust,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    roomName.toUpperCase(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      letterSpacing: 1.5,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF2F2F2F),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // Нижний шов плиты.
              Container(height: 6, color: const Color(0xFFB6AFA3)),
            ],
          ),
        );
      },
    );
  }

  Future<List<Object?>> _loadInfo() async {
    final db = await DatabaseHelper.instance.database;
    final rooms = await db.query('rooms');
    final name = await AppSettings.myRoomName();
    return <Object?>[name ?? 'Квартира', rooms.length];
  }
}

/// Сетка окон панельного дома: 4 ряда по 3 окна.
class _Facade extends StatelessWidget {
  const _Facade({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final window = isDark ? const Color(0xFFFFE082) : const Color(0xFF7E8C99);
    final frame = isDark ? const Color(0xFF4A5055) : const Color(0xFFB0A99D);

    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: frame,
        border: Border.all(color: const Color(0xFF8E877B)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(4, (row) {
          return Padding(
            padding: EdgeInsets.only(bottom: row == 3 ? 0 : 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(3, (column) {
                return Padding(
                  padding: EdgeInsets.only(right: column == 2 ? 0 : 4),
                  child: Container(
                    width: 12,
                    height: 14,
                    color: window,
                  ),
                );
              }),
            ),
          );
        }),
      ),
    );
  }
}
