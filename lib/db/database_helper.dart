import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import '../utils/encoding_fix.dart';

/// Р•РґРёРЅР°СЏ С‚РѕС‡РєР° РґРѕСЃС‚СѓРїР° Рє Р»РѕРєР°Р»СЊРЅРѕР№ Р±Р°Р·Рµ РґР°РЅРЅС‹С… РїСЂРёР»РѕР¶РµРЅРёСЏ.
///
/// Р’РµСЂСЃРёСЏ СЃС…РµРјС‹: 17 (РєРѕРјРЅР°С‚С‹: РѕР±С‰РёРµ Рё Р»РёС‡РЅС‹Рµ РґР°РЅРЅС‹Рµ + СЃРµРјРµР№РЅС‹Р№ С‡Р°С‚).
///
/// РЎС…РµРјР° РїСЂРёРІРѕРґРёС‚СЃСЏ Рє С„РёРЅР°Р»СЊРЅРѕРјСѓ РІРёРґСѓ РёР· Р»СЋР±РѕРіРѕ СЃС‚Р°СЂРѕРіРѕ СЃРѕСЃС‚РѕСЏРЅРёСЏ:
/// С‚Р°Р±Р»РёС†С‹ СЃРѕР·РґР°СЋС‚СЃСЏ С‡РµСЂРµР· `CREATE TABLE IF NOT EXISTS`, РЅРµРґРѕСЃС‚Р°СЋС‰РёРµ РєРѕР»РѕРЅРєРё
/// РґРѕСЃРѕР·РґР°СЋС‚СЃСЏ С‡РµСЂРµР· `ALTER TABLE` РїРѕСЃР»Рµ РїСЂРѕРІРµСЂРєРё `PRAGMA table_info`.
///
/// РЎРёРЅС…СЂРѕРЅРёР·Р°С†РёСЏ:
///   * РІ РєР°Р¶РґРѕР№ СЃРёРЅС…СЂРѕРЅРёР·РёСЂСѓРµРјРѕР№ С‚Р°Р±Р»РёС†Рµ РµСЃС‚СЊ `sync_id` (UUID СЃС‚СЂРѕРєРё)
///     Рё `updated_at` (РјСЃ epoch) вЂ” РёС… Р°РІС‚РѕРјР°С‚РёС‡РµСЃРєРё Р·Р°РїРѕР»РЅСЏСЋС‚ SQLite-С‚СЂРёРіРіРµСЂС‹;
///   * СѓРґР°Р»РµРЅРёСЏ С„РёРєСЃРёСЂСѓСЋС‚СЃСЏ РІ `sync_tombstones`, С‡С‚РѕР±С‹ В«СѓРґР°Р»С‘РЅРЅРѕРµВ» РЅРµ
///     РІРѕСЃРєСЂРµСЃР°Р»Рѕ СЃ РґСЂСѓРіРѕРіРѕ СѓСЃС‚СЂРѕР№СЃС‚РІР°;
///   * РїСЂРѕРіСЂРµСЃСЃ РѕР±РјРµРЅР° С…СЂР°РЅРёС‚СЃСЏ РІ `sync_meta`;
///   * Р»РёС‡РЅС‹Рµ РґР°РЅРЅС‹Рµ (РґРµР»Р°, РїРѕРєСѓРїРєРё, Р·Р°РјРµС‚РєРё) РїСЂРёРІСЏР·Р°РЅС‹ Рє РєРѕРјРЅР°С‚Рµ `room_id`,
///     Р° РѕР±С‰РёРµ (РґСЂРµРІРѕ, Р”Р , РІРёС€Р»РёСЃС‚, СЂРµС†РµРїС‚С‹) вЂ” РІРёРґРЅС‹ РІСЃРµР№ СЃРµРјСЊРµ.
class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  static const int _dbVersion = 26;
  static const String _dbName = 'family_lists.db';

  /// РўР°Р±Р»РёС†С‹, РєРѕС‚РѕСЂС‹Рµ СѓС‡Р°СЃС‚РІСѓСЋС‚ РІ СЃРёРЅС…СЂРѕРЅРёР·Р°С†РёРё.
  static const List<String> syncTables = <String>[
    'rooms',
    'birthdays',
    'tasks',
    'purchases',
    'gifts',
    'categories',
    'notes',
    'family_members',
    'relations',
    // Древо: союз двух партнёров и дети союза (модель по идеям Gramps).
    'families',
    'family_children',
    // Газета: семейная хроника (см. lib/gazette).
    'gazette_posts',
    'gazette_comments',
    'gazette_reactions',
    'gazette_acks',
    'gazette_votes',
    'meter_readings',
    'messages',
  ];

  /// РўР°Р±Р»РёС†С‹, РґР°РЅРЅС‹Рµ РєРѕС‚РѕСЂС‹С… РїСЂРёРЅР°РґР»РµР¶Р°С‚ С‚РѕР»СЊРєРѕ СЃРІРѕРµР№ РєРѕРјРЅР°С‚Рµ.
  static const List<String> roomScopedTables = <String>['tasks', 'purchases'];

  DatabaseHelper._init();

  Future<Database> get database async {
    _database ??= await _initDB(_dbName);
    return _database!;
  }

  /// Подмена фабрики и пути для тестов (SQLite в памяти через
  /// `sqflite_common_ffi`). В приложении остаются значения по умолчанию.
  static DatabaseFactory? testFactory;
  static String? testPath;

  /// Сбрасывает открытую базу — нужно между тестами.
  static Future<void> resetForTests() async {
    await _database?.close();
    _database = null;
    testFactory = null;
    testPath = null;
  }

  Future<Database> _initDB(String filePath) async {
    final path = testPath ?? join(await getDatabasesPath(), filePath);
    final factory = testFactory;

    if (factory != null) {
      return factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: _dbVersion,
          onConfigure: _onConfigure,
          onCreate: _createDB,
          onUpgrade: _upgradeDB,
          onOpen: _onOpen,
        ),
      );
    }

    return openDatabase(
      path,
      version: _dbVersion,
      onConfigure: _onConfigure,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
      onOpen: _onOpen,
    );
  }

  Future<void> _onConfigure(Database db) async {
    // РќСѓР¶РЅРѕ РґР»СЏ СЂР°Р±РѕС‚С‹ ON DELETE CASCADE / SET NULL.
    await db.execute('PRAGMA foreign_keys = ON');
  }

  Future<void> _onOpen(Database db) async {
    await _repairEncoding(db);
    await _fixSelfRelation(db);
  }

  /// Убирает старое «Я» из синхронизируемого поля relation.
  ///
  /// Раньше кем является владелец телефона, записывали прямо в родство.
  /// Поле уезжало в облако, и после синхронизации «Я» оказывалось у каждого
  /// члена семьи: на телефоне жены её запись была «Я» и для мужа.
  /// Теперь «кто я» живёт только в настройках устройства, а relation —
  /// это настоящее родство. Пустое значение безопасно: карточка просто
  /// не показывает подпись, а «Это вы» считается по локальной метке.
  Future<void> _fixSelfRelation(Database db) async {
    try {
      await db.execute(
        "UPDATE family_members SET relation = '' WHERE relation = 'Я'",
      );
    } catch (_) {
      // Старая база без таблицы — пропускаем.
    }
    try {
      await db.execute(
        "UPDATE birthdays SET category = 'Семья' WHERE category = 'Я'",
      );
    } catch (_) {
      // То же самое.
    }
  }

  /// Починка текста, испорченного двойной кодировкой
  /// (см. [EncodingFix]): «РЎРµРјСЊСЏ» → «Семья».
  ///
  /// Запускается при каждом открытии базы, а не один раз по флагу: иначе
  /// после восстановления резервной копии испорченные строки вернулись бы
  /// и больше не чинились. Проверка дешёвая — две колонки в маленьких
  /// таблицах, и повторный проход ничего не меняет.
  ///
  /// Триггеры поднимают updated_at у изменённых строк, поэтому исправления
  /// уезжают в облако и затирают мусор на остальных устройствах.
  Future<void> _repairEncoding(Database db) async {
    const targets = <String, String>{
      'rooms': 'name',
      'categories': 'name',
      'family_members': 'relation',
      'tasks': 'category',
      'purchases': 'category',
      'notes': 'category',
      'birthdays': 'category',
      'gifts': 'category',
    };

    for (final entry in targets.entries) {
      try {
        await _repairColumn(db, entry.key, entry.value);
      } catch (_) {
        // Колонки может не быть в старой базе — пропускаем этот шаг.
      }
    }
  }

  Future<void> _repairColumn(Database db, String table, String column) async {
    final rows = await db.query(table, columns: <String>['id', column]);
    for (final row in rows) {
      final value = row[column];
      if (value is! String || value.isEmpty) continue;
      final fixed = EncodingFix.repair(value);
      if (fixed == null) continue;
      await db.update(
        table,
        <String, dynamic>{column: fixed},
        where: 'id = ?',
        whereArgs: <Object?>[row['id']],
      );
    }
  }

  // ---------------------------------------------------------------------------
  // РЎС…РµРјР°
  // ---------------------------------------------------------------------------

  Future<void> _createTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tasks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        category TEXT NOT NULL,
        periodicity TEXT NOT NULL,
        isCompleted INTEGER NOT NULL DEFAULT 0,
        due_date TEXT,
        due_time TEXT,
        reading_value TEXT,
        room_id TEXT,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS purchases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        category TEXT NOT NULL,
        periodicity TEXT NOT NULL,
        isCompleted INTEGER NOT NULL DEFAULT 0,
        note TEXT,
        room_id TEXT,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0
      )
    ''');

    // РљРѕРјРЅР°С‚С‹: В«РєРІР°СЂС‚РёСЂС‹В» РѕРґРЅРѕР№ СЃРµРјСЊРё. Р›РёС‡РЅС‹Рµ РґРµР»Р° Рё РїРѕРєСѓРїРєРё РїСЂРёРІСЏР·Р°РЅС‹ Рє РЅРёРј,
    // РѕР±С‰РёРµ РґР°РЅРЅС‹Рµ (РґСЂРµРІРѕ, Р”Р , РІРёС€Р»РёСЃС‚, СЂРµС†РµРїС‚С‹) РІРёРґРЅС‹ РІСЃРµРј.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS rooms (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        family_id TEXT,
        visibility TEXT DEFAULT 'private',
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0
      )
    ''');

    // РЎРµРјРµР№РЅС‹Р№ С‡Р°С‚: РѕРґРЅРѕ РѕР±С‰РµРµ СЃРѕРѕР±С‰РµРЅРёРµ РЅР° РІСЃСЋ СЃРµРјСЊСЋ.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        author_name TEXT,
        author_sync_id TEXT,
        text TEXT NOT NULL,
        created_at TEXT,
        kind TEXT DEFAULT 'text',
        photo_url TEXT,
        photo_path TEXT,
        status TEXT DEFAULT 'sent',
        sync_state TEXT DEFAULT 'synced',
        sent_at TEXT,
        attempts INTEGER DEFAULT 0,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS gazette_posts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sync_id TEXT,
        room_id TEXT,
        author_id TEXT,
        author_name TEXT,
        category TEXT NOT NULL DEFAULT 'news',
        title TEXT,
        body TEXT,
        attachments_json TEXT,
        poll_json TEXT,
        is_pinned INTEGER NOT NULL DEFAULT 0,
        is_important INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL DEFAULT 0,
        deleted_at INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'local',
        updated_at INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS gazette_comments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sync_id TEXT,
        post_sync_id TEXT NOT NULL,
        author_id TEXT,
        author_name TEXT,
        body TEXT NOT NULL,
        created_at INTEGER NOT NULL DEFAULT 0,
        deleted_at INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'local',
        updated_at INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS gazette_reactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sync_id TEXT,
        post_sync_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        reaction TEXT NOT NULL,
        created_at INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL DEFAULT 'local',
        updated_at INTEGER DEFAULT 0,
        UNIQUE (post_sync_id, user_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS gazette_acks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sync_id TEXT,
        post_sync_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        acked_at INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL DEFAULT 'local',
        updated_at INTEGER DEFAULT 0,
        UNIQUE (post_sync_id, user_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS gazette_votes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sync_id TEXT,
        post_sync_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        option_ids_json TEXT NOT NULL,
        voted_at INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL DEFAULT 'local',
        updated_at INTEGER DEFAULT 0,
        UNIQUE (post_sync_id, user_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS gazette_seen (
        room_id TEXT PRIMARY KEY,
        last_seen_at INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS birthdays (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        date TEXT NOT NULL,
        category TEXT NOT NULL,
        remind_days INTEGER DEFAULT 1,
        photo_path TEXT,
        death_date TEXT,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS gifts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        forWhom TEXT NOT NULL,
        category TEXT NOT NULL,
        isBought INTEGER NOT NULL DEFAULT 0,
        note TEXT,
        photo_path TEXT,
        reserved_by TEXT,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS meter_readings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id INTEGER NOT NULL,
        reading_value REAL NOT NULL,
        date TEXT NOT NULL,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0,
        FOREIGN KEY (task_id) REFERENCES tasks (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS family_members (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        relation TEXT NOT NULL,
        birthday_id INTEGER,
        photo_path TEXT,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0,
        FOREIGN KEY (birthday_id) REFERENCES birthdays (id) ON DELETE SET NULL
      )
    ''');

    // РЎРІСЏР·Рё РґР»СЏ С„Р°РјРёР»СЊРЅРѕРіРѕ РґСЂРµРІР°.
    //   type = 'father' | 'mother' в†’ a_id СЏРІР»СЏРµС‚СЃСЏ СЂРѕРґРёС‚РµР»РµРј b_id;
    //   type = 'spouse'            в†’ a_id Рё b_id СЃСѓРїСЂСѓРіРё.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS relations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        a_id INTEGER NOT NULL,
        b_id INTEGER NOT NULL,
        type TEXT NOT NULL,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0,
        FOREIGN KEY (a_id) REFERENCES family_members (id) ON DELETE CASCADE,
        FOREIGN KEY (b_id) REFERENCES family_members (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS notes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        content TEXT NOT NULL,
        date TEXT NOT NULL,
        color INTEGER DEFAULT 0,
        category TEXT,
        photo_path TEXT,
        room_id TEXT,
        shared INTEGER DEFAULT 0,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0
      )
    ''');

    // РЈРґР°Р»С‘РЅРЅС‹Рµ Р·Р°РїРёСЃРё: С‡С‚РѕР±С‹ СѓРґР°Р»РµРЅРёРµ РЅР° РѕРґРЅРѕРј СѓСЃС‚СЂРѕР№СЃС‚РІРµ РґРѕРµС…Р°Р»Рѕ РґРѕ РґСЂСѓРіРёС….
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_tombstones (
        sync_id TEXT PRIMARY KEY,
        table_name TEXT NOT NULL,
        deleted_at INTEGER NOT NULL
      )
    ''');

    // РЎР»СѓР¶РµР±РЅС‹Рµ Р·РЅР°С‡РµРЅРёСЏ СЃРёРЅС…СЂРѕРЅРёР·Р°С†РёРё (РІРѕРґСЏРЅС‹Рµ Р·РЅР°РєРё push/pull Рё С‚.Рї.).
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');

    // Древо: союз двух партнёров и дети союза.
    await _createFamilyTables(db);

    await _createIndexes(db);
  }

  /// Таблицы древа: `families` — союз, `family_children` — дети союза.
  ///
  /// Идея взята из Gramps (ребёнок принадлежит семье, а не родителю), но
  /// схема написана с нуля под мобильное приложение: без событий, мест
  /// и источников, даты союза — обычные поля.
  Future<void> _createFamilyTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS families (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        partner_a_id INTEGER,
        partner_b_id INTEGER,
        type TEXT CHECK (
          type IS NULL OR type IN ('married', 'divorced', 'unknown')
        ),
        start_date TEXT,
        end_date TEXT,
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0,
        FOREIGN KEY (partner_a_id) REFERENCES family_members (id)
          ON DELETE CASCADE,
        FOREIGN KEY (partner_b_id) REFERENCES family_members (id)
          ON DELETE CASCADE,
        CHECK (partner_a_id IS NOT NULL OR partner_b_id IS NOT NULL)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS family_children (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        family_id INTEGER NOT NULL,
        child_id INTEGER NOT NULL,
        relation_type TEXT DEFAULT 'birth' CHECK (
          relation_type IS NULL OR relation_type IN
            ('birth', 'adopted', 'step', 'foster', 'unknown')
        ),
        relation_to_a TEXT CHECK (
          relation_to_a IS NULL OR relation_to_a IN
            ('birth', 'adopted', 'step', 'foster', 'unknown')
        ),
        relation_to_b TEXT CHECK (
          relation_to_b IS NULL OR relation_to_b IN
            ('birth', 'adopted', 'step', 'foster', 'unknown')
        ),
        sync_id TEXT,
        updated_at INTEGER DEFAULT 0,
        FOREIGN KEY (family_id) REFERENCES families (id) ON DELETE CASCADE,
        FOREIGN KEY (child_id) REFERENCES family_members (id)
          ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS ix_families_partner_a '
      'ON families (partner_a_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS ix_families_partner_b '
      'ON families (partner_b_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS ix_family_children_family '
      'ON family_children (family_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS ix_family_children_child '
      'ON family_children (child_id)',
    );
  }

  /// Переносит старые связи в модель союзов.
  ///
  /// `father`/`mother` → семья с ребёнком, `spouse` → союз «в браке»,
  /// `ex_spouse` → союз «в разводе». Дети группируются по набору известных
  /// родителей, поэтому братья и сёстры попадают в одну семью, а не заводят
  /// каждый свою.
  ///
  /// Старые строки `relations` для родителей и супругов остаются на месте:
  /// они больше не читаются, но и удалять их в миграции рискованно — сначала
  /// нужно убедиться, что весь интерфейс переехал на новую модель.
  Future<void> _migrateRelationsToFamilies(Database db) async {
    final rows = await db.query('relations');
    if (rows.isEmpty) return;

    final fatherOf = <int, int>{};
    final motherOf = <int, int>{};
    final spousePairs = <({int a, int b, String type})>[];

    for (final row in rows) {
      final a = row['a_id'] as int?;
      final b = row['b_id'] as int?;
      final type = row['type'] as String?;
      if (a == null || b == null || type == null) continue;

      switch (type) {
        case 'father':
          fatherOf[b] = a;
          break;
        case 'mother':
          motherOf[b] = a;
          break;
        case 'spouse':
          spousePairs.add((a: a, b: b, type: 'married'));
          break;
        case 'ex_spouse':
          spousePairs.add((a: a, b: b, type: 'divorced'));
          break;
      }
    }

    if (fatherOf.isEmpty && motherOf.isEmpty && spousePairs.isEmpty) return;

    // 0 — «партнёра нет»: ключ должен быть строкой даже для неполной пары.
    String pairKey(int? a, int? b) {
      final first = a ?? 0;
      final second = b ?? 0;
      return first <= second ? '$first|$second' : '$second|$first';
    }

    // Семьи могли появиться при повторном запуске миграции — переиспользуем.
    final byPair = <String, int>{};
    for (final row in await db.query('families')) {
      final id = row['id'] as int?;
      if (id == null) continue;
      byPair[pairKey(row['partner_a_id'] as int?, row['partner_b_id'] as int?)] =
          id;
    }

    Future<int> ensureFamily(int? a, int? b, {String type = 'married'}) async {
      final key = pairKey(a, b);
      final existing = byPair[key];
      if (existing != null) return existing;

      final id = await db.insert('families', <String, dynamic>{
        'partner_a_id': a,
        'partner_b_id': b,
        'type': type,
      });
      byPair[key] = id;
      return id;
    }

    for (final pair in spousePairs) {
      await ensureFamily(pair.a, pair.b, type: pair.type);
    }

    final children = <int>{...fatherOf.keys, ...motherOf.keys};
    final byParents = <String, List<int>>{};
    // Порядок «отец, мать» запоминаем отдельно: ключ пары отсортирован
    // по id, а в интерфейсе партнёры должны стоять по смыслу.
    final parentOrder = <String, ({int? father, int? mother})>{};
    for (final child in children) {
      final key = pairKey(fatherOf[child], motherOf[child]);
      parentOrder[key] = (
        father: fatherOf[child],
        mother: motherOf[child],
      );
      byParents.putIfAbsent(key, () => <int>[]).add(child);
    }

    for (final entry in byParents.entries) {
      final pair = parentOrder[entry.key];

      final familyId = await ensureFamily(pair?.father, pair?.mother);

      for (final child in entry.value) {
        final duplicate = await db.query(
          'family_children',
          where: 'family_id = ? AND child_id = ?',
          whereArgs: <Object?>[familyId, child],
          limit: 1,
        );
        if (duplicate.isNotEmpty) continue;

        await db.insert('family_children', <String, dynamic>{
          'family_id': familyId,
          'child_id': child,
          'relation_type': 'birth',
        });
      }
    }
  }

  /// v23: CHECK-констрейнты и асимметричное отношение ребёнка.
  ///
  /// В SQLite нельзя добавить CHECK к существующей таблице, поэтому таблицы
  /// пересобираются: данные копируются, старые удаляются. Перед копированием
  /// значения нормализуются, иначе CHECK отвергнет старые строки.
  Future<void> _rebuildFamilyTables(Database db) async {
    await db.execute(
      "UPDATE families SET type = 'unknown' "
      "WHERE type IS NULL OR type NOT IN ('married', 'divorced', 'unknown')",
    );
    await db.execute(
      "UPDATE family_children SET relation_type = 'birth' "
      "WHERE relation_type IS NULL OR relation_type NOT IN "
      "('birth', 'adopted', 'step', 'foster', 'unknown')",
    );

    // Союз без партнёров нарушает инвариант: убираем его вместе с детьми.
    await db.execute(
      'DELETE FROM family_children WHERE family_id IN ('
      'SELECT id FROM families '
      'WHERE partner_a_id IS NULL AND partner_b_id IS NULL)',
    );
    await db.execute(
      'DELETE FROM families WHERE partner_a_id IS NULL AND partner_b_id IS NULL',
    );

    // Индексы переживают переименование таблицы, поэтому освобождаем имена.
    for (final index in <String>[
      'ix_families_partner_a',
      'ix_families_partner_b',
      'ix_family_children_family',
      'ix_family_children_child',
    ]) {
      await db.execute('DROP INDEX IF EXISTS $index');
    }

    await db.execute('PRAGMA foreign_keys = OFF');
    try {
      await db.transaction((txn) async {
        await txn.execute(
          'ALTER TABLE family_children RENAME TO family_children_old',
        );
        await txn.execute('ALTER TABLE families RENAME TO families_old');

        await _createFamilyTables(txn);

        await txn.execute('''
          INSERT INTO families
            (id, partner_a_id, partner_b_id, type, start_date, end_date,
             sync_id, updated_at)
          SELECT id, partner_a_id, partner_b_id, type, start_date, end_date,
                 sync_id, updated_at
          FROM families_old
        ''');

        // Старое отношение одно на связь — переносим его симметрично.
        await txn.execute('''
          INSERT INTO family_children
            (id, family_id, child_id, relation_type, relation_to_a,
             relation_to_b, sync_id, updated_at)
          SELECT id, family_id, child_id, relation_type,
                 relation_type, relation_type, sync_id, updated_at
          FROM family_children_old
        ''');

        await txn.execute('DROP TABLE family_children_old');
        await txn.execute('DROP TABLE families_old');
      });
    } finally {
      await db.execute('PRAGMA foreign_keys = ON');
    }
  }

  Future<void> _seedCategories(Database db) async {
    const defaults = <String>[
        'Общее',
        'Дом',
        'Семья',
        'Личное',
        'Работа',
        'Праздник',
      ];
    for (final cat in defaults) {
      await db.insert(
        'categories',
        <String, dynamic>{'name': cat},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // РџРѕРґРіРѕС‚РѕРІРєР° СЃРёРЅС…СЂРѕРЅРёР·Р°С†РёРё
  // ---------------------------------------------------------------------------

  /// Р—Р°РїРѕР»РЅСЏРµС‚ sync_id / updated_at Сѓ СЃСѓС‰РµСЃС‚РІСѓСЋС‰РёС… СЃС‚СЂРѕРє Рё СЃРѕР·РґР°С‘С‚ РёРЅРґРµРєСЃС‹.
  Future<void> _backfillSync(Database db) async {
    for (final table in syncTables) {
      await db.execute(
        "UPDATE $table SET sync_id = lower(hex(randomblob(16))) "
        "WHERE sync_id IS NULL OR sync_id = ''",
      );
      await db.execute(
        'UPDATE $table SET updated_at = 1 WHERE updated_at IS NULL OR updated_at = 0',
      );
      await db.execute(
        'CREATE UNIQUE INDEX IF NOT EXISTS ux_${table}_sync ON $table (sync_id)',
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS ix_${table}_updated ON $table (updated_at)',
      );
    }
  }

  /// РўСЂРёРіРіРµСЂС‹:
  ///   * INSERT вЂ” РІС‹РґР°СЋС‚ sync_id Рё РІСЂРµРјСЏ, РµСЃР»Рё РёС… РЅРµ РїРµСЂРµРґР°Р»Рё СЏРІРЅРѕ;
  ///   * UPDATE вЂ” РїРѕРґРЅРёРјР°РµС‚ updated_at, РµСЃР»Рё Р·Р°РїРёСЃСЊ РїСЂР°РІРёР»Рё РёР· РїСЂРёР»РѕР¶РµРЅРёСЏ
  ///     (РїСЂРё СЃРёРЅС…СЂРѕРЅРёР·Р°С†РёРё updated_at РїРµСЂРµРґР°С‘С‚СЃСЏ СЏРІРЅРѕ Рё СЃРѕС…СЂР°РЅСЏРµС‚СЃСЏ РєР°Рє РµСЃС‚СЊ).
  ///
  /// Р РµРєСѓСЂСЃРёРІРЅС‹Рµ С‚СЂРёРіРіРµСЂС‹ РІ SQLite РїРѕ СѓРјРѕР»С‡Р°РЅРёСЋ РІС‹РєР»СЋС‡РµРЅС‹, РїРѕСЌС‚РѕРјСѓ UPDATE
  /// РІРЅСѓС‚СЂРё С‚СЂРёРіРіРµСЂР° РЅРµ РІС‹Р·С‹РІР°РµС‚ СЌС‚РѕС‚ Р¶Рµ С‚СЂРёРіРіРµСЂ РїРѕРІС‚РѕСЂРЅРѕ.
  Future<void> _createSyncTriggers(Database db) async {
    for (final table in syncTables) {
      // Пересоздаём триггеры: старые базы получают актуальную версию
      // (миллисекундная точность updated_at).
      await db.execute('DROP TRIGGER IF EXISTS trg_${table}_insert');
      await db.execute('''
        CREATE TRIGGER IF NOT EXISTS trg_${table}_insert
        AFTER INSERT ON $table
        BEGIN
          UPDATE $table
          SET sync_id = COALESCE(NEW.sync_id, lower(hex(randomblob(16)))),
              updated_at = CASE
                WHEN NEW.updated_at IS NULL OR NEW.updated_at = 0
                THEN CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)
                ELSE NEW.updated_at
              END
          WHERE id = NEW.id;
        END
      ''');

      await db.execute('DROP TRIGGER IF EXISTS trg_${table}_update');
      await db.execute('''
        CREATE TRIGGER IF NOT EXISTS trg_${table}_update
        AFTER UPDATE ON $table
        BEGIN
          UPDATE $table
          SET updated_at = CASE
                WHEN NEW.updated_at IS OLD.updated_at
                THEN CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)
                ELSE NEW.updated_at
              END
          WHERE id = NEW.id AND NEW.sync_id IS NOT NULL;
        END
      ''');
    }
  }

  Future<void> _ensureSyncColumns(Database db) async {
    for (final table in syncTables) {
      await _ensureColumn(db, table, 'sync_id', 'TEXT');
      await _ensureColumn(db, table, 'updated_at', 'INTEGER DEFAULT 0');
    }
  }

  // ---------------------------------------------------------------------------
  // РЎРѕР·РґР°РЅРёРµ Рё РјРёРіСЂР°С†РёРё
  // ---------------------------------------------------------------------------

  Future<void> _createDB(Database db, int version) async {
    await _createTables(db);
    // Key columns: ensure them always - an old DB must become usable
    // even if its version number is unexpected.
    await _ensureColumn(db, 'tasks', 'due_date', 'TEXT');
    await _ensureColumn(db, 'tasks', 'due_time', 'TEXT');
    await _ensureColumn(db, 'tasks', 'reading_value', 'TEXT');

    await _ensureSyncColumns(db);
    await _backfillSync(db);
    await _createSyncTriggers(db);
    await _dedupeSyncIds(db);
    await _ensureDefaultRoom(db);
    await _consolidateRooms(db);
    await _createIndexes(db);
    await _seedCategories(db);
  }

  /// РњРёРіСЂР°С†РёРё В«РїРѕ РєРѕР»РѕРЅРєР°РјВ»: Р±РµР·РѕРїР°СЃРЅРѕ РґРѕРІРѕРґСЏС‚ Р»СЋР±СѓСЋ СЃС‚Р°СЂСѓСЋ Р±Р°Р·Сѓ РґРѕ РІРµСЂСЃРёРё 17.
  Future<void> _upgradeDB(Database db, int oldVersion, int newVersion) async {
    // 1. РЎРѕР·РґР°С‘Рј С‚Р°Р±Р»РёС†С‹, РєРѕС‚РѕСЂС‹С… РјРѕР¶РµС‚ РЅРµ Р±С‹С‚СЊ РІ РѕС‡РµРЅСЊ СЃС‚Р°СЂС‹С… СЃР±РѕСЂРєР°С….
    await _createTables(db);
    // Key columns: ensure them always - an old DB must become usable
    // even if its version number is unexpected.
    await _ensureColumn(db, 'tasks', 'due_date', 'TEXT');
    await _ensureColumn(db, 'tasks', 'due_time', 'TEXT');
    await _ensureColumn(db, 'tasks', 'reading_value', 'TEXT');

    if (oldVersion < 25) {
      // v25: пространства принадлежат семье и имеют видимость.
      await _ensureColumn(db, 'rooms', 'family_id', 'TEXT');
      await _ensureColumn(db, 'rooms', 'visibility', "TEXT DEFAULT 'private'");
    }

    // 2. Р”РѕСЃРѕР·РґР°С‘Рј РєРѕР»РѕРЅРєРё, РµСЃР»Рё РёС… РЅРµС‚.
    if (oldVersion < 2) {
      await _ensureColumn(db, 'birthdays', 'remind_days', 'INTEGER DEFAULT 1');
    }
    if (oldVersion < 4) {
      await _ensureColumn(db, 'birthdays', 'photo_path', 'TEXT');
      await _ensureColumn(db, 'gifts', 'note', 'TEXT');
      await _ensureColumn(db, 'gifts', 'photo_path', 'TEXT');
    }
    if (oldVersion < 5) {
      await _ensureColumn(db, 'tasks', 'due_date', 'TEXT');
    }
    if (oldVersion < 6) {
      await _ensureColumn(db, 'tasks', 'reading_value', 'TEXT');
    }
    if (oldVersion < 9) {
      await _ensureColumn(db, 'tasks', 'due_time', 'TEXT');
    }
    if (oldVersion < 10) {
      await _ensureColumn(db, 'purchases', 'note', 'TEXT');
    }
    if (oldVersion < 12) {
      await _ensureColumn(db, 'gifts', 'reserved_by', 'TEXT');
    }
    if (oldVersion < 13) {
      await _ensureColumn(db, 'notes', 'category', 'TEXT');
    }
    if (oldVersion < 14) {
      await _ensureColumn(db, 'notes', 'photo_path', 'TEXT');
    }
    if (oldVersion < 17) {
      await _ensureColumn(db, 'tasks', 'room_id', 'TEXT');
      await _ensureColumn(db, 'purchases', 'room_id', 'TEXT');
      await _ensureColumn(db, 'notes', 'room_id', 'TEXT');
      await _ensureColumn(db, 'notes', 'shared', 'INTEGER DEFAULT 0');
    }
    if (oldVersion < 18) {
      // Р”Р°С‚С‹ СЃРјРµСЂС‚Рё: РїРѕРјРµС‡Р°РµРј СѓС€РµРґС€РёС… РІ РґСЂРµРІРµ.
      await _ensureColumn(db, 'birthdays', 'death_date', 'TEXT');
      // Р’Р»РѕР¶РµРЅРёСЏ РІ СЃРµРјРµР№РЅРѕРј С‡Р°С‚Рµ: С„РѕС‚Рѕ Рё РіРёС„РєРё.
      await _ensureColumn(db, 'messages', 'kind', "TEXT DEFAULT 'text'");
      await _ensureColumn(db, 'messages', 'photo_url', 'TEXT');
      await _ensureColumn(db, 'messages', 'photo_path', 'TEXT');
    }

    if (oldVersion < 21) {
      // Древо переезжает на модель «ребёнок принадлежит союзу».
      await _createFamilyTables(db);
    }

    if (oldVersion < 22) {
      // Чат: статус отправки, чтобы «пропавшие» сообщения были видны
      // и их можно было отправить повторно.
      await _ensureColumn(db, 'messages', 'status', "TEXT DEFAULT 'sent'");
      await _ensureColumn(db, 'messages', 'sync_state', "TEXT DEFAULT 'synced'");
      await _ensureColumn(db, 'messages', 'sent_at', 'TEXT');
      await _ensureColumn(db, 'messages', 'attempts', 'INTEGER DEFAULT 0');
      await db.execute(
        "UPDATE messages SET status = 'sent' WHERE status IS NULL OR status = ''",
      );
      await db.execute(
        "UPDATE messages SET sync_state = 'synced' "
        "WHERE sync_state IS NULL OR sync_state = ''",
      );
    }

    if (oldVersion < 23) {
      // CHECK-констрейнты и асимметричное отношение ребёнка (v23).
      await _rebuildFamilyTables(db);
    }

    // 3. РџРѕРґРіРѕС‚РѕРІРєР° СЃРёРЅС…СЂРѕРЅРёР·Р°С†РёРё (v16).
    await _ensureSyncColumns(db);
    await _backfillSync(db);
    await _createSyncTriggers(db);
    await _dedupeSyncIds(db);

    if (oldVersion < 21) {
      // Переносим старые связи уже после триггеров: новые строки должны
      // сразу получить sync_id и updated_at, иначе не уедут в облако.
      await _migrateRelationsToFamilies(db);
    }

    // 4. РљРѕРјРЅР°С‚С‹: СЃРѕР·РґР°С‘Рј РїРµСЂРІСѓСЋ Рё РїСЂРёРІСЏР·С‹РІР°РµРј Рє РЅРµР№ СЃС‚Р°СЂС‹Рµ Р»РёС‡РЅС‹Рµ Р·Р°РїРёСЃРё,
    //    С‡С‚РѕР±С‹ РїРѕСЃР»Рµ РѕР±РЅРѕРІР»РµРЅРёСЏ РґР°РЅРЅС‹Рµ РЅРµ В«РїРѕС‚РµСЂСЏР»РёСЃСЊВ» РІ С‡СѓР¶РѕР№ РєРѕРјРЅР°С‚Рµ.
    await _ensureDefaultRoom(db);
    await _consolidateRooms(db);

    // 5. Р‘Р°Р·РѕРІС‹Рµ РєР°С‚РµРіРѕСЂРёРё.
    await _createIndexes(db);
    await _seedCategories(db);
  }

  /// РЈР±РёСЂР°РµС‚ Р»РѕРєР°Р»СЊРЅС‹Рµ РєРѕРїРёРё СЃ РѕРґРёРЅР°РєРѕРІС‹Рј sync_id.
  ///
  /// РўР°РєРёРµ РґСѓР±Р»Рё РїРѕСЏРІР»СЏР»РёСЃСЊ РІ СЃС‚Р°СЂС‹С… СЃР±РѕСЂРєР°С… РёР·-Р·Р° РїРѕРІС‚РѕСЂРЅРѕР№ РІСЃС‚Р°РІРєРё РїСЂРё
  /// СЃРёРЅС…СЂРѕРЅРёР·Р°С†РёРё. РР·-Р·Р° РЅРёС… РѕС‚РїСЂР°РІРєР° РІ РѕР±Р»Р°РєРѕ РїР°РґР°Р»Р° СЃ РѕС€РёР±РєРѕР№
  /// В«ON CONFLICT DO UPDATE command cannot affect row a second timeВ».
  Future<void> _dedupeSyncIds(Database db) async {
    for (final table in syncTables) {
      try {
        await db.execute(
          'DELETE FROM $table WHERE sync_id IS NOT NULL AND sync_id != "" '
          'AND id NOT IN (SELECT MAX(id) FROM $table GROUP BY sync_id)',
        );
      } catch (_) {
        // С‚Р°Р±Р»РёС†Р° Р±РµР· sync_id РёР»Рё РїСѓСЃС‚Р°СЏ вЂ” РїСЂРѕРїСѓСЃРєР°РµРј
      }
    }
  }

  /// РЎР»РёРІР°РµС‚ РєРѕРјРЅР°С‚С‹ СЃ РѕРґРёРЅР°РєРѕРІС‹Рј РЅР°Р·РІР°РЅРёРµРј.
  ///
  /// РљР°Р¶РґР°СЏ РїРµСЂРµСѓСЃС‚Р°РЅРѕРІРєР°/СЂРµРіРёСЃС‚СЂР°С†РёСЏ СЂР°РЅСЊС€Рµ СЃРѕР·РґР°РІР°Р»Р° СЃРІРѕСЋ В«РњРѕСЋ СЃРµРјСЊСЋВ»,
  /// РёР·-Р·Р° С‡РµРіРѕ РІ СЃРїРёСЃРєРµ РїРѕСЏРІР»СЏР»РёСЃСЊ С‚СЂРё РѕРґРёРЅР°РєРѕРІС‹Рµ РєРѕРјРЅР°С‚С‹, Р° РґРµР»Р°
  /// СЂР°СЃРєРёРґС‹РІР°Р»РёСЃСЊ РїРѕ РЅРёРј. РћСЃС‚Р°РІР»СЏРµРј РѕРґРЅСѓ вЂ” С‚Сѓ, РіРґРµ Р±РѕР»СЊС€Рµ РІСЃРµРіРѕ РґРµР».
  Future<void> _consolidateRooms(Database db) async {
    final rooms = await db.query('rooms', orderBy: 'id ASC');
    if (rooms.length < 2) return;

    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final room in rooms) {
      final name = ((room['name'] as String?) ?? '').trim().toLowerCase();
      grouped.putIfAbsent(name, () => <Map<String, dynamic>>[]).add(room);
    }

    for (final group in grouped.values) {
      if (group.length < 2) continue;

      var keep = group.first;
      var keepCount = -1;

      for (final room in group) {
        final syncId = room['sync_id'] as String?;
        if (syncId == null || syncId.isEmpty) continue;
        final result = await db.rawQuery(
          'SELECT COUNT(*) AS c FROM tasks WHERE room_id = ?',
          <Object?>[syncId],
        );
        final count = Sqflite.firstIntValue(result) ?? 0;
        if (count > keepCount) {
          keepCount = count;
          keep = room;
        }
      }

      final keepSyncId = keep['sync_id'] as String?;
      if (keepSyncId == null || keepSyncId.isEmpty) continue;

      for (final room in group) {
        if (room['id'] == keep['id']) continue;
        final oldSyncId = room['sync_id'] as String?;

        if (oldSyncId != null && oldSyncId.isNotEmpty) {
          for (final table in roomScopedTables) {
            await db.update(
              table,
              <String, dynamic>{'room_id': keepSyncId},
              where: 'room_id = ?',
              whereArgs: <Object?>[oldSyncId],
            );
          }
          await db.update(
            'notes',
            <String, dynamic>{'room_id': keepSyncId},
            where: 'room_id = ?',
            whereArgs: <Object?>[oldSyncId],
          );
        }

        await db.delete('rooms', where: 'id = ?', whereArgs: [room['id']]);
      }
    }
  }

  /// РЎРѕР·РґР°С‘С‚ РєРѕРјРЅР°С‚Сѓ В«РњРѕСЏ СЃРµРјСЊСЏВ», РµСЃР»Рё РёС… РµС‰С‘ РЅРµС‚, Рё Р·Р°РїРѕР»РЅСЏРµС‚ room_id
  /// Сѓ С‚РµС… Р·Р°РїРёСЃРµР№, РіРґРµ РѕРЅ РїСѓСЃС‚РѕР№.
  Future<void> _ensureDefaultRoom(Database db) async {
    final existing = await db.query('rooms', limit: 1);
    if (existing.isEmpty) {
      await db.insert('rooms', <String, dynamic>{'name': 'Моя семья'});
    }

    final rooms = await db.query('rooms', orderBy: 'id ASC', limit: 1);
    if (rooms.isEmpty) return;

    final roomSyncId = rooms.first['sync_id'] as String?;
    if (roomSyncId == null || roomSyncId.isEmpty) return;

    for (final table in roomScopedTables) {
      await db.execute(
        'UPDATE $table SET room_id = ? WHERE room_id IS NULL OR room_id = ""',
        <Object?>[roomSyncId],
      );
    }
    await db.execute(
      'UPDATE notes SET room_id = ? WHERE room_id IS NULL OR room_id = ""',
      <Object?>[roomSyncId],
    );
  }

  /// Р”РѕР±Р°РІР»СЏРµС‚ РєРѕР»РѕРЅРєСѓ С‚РѕР»СЊРєРѕ РµСЃР»Рё РµС‘ СЂРµР°Р»СЊРЅРѕ РЅРµС‚.
  /// Индексы создаём отдельным шагом: на старой базе нужной колонки может
  /// ещё не быть, а падать из-за этого нельзя — индекс это оптимизация.
  Future<void> _createIndexes(Database db) async {
    const statements = <String>[
      'CREATE INDEX IF NOT EXISTS idx_meter_readings_task ON meter_readings (task_id)',
      'CREATE INDEX IF NOT EXISTS idx_tasks_due_date ON tasks (due_date)',
      'CREATE INDEX IF NOT EXISTS idx_gifts_for_whom ON gifts (forWhom)',
      'CREATE INDEX IF NOT EXISTS idx_relations_a ON relations (a_id)',
      'CREATE INDEX IF NOT EXISTS idx_relations_b ON relations (b_id)',
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_relations_unique ON relations (a_id, b_id, type)',
    ];
    for (final statement in statements) {
      try {
        await db.execute(statement);
      } catch (_) {
        // колонки пока нет — индекс создастся при следующем запуске
      }
    }
  }
  Future<void> _ensureColumn(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    final exists = info.any((row) => row['name'] == column);
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  Future<void> close() async {
    final db = _database;
    if (db != null && db.isOpen) {
      await db.close();
      _database = null;
    }
  }
}
