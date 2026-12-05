// What a user does first, on a device or simulator: pick a node found on the
// network, be asked for the token on the first long press, add a waypoint.
//
//     flutter test integration_test/found_node_test.dart -d DEVICE \
//         --dart-define=SYNC_NODE=name --dart-define=SYNC_TOKEN=...
//
// A node of that name has to announce its gateway on the network, and
// should then have got a waypoint "Found node test". How far the test got is
// left in the app's settings (`test`), to be read from a device that fails.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:opencpn_sync/chart_map.dart';
import 'package:opencpn_sync/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a found node, the token asked on the map, a waypoint', (tester) async {
    const node = String.fromEnvironment('SYNC_NODE'), token = String.fromEnvironment('SYNC_TOKEN');
    expect(node, isNotEmpty, reason: 'needs --dart-define=SYNC_NODE=name');
    final saved = await SharedPreferences.getInstance();
    await saved.clear();
    Future<void> reached(String step) => saved.setString('test', step);
    await reached('started');

    // Finding a node on the network can take half a minute.
    Future<void> until(Finder what, String reason, {int seconds = 15}) async {
      for (var i = 0; i < seconds * 10 && what.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(what, findsOneWidget, reason: reason);
      await tester.pump(const Duration(seconds: 1)); // a page still sliding in takes no touches
    }

    await tester.pumpWidget(const MaterialApp(home: ConnectPage()));
    await until(find.widgetWithText(ListTile, node), 'the node is on the list of those found', seconds: 45);
    await reached('found ${[for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) (tile.subtitle as Text?)?.data].join(' ')}');
    await tester.tap(find.widgetWithText(ListTile, node));
    await until(find.text('watching'), 'connected without a token');
    await reached('watching');

    final map = find.byType(ChartMap);
    await tester.longPressAt(tester.getCenter(map) + const Offset(60, 60));
    await tester.pumpAndSettle();
    expect(find.text('Token to steer'), findsOneWidget, reason: 'watching: the long press asks for the token');
    await reached('asked for the token');
    await tester.enterText(find.byKey(const Key('steer token')), token);
    await tester.pumpAndSettle(); // the keyboard coming up moves the dialog
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await until(find.text('in control'), 'connected again with the token');
    await reached('in control');

    await tester.longPressAt(tester.getCenter(find.byType(ChartMap)) + const Offset(60, 60));
    await tester.pumpAndSettle();
    expect(find.text('New waypoint'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Found node test');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('New waypoint'), findsNothing);
    await reached('waypoint added');
  });
}
