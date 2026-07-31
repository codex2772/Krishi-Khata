/// Minimal RFC-4180 CSV writer.
///
/// Hand-rolled rather than pulled from a package because the rules are three
/// lines long and a statutory export should have no third-party surface: quote
/// when the value contains a comma, quote, CR or LF; double any embedded quote.
class Csv {
  const Csv._();

  static const String _crlf = '\r\n';

  /// Encode [rows] (first row = header) into a CSV document.
  ///
  /// A leading UTF-8 BOM is written by default because the primary consumer is
  /// Excel on a Windows machine, which otherwise mis-reads Devanagari product
  /// names as mojibake.
  static String encode(List<List<String>> rows, {bool bom = true}) {
    final buffer = StringBuffer();
    if (bom) buffer.write('﻿');
    for (final row in rows) {
      buffer.write(row.map(escape).join(','));
      buffer.write(_crlf);
    }
    return buffer.toString();
  }

  /// Quote a single field if it needs it.
  static String escape(String value) {
    final needsQuotes = value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r');
    if (!needsQuotes) return value;
    return '"${value.replaceAll('"', '""')}"';
  }
}
