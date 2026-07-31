import 'package:flutter/widgets.dart';

import 'config_keys.dart';
import 'config_service.dart';

/// Holds the app's active locale and persists it to the `language` setting
/// (CLAUDE.md §8 — the key already existed; nothing read or wrote it).
///
/// A null [locale] means "follow the OS", which is the right default for a
/// laptop already set to the shopkeeper's language. Once they choose explicitly,
/// the choice wins and survives restarts.
class LocaleController extends ChangeNotifier {
  LocaleController({ConfigService? config, Locale? initial})
      : _config = config,
        _locale = initial;

  final ConfigService? _config;
  Locale? _locale;

  Locale? get locale => _locale;

  /// Language code of the active choice, or null when following the OS.
  String? get languageCode => _locale?.languageCode;

  /// Load the persisted choice. Safe to call before the first frame.
  static Future<LocaleController> load(ConfigService config) async {
    final code = await config.getString(ConfigKeys.language);
    return LocaleController(
      config: config,
      initial: _isSupported(code) ? Locale(code!) : null,
    );
  }

  /// Switch language and persist it. Pass null to go back to the OS locale.
  Future<void> setLanguage(String? code) async {
    final next = _isSupported(code) ? Locale(code!) : null;
    if (next?.languageCode == _locale?.languageCode) return;
    _locale = next;
    notifyListeners();
    await _config?.setString(ConfigKeys.language, code ?? '');
  }

  static bool _isSupported(String? code) => code == 'en' || code == 'hi';
}

/// Exposes the [LocaleController] to the tree. Separate from `AppScope` so the
/// store's dependency holder keeps its existing shape.
class LocaleScope extends InheritedNotifier<LocaleController> {
  const LocaleScope({
    super.key,
    required LocaleController controller,
    required super.child,
  }) : super(notifier: controller);

  /// Null when no scope is present (e.g. a screen under test that does not care
  /// about switching) — callers degrade to "no live switching", never crash.
  static LocaleController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LocaleScope>()?.notifier;
}
