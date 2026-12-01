import 'package:flutter/material.dart';

import '../db/database_helper.dart';
import '../utils/app_settings.dart';
import '../utils/person_utils.dart';

/// Спрашивает «кто вы в семье?» и запоминает выбор.
///
/// Нужно, чтобы родственник, зашедший под общим логином, отметил себя
/// среди уже добавленных людей, а не создавал дубль. Выбранное имя
/// используется, например, как автор сообщений в семейном чате.
Future<bool> askWhoAmI(BuildContext context) async {
  final db = await DatabaseHelper.instance.database;
  final rows = await db.query('family_members', orderBy: 'name ASC');
  if (rows.isEmpty) return false;
  if (!context.mounted) return false;

  final currentSyncId = await AppSettings.myMemberSyncId();
  if (!context.mounted) return false;

  final picked = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Кто вы в семье?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Выберите себя из списка — так приложение поймёт, кто вы, '
              'и не создаст дубль.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 8),
            ...rows.map((row) {
              final name = (row['name'] as String?) ?? '';
              final relation = (row['relation'] as String?) ?? '';
              final syncId = row['sync_id'] as String?;
              final isCurrent =
                  syncId != null && currentSyncId == syncId;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: Colors.teal.shade100,
                  child: Text(
                    shortName(name).isEmpty
                        ? '?'
                        : shortName(name)[0].toUpperCase(),
                    style: const TextStyle(color: Colors.teal),
                  ),
                ),
                title: Text(name),
                subtitle: relation.isEmpty ? null : Text(relation),
                trailing: isCurrent
                    ? const Icon(Icons.check_circle, color: Colors.teal)
                    : null,
                onTap: () => Navigator.pop(dialogContext, row),
              );
            }),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Позже'),
        ),
      ],
    ),
  );

  if (picked == null) return false;

  await AppSettings.setMyMember(
    picked['sync_id'] as String?,
    (picked['name'] as String?) ?? '',
  );
  return true;
}
