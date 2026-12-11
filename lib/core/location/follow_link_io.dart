import 'dart:io';

/// Every address [link] redirects through, in order (phones only).
Future<List<String>> followRedirects(Uri link) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'Mozilla/5.0';
  final seen = <String>[];
  try {
    var url = link;
    for (var i = 0; i < 6; i++) {
      final request = await client.getUrl(url)
        ..followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      await response.drain<void>();
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (!response.isRedirect || location == null) break;
      url = url.resolve(location);
      seen.add(url.toString());
    }
  } on Exception {
    // No internet or a bad link: whatever was found so far is returned.
  } finally {
    client.close(force: true);
  }
  return seen;
}
