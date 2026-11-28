import 'dart:io';

import '../models/geo.dart';

/// What was found in the text the director pasted.
enum MapsLinkProblem {
  /// Nothing that looks like a location or a Google Maps link.
  notALocation,

  /// A short link that could not be opened (no internet, or a bad link).
  couldNotOpen,

  /// A short link to a place whose address doesn't include the exact spot.
  noExactSpot,
}

/// Reads a point from what the director pasted: coordinates, a full Google
/// Maps link, or a short shared link (maps.app.goo.gl/...), which is opened
/// to see where it leads. Returns the point or why there is none.
Future<(GeoPoint?, MapsLinkProblem?)> readMapsLocation(String text) async {
  final direct = GeoPoint.parse(text);
  if (direct != null) return (direct, null);
  final link = shortMapsLink(text);
  if (link == null) return (null, MapsLinkProblem.notALocation);
  final steps = await followLink(link);
  if (steps.isEmpty) return (null, MapsLinkProblem.couldNotOpen);
  for (final next in steps) {
    final point = GeoPoint.parse(next);
    if (point != null) return (point, null);
  }
  return (null, MapsLinkProblem.noExactSpot);
}

/// The short Google Maps link in [text], if there is one.
Uri? shortMapsLink(String text) {
  final match = RegExp(r'https?://(?:maps\.app\.goo\.gl|goo\.gl/maps)/\S+')
      .firstMatch(text);
  return match == null ? null : Uri.tryParse(match[0]!);
}

/// Every address [link] redirects through, in order. Swapped in tests.
Future<List<String>> Function(Uri link) followLink = _followLink;

Future<List<String>> _followLink(Uri link) async {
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
