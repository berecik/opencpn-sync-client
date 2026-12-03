# opencpn-sync-client

Client applications of an OpenCPN Sync network: they talk to the gateway of
a node (protocol: `docs/GATEWAY.md` in
[opencpn-sync-core](https://github.com/berecik/opencpn-sync-core)) and are
not nodes themselves. Part of
[opencpn-sync](https://github.com/berecik/opencpn-sync).

## `web/`

One self-contained page, no build step and nothing fetched from elsewhere,
so it works on a boat without the internet. A node serves it from its
gateway; the OpenCPN plugin ships it.

It shows a map (chart tiles of the node's MBTiles charts, a graticule
elsewhere), the own ship, AIS targets, waypoints and routes and the nodes of
the network. Opened with the control token (`?token=...`), dragging the map
moves the view of every OpenCPN that follows.

Trying it against a node without OpenCPN (from a checkout of the core):

    cargo run --bin syncnode -- A --secs 600 --gateway 8080 --token secret --web ../opencpn-sync-client/web

then open `http://127.0.0.1:8080/?token=secret`.

## Tests

    node test/page.test.js

runs the page's script against a stand-in for the browser. The page has not
been tried by hand on phones yet.

## Planned

A Flutter application for iOS, Android and the web on the same gateway.

## Licence

GPL-2.0-or-later.
