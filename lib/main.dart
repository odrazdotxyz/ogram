import 'package:flutter/widgets.dart';

import 'app.dart';
import 'services.dart';

void main() {
  runApp(OgramApp(services: Services.real()));
}
