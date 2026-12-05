import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencpn_sync/gateway.dart';
import 'package:opencpn_sync/projection.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// A node to talk to: what the client sends ends up in [sent], and
/// [say] plays the node.
class FakeNode {
  final sent = <Map<String, dynamic>>[];
  final uris = <Uri>[];
  StreamController<dynamic>? _toClient;

  WebSocketChannel connect(Uri uri) {
    uris.add(uri);
    final toClient = StreamController<dynamic>(), fromClient = StreamController<dynamic>();
    _toClient = toClient;
    fromClient.stream.listen((data) => sent.add(jsonDecode(data as String) as Map<String, dynamic>));
    return _Channel(StreamChannel(toClient.stream, fromClient.sink));
  }

  void say(Map<String, dynamic> message) => _toClient!.add(jsonEncode(message));
  void raw(dynamic data) => _toClient!.add(data);
  Future<void> hangUp() => _toClient!.close();
}

class _Channel extends StreamChannelMixin<dynamic> implements WebSocketChannel {
  _Channel(this._inner);
  final StreamChannel<dynamic> _inner;
  @override
  Stream<dynamic> get stream => _inner.stream;
  @override
  WebSocketSink get sink => _Sink(_inner.sink);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
}

class _Sink implements WebSocketSink {
  _Sink(this._inner);
  final StreamSink<dynamic> _inner;
  @override
  void add(dynamic event) => _inner.add(event);
  @override
  void addError(Object error, [StackTrace? stackTrace]) => _inner.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<dynamic> stream) => _inner.addStream(stream);
  @override
  Future<void> close([int? closeCode, String? closeReason]) => _inner.close();
  @override
  Future<void> get done => _inner.done;
}

