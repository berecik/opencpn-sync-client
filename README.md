# opencpn-sync-client

Client applications of an OpenCPN Sync network: they talk to the gateway of
a node (protocol: `docs/GATEWAY.md` in
[opencpn-sync-core](https://github.com/berecik/opencpn-sync-core)) and are
not nodes themselves. Part of
[opencpn-sync](https://github.com/berecik/opencpn-sync).

Both clients show a map (chart tiles of the node's MBTiles charts, a
graticule elsewhere), the own ship, AIS targets, waypoints and routes and the
nodes of the network. With the control token, moving the map moves the view
of every OpenCPN that follows.

## `web/`: one page

Self-contained, no build step and nothing fetched from elsewhere, so it
works on a boat without the internet. A node serves it from its gateway; the
OpenCPN plugin and the daemon package ship it.

    node test/page.test.js      # the page's script against a stand-in browser

## `app/`: Flutter application

One code base for iOS, Android, macOS and the web.

    cd app
    flutter test
    flutter run                                  # offers the nodes found on the network, or asks for an address
    flutter build web                            # a node can serve build/web as its web client
    flutter run --dart-define=SYNC_ADDRESS=192.168.1.10:27690 --dart-define=SYNC_TOKEN=...

- `lib/nmea.dart`: NMEA 0183, AIS and NMEA 2000 position decoding (pure Dart).
- `lib/gateway.dart`: the connection and what the node has told so far.
- `lib/discovery.dart`: the gateways announced on the local network (DNS-SD,
  `_opencpn-sync._tcp`); not in a browser. Of a node's several addresses the
  one that answers is used.
- `lib/chart_map.dart`: the map with its gestures (drag, pinch, wheel,
  double tap; long press adds a waypoint).
- `lib/main.dart`: the connect and map screens.

Served by a node, the web build connects to that node without asking (add
`?ask` to the address to be asked).

### Status

Tests cover decoding, the gateway model against a stand-in node, the
screens and what is made of an announcement. `integration_test/` runs the
application itself against a real node (connect, drag, pinch, long press):

    flutter test integration_test -d DEVICE --dart-define=SYNC_ADDRESS=host:port --dart-define=SYNC_TOKEN=...

- macOS: has run against a real node (map, tiles, own ship, AIS target,
  waypoint, shared view). Finding nodes was not tried there.
- iOS (built with Flutter 3.50, Xcode 27): the integration test passes in the
  iPad simulator, where an announced node is also found and listed. A release
  build installed on an iPad connected to a node on the local network; it has
  not been operated by hand there, and the integration test could not attach
  to the iPad without a cable.
- Android: a release build showed the chart picture of a node on a tablet.
  Finding nodes was not tried there.
- Web: served by a node, not operated in a browser.

Not there yet: editing routes, an application icon of its own.

Trying either client against a node without OpenCPN (from a checkout of the
core):

    cargo run --bin syncnode -- A --secs 600 --gateway 8080 --token secret --web ../opencpn-sync-client/web

then open `http://127.0.0.1:8080/?token=secret`, or point the app at
`127.0.0.1:8080`.

## Licence

GPL-2.0-or-later.
