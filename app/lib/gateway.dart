/// The connection to a node's gateway and what the node has told so far.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'nmea.dart';
import 'projection.dart';

class MapView {
  final double lat, lon, zoom;
  const MapView(this.lat, this.lon, this.zoom);
}

class PeerNode {
  final String name, id;
  final List<String> paths;
  final int age;
  final bool sameBus;
  PeerNode(Map<String, dynamic> json)
      : name = json['name'] as String? ?? '',
        id = json['id'] as String? ?? '',
        paths = (json['paths'] as List? ?? const []).cast<String>(),
        age = (json['age'] as num? ?? 0).toInt(),
        sameBus = json['same_bus'] == true;
}

class Target {
  final int mmsi;
  double lat, lon;
  double? cog;
  String? name;
  DateTime seen;
  Target(this.mmsi, this.lat, this.lon, this.seen);
}

class ChartSet {
  final String name, title;
  final int minZoom, maxZoom;
  ChartSet(Map<String, dynamic> json)
      : name = json['name'] as String,
        title = json['title'] as String? ?? json['name'] as String,
        minZoom = (json['minzoom'] as num? ?? 0).toInt(),
        maxZoom = (json['maxzoom'] as num? ?? 18).toInt();
}

/// A picture of the chart as the node's application draws it, and where
/// on Earth it is.
class ChartPicture {
  final int seq;
  final double lat, lon, ppm, width, height, rotation;
  final String url;
  ChartPicture(this.seq, this.lat, this.lon, this.ppm, this.width, this.height, this.rotation, this.url);
}

/// A waypoint, or a route with its points.
class SharedObject {
  final String guid, kind;
  final bool temporary;
  final Map<String, dynamic> body;
  SharedObject(this.guid, this.kind, this.temporary, this.body);

  /// The points to draw: one for a waypoint, the legs' ends for a route.
  List<({double lat, double lon, String name})> get points {
    final list = kind == 'r' ? (body['p'] as List? ?? const []) : [body];
    return [
      for (final p in list.whereType<Map>())
        if (p['lat'] is num && p['lon'] is num)
          (
            lat: (p['lat'] as num).toDouble(),
            lon: (p['lon'] as num).toDouble(),
            name: p['n'] as String? ?? ''
          )
    ];
  }
}

enum Link { connecting, connected, lost }

typedef ChannelFactory = WebSocketChannel Function(Uri uri);

/// Client of one node. Listeners are told whenever something changes.
class Gateway extends ChangeNotifier {
  Gateway(this.address, this.token, {ChannelFactory? connect, DateTime Function()? clock})
      : _connect = connect ?? WebSocketChannel.connect,
        _now = clock ?? DateTime.now;

  /// "host:port" of the node's gateway.
  final String address;
  final String token;
  final ChannelFactory _connect;
  final DateTime Function() _now;

  Link link = Link.connecting;
  String nodeName = '';
  bool control = false;
  List<PeerNode> nodes = const [];
  List<ChartSet> charts = const [];
  ShipFix ship = const ShipFix();
  final Map<int, Target> targets = {};
  final Map<String, SharedObject> objects = {};

  /// The node's chart pictures, newest first: the newest announced and the
  /// one before it, which is shown until the newest has been fetched.
  List<ChartPicture> pictures = const [];

  /// Pixels per screen point at the node (2 on a high-density display).
  /// The shared view's scale counts those pixels; this app counts points,
  /// so a scale told is divided by this and a scale sent multiplied.
  double density = 1;

  /// The shared view as the node told it, in its own pixels: placed again
  /// when the node's density becomes known, which is after the first view.
  ({double lat, double lon, double ppm})? _told;

  /// The view the nodes share, as last told; null before the first one.
  MapView? sharedView;

  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  Timer? _retry;
  final _ais = AisDecoder();
  DateTime _movedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _closed = false;

  Uri get _socketUri => Uri.parse(
      'ws://$address/ws${token.isEmpty ? '' : '?token=${Uri.encodeQueryComponent(token)}'}');

  /// Address of a chart tile, for an image widget.
  String tileUrl(ChartSet set, int z, int x, int y) =>
      'http://$address/tiles/${set.name}/$z/$x/$y${token.isEmpty ? '' : '?token=${Uri.encodeQueryComponent(token)}'}';

  void open() {
    if (_closed) return;
    link = Link.connecting;
    notifyListeners();
    try {
      final channel = _connect(_socketUri);
      _channel = channel;
      // A connection that fails says so here as well as on the stream.
      channel.ready.then((_) {}, onError: (_) {});
      _subscription = channel.stream.listen(_message, onDone: _lost, onError: (_) => _lost());
    } catch (_) {
      _lost();
    }
  }