void main() {
  late FakeNode node;
  late DateTime now;
  late Gateway gateway;

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() {
    node = FakeNode();
    now = DateTime(2026, 12, 3, 12);
    gateway = Gateway('boat:27690', 's e/cret', connect: node.connect, clock: () => now)..open();
  });
  tearDown(() => gateway.dispose());

  test('connects with the token and learns who it talks to', () async {
    expect(node.uris.single.toString(), 'ws://boat:27690/ws?token=s+e%2Fcret');
    expect(gateway.link, Link.connecting);
    node.say({'t': 'hello', 'name': 'pi', 'control': true, 'charts': [{'name': 'c', 'title': 'Coast', 'minzoom': 6, 'maxzoom': 10}]});
    node.say({'t': 'nodes', 'nodes': [{'name': 'plotter', 'id': 'ab', 'paths': ['udp', 'zenoh'], 'age': 2, 'same_bus': true}]});
    await settle();
    expect([gateway.link, gateway.nodeName, gateway.control], [Link.connected, 'pi', true]);
    expect(gateway.nodes.single.paths, ['udp', 'zenoh']);
    expect(gateway.nodes.single.sameBus, isTrue);
    expect(gateway.tileUrl(gateway.charts.single, 8, 141, 81), 'http://boat:27690/tiles/c/8/141/81?token=s+e%2Fcret');
  });

  test('instruments, targets and objects accumulate', () async {
    node.say({'t': 'hello', 'name': 'pi', 'control': false});
    node.say({'t': 'nmea0183', 's': r'$GPRMC,120000,A,5430.000,N,01836.000,E,5.0,90.0,301126,,*1A'});
    node.say({'t': 'nmea0183', 's': r'$HCHDT,95.0,T*00'});
    node.say({'t': 'nmea2000', 'pgn': 129025, 'data': '404e08ec20eb265a'});
    node.say({'t': 'nmea0183', 's': '!AIVDM,1,1,,A,13pr;fh01aQEm:PO=cT5AT>t0000,0*4F'});
    node.say({'t': 'object', 'kind': 'w', 'guid': 'w1', 'body': {'lat': 54.6, 'lon': 18.8, 'n': 'Hel'}});
    node.say({'t': 'object', 'kind': 'r', 'guid': 'r1', 'temporary': true, 'body': {'p': [{'lat': 1, 'lon': 2, 'n': 'a'}, {'lat': 3, 'lon': 4}, {'lat': 'x'}]}});
    await settle();
    expect(gateway.ship.lat, closeTo(-33.5, 1e-6), reason: 'the later position wins');
    expect([gateway.ship.sog, gateway.ship.heading], [5.0, 95.0], reason: 'what it did not say stays');
    expect(gateway.targets[261000123]!.cog, 135.0);
    expect(gateway.objects['w1']!.points.single.name, 'Hel');
    expect(gateway.objects['r1']!.points.length, 2);

    node.say({'t': 'object', 'guid': 'w1', 'deleted': true});
    now = now.add(const Duration(minutes: 11));
    await settle();
    gateway.expireTargets();
    expect(gateway.objects.keys, ['r1']);
    expect(gateway.targets, isEmpty);
  });

  test('the shared view is followed, but not the echo of its own move', () async {
    node.say({'t': 'hello', 'name': 'pi', 'control': true});
    node.say({'t': 'view', 'lat': 10, 'lon': 20, 'ppm': ppmOfZoom(7)});
    await settle();
    expect([gateway.sharedView!.lat, gateway.sharedView!.lon], [10, 20]);
    expect(gateway.sharedView!.zoom, closeTo(7, 1e-9));

    gateway.moveView(const MapView(11, 21, 8));
    await settle();
    expect(node.sent.single['t'], 'view');
    expect([node.sent.single['lat'], node.sent.single['lon']], [11, 21]);
    expect(node.sent.single['ppm'], closeTo(ppmOfZoom(8), 1e-12));
    node.say({'t': 'view', 'lat': 11, 'lon': 21, 'ppm': ppmOfZoom(8)});
    await settle();
    expect(gateway.sharedView!.lat, 10, reason: 'still moving: the echo is not applied');
    now = now.add(const Duration(seconds: 1));
    node.say({'t': 'view', 'lat': 12, 'lon': 22, 'ppm': ppmOfZoom(8)});
    await settle();
    expect(gateway.sharedView!.lat, 12);
  });

  test('a drag sends the first position at once and then only the latest', () async {
    node.say({'t': 'hello', 'name': 'pi', 'control': true});
    await settle();
    for (var i = 0; i < 50; i++) {
      gateway.moveView(MapView(10.0 + i, 20, 8));
    }
    await settle();
    expect(node.sent.length, 1, reason: 'one message, not one per pointer event');
    expect(node.sent.single['lat'], 10);
    await Future<void>.delayed(Gateway.viewInterval + const Duration(milliseconds: 60));
    await settle();
    expect(node.sent.length, 2);
    expect(node.sent.last['lat'], 59, reason: 'where the drag ended');
  });

  test('without control nothing is sent', () async {
    node.say({'t': 'hello', 'name': 'pi', 'control': false});
    await settle();
    gateway.moveView(const MapView(1, 2, 3));
    gateway.addWaypoint(1, 2, 'x');
    await settle();
    expect(node.sent, isEmpty);
  });

  test('a waypoint made here goes to the node', () async {
    node.say({'t': 'hello', 'name': 'pi', 'control': true});
    await settle();
    gateway.addWaypoint(54.45, 18.75, 'Lab');
    await settle();
    final message = node.sent.single;
    expect([message['t'], message['kind']], ['object', 'w']);
    expect(message['body']['g'], message['guid']);
    expect([message['body']['lat'], message['body']['lon'], message['body']['n']], [54.45, 18.75, 'Lab']);
  });

  test('the picture of the node\'s chart: the newest and the one before', () async {
    node.say({'t': 'hello', 'name': 'pi', 'control': false});
    node.say({'t': 'chart', 'seq': 1, 'lat': 54.5, 'lon': 18.6, 'ppm': 0.004, 'width': 1200, 'height': 800, 'rot': 0});
    node.say({'t': 'chart', 'seq': 2, 'lat': 54.6, 'lon': 18.7, 'ppm': 0.008, 'width': 1200, 'height': 800});
    node.say({'t': 'chart', 'seq': 1, 'lat': 0, 'lon': 0, 'ppm': 0.004, 'width': 1200, 'height': 800});
    node.say({'t': 'chart', 'seq': 3, 'lat': 0, 'lon': 0, 'ppm': 0, 'width': 1200, 'height': 800});
    node.say({'t': 'chart', 'seq': 'x'});
    await settle();
    expect(gateway.pictures.map((p) => p.seq), [2, 1]);
    expect(gateway.pictures.first.url, 'http://boat:27690/chart.jpg?seq=2&token=s+e%2Fcret');
    expect([gateway.pictures.first.lat, gateway.pictures.first.ppm, gateway.pictures.first.width], [54.6, 0.008, 1200]);
    node.say({'t': 'chart', 'seq': 3, 'lat': 1, 'lon': 2, 'ppm': 0.004, 'width': 1200, 'height': 800});
    await settle();
    expect(gateway.pictures.map((p) => p.seq), [3, 2]);
    // This node's screen is dense (two of its pixels per point) and its
    // scale counts pixels: the same view is one zoom level further out
    // here, and goes back as it came. The node tells the view first and
    // its density with the picture after it.
    node.say({'t': 'view', 'lat': 1, 'lon': 2, 'ppm': ppmOfZoom(7)});
    await settle();
    expect(gateway.sharedView!.zoom, closeTo(7, 1e-9));
    node.say({'t': 'chart', 'seq': 4, 'lat': 1, 'lon': 2, 'ppm': 0.004, 'width': 1200, 'height': 800, 'density': 2});
    await settle();
    expect(gateway.sharedView!.zoom, closeTo(6, 1e-9));
    node.say({'t': 'view', 'lat': 1, 'lon': 2, 'ppm': ppmOfZoom(9)});
    await settle();
    expect(gateway.sharedView!.zoom, closeTo(8, 1e-9));
    gateway.control = true;
    gateway.moveView(const MapView(1, 2, 8));
    await settle();
    expect(node.sent.last['ppm'], closeTo(ppmOfZoom(9), 1e-12));
    // A new connection starts without pictures of the old one.
    node.say({'t': 'hello', 'name': 'pi', 'control': false});
    await settle();
    expect(gateway.pictures, isEmpty);
  });

  test('what is not understood is ignored', () async {
    node.say({'t': 'hello', 'name': 'pi', 'control': true});
    node.raw('not json');
    node.raw('[1, 2]');
    node.raw([1, 2, 3]);
    node.say({'t': 'view', 'lat': 'north'});
    node.say({'t': 'view', 'lat': 1, 'lon': 2, 'ppm': 0});
    node.say({'t': 'nmea2000', 'pgn': 'x', 'data': 5});
    node.say({'t': 'object', 'body': {}});
    node.say({'t': 'something new', 'x': 1});
    node.say({'nothing': true});
    await settle();
    expect([gateway.link, gateway.sharedView, gateway.objects.length], [Link.connected, null, 0]);
  });

  test('a lost connection is said and then tried again', () async {
    node.say({'t': 'hello', 'name': 'pi', 'control': true});
    await settle();
    await node.hangUp();
    await settle();
    expect([gateway.link, gateway.control], [Link.lost, false]);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(node.uris.length, 2);
    node.say({'t': 'hello', 'name': 'pi', 'control': false});
    await settle();
    expect(gateway.link, Link.connected);
  });
}
