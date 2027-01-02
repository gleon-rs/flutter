import 'dart:ui';

import 'package:gleon/gleon.dart';

import '../helpers/swatch.dart';
import '../helpers/workspace_sandbox.dart';

void main() {
  testWidgets('a pixel mismatch records its areas, the largest first', (
    tester,
  ) async {
    final sandbox = WorkspaceSandbox.create('''
required_version: ">=0.1.0"
screenshots:
  - include: "test/goldens/*.png"
    mode: pixel
    diff: { threshold: 0.01 }
metrics: { enabled: true, console: false }
''');
    await tester.pumpWidget(
      const Swatch(dot: Offset(90, 30), accent: Color(0xFF4CAF50)),
    );
    await sandbox.matcher(Swatch.golden).matchAsync(Swatch.finder);

    expect(sandbox.readCase('test/goldens/swatch')['clusters'], const {
      'count': 2,
      'largest': [
        {
          'pixels': 3000,
          'rect': {'height': 60, 'width': 50, 'x': 0, 'y': 0},
        },
        {
          'pixels': 1,
          'rect': {'height': 1, 'width': 1, 'x': 90, 'y': 30},
        },
      ],
    });
  });
}
