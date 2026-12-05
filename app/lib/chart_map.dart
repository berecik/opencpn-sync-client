/// The map: chart tiles where the node has them, a graticule everywhere,
/// and on top the own ship, AIS targets, waypoints and routes.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'gateway.dart';
import 'projection.dart';

class ChartMap extends StatefulWidget {
  const ChartMap({super.key, required this.gateway, required this.follow, this.askToken});

  /// Asks the user for the token that lets this client steer.
  final VoidCallback? askToken;

  final Gateway gateway;

  /// Go where the shared view goes, and take the others along when the
  /// user moves the map.
  final bool follow;

  @override
  State<ChartMap> createState() => ChartMapState();
}

class ChartMapState extends State<ChartMap> {
  MapView view = const MapView(54.5, 18.6, 9);
  MapView? _applied;
  final _tiles = _TileCache();
  Timer? _send, _expire;
  double _startZoom = 0;
  Offset _startFocal = Offset.zero;
  MapView _startView = const MapView(0, 0, 1);
  Size _size = Size.zero;

  @override
  void initState() {
    super.initState();
    widget.gateway.addListener(_changed);
    _tiles.addListener(_repaint);
    _expire = Timer.periodic(const Duration(seconds: 30), (_) => widget.gateway.expireTargets());
    _changed();
  }

  @override
  void didUpdateWidget(ChartMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gateway != widget.gateway) {
      oldWidget.gateway.removeListener(_changed);
      widget.gateway.addListener(_changed);
    }
    if (widget.follow && !oldWidget.follow) _applied = null; // rejoin the others
    _changed();
  }

  @override
  void dispose() {
    widget.gateway.removeListener(_changed);
    _tiles.removeListener(_repaint);
    _send?.cancel();
    _expire?.cancel();
    super.dispose();
  }

  void _repaint() => setState(() {});

  void _changed() {
    final shared = widget.gateway.sharedView;
    if (widget.follow && shared != null && !identical(shared, _applied)) {
      _applied = shared;
      view = shared;
    }
    if (mounted) setState(() {});
  }

  /// The user moved the map.
  void _moved(MapView next) {
    setState(() => view = MapView(next.lat.clamp(-85.0, 85.0), ((next.lon + 540) % 360) - 180, next.zoom.clamp(1.0, 20.0)));
    if (!widget.follow) return;
    widget.gateway.moveView(view); // marks the moment; the send is paced
    _send ??= Timer(const Duration(milliseconds: 100), () {
      _send = null;
      widget.gateway.moveView(view);
    });
  }

  /// The view after zooming by [delta] levels with the point under
  /// [focal] staying where it is.
  MapView _zoomedAt(MapView from, double delta, Offset focal) {
    final centre = _size.center(Offset.zero);
    final lon = lonOfX(xOfLon(from.lon, from.zoom) + focal.dx - centre.dx, from.zoom);
    final lat = latOfY(yOfLat(from.lat, from.zoom) + focal.dy - centre.dy, from.zoom);
    final zoom = (from.zoom + delta).clamp(1.0, 20.0);
    return MapView(
      latOfY(yOfLat(lat, zoom) - (focal.dy - centre.dy), zoom),
      lonOfX(xOfLon(lon, zoom) - (focal.dx - centre.dx), zoom),
      zoom,
    );
  }

  void zoomBy(double delta) => _moved(_zoomedAt(view, delta, _size.center(Offset.zero)));

  /// Where on Earth a point of the widget is.
  ({double lat, double lon}) positionAt(Offset point) {
    final centre = _size.center(Offset.zero);
    return (
      lat: latOfY(yOfLat(view.lat, view.zoom) + point.dy - centre.dy, view.zoom),
      lon: lonOfX(xOfLon(view.lon, view.zoom) + point.dx - centre.dx, view.zoom),
    );
  }

  Future<void> _newWaypoint(Offset at) async {
    if (!widget.gateway.control) {
      final ask = widget.askToken;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: const Text('Watching only: the token is needed to add waypoints'),
          action: ask == null ? null : SnackBarAction(label: 'Token', onPressed: ask),
        ));
      return;
    }
    final where = positionAt(at);
    final name = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New waypoint'),
        content: TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok == true) widget.gateway.addWaypoint(where.lat, where.lon, name.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, constraints) {
      _size = constraints.biggest;
      return Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent) _moved(_zoomedAt(view, -event.scrollDelta.dy / 400, event.localPosition));
        },
        child: GestureDetector(
          onScaleStart: (details) {
            _startZoom = view.zoom;
            _startFocal = details.localFocalPoint;
            _startView = view;
          },
          onScaleUpdate: (details) {
            // Zoom about where the fingers started, then follow them.
            final zoomed = _zoomedAt(_startView, math.log(details.scale) / math.ln2, _startFocal);
            final drag = details.localFocalPoint - _startFocal;
            _moved(MapView(
              latOfY(yOfLat(zoomed.lat, zoomed.zoom) - drag.dy, zoomed.zoom),
              lonOfX(xOfLon(zoomed.lon, zoomed.zoom) - drag.dx, zoomed.zoom),
              (_startZoom + math.log(details.scale) / math.ln2),
            ));
          },
          onDoubleTapDown: (details) => _moved(_zoomedAt(view, 1, details.localPosition)),
          onLongPressStart: (details) => _newWaypoint(details.localPosition),
          child: CustomPaint(
            size: Size.infinite,
            painter: _MapPainter(view, widget.gateway, _tiles, scheme, Theme.of(context).textTheme.labelSmall!),
          ),
        ),
      );
    });
  }
}

