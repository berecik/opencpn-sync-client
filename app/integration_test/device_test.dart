// The application on a device or simulator against a real node:
//
//     flutter test integration_test -d DEVICE \
//         --dart-define=SYNC_ADDRESS=host:port --dart-define=SYNC_TOKEN=...
//
// The node should then have seen the view move and a waypoint "Device test".
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:opencpn_sync/chart_map.dart';
import 'package:opencpn_sync/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('connects, and drag, pinch and long press reach the node', (tester) async {
    expect(const String.fromEnvironment('SYNC_ADDRESS'), isNotEmpty, reason: 'needs --dart-define=SYNC_ADDRESS=host:port');
    await tester.pumpWidget(const SyncApp());
    for (var i = 0; i < 100 && find.text('in control').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('in control'), findsOneWidget, reason: 'connected with the control token');

    final map = find.byType(ChartMap);
    final state = tester.state<ChartMapState>(map);
    final before = state.view;
    await tester.drag(map, const Offset(-150, 80));
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.view.lon, greaterThan(before.lon), reason: 'dragged west: the centre moved east');
    expect(state.view.lat, greaterThan(before.lat), reason: 'dragged south: the centre moved north');

    final centre = tester.getCenter(map), zoom = state.view.zoom;
    final one = await tester.startGesture(centre - const Offset(40, 0)), two = await tester.startGesture(centre + const Offset(40, 0));
    for (var i = 1; i <= 8; i++) {
      await one.moveBy(const Offset(-10, 0));
      await two.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await one.up();
    await two.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.view.zoom, greaterThan(zoom), reason: 'fingers apart: closer');

    await tester.longPressAt(centre + const Offset(60, 60));
    await tester.pumpAndSettle();
    expect(find.text('New waypoint'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Device test');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('New waypoint'), findsNothing);
  });
}
