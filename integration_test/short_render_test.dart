import 'package:integration_test/integration_test.dart';

import '../test/short_render_test.dart' as short_render;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  short_render.main();
}
