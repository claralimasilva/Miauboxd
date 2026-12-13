// ignore: deprecated_member_use
import 'package:flutter/material.dart';

const emotionLabels = <String, String>{
  'happy': 'Feliz',
  'love': 'Amei',
  'shocked': 'Choque',
  'sad': 'Chorei',
  'scared': 'Medo',
  'angry': 'Raiva',
};

class EmotionCat extends StatelessWidget {
  const EmotionCat({super.key, required this.emotion, this.size = 44});
  final String emotion;
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/emotion_$emotion.png',
    width: size,
    height: size,
    fit: BoxFit.contain,
    semanticLabel: emotionLabels[emotion],
    cacheWidth: 256,
  );
}

class EmotionPicker extends StatelessWidget {
  const EmotionPicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Center(
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.center,
      children: [
        for (final emotion in emotionLabels.entries)
          ChoiceChip(
            label: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                EmotionCat(emotion: emotion.key),
                Text(emotion.value),
              ],
            ),
            showCheckmark: false,
            selected: selected == emotion.key,
            onSelected: (value) => onChanged(value ? emotion.key : ''),
          ),
      ],
    ),
  );
}
