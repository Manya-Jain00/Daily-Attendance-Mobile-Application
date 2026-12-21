import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'load_state.dart';

/// Builds from the latest value of several streams at once, showing the
/// loading spinner until each has one, or the error of one that fails.
///
/// The streams are listened to once: give it a new [key] to use others.
/// [builder] gets the values in the same order; read them with a cast.
class StreamsBuilder extends StatelessWidget {
  const StreamsBuilder({
    super.key,
    required this.streams,
    required this.builder,
  });

  final List<Stream<Object?>> streams;
  final Widget Function(BuildContext context, List<Object?> values) builder;

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: streams,
    builder: (context, loading, values) => loading ?? builder(context, values),
  );
}

/// Like [StreamsBuilder], for a page that shows something (its app bar)
/// while loading: [builder] also gets what to show instead of the content,
/// or null once every value is there. Until then values can be null.
class StreamsBuilder2 extends StatefulWidget {
  const StreamsBuilder2({
    super.key,
    required this.streams,
    required this.builder,
  });

  final List<Stream<Object?>> streams;
  final Widget Function(
    BuildContext context,
    Widget? loading,
    List<Object?> values,
  )
  builder;

  @override
  State<StreamsBuilder2> createState() => _StreamsBuilder2State();
}

class _StreamsBuilder2State extends State<StreamsBuilder2> {
  final _subscriptions = <StreamSubscription<Object?>>[];
  late final _values = List<Object?>.filled(widget.streams.length, null);
  late final _arrived = List.filled(widget.streams.length, false);
  Object? _error;

  @override
  void initState() {
    super.initState();
    for (final (i, stream) in widget.streams.indexed) {
      _subscriptions.add(
        stream.listen(
          (value) => setState(() {
            _values[i] = value;
            _arrived[i] = true;
          }),
          onError: (Object e) => setState(() => _error = e),
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    _error != null
        ? EmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'Could not load',
            message: '$_error',
          )
        : _arrived.contains(false)
        ? const Center(child: CircularProgressIndicator())
        : null,
    _values,
  );
}
