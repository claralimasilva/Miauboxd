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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final largeText = MediaQuery.textScalerOf(context).scale(14) > 19;
      final columns = constraints.maxWidth < 120
          ? 1
          : constraints.maxWidth < 200 || largeText
          ? 2
          : 3;
      final gap = (columns - 1) * 6.0;
      final width = ((constraints.maxWidth - gap) / columns)
          .clamp(0.0, largeText ? 140.0 : 88.0)
          .floorToDouble();
      return Center(
        child: SizedBox(
          width: width * columns + gap,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: [
              for (final emotion in emotionLabels.entries)
                SizedBox(
                  width: width,
                  child: ChoiceChip(
                    padding: EdgeInsets.zero,
                    labelPadding: EdgeInsets.zero,
                    label: SizedBox(
                      width: double.infinity,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          EmotionCat(emotion: emotion.key),
                          SizedBox(
                            height: MediaQuery.textScalerOf(
                              context,
                            ).scale(largeText ? 36 : 24),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: largeText
                                  ? Center(
                                      child: Text(
                                        emotion.value,
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    )
                                  : FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(emotion.value, maxLines: 1),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    showCheckmark: false,
                    selected: selected == emotion.key,
                    onSelected: (value) => onChanged(value ? emotion.key : ''),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
