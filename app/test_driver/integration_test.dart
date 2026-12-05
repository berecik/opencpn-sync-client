// Runs a device test without removing the app afterwards. `flutter test`
// removes it, and iOS then asks for the local network again on every run
// (and the test fails while nobody answers):
//
//     flutter drive --keep-app-running --driver=test_driver/integration_test.dart \
//         --target=integration_test/found_node_test.dart -d DEVICE --dart-define=...
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver();