  void _lost() {
    _subscription?.cancel();
    _subscription = null;
    _channel = null;
    if (_closed) return;
    link = Link.lost;
    control = false;
    notifyListeners();
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 2), open);
  }

  @override
  void dispose() {
    _closed = true;
    _retry?.cancel();
    _viewTimer?.cancel();
    _subscription?.cancel();
    _channel?.sink.close();
    super.dispose();
  }

  void _message(dynamic data) {
    if (data is! String) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(data);
    } on FormatException {
      return;
    }
    if (decoded is! Map<String, dynamic>) return;
    handle(decoded);
  }

  /// Takes one message of the node. Public for tests.
  void handle(Map<String, dynamic> m) {
    switch (m['t']) {
      case 'hello':
        link = Link.connected;
        nodeName = m['name'] as String? ?? '';
        control = m['control'] == true;
        charts = _charts(m['charts']);
        objects.clear();
        pictures = const [];
      case 'chart':
        final seq = m['seq'], lat = m['lat'], lon = m['lon'], ppm = m['ppm'], width = m['width'], height = m['height'];
        if (seq is! int || lat is! num || lon is! num || ppm is! num || width is! num || height is! num) return;
        if (ppm <= 0 || width <= 0 || height <= 0) return;
        if (pictures.isNotEmpty && seq <= pictures.first.seq) return;
        final dense = m['density'];
        final before = density;
        density = dense is num && dense > 0 ? dense.toDouble() : 1;
        if (density != before) _place();
        final query = 'seq=$seq${token.isEmpty ? '' : '&token=${Uri.encodeQueryComponent(token)}'}';
        final picture = ChartPicture(seq, lat.toDouble(), lon.toDouble(), ppm.toDouble(), width.toDouble(), height.toDouble(),
            (m['rot'] as num? ?? 0).toDouble(), 'http://$address/chart.jpg?$query');
        pictures = [picture, ...pictures.take(1)];
      case 'nodes':
        nodes = [for (final n in (m['nodes'] as List? ?? const []).whereType<Map<String, dynamic>>()) PeerNode(n)];
      case 'charts':
        charts = _charts(m['charts']);
      case 'view':
        final lat = m['lat'], lon = m['lon'], ppm = m['ppm'];
        if (lat is! num || lon is! num || ppm is! num || ppm <= 0) return;
        // What we sent comes back to us too; while the user is still
        // moving the map it must not pull it back.
        if (_now().difference(_movedAt) < const Duration(milliseconds: 700)) return;
        _told = (lat: lat.toDouble(), lon: lon.toDouble(), ppm: ppm.toDouble());
        _place();
      case 'object':
        final guid = m['guid'] as String?;
        if (guid == null) return;
        final body = m['body'];
        if (m['deleted'] == true || body is! Map<String, dynamic>) {
          objects.remove(guid);
        } else {
          objects[guid] = SharedObject(guid, m['kind'] as String? ?? 'w', m['temporary'] == true, body);
        }
      case 'nmea0183':
        final sentence = m['s'] as String? ?? '';
        final fix = shipFromSentence(sentence);
        if (fix != null) {
          ship = ship.merge(fix);
        } else {
          final report = _ais.add(sentence);
          if (report == null) return;
          _target(report);
        }
      case 'nmea2000':
        final pgn = m['pgn'], hex = m['data'];
        if (pgn is! int || hex is! String) return;
        final fix = shipFromPgn(pgn, hex);
        if (fix != null) {
          ship = ship.merge(fix);
        } else {
          final report = targetFromPgn(pgn, hex);
          if (report == null) return;
          _target(report);
        }
      default:
        return;
    }
    notifyListeners();
  }

  List<ChartSet> _charts(Object? list) => [
        for (final c in (list as List? ?? const []).whereType<Map<String, dynamic>>())
          if (c['name'] is String) ChartSet(c)
      ];

  void _target(TargetReport report) {
    final known = targets[report.mmsi];
    if (report.lat != null && report.lon != null) {
      final target = known ?? Target(report.mmsi, report.lat!, report.lon!, _now());
      target
        ..lat = report.lat!
        ..lon = report.lon!
        ..cog = report.cog ?? target.cog
        ..name = report.name ?? target.name
        ..seen = _now();
      targets[report.mmsi] = target;
    } else if (known != null && report.name != null) {
      known.name = report.name; // a name alone: only for a vessel we see
    }
  }

  /// Forgets targets not heard of for ten minutes.
  void expireTargets() {
    final limit = _now().subtract(const Duration(minutes: 10));
    final before = targets.length;
    targets.removeWhere((_, target) => target.seen.isBefore(limit));
    if (targets.length != before) notifyListeners();
  }

  void _send(Map<String, dynamic> message) => _channel?.sink.add(jsonEncode(message));

  /// The user moved the map. With control, every node that follows goes
  /// there too. A drag reports every pointer event; the nodes get the first
  /// position at once and then the latest one every [viewInterval].
  void moveView(MapView view) {
    _movedAt = _now();
    if (!control) return;
    _pendingView = view;
    if (_viewTimer != null) return;
    final wait = viewInterval - _now().difference(_viewSentAt);
    if (wait <= Duration.zero) {
      _sendView();
    } else {
      _viewTimer = Timer(wait, () {
        _viewTimer = null;
        _sendView();
      });
    }
  }

  static const viewInterval = Duration(milliseconds: 100);
  Timer? _viewTimer;
  MapView? _pendingView;
  DateTime _viewSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  void _sendView() {
    final view = _pendingView;
    if (view == null) return;
    _pendingView = null;
    _viewSentAt = _now();
    _send({'t': 'view', 'lat': view.lat, 'lon': view.lon, 'ppm': ppmOfZoom(view.zoom) * density, 'rot': 0});
  }

  void _place() {
    final told = _told;
    if (told != null) sharedView = MapView(told.lat, told.lon, zoomOfPpm(told.ppm / density));
  }

  /// Makes a waypoint on every node. Needs control.
  void addWaypoint(double lat, double lon, String name) {
    if (!control) return;
    final guid = 'client-${_now().microsecondsSinceEpoch.toRadixString(16)}';
    _send({
      't': 'object',
      'kind': 'w',
      'guid': guid,
      'body': {'g': guid, 'lat': lat, 'lon': lon, 'n': name, 'ic': 'diamond', 'v': true, 'nv': true},
    });
  }
}
