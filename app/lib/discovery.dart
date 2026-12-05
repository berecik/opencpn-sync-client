import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:nsd/nsd.dart';

/// A gateway announced on the local network.
class Found {
  const Found(this.name, this.address);

  /// The node's name, and `host:port` to connect to.
  final String name, address;
}

/// What to connect to out of an announcement, if it says enough: at
/// [address] when given, else at the first address announced, else by name.
Found? foundFrom(Service service, [InternetAddress? address]) {
  final port = service.port;
  if (port == null) return null;
  var host = service.host?.replaceFirst(RegExp(r'\.$'), '') ?? '';
  final numeric = (address ?? service.addresses?.firstOrNull)?.address;
  if (numeric != null) host = numeric.contains(':') ? '[$numeric]' : numeric;
  if (host.isEmpty) return null;
  return Found(service.name ?? host, '$host:$port');
}

/// Whether something accepts a connection at this address.
typedef Reach = Future<bool> Function(InternetAddress address, int port);

Future<bool> _answers(InternetAddress address, int port) async {
  try {
    (await Socket.connect(address, port, timeout: const Duration(seconds: 2))).destroy();
    return true;
  } catch (_) {
    return false;
  }
}

/// The gateways announced by DNS-SD (`_opencpn-sync._tcp`), as they come and
/// go. Where the platform cannot look (a browser) the list stays empty.
///
/// A node on several networks announces all its addresses, and only some can
/// be reached from here: each is tried, and the first that answers is used.
class NodeFinder extends ChangeNotifier {
  NodeFinder({Reach reach = _answers}) : _reach = reach;

  final Reach _reach;
  List<Found> found = const [];
  Iterable<Service> _services = const [];
  final _answering = <String, InternetAddress?>{};
  Discovery? _discovery;
  bool _disposed = false;

  Future<void> start() async {
    if (kIsWeb) return;
    try {
      final discovery = await startDiscovery('_opencpn-sync._tcp', ipLookupType: IpLookupType.v4);
      if (_disposed) {
        await stopDiscovery(discovery);
        return;
      }
      _discovery = discovery;
      discovery.addListener(() => show(discovery.services));
      show(discovery.services);
    } catch (_) {
      // Not available or not allowed here: the address is typed instead.
    }
  }

  void show(Iterable<Service> services) {
    if (_disposed) return;
    _services = services;
    for (final service in services) {
      final addresses = service.addresses ?? const [];
      final port = service.port;
      if (port != null && addresses.length > 1 && !_answering.containsKey(_key(service))) _try(service, addresses, port);
    }
    found = [for (final service in services) ?foundFrom(service, _answering[_key(service)])]
      ..sort((a, b) => a.name.compareTo(b.name));
    notifyListeners();
  }

  static String _key(Service service) =>
      '${service.name}:${service.port}:${[for (final address in service.addresses ?? const <InternetAddress>[]) address.address].join(',')}';

  Future<void> _try(Service service, List<InternetAddress> addresses, int port) async {
    final key = _key(service);
    _answering[key] = null;
    final answers = await Future.wait([for (final address in addresses) _reach(address, port)]);
    final index = answers.indexOf(true);
    if (index < 0) {
      _answering.remove(key); // tried again when the announcement comes again
    } else if (index > 0) {
      _answering[key] = addresses[index];
      show(_services);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final discovery = _discovery;
    if (discovery != null) stopDiscovery(discovery).catchError((_) {});
    super.dispose();
  }
}
