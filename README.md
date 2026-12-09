# Volkov Family App

[![Build APK](https://github.com/v89887618750-boop/family-app/actions/workflows/build-apk.yml/badge.svg)](https://github.com/v89887618750-boop/family-app/actions/workflows/build-apk.yml)
![Coverage](https://raw.githubusercontent.com/v89887618750-boop/family-app/badges/coverage.svg)

Семейный помощник на Flutter (Android): дела, покупки, дни рождения, семья,
фамильное древо, семейный блокнот и Wishlist. Данные хранятся локально в SQLite
(`sqflite`), есть необязательная синхронизация между устройствами через
Supabase (один общий аккаунт семьи).

## Тесты

```bash
flutter test                       # все тесты
flutter test --coverage            # + coverage/lcov.info
flutter test test/utils            # утилиты
flutter test test/db               # схема, CRUD, миграции
flutter test test/sync             # Supabase и синхронизация
flutter test test/screens          # смоук экранов
```

| Файл | Что проверяет |
|---|---|
| `test/widget_test.dart` | первый набор тестов утилит: разбор дат, склонения, возраст, разбор ФИО |
| `test/utils/person_utils_test.dart` | даты (ISO, `ДД.ММ.ГГГГ`, слэши, мусор, 31.02), склонения, возраст, `lifespanText`, `storageDate`, ФИО, пол по родству |
| `test/db/database_helper_test.dart` | схема v20, сидинг категорий, комната по умолчанию, `PRAGMA foreign_keys`, триггеры `sync_id`/`updated_at`, CRUD, CASCADE, миграция v4 → v20 |
| `test/sync/supabase_client_test.dart` | токены, refresh по истечении, 401 → refresh + повтор, ретраи на 5xx, сеть, не-JSON, валидация, Storage |
| `test/sync/sync_repository_test.dart` | Last Write Wins, равные метки времени, надгробия с учётом времени, комнаты, категории по имени, связи родства, `countPending` |
| `test/sync/deferred_sync_test.dart` | автоповторы: паузы, нарастание, успех после неудач, `retryNow`, `cancel` |
| `test/state/tasks_controller_test.dart` | контроллер «Дел»: загрузка и фильтр по комнате, вкладки today/week/regular/all, toggle (перенос регулярных), delete с надгробием, `clearCompleted` без счётчиков |
| `test/services/weather_service_test.dart` | геокодер, кэш с TTL, принудительное обновление, офлайн-фолбэк на кэш, коды WMO |
| `test/screens/screens_smoke_test.dart` | смоук «Дела» и «Главная»: экран собирается, показывает заголовок/кнопки |

Тесты с базой используют настоящий SQLite в памяти через
`sqflite_common_ffi`, а не моки. В CI прогоняется `flutter test --coverage`,
процент пишется в Summary запуска, падения тестов превращаются в аннотации,
а SVG-бейдж обновляется в ветке `badges`.

## Экраны

| Экран | Файл | Что делает |
|---|---|---|
| Главная | `lib/screens/dashboard_screen.dart` | Приветствие, плашка синхронизации, ДР, дела на сегодня |
| Дела | `lib/screens/tasks_screen.dart` | Вкладки «Все / Сегодня / На неделе / Регулярные», счётчики |
| Покупки | `lib/screens/purchases_screen.dart` | «В магазин / На неделе / Глобальные» |
| Семья | `lib/screens/family_screen.dart` | Карточки, возраст, связи, нумерология, дубли |
| Древо | `lib/screens/family_tree_screen.dart` | Поколения, крёстные, даты смерти |
| Заметки | `lib/screens/notes_screen.dart` | Цветные заметки, категории, поиск, «поделиться» |
| Настройки | `lib/screens/settings_screen.dart` | Тема, шрифт, уведомления, категории, комнаты, бэкап |
| Календарь | `lib/screens/calendar_screen.dart` | Месячная сетка дел и дней рождения |
| Wishlist | `lib/screens/gifts_screen.dart` | Список желаний по членам семьи |
| Чат | `lib/screens/chat_screen.dart` | Семейный чат: текст, эмодзи, фото, гифки |
| Синхронизация | `lib/screens/sync_screen.dart` | Вход, пароль, выход, обмен данными |

## Технологии

- Flutter `3.24.0`, Dart `>=3.3.0`
- `sqflite` (SQLite, схема **21**), `path`
- `flutter_local_notifications` + `timezone` — локальные напоминания
- `http` — синхронизация с Supabase напрямую через REST/Auth
  (без `supabase_flutter`: он тянет нативный `app_links`, ломающий сборку)
- `provider` — управление состоянием (ChangeNotifier + Consumer)
- `shared_preferences`, `image_picker`, `url_launcher`, `fl_chart`, `confetti`, `flutter_slidable`
- `path_provider`, `share_plus` — резервная копия файлом
- `sqflite_common_ffi` (dev) — тесты на настоящем SQLite в памяти
- `flutter_localizations` — русская локализация
- Древо построено на модели «человек → союз → дети» (`families`,
  `family_children`). Идеи структуры (ребёнок принадлежит семье, множественные
  союзы) взяты из **Gramps** как идейного референса; его код, схема и тексты
  не копировались (Gramps распространяется под GPLv2+). Разбор и таблица
  маппинга — `docs/gramps-reference.md`

## Структура

```
lib/
├── main.dart                    # тема, локализация, глобальный messenger
├── db/database_helper.dart      # схема, миграции, триггеры, подмена для тестов
├── state/
│   └── tasks_controller.dart    # состояние «Дел» (ChangeNotifier)
├── services/
│   └── weather_service.dart     # Open-Meteo: погода + кэш с TTL
├── models/
├── screens/
├── sync/
│   ├── supabase_config.dart     # URL и anon-ключ из --dart-define
│   ├── supabase_client.dart     # токены, HTTP, ретраи, ошибки, валидация
│   ├── sync_service.dart        # оркестрация обмена
│   ├── sync_repository.dart     # payload, надгробия, применение строк
│   ├── deferred_sync.dart       # автоповторы при отсутствии сети
│   └── sync_db.dart             # удаление с надгробиями
├── utils/
│   ├── person_utils.dart        # даты, возраст, ФИО
│   ├── app_messages.dart        # единый показ сообщений (SnackBar)
│   ├── app_settings.dart        # настройки и PIN комнаты
│   └── notification_service.dart
└── widgets/
    ├── sync_status_banner.dart  # «Ждут отправки: N» + «Повторить»
    └── item_tile.dart

supabase/schema.sql              # таблица, RLS, bucket «chat»
```

## Синхронизация (необязательно)

1. В Supabase → **SQL Editor** выполнить `supabase/schema.sql`
   (таблица `family_data`, политики RLS, bucket `chat`).
2. Supabase → **Authentication → Sign In / Up → Email** → выключить
   **Confirm email**.
3. GitHub → **Settings → Secrets and variables → Actions** добавить:
   - `SUPABASE_URL` — `https://<project-ref>.supabase.co`
   - `SUPABASE_ANON_KEY` — публичный `anon` (или `publishable`) ключ
4. Пересобрать APK. В приложении: **Настройки → Синхронизация** →
   «Создать семью» (один раз), на остальных телефонах — «Войти».

> `service_role`-ключ приложению не нужен — не добавляйте его никуда.
> Без ключей приложение работает полностью локально.

## Безопасность: домохозяйства (households)

### Почему «комната с паролем» — не защита

Пароль комнаты проверялся **в приложении**, а база (`app.db` SQLite) лежит
в памяти телефона в открытом виде. Любой, у кого есть доступ к устройству
или кто умеет переустановить приложение, эту проверку обойдёт — она просто
фильтр в UI.

Кроме того, все устройства семьи сейчас входят **в один аккаунт Supabase**,
поэтому RLS `owner = auth.uid()` изолирует *разные семьи* друг от друга,
но **не людей внутри одной семьи**: для базы это один и тот же пользователь.

### Как должно быть

```
auth.users ──< household_members >── households ──< family_data
                     (role)              (invite_code)   (household_id)
```

- **household** — домохозяйство (семья). У него есть имя и код приглашения.
- **household_members** — кто входит: `owner` (создатель) и `member`.
- **family_data.household_id** — каждая строка данных привязана к дому.
- **RLS**: политики `using (exists (select 1 from household_members ...))`
  пускают только участников своего дома. Даже баг в коде приложения
  не покажет чужие строки — решает Postgres.

Пароль комнаты заменяется на **аутентификацию + членство**: доступ даёт
не «код в приложении», а строка в `household_members` и токен Supabase.

### Как включить (серверная часть)

1. Supabase → **SQL Editor** → выполнить `supabase/households.sql`.
   Скрипт идемпотентен и **сам переносит текущие данные**: каждому
   существующему владельцу создаёт дом и проставляет `household_id`.
2. Проверьте два запроса в конце файла:
   - список участников по домам;
   - `rows_without_household` должен быть `0`.
3. Скопируйте код приглашения нужного дома из таблицы `households`
   (`invite_code`) — по нему родные вступят в дом.

### Что ещё предстоит в приложении (следующие шаги)

1. Вход **личными** аккаунтами (а не общим аккаунтом семьи).
2. После входа — выбор активного домохозяйства (`create_household` /
   `join_household`), хранение выбора в настройках.
3. `household_id` в payload и фильтр в запросах синхронизации.
4. Экраны «Комнаты» → «Домохозяйства»: создать, вступить по коду,
   переключить, выйти. PIN и «глаз» удаляются.

До шага 4 интерфейс комнат остаётся как есть, но помните: это удобство,
а не безопасность.

## Конфликты синхронизации: Last Write Wins

У каждой строки есть `sync_id` (UUID, одинаковый на всех устройствах) и
`updated_at` (миллисекунды epoch). Оба поля проставляют SQLite-триггеры.

**Правило: побеждает запись с бо́льшим `updated_at`.** Строка берётся целиком,
без слияния по полям.

| Локально | Входящее `updated_at` | Итог |
|---|---|---|
| строки нет | любое | `inserted` |
| есть | больше | `updated` |
| есть | равно | `skipped` |
| есть | меньше | `keptLocal` — конфликт, победила локальная |

Удаление — тоже изменение: если локальная правка новее надгробия, строка
остаётся, а её `updated_at` поднимается, чтобы она ушла обратно в облако
и победила. Конфликты считаются и показываются на экране синхронизации.

## Что происходит без сети

Приложение локальное: действие сохраняется в SQLite сразу.

- Отправка идёт по watermark `updated_at > last_push`; при сбое `last_push`
  **не сдвигается** — те же строки уйдут в следующий раз. Ничего не теряется.
- Приём при сбое не применяется, `last_pull` тоже не сдвигается.
- Автоповторы (`DeferredSync`): 20 с → 1 мин → 5 мин → 15 мин, дальше каждые
  15 минут. Первое сообщение: «Нет связи с облаком — изменения сохранены на
  телефоне. Повторим через 20 сек». После успеха: «Связь восстановлена».
- На «Главной» — плашка «Ждут отправки: N» с кнопкой «Повторить»;
  при ошибке она красная и показывает текст последней ошибки (переживает
  перезапуск).
- Все сообщения — через `AppMessages` (глобальный `ScaffoldMessenger`),
  поэтому их видно и из фоновой синхронизации.

**Ограничение:** фото чата загружаются в Storage в момент отправки. Если сети
не было, сообщение останется с локальной копией картинки и не переотправится
автоматически.

## Погода

На «Главной» — карточка «здесь и сейчас»: температура, ощущается как, ветер,
описание и время обновления.

- провайдер — **Open-Meteo**: бесплатно, **без API-ключа и регистрации**;
- город задаётся **вручную**: Настройки → Погода → «Город». Координаты
  подтягиваются через геокодер Open-Meteo, поэтому **разрешения на
  геолокацию не нужны**;
- ответ кэшируется в `SharedPreferences` с **TTL 30 минут** — экран не
  дёргает сеть при каждом открытии; кнопка ⟳ обновляет принудительно;
- если сети нет, показывается последний кэш с пометкой
  «Нет сети · данные на 12:30»;
- если город не выбран — карточка подсказывает, где его указать.

Код: `lib/services/weather_service.dart` (запросы, кэш, коды WMO),
`lib/widgets/weather_card.dart` (карточка), настройка — в `settings_screen`.
Тесты — `test/services/weather_service_test.dart` (моки HTTP, TTL, офлайн).

## Подпись APK (release keystore)

Ключ подписи **не хранится в репозитории** — он лежит в секретах GitHub Actions.

| Секрет | Что содержит |
|---|---|
| `KEYSTORE_BASE64` | файл `.jks`, закодированный в base64 (одна строка) |
| `KEYSTORE_PASSWORD` | пароль хранилища |
| `KEY_ALIAS` | алиас ключа (`family`) |
| `KEY_PASSWORD` | пароль ключа |

```bash
# base64 из файла .jks
base64 -w 0 family-release.jks
# Windows PowerShell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("family-release.jks"))
```

Сборка декодирует секрет во временный `android/app/family-release.jks`,
подставляет пароли через `System.getenv` в `signingConfigs.release`
и подписывает APK. Без секретов шаг падает с понятной ошибкой.

Ключ должен быть **один и тот же** между релизами, иначе Android не даст
установить APK поверх предыдущей версии. `*.jks`, `*.keystore` и
`key.properties` — в `.gitignore`.

## Сборка APK

В репозитории хранятся только `lib/`, `test/` и `pubspec.yaml`, папка
`android/` генерируется в CI:

```bash
flutter create . --platforms=android --project-name family_lists
flutter pub get
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<anon-key>
```

Сборка в GitHub Actions (`.github/workflows/build-apk.yml`) идёт на каждый пуш
в `main`: тесты → анализ → APK. Артефакт — `family-lists-apk`.

> Для `flutter_local_notifications` 17.x нужен **core library desugaring** —
> воркфлоу добавляет его автоматически.

## CI/CD

Пайплайн (`.github/workflows/build-apk.yml`) запускается на пуш в `main`,
на тег `v*` и вручную (`workflow_dispatch`).

Порядок шагов — тесты и анализ **до** сборки, поэтому плохой код не даёт APK:

| # | Шаг | Что делает |
|---|---|---|
| 1 | Восстановление платформы | `flutter create` для `android/` |
| 2 | Ключ подписи | декодирование `KEYSTORE_BASE64`, настройка `signingConfigs` |
| 3 | `flutter pub get` | зависимости |
| 4 | **Тесты** | `flutter test --coverage`, падения → аннотации |
| 5 | Покрытие | процент в Summary + артефакт `coverage-lcov` |
| 6 | **`flutter analyze`** | ошибки анализа останавливают сборку |
| 7 | Иконки + APK | подписанный release-APK |
| 8 | Сертификат | отпечаток `SHA256` в лог (проверка стабильности подписи) |
| 9 | Артефакт | `family-lists-apk` |

Дополнительные задачи:

- **`coverage-badge`** — публикует SVG с процентом покрытия в ветку `badges`
  (бейдж в README обновляется сам);
- **`release`** — по тегу создаёт GitHub Release с APK.

### Как выпустить релиз

```bash
git tag v1.0.0
git push origin v1.0.0
```

Что произойдёт:
1. запустится сборка с тестами и анализом;
2. при успехе создастся **GitHub Release** с прикреплённым
   `family-lists-v1.0.0.apk` и авто-сгенерированными заметками;
3. `BUILD_TAG` внутри приложения будет равен имени тега
   (Настройки → Диагностика → «Сборка»).

Если тесты или анализ упали — релиз **не создаётся**.
Повторный пуш того же тега не пересоберёт релиз (нужен новый тег).

## Известные проблемы и грабли

Собрано по реальным падениям — чтобы не наступать повторно.

### `supabase_flutter` ломает сборку Android

Пакет тянет нативный `app_links`, который конфликтует с AGP 8.3 / Flutter 3.24
(Gradle падает ещё до компиляции Dart). Поэтому работа с Supabase сделана
напрямую через `http`: `sync/supabase_client.dart` (Auth + PostgREST + Storage).
Не добавляйте `supabase_flutter` «для удобства».

### Release-сборка без интернета

Шаблон Flutter кладёт `android.permission.INTERNET` только в debug/profile
манифесты. В release приложение молча не может в сеть, хотя браузер работает.
Воркфлоу добавляет разрешение в основной манифест — при локальной сборке
проверьте `android/app/src/main/AndroidManifest.xml`.

### `flutter_local_notifications` 17.x

Требует **core library desugaring** (`desugar_jdk_libs`), иначе падает
`D8BackportedMethodsGenerator` / `lintVitalAnalyzeRelease`. Воркфлоу включает
автоматически; при локальной сборке добавьте в `android/app/build.gradle`.

### Подпись: «Приложение не установлено, конфликтует с пакетом»

Flutter подписывает release debug-ключом, который на CI создаётся заново
при каждой сборке. Лечится фиксированным ключом в секретах
`KEYSTORE_BASE64` (см. «Подпись APK»). **Не** коммитьте `.jks` в репозиторий —
ключ попадёт в историю Git и его придётся вычищать через `filter-branch`.

### Ошибки Postgres при синхронизации

| Ошибка | Причина | Решение |
|---|---|---|
| `ON CONFLICT DO UPDATE command cannot affect row a second time` | в пакете две строки с одним `sync_id` | дедупликация перед отправкой + чистка дублей при открытии базы |
| `UNIQUE constraint failed: categories.name` | категория с тем же именем, но другим `sync_id` | сопоставление категорий по имени, а не по `sync_id` |
| `new row violates row-level security` | не выполнен `supabase/schema.sql` | выполнить SQL целиком в Supabase |

### AGP / Gradle / compileSdk

Flutter 3.24 + свежий AGP 8.1 не умеет десугарить `desugar_jdk_libs` 2.x.
Воркфлоу фиксирует AGP 8.3.2, Gradle 8.7, Kotlin 1.9.24 и `compileSdk 35`
(плюс флаг AAPT2). При обновлении Flutter эти пины стоит пересмотреть.

### Тесты в CI

`sqflite_common_ffi` грузит системную `libsqlite3`, на чистом ubuntu-раннере
её может не быть — воркфлоу ставит `libsqlite3-0` и `libsqlite3-dev`.
Локально: `flutter test` работает без установки (FFI подтягивает библиотеку сам
на большинстве систем).

### Фото и файлы

Пути к фото (`photo_path`) хранятся в базе и синхронизируются как строки,
но **сами файлы не загружаются** (кроме фото чата — они идут в Storage).
После смены телефона фото нужно выбрать заново.

### Кодировка при правках через PowerShell

Если писать файлы с кириллицей через `Set-Content`/`Out-File`, легко получить
кракозябры (`РћР±С‰РµРµ` вместо «Общее»). Один такой баг уже был в категориях
по умолчанию — его поймали тесты. Правьте файлы редактором в UTF-8.

## Что было исправлено

Смотрите [CHANGES.md](CHANGES.md).
