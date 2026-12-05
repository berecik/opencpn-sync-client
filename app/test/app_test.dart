import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opencpn_sync/chart_map.dart';
import 'package:opencpn_sync/gateway.dart';
import 'package:opencpn_sync/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  _viewTests();
  testWidgets('the first screen remembers where it connected last', (tester) async {
    SharedPreferences.setMockInitialValues({'address': 'boat:27690', 'token': 'secret'});
    await tester.pumpWidget(const SyncApp());
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const Key('address'))).controller!.text, 'boat:27690');
    expect(tester.widget<TextField>(find.byKey(const Key('token'))).controller!.text, 'secret');
  });

  testWidgets('the map screen shows the node, the ship and its nodes', (tester) async {
    final gateway = Gateway('boat:27690', '');
    await tester.pumpWidget(MaterialApp(home: MapPage(address: 'boat:27690', token: '', gateway: gateway)));
    expect(find.text('boat:27690'), findsOneWidget);
    expect(find.text('connecting…'), findsOneWidget);
    expect(find.text('No position yet'), findsOneWidget);

    gateway.handle({'t': 'hello', 'name': 'pi', 'control': true});
    gateway.handle({'t': 'nodes', 'nodes': [{'name': 'plotter', 'id': 'ab', 'paths': ['n2k'], 'age': 1, 'same_bus': true}]});
    gateway.handle({'t': 'nmea0183', 's': r'$GPRMC,120000,A,5430.000,N,01836.000,E,5.0,90.0,301126,,*1A'});
    gateway.handle({'t': 'object', 'kind': 'w', 'guid': 'w1', 'body': {'lat': 54.6, 'lon': 18.8, 'n': 'Hel'}});
    gateway.handle({'t': 'view', 'lat': 54.5, 'lon': 18.6, 'ppm': 0.004});
    await tester.pump();
    expect(find.text('pi'), findsOneWidget);
    expect(find.text('in control'), findsOneWidget);
    expect(find.text('54° 30.000′ N  18° 36.000′ E  ·  5.0 kn  090°'), findsOneWidget);

    await tester.tap(find.byTooltip('Nodes'));
    await tester.pumpAndSettle();
    expect(find.text('plotter'), findsOneWidget);
    expect(find.text('n2k  ·  same instruments'), findsOneWidget);
    gateway.dispose();
  });

  testWidgets('dragging the map takes the others along only while following', (tester) async {
    final moves = <MapView>[];
    final gateway = _Recording('boat:27690', moves)..handle({'t': 'hello', 'name': 'pi', 'control': true});
    await tester.pumpWidget(MaterialApp(home: MapPage(address: 'boat:27690', token: '', gateway: gateway)));
    await tester.drag(find.byType(ChartMap), const Offset(-120, 0));
    await tester.pump(const Duration(milliseconds: 200));
    expect(moves, isNotEmpty);
    expect(moves.last.lon, greaterThan(18.6), reason: 'dragged west: the centre moved east');

    await tester.tap(find.byTooltip('Following the shared view'));
    await tester.pump();
    moves.clear();
    await tester.drag(find.byType(ChartMap), const Offset(-120, 0));
    await tester.pump(const Duration(milliseconds: 200));
    expect(moves, isEmpty);
    gateway.dispose();
  });

  testWidgets('a long press asks for a waypoint in control, and says why not when watching', (tester) async {
    final gateway = Gateway('boat:27690', '')..handle({'t': 'hello', 'name': 'pi', 'control': false});
    await tester.pumpWidget(MaterialApp(home: MapPage(address: 'boat:27690', token: '', gateway: gateway)));
    await tester.longPress(find.byType(ChartMap));
    await tester.pumpAndSettle();
    expect(find.text('New waypoint'), findsNothing);
    expect(find.text('Token to steer'), findsOneWidget, reason: 'the long press asks for what is missing');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    SharedPreferences.setMockInitialValues({'address': 'boat:27690', 'token': ''});
    await tester.tap(find.byTooltip('Enter the token to steer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('steer token')), ' secret ');
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.widget<MapPage>(find.byType(MapPage)).token, 'secret', reason: 'connected again with the token');
    final saved = await SharedPreferences.getInstance();
    expect((saved.getString('token'), saved.getString('token@boat:27690')), ('secret', 'secret'));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: MapPage(address: 'boat:27690', token: '', gateway: gateway)));

    gateway.handle({'t': 'hello', 'name': 'pi', 'control': true});
    await tester.longPress(find.byType(ChartMap));
    await tester.pumpAndSettle();
    expect(find.text('New waypoint'), findsOneWidget);
    gateway.dispose();
  });
}

class _Recording extends Gateway {
  _Recording(String address, this.moves) : super(address, '');
  final List<MapView> moves;
  @override
  void moveView(MapView view) => moves.add(view);
}

void _viewTests() {
  testWidgets('the map goes where the shared view is, whenever that is told', (tester) async {
    final gateway = Gateway('boat:27690', '');
    // Told before the page exists (the state a client gets on connecting) ...
    gateway.handle({'t': 'view', 'lat': 54.52, 'lon': 18.7, 'ppm': 0.0025});
    await tester.pumpWidget(MaterialApp(home: MapPage(address: 'boat:27690', token: '', gateway: gateway)));
    final map = tester.state<ChartMapState>(find.byType(ChartMap));
    expect([map.view.lat, map.view.lon], [54.52, 18.7]);
    // ... and while it is shown.
    gateway.handle({'t': 'view', 'lat': -33.5, 'lon': 151.25, 'ppm': 0.01});
    await tester.pump();
    expect([map.view.lat, map.view.lon], [-33.5, 151.25]);
    // The centre of the widget is that place.
    final box = tester.getSize(find.byType(ChartMap));
    final centre = map.positionAt(Offset(box.width / 2, box.height / 2));
    expect(centre.lat, closeTo(-33.5, 1e-9));
    expect(centre.lon, closeTo(151.25, 1e-9));
    gateway.dispose();
  });
}
