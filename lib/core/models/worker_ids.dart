/// A worker's Aadhaar number: 12 digits, the first not 0 or 1, the last a
/// Verhoeff check digit (so most typing mistakes are caught).
///
/// Kept in full only in `companies/{id}/aadhaar/{empId}`, which only director
/// access and those who edit workers read; the employee record keeps the last
/// 4 digits, shown masked to everyone else.
abstract final class Aadhaar {
  /// The digits typed, without spaces or dashes.
  static String digitsOf(String value) =>
      value.replaceAll(RegExp(r'[\s-]'), '');

  static bool isValid(String value) {
    final d = digitsOf(value);
    return RegExp(r'^[2-9][0-9]{11}$').hasMatch(d) && _verhoeffOk(d);
  }

  /// A message for the form, or null when [value] is empty (optional) or
  /// valid.
  static String? problem(String? value) {
    final d = digitsOf(value ?? '');
    if (d.isEmpty) return null;
    if (!RegExp(r'^[0-9]+$').hasMatch(d)) return 'Use digits only';
    if (d.length != 12) return 'An Aadhaar number has 12 digits';
    if (!isValid(d)) return 'This is not a valid Aadhaar number. Check it';
    return null;
  }

  /// "1234 5678 9012".
  static String format(String value) {
    final d = digitsOf(value);
    if (d.length != 12) return d;
    return '${d.substring(0, 4)} ${d.substring(4, 8)} ${d.substring(8)}';
  }

  /// "XXXX XXXX 9012" from the last 4 digits.
  static String masked(String last4) => 'XXXX XXXX $last4';

  static String last4(String value) {
    final d = digitsOf(value);
    return d.substring(d.length - 4);
  }

  static const _d = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
    [1, 2, 3, 4, 0, 6, 7, 8, 9, 5],
    [2, 3, 4, 0, 1, 7, 8, 9, 5, 6],
    [3, 4, 0, 1, 2, 8, 9, 5, 6, 7],
    [4, 0, 1, 2, 3, 9, 5, 6, 7, 8],
    [5, 9, 8, 7, 6, 0, 4, 3, 2, 1],
    [6, 5, 9, 8, 7, 1, 0, 4, 3, 2],
    [7, 6, 5, 9, 8, 2, 1, 0, 4, 3],
    [8, 7, 6, 5, 9, 3, 2, 1, 0, 4],
    [9, 8, 7, 6, 5, 4, 3, 2, 1, 0],
  ];

  static const _p = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
    [1, 5, 7, 6, 2, 8, 3, 0, 9, 4],
    [5, 8, 0, 3, 7, 9, 6, 1, 4, 2],
    [8, 9, 1, 6, 0, 4, 3, 5, 2, 7],
    [9, 4, 5, 3, 1, 2, 6, 8, 7, 0],
    [4, 2, 8, 6, 5, 7, 3, 9, 0, 1],
    [2, 7, 9, 3, 8, 0, 6, 4, 1, 5],
    [7, 0, 4, 6, 9, 1, 3, 2, 5, 8],
  ];

  static bool _verhoeffOk(String digits) {
    var c = 0;
    final reversed = digits.split('').reversed.map(int.parse).toList();
    for (var i = 0; i < reversed.length; i++) {
      c = _d[c][_p[i % 8][reversed[i]]];
    }
    return c == 0;
  }
}

/// A worker's own phone number: 10 digits (an Indian number without the
/// country code). Not a login: workers don't log in.
abstract final class WorkerPhone {
  /// The 10 digits, dropping spaces, dashes, a leading +91 / 91 or 0. May
  /// be the wrong length: see [problem].
  static String digitsOf(String value) {
    var d = value.replaceAll(RegExp(r'[^0-9]'), '');
    if (d.length == 12 && d.startsWith('91')) d = d.substring(2);
    if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
    return d;
  }

  static bool isValid(String value) =>
      RegExp(r'^[0-9]{10}$').hasMatch(digitsOf(value));

  /// A message for the form, or null when [value] is empty (optional) or
  /// valid.
  static String? problem(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    if (RegExp(r'[^0-9+\s-]').hasMatch(text)) return 'Use digits only';
    return isValid(text) ? null : 'Enter the 10-digit number';
  }

  /// "98765 43210".
  static String format(String value) {
    final d = digitsOf(value);
    return d.length == 10 ? '${d.substring(0, 5)} ${d.substring(5)}' : d;
  }
}
