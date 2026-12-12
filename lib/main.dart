// ignore: deprecated_member_use
import 'package:flutter/material.dart';

void main() => runApp(const MiauboxdApp());

class MiauboxdApp extends StatelessWidget {
  const MiauboxdApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Miauboxd',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFC0447B)),
        scaffoldBackgroundColor: const Color(0xFFFFF3F7),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFC0447B),
          brightness: Brightness.dark,
        ),
      ),
      home: Scaffold(
        appBar: AppBar(title: const Text('Miauboxd')),
        body: const Center(child: Text('Meu diário de mídia')),
      ),
    );
  }
}
