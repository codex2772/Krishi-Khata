import 'package:uuid/uuid.dart';

/// Client-generated primary keys. UUIDv4 so two offline devices never collide
/// (CLAUDE.md §7 — ids are text UUIDs generated on-device).
class Ids {
  const Ids._();

  static const _uuid = Uuid();

  static String newId() => _uuid.v4();
}
