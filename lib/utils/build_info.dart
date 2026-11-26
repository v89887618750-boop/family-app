/// Информация о сборке.
///
/// [tag] подставляется при сборке через `--dart-define=BUILD_TAG=...`
/// (воркфлоу передаёт дату-время сборки). По нему видно, какой именно
/// APK установлен на телефоне — без догадок.
class BuildInfo {
  static const String tag = String.fromEnvironment(
    'BUILD_TAG',
    defaultValue: 'local',
  );
}
