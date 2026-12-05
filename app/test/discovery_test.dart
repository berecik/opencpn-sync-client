import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nsd/nsd.dart';
import 'package:opencpn_sync/discovery.dart';
import 'package:opencpn_sync/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('an announcement gives the name and where to connect', () {
    final byAddress = foundFrom(Service(name: 'pi', host: 'pi-sync.local.', port: 27690, addresses: [InternetAddress('192.168.1.10')]));
    expect((byAddress!.name, byAddress.address), ('pi', '192.168.1.10:27690'));
    final byName = foundFrom(const Service(name: 'pi', host: 'pi-sync.local.', port: 27690));
    expect(byName!.address, 'pi-sync.local:27690');
    final six = foundFrom(Service(name: 'pi', port: 27690, addresses: [InternetAddress('fe80::1')]));
    expect(six!.address, '[fe80::1]:27690');
  });

  test('an announcement that does not say where is left out', () {
    expect(foundFrom(const Service(name: 'pi', host: 'pi-sync.local.')), isNull);
    expect(foundFrom(const Service(name: 'pi', port: 27690)), isNull);
    final finder = NodeFinder()..show(const [Service(name: 'b', host: 'b.local', port: 1), Service(name: 'nowhere'), Service(name: 'a', host: 'a.local', port: 2)]);
    expect([for (final node in finder.found) node.name], ['a', 'b']);
    finder.dispose();
  });

  testWidgets('nodes found on the network are offered, and one tap connects', (tester) async {
    SharedPreferences.setMockInitialValues({'address': 'boat:27690', 'token': 'secret'});
    final finder = NodeFinder();
    await tester.pumpWidget(MaterialApp(home: ConnectPage(finder: finder)));
    await tester.pumpAndSettle();
    expect(find.text('On this network'), findsNothing);

    finder.show(const [Service(name: 'plotter', host: 'plotter-sync.local.', port: 27690)]);
    await tester.pump();
    expect(find.text('On this network'), findsOneWidget);
    await tester.tap(find.text('plotter'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(MapPage), findsOneWidget);
    expect(find.text('plotter-sync.local:27690'), findsOneWidget, reason: 'the map screen names where it connects');
    expect((await SharedPreferences.getInstance()).getString('token'), '', reason: 'the token of another node is not sent to this one');

    await tester.pumpWidget(const SizedBox());
    finder.dispose();
  });
}
