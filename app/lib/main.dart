import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chart_map.dart';
import 'discovery.dart';
import 'gateway.dart';

void main() => runApp(const SyncApp());

class SyncApp extends StatelessWidget {
  const SyncApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xff0b63a5);
    return MaterialApp(
      title: 'OpenCPN Sync',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: seed)),
      darkTheme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark)),
      home: const ConnectPage(),
    );
  }
}

/// Where the node's gateway is, and the token if there is one.
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, this.finder});

  /// For tests: a finder that is already there.
  final NodeFinder? finder;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final _address = TextEditingController();
  final _token = TextEditingController();
  late final NodeFinder _finder = widget.finder ?? NodeFinder();

  /// The token was typed for the next connection, wherever that is.
  var _typed = false;

  @override
  void initState() {
    super.initState();
    _finder.addListener(_found);
    if (widget.finder == null) _finder.start();
    _restore();
  }

  @override
  void dispose() {
    _finder.removeListener(_found);
    if (widget.finder == null) _finder.dispose();
    super.dispose();
  }

  void _found() => setState(() {});

  /// A node found on the network: its address, with the token just typed, or
  /// else the one this node was last connected with. The token of another
  /// node is not sent to it.
  Future<void> _pick(Found node) async {
    if (!_typed) {
      final saved = await SharedPreferences.getInstance();
      final last = saved.getString('address') == node.address ? saved.getString('token') : null;
      _token.text = saved.getString('token@${node.address}') ?? last ?? '';
    }
    _address.text = node.address;
    await _go();
  }

  Future<void> _restore() async {
    final saved = await SharedPreferences.getInstance();
    var address = saved.getString('address') ?? '', token = saved.getString('token') ?? '';
    var known = false;
    // Built with --dart-define=SYNC_ADDRESS=host:port (and SYNC_TOKEN): a
    // kiosk, or a look at the app without typing.
    const fixed = String.fromEnvironment('SYNC_ADDRESS');
    if (fixed.isNotEmpty) {
      address = fixed;
      token = const String.fromEnvironment('SYNC_TOKEN');
      known = true;
    } else if (kIsWeb && Uri.base.hasPort && Uri.base.queryParameters['ask'] == null) {
      // In a browser the page comes from the node itself: no need to ask.
      address = '${Uri.base.host}:${Uri.base.port}';
      token = Uri.base.queryParameters['token'] ?? '';
      known = true;
    }
    if (!mounted) return;
    setState(() {
      _address.text = address;
      _token.text = token;
    });
    if (known) _go();
  }

  Future<void> _go() async {
    final address = _address.text.trim().replaceFirst(RegExp(r'^(https?|wss?)://'), '').replaceFirst(RegExp(r'/.*$'), '');
    if (address.isEmpty) return;
    final saved = await SharedPreferences.getInstance();
    await saved.setString('address', address);
    await saved.setString('token', _token.text.trim());
    await saved.setString('token@$address', _token.text.trim());
    _typed = false;
    if (!mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => MapPage(address: address, token: _token.text.trim())));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('OpenCPN Sync')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Connect to the gateway of a node: an OpenCPN with the Sync plugin (Preferences → Clients) or opencpn-syncd.'),
              const SizedBox(height: 16),
              TextField(
                key: const Key('address'),
                controller: _address,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Address', hintText: '192.168.1.10:27690', border: OutlineInputBorder()),
                onSubmitted: (_) => _go(),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('token'),
                controller: _token,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(labelText: 'Token (needed to steer)', border: OutlineInputBorder()),
                onChanged: (_) => _typed = true,
                onSubmitted: (_) => _go(),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _go, child: const Text('Connect')),
              if (_finder.found.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text('On this network', style: Theme.of(context).textTheme.titleSmall),
                for (final node in _finder.found)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.hub),
                    title: Text(node.name),
                    subtitle: Text(node.address),
                    onTap: () => _pick(node),
                  ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class MapPage extends StatefulWidget {
  const MapPage({super.key, required this.address, required this.token, this.gateway});

  final String address, token;

  /// For tests: a gateway that is already there.
  final Gateway? gateway;

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  late final Gateway _gateway = widget.gateway ?? Gateway(widget.address, widget.token);
  final _map = GlobalKey<ChartMapState>();
  bool _follow = true;

  @override
  void initState() {
    super.initState();
    _gateway.addListener(_changed);
    if (widget.gateway == null) _gateway.open();
  }

  @override
  void dispose() {
    _gateway.removeListener(_changed);
    if (widget.gateway == null) _gateway.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  String get _status => switch (_gateway.link) {
        Link.connecting => 'connecting…',
        Link.lost => 'not connected',
        Link.connected when _gateway.control => 'in control',
        Link.connected => _gateway.token.isEmpty ? 'watching' : 'watching: this token does not steer',
      };

  /// Asks for the token and connects again with it.
  Future<void> _askToken() async {
    final field = TextEditingController(text: _gateway.token);
    final token = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Token to steer'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('This connection only watches. Moving the shared view and adding waypoints need the token of the node.'),
          const SizedBox(height: 12),
          TextField(
            key: const Key('steer token'),
            controller: field,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Token', helperText: 'OpenCPN: Sync preferences → Clients'),
            onSubmitted: (value) => Navigator.pop(context, value),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, field.text), child: const Text('Connect')),
        ],
      ),
    );
    if (token == null || !mounted) return;
    final saved = await SharedPreferences.getInstance();
    await saved.setString('token@${widget.address}', token.trim());
    if (saved.getString('address') == widget.address) await saved.setString('token', token.trim());
    if (!mounted) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => MapPage(address: widget.address, token: token.trim())));
  }

  String get _shipText {
    final ship = _gateway.ship;
    if (!ship.hasPosition) return 'No position yet';
    String part(double value, String positive, String negative) {
      final degrees = value.abs().floor();
      return '$degrees° ${((value.abs() - degrees) * 60).toStringAsFixed(3)}′ ${value < 0 ? negative : positive}';
    }

    final speed = ship.sog == null ? '' : '  ·  ${ship.sog!.toStringAsFixed(1)} kn';
    final course = ship.cog == null ? '' : '  ${ship.cog!.toStringAsFixed(0).padLeft(3, '0')}°';
    return '${part(ship.lat!, 'N', 'S')}  ${part(ship.lon!, 'E', 'W')}$speed$course';
  }

  void _showNodes() {
    showModalBottomSheet(
      context: context,
      builder: (context) => ListView(shrinkWrap: true, children: [
        ListTile(title: Text(_gateway.nodeName.isEmpty ? widget.address : _gateway.nodeName), subtitle: const Text('this node'), leading: const Icon(Icons.hub)),
        for (final node in _gateway.nodes)
          ListTile(
            leading: const Icon(Icons.device_hub),
            title: Text(node.name.isEmpty ? node.id : node.name),
            subtitle: Text('${node.paths.join(', ')}${node.sameBus ? '  ·  same instruments' : ''}'),
            trailing: node.age > 15 ? Text('${node.age} s') : null,
          ),
        if (_gateway.nodes.isEmpty) const ListTile(title: Text('No other nodes heard')),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_gateway.nodeName.isEmpty ? widget.address : _gateway.nodeName),
          Text(_status, key: const Key('status'), style: Theme.of(context).textTheme.bodySmall),
        ]),
        actions: [
          if (_gateway.link == Link.connected && !_gateway.control)
            IconButton(tooltip: 'Enter the token to steer', icon: const Icon(Icons.key), onPressed: _askToken),
          IconButton(
            tooltip: _follow ? 'Following the shared view' : 'Looking around alone',
            isSelected: _follow,
            icon: const Icon(Icons.link_off),
            selectedIcon: const Icon(Icons.link),
            onPressed: () => setState(() => _follow = !_follow),
          ),
          IconButton(tooltip: 'Nodes', icon: Badge(label: Text('${_gateway.nodes.length}'), child: const Icon(Icons.device_hub)), onPressed: _showNodes),
        ],
      ),
      body: Stack(children: [
        Positioned.fill(child: ChartMap(key: _map, gateway: _gateway, follow: _follow, askToken: _askToken)),
        Positioned(
          right: 12,
          top: 12,
          child: Column(children: [
            FloatingActionButton.small(heroTag: 'in', tooltip: 'Zoom in', onPressed: () => _map.currentState?.zoomBy(1), child: const Icon(Icons.add)),
            const SizedBox(height: 8),
            FloatingActionButton.small(heroTag: 'out', tooltip: 'Zoom out', onPressed: () => _map.currentState?.zoomBy(-1), child: const Icon(Icons.remove)),
          ]),
        ),
        Positioned(
          left: 12,
          bottom: 12,
          child: Card(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), child: Text(_shipText, key: const Key('ship'), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])))),
        ),
      ]),
    );
  }
}
