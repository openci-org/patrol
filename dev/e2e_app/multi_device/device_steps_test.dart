import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

// Run explicitly with --devices deviceA=<serial>,deviceB=<serial>.
void main() {
  patrolTest('addresses two independent Flutter widget trees', ($) async {
    var count = 0;
    await $.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return TextButton(
              key: const ValueKey('sendButton'),
              onPressed: () => setState(() => count++),
              child: Text('Count $count'),
            );
          },
        ),
      ),
    );

    await $.device('deviceA').tap(#sendButton);
    await $.device('deviceA').waitUntilVisible(find.text('Count 1'));
    await $.device('deviceB').waitUntilVisible(find.text('Count 0'));
    await $.device('deviceB').tap(find.byType(TextButton));
    await $.device('deviceB').run((local) async {
      await local('Count 1').waitUntilVisible();
      expect(count, 1);
    });
  });
}
