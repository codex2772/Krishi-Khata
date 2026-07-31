import 'package:url_launcher/url_launcher.dart';

/// Opens an external link — in practice the `wa.me` WhatsApp deep-link.
///
/// Wrapped in one class so every caller fails the same way (returning false
/// rather than throwing) and so tests can substitute a recorder instead of
/// hitting the platform channel.
class LinkLauncher {
  const LinkLauncher();

  /// Hand [uri] to the OS. Returns false when no handler exists or the platform
  /// channel is unavailable — the caller must surface that, never swallow it.
  Future<bool> open(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // MissingPluginException on unsupported hosts, PlatformException when the
      // OS refuses. Both mean "it did not open".
      return false;
    }
  }
}
