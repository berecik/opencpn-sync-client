import 'package:flutter/foundation.dart';
import 'package:nsd/nsd.dart';

/// A gateway announced on the local network.
class Found {
  const Found(this.name, this.address);

  /// The node's name, and `host:port` to connect to.
  final String name, address;
}

/// What to connect to out of an announcement, if it says enough.
Found? foundFrom(Service service) {
  final port = service.port;
  if (port == null) return null;
  final addresses = service.addresses ?? const [];
  var host = service.host?.replaceFirst(RegExp(r'\.$'), '') ?? '';
  if (addresses.isNotEmpty) {
    final address = addresses.first.address;
    host = address.contains(':') ? '[$address]' : address;
  }
  if (host.isEmpty) return null;
  return Found(service.name ?? host, '$host:$port');
}

/// The gateways announced by DNS-SD (`_opencpn-sync._tcp`), as they come and
/// go. Where the platform cannot look (a browser) the list stays empty.
class NodeFinder extends ChangeNotifier {
  List<Found> found = const [];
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
    found = [for (final service in services) ?foundFrom(service)]..sort((a, b) => a.name.compareTo(b.name));
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final discovery = _discovery;
    if (discovery != null) stopDiscovery(discovery).catchError((_) {});
    super.dispose();
  }
}
