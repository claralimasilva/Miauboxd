// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/main.dart';

void main() {
  testWidgets('book cover and card have independent tap targets', (
    tester,
  ) async {
    final actions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InkWell(
            onTap: () => actions.add('details'),
            child: Row(
              children: [
                LibraryCoverTapTarget(
                  label: 'Ler Livro de teste',
                  onTap: () => actions.add('read'),
                  child: const SizedBox(
                    width: 75,
                    height: 100,
                    child: Center(child: Text('Capa')),
                  ),
                ),
                const Text('Livro de teste'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Livro de teste'));
    await tester.tap(find.text('Capa'));
    expect(actions, ['details', 'read']);
  });
}
