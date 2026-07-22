/// Current instant as an ISO-8601 UTC string — the app's canonical timestamp
/// format for `created_at`/`updated_at`/`*_date` columns (CLAUDE.md §7).
String nowIso() => DateTime.now().toUtc().toIso8601String();

/// Today's calendar date as `YYYY-MM-DD` (for business dates like mfg/expiry,
/// which are dates, not instants).
String todayDate() => DateTime.now().toIso8601String().substring(0, 10);
