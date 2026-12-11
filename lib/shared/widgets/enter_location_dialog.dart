import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/location/maps_link.dart';
import '../../core/models/geo.dart';

/// Asks for a place's coordinates (or a Google Maps link) and returns
/// the point, so an office or site can be set from anywhere. [place] names
/// it in the text ("the office", "the site").
class EnterLocationDialog extends StatefulWidget {
  const EnterLocationDialog({
    super.key,
    this.initial,
    this.title = 'Enter office location',
    this.place = 'the office',
  });

  final GeoPoint? initial;
  final String title;
  final String place;

  @override
  State<EnterLocationDialog> createState() => _EnterLocationDialogState();
}

class _EnterLocationDialogState extends State<EnterLocationDialog> {
  late final _controller = TextEditingController(
    text: switch (widget.initial) {
      final p? => '${p.lat}, ${p.lng}',
      null => '',
    },
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _busy = false;

  Future<void> _ok() async {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Paste a Google Maps link or the numbers');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final (point, problem) = await readMapsLocation(text);
    if (!mounted) return;
    if (point != null) {
      Navigator.of(context).pop(point);
      return;
    }
    setState(() {
      _busy = false;
      _error = switch (problem) {
        MapsLinkProblem.couldNotOpen =>
          'This link could not be opened. Check the internet and try again.',
        MapsLinkProblem.shortLinkInBrowser =>
          "Short links can't be opened in the browser. Open the link in "
              'Google Maps, then copy the numbers shown (like 28.6139, '
              '77.2090) and paste them here.',
        MapsLinkProblem.noExactSpot =>
          'This link names a place but not the exact spot. In Google Maps, '
              'press and hold on ${widget.place} to drop a pin, then share that.',
        _ =>
          'No location found. Paste a Google Maps link, or numbers like '
              '28.6139, 77.2090',
      };
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    setState(() {
      _controller.text = text;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'In Google Maps, find ${widget.place} and tap Share, then Copy '
              'link. Or press and hold on ${widget.place} and copy the numbers '
              'shown at the top. Then paste here.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              enabled: !_busy,
              keyboardType: TextInputType.url,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _ok(),
              decoration: InputDecoration(
                labelText: 'Google Maps link or numbers',
                hintText: 'maps.app.goo.gl/… or 28.6139, 77.2090',
                errorText: _error,
                errorMaxLines: 3,
                prefixIcon: const Icon(Icons.place_outlined),
                suffixIcon: IconButton(
                  tooltip: 'Paste',
                  onPressed: _busy ? null : _paste,
                  icon: const Icon(Icons.content_paste),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _ok,
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Set location'),
        ),
      ],
    );
  }
}