/// Tiles fetched so far. Tells its listeners when one arrives.
class _TileCache extends ChangeNotifier {
  final Map<String, ui.Image?> _images = {};

  ui.Image? get(String url) {
    if (_images.containsKey(url)) return _images[url];
    _images[url] = null;
    if (_images.length > 400) _images.remove(_images.keys.first);
    final stream = NetworkImage(url).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      _images[url] = info.image;
      stream.removeListener(listener);
      notifyListeners();
    }, onError: (_, _) => stream.removeListener(listener)); // no tile there: stays blank
    stream.addListener(listener);
    return null;
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter(this.view, this.gateway, this.tiles, this.scheme, this.label);

  final MapView view;
  final Gateway gateway;
  final _TileCache tiles;
  final ColorScheme scheme;
  final TextStyle label;

  Offset _point(double lat, double lon, Size size) => Offset(
        xOfLon(lon, view.zoom) - xOfLon(view.lon, view.zoom) + size.width / 2,
        yOfLat(lat, view.zoom) - yOfLat(view.lat, view.zoom) + size.height / 2,
      );

  void _text(Canvas canvas, String text, Offset at, {Color? color}) {
    final painter = TextPainter(text: TextSpan(text: text, style: label.copyWith(color: color ?? scheme.onSurface)), textDirection: TextDirection.ltr)..layout();
    // Charts come in every colour: a plate behind the text keeps it legible.
    canvas.drawRRect(RRect.fromRectAndRadius((at & painter.size).inflate(2), const Radius.circular(3)), Paint()..color = scheme.surface.withValues(alpha: 0.75));
    painter.paint(canvas, at);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = scheme.surfaceContainerLow);
    _charts(canvas, size);
    _picture(canvas, size);
    _graticule(canvas, size);
    _objects(canvas, size);
    for (final target in gateway.targets.values) {
      final at = _point(target.lat, target.lon, size);
      _vessel(canvas, at, target.cog, 9, const Color(0xff27ae60));
      _text(canvas, target.name?.isNotEmpty == true ? target.name! : '${target.mmsi}', at + const Offset(10, -16));
    }
    final ship = gateway.ship;
    if (ship.hasPosition) _vessel(canvas, _point(ship.lat!, ship.lon!, size), ship.heading ?? ship.cog, 13, const Color(0xffe74c3c));
  }

  /// The node's own chart picture, laid where it belongs on this map: the
  /// newest one that has arrived. It may show another place and scale than
  /// this view; it is stretched to fit.
  void _picture(Canvas canvas, Size size) {
    for (final picture in gateway.pictures) {
      final image = tiles.get(picture.url);
      if (image == null) continue;
      final k = ppmOfZoom(view.zoom) / picture.ppm, centre = _point(picture.lat, picture.lon, size);
      canvas.save();
      canvas.translate(centre.dx, centre.dy);
      canvas.rotate(-picture.rotation);
      canvas.drawImageRect(image, Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          Rect.fromCenter(center: Offset.zero, width: picture.width * k, height: picture.height * k), Paint()..filterQuality = FilterQuality.medium);
      canvas.restore();
      return;
    }
  }

  void _charts(Canvas canvas, Size size) {
    final left = xOfLon(view.lon, view.zoom) - size.width / 2, top = yOfLat(view.lat, view.zoom) - size.height / 2;
    for (final set in gateway.charts) {
      final z = view.zoom.round().clamp(set.minZoom, set.maxZoom);
      final side = (tileSize * math.pow(2, view.zoom - z)).toDouble(), count = 1 << z;
      for (var x = (left / side).floor(); x * side < left + size.width; x++) {
        for (var y = math.max(0, (top / side).floor()); y * side < top + size.height && y < count; y++) {
          final image = tiles.get(gateway.tileUrl(set, z, ((x % count) + count) % count, y));
          if (image == null) continue;
          canvas.drawImageRect(image, Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
              Rect.fromLTWH(x * side - left, y * side - top, side, side), Paint()..filterQuality = FilterQuality.medium);
        }
      }
    }
  }

  void _graticule(Canvas canvas, Size size) {
    final span = 360 / math.pow(2, view.zoom) * (size.width / tileSize);
    const steps = <double>[30, 10, 5, 2, 1, 0.5, 1 / 6, 1 / 12, 1 / 60, 1 / 120];
    final step = steps.firstWhere((s) => span / s >= 3, orElse: () => 1 / 600);
    final line = Paint()
      ..color = scheme.outlineVariant
      ..strokeWidth = 1;
    final west = lonOfX(xOfLon(view.lon, view.zoom) - size.width / 2, view.zoom), east = lonOfX(xOfLon(view.lon, view.zoom) + size.width / 2, view.zoom);
    final north = latOfY(yOfLat(view.lat, view.zoom) - size.height / 2, view.zoom), south = latOfY(yOfLat(view.lat, view.zoom) + size.height / 2, view.zoom);
    String name(double value, String positive, String negative) {
      final minutes = (value.abs() * 600).round() / 10, degrees = (minutes / 60).floor();
      return '$degrees°${(minutes - degrees * 60).toStringAsFixed(step < 1 / 60 ? 1 : 0).padLeft(2, '0')}′${value < 0 ? negative : positive}';
    }

    for (var lon = (west / step).ceil() * step; lon < east; lon += step) {
      final x = _point(view.lat, lon, size).dx;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
      _text(canvas, name(lon, 'E', 'W'), Offset(x + 3, size.height - 16), color: scheme.onSurfaceVariant);
    }
    for (var lat = (south / step).ceil() * step; lat < north; lat += step) {
      final y = _point(lat, view.lon, size).dy;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
      _text(canvas, name(lat, 'N', 'S'), Offset(size.width - 64, y - 14), color: scheme.onSurfaceVariant);
    }
  }

  void _objects(Canvas canvas, Size size) {
    final dot = Paint()..color = const Color(0xffd35400);
    for (final object in gateway.objects.values) {
      final points = object.points;
      if (object.kind == 'r' && points.length > 1) {
        final path = Path();
        for (final (index, p) in points.indexed) {
          final at = _point(p.lat, p.lon, size);
          index == 0 ? path.moveTo(at.dx, at.dy) : path.lineTo(at.dx, at.dy);
        }
        canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2
              ..color = object.temporary ? const Color(0xff8e44ad) : dot.color);
      }
      for (final p in points) {
        final at = _point(p.lat, p.lon, size);
        canvas.drawCircle(at, 4, dot);
        if (p.name.isNotEmpty) _text(canvas, p.name, at + const Offset(7, -7));
      }
    }
  }

  void _vessel(Canvas canvas, Offset at, double? course, double size, Color color) {
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.rotate((course ?? 0) * math.pi / 180);
    final shape = Path()
      ..moveTo(0, -size)
      ..lineTo(size * 0.6, size * 0.8)
      ..lineTo(0, size * 0.4)
      ..lineTo(-size * 0.6, size * 0.8)
      ..close();
    canvas.drawPath(shape, Paint()..color = color);
    canvas.drawPath(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.black);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MapPainter old) => true; // the gateway's lists change in place
}
