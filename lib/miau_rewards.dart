import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
import 'diary_insights.dart';
import 'game_completion.dart';

enum RewardMetric {
  films,
  series,
  anime,
  games,
  works,
  watchedHours,
  playedHours,
  platinum,
  activeDays,
  books,
}

const rewardLabels = {
  RewardMetric.films: 'Filmes concluídos',
  RewardMetric.series: 'Séries concluídas',
  RewardMetric.anime: 'Animes concluídos',
  RewardMetric.games: 'Jogos zerados',
  RewardMetric.books: 'Livros lidos',
  RewardMetric.works: 'Obras concluídas',
  RewardMetric.watchedHours: 'Horas assistidas',
  RewardMetric.playedHours: 'Horas jogadas (manual)',
  RewardMetric.platinum: 'Jogos platinados',
  RewardMetric.activeDays: 'Dias ativos',
};

class MiauReward {
  const MiauReward(this.id, this.title, this.metric, this.target);
  final String id;
  final String title;
  final RewardMetric metric;
  final int target;
}

const miauRewards = [
  MiauReward('film1', 'Miau cinéfilo', RewardMetric.films, 1),
  MiauReward('series1', 'Maratona de sofá', RewardMetric.series, 1),
  MiauReward('anime1', 'Miau otaku', RewardMetric.anime, 1),
  MiauReward('game1', 'Patinha gamer', RewardMetric.games, 1),
  MiauReward('book1', 'Miau leitor', RewardMetric.books, 1),
  MiauReward('book10', 'Bigodes entre páginas', RewardMetric.books, 10),
  MiauReward('book25', 'Patinhas de biblioteca', RewardMetric.books, 25),
  MiauReward('works10', 'Colecionador de histórias', RewardMetric.works, 10),
  MiauReward('works50', 'Biblioteca de bigodes', RewardMetric.works, 50),
  MiauReward('works100', 'Lenda Miauboxd', RewardMetric.works, 100),
  MiauReward('watch10', 'Sessão de cinema', RewardMetric.watchedHours, 10),
  MiauReward('watch100', 'Maratonista', RewardMetric.watchedHours, 100),
  MiauReward('play10', 'Controle nas patas', RewardMetric.playedHours, 10),
  MiauReward('play100', 'Mestre dos jogos', RewardMetric.playedHours, 100),
  MiauReward('plat1', 'Patinha de platina', RewardMetric.platinum, 1),
  MiauReward('plat5', 'Coleção de platinas', RewardMetric.platinum, 5),
  MiauReward('days7', 'Sete dias de miau', RewardMetric.activeDays, 7),
  MiauReward('days30', 'Miau frequente', RewardMetric.activeDays, 30),
  MiauReward('days100', 'Companhia de todo dia', RewardMetric.activeDays, 100),
];

Map<RewardMetric, int> rewardProgress(
  Iterable<MediaEntry> entries, {
  DateTime? from,
  DateTime? through,
}) {
  final list = entries.toList();
  final result = {for (final metric in RewardMetric.values) metric: 0};
  final days = <DateTime>{};
  var watched = 0;
  var played = 0;
  bool inPeriod(DateTime at) =>
      (from == null || !at.isBefore(from)) &&
      (through == null || at.isBefore(through));
  for (final entry in list) {
    if (entry.isSoftware) continue;
    final records = entry.history
        .where((record) => inPeriod(record.at))
        .toList();
    final completed =
        entry.status == MediaStatus.completed &&
        (from == null && through == null ||
            records.any(
              (record) => entry.episodic
                  ? entry.total > 0 && record.episode == entry.total
                  : record.label == 'Filme assistido' ||
                        record.label == 'Jogo concluído' ||
                        record.label == 'Livro lido',
            ));
    if (completed) {
      final metric = switch (entry.kind) {
        MediaKind.film => RewardMetric.films,
        MediaKind.series => RewardMetric.series,
        MediaKind.anime => RewardMetric.anime,
        MediaKind.game => RewardMetric.games,
        MediaKind.book => RewardMetric.books,
      };
      result[metric] = result[metric]! + 1;
      result[RewardMetric.works] = result[RewardMetric.works]! + 1;
    }
    if (from == null &&
        through == null &&
        entry.kind == MediaKind.game &&
        (entry.gamePlatinum || hasSyncedPlatinum(entry))) {
      result[RewardMetric.platinum] = result[RewardMetric.platinum]! + 1;
    }
    final seen = <String>{};
    for (final record in records) {
      if (!seen.add('${record.at.toUtc()}|${record.episode}|${record.label}')) {
        continue;
      }
      days.add(diaryDay(record.at));
      final minutes = record.minutes ?? 0;
      if (minutes <= 0) continue;
      if (entry.kind == MediaKind.game) {
        played += minutes;
      } else if (entry.kind != MediaKind.book) {
        watched += minutes;
      }
    }
  }
  result[RewardMetric.watchedHours] = watched ~/ 60;
  result[RewardMetric.playedHours] = played ~/ 60;
  result[RewardMetric.activeDays] = days.length;
  return result;
}

class MiauRewardStore {
  MiauRewardStore(this.prefs);
  final SharedPreferences prefs;
  static const key = 'miau_rewards_unlocked_v1';
  Map<String, String> read() {
    final raw = prefs.getString(key);
    return raw == null ? {} : Map<String, String>.from(jsonDecode(raw) as Map);
  }

  Map<String, String> readEligible(Iterable<MediaEntry> entries) {
    final previous = read();
    final progress = rewardProgress(entries);
    return {
      for (final reward in miauRewards)
        if (progress[reward.metric]! >= reward.target)
          if (previous[reward.id] case final stamp?) reward.id: stamp,
    };
  }

  Future<List<MiauReward>> unlock(Iterable<MediaEntry> entries) async {
    final previous = read();
    final progress = rewardProgress(entries);
    final eligible = miauRewards
        .where((reward) => progress[reward.metric]! >= reward.target)
        .toList();
    final fresh = eligible
        .where((reward) => !previous.containsKey(reward.id))
        .toList();
    if (fresh.isEmpty && eligible.length == previous.length) return [];
    final now = DateTime.now().toUtc().toIso8601String();
    final updated = {
      for (final reward in eligible) reward.id: previous[reward.id] ?? now,
    };
    if (!await prefs.setString(key, jsonEncode(updated))) return [];
    return fresh;
  }
}

class MiauGoal {
  const MiauGoal({
    required this.id,
    required this.title,
    required this.metric,
    required this.target,
    required this.start,
    required this.end,
    required this.annual,
  });
  final String id;
  final String title;
  final RewardMetric metric;
  final int target;
  final DateTime start;
  final DateTime end;
  final bool annual;
  Map<String, Object> toJson() => {
    'id': id,
    'title': title,
    'metric': metric.name,
    'target': target,
    'start': start.toIso8601String(),
    'end': end.toIso8601String(),
    'annual': annual,
  };
  factory MiauGoal.fromJson(Map<String, dynamic> row) => MiauGoal(
    id: row['id'] as String,
    title: row['title'] as String,
    metric: RewardMetric.values.byName(row['metric'] as String),
    target: row['target'] as int,
    start: DateTime.parse(row['start'] as String),
    end: DateTime.parse(row['end'] as String),
    annual: row['annual'] == true,
  );
  int progress(Iterable<MediaEntry> entries) =>
      rewardProgress(entries, from: start, through: end)[metric]!;
}

const miauGoalsKey = 'miau_goals_v1';
List<MiauGoal> readMiauGoals(SharedPreferences prefs) =>
    (jsonDecode(prefs.getString(miauGoalsKey) ?? '[]') as List)
        .map((row) => MiauGoal.fromJson(row as Map<String, dynamic>))
        .toList();

class MiauGoalPreset {
  const MiauGoalPreset(this.title, this.metric, this.target, {this.days = 30});
  final String title;
  final RewardMetric metric;
  final int target;
  final int days;
}

const annualGoalPresets = [
  MiauGoalPreset('Ano de cinema', RewardMetric.films, 50),
  MiauGoalPreset('Maratonista de séries', RewardMetric.series, 12),
  MiauGoalPreset('Ano otaku', RewardMetric.anime, 12),
  MiauGoalPreset('Ano gamer', RewardMetric.games, 10),
  MiauGoalPreset('Ano entre páginas', RewardMetric.books, 12),
  MiauGoalPreset('100 horas de histórias', RewardMetric.watchedHours, 100),
  MiauGoalPreset('Um ano de aventuras', RewardMetric.works, 30),
];

const personalChallengePresets = [
  MiauGoalPreset('Semana de cinema', RewardMetric.films, 3, days: 7),
  MiauGoalPreset('Quinzena de séries', RewardMetric.series, 1, days: 14),
  MiauGoalPreset('Maratona otaku', RewardMetric.anime, 2, days: 30),
  MiauGoalPreset('Zerando a lista', RewardMetric.games, 2, days: 30),
  MiauGoalPreset('Um mês entre páginas', RewardMetric.books, 1, days: 30),
  MiauGoalPreset('Sete dias de diversão', RewardMetric.activeDays, 7, days: 14),
  MiauGoalPreset('Controle nas patas', RewardMetric.playedHours, 10, days: 30),
];

const miauCompletedGoalsKey = 'miau_completed_goals_v1';
Set<String> completedMiauGoalIds(SharedPreferences prefs) =>
    (prefs.getStringList(miauCompletedGoalsKey) ?? []).toSet();
Future<List<MiauGoal>> unlockMiauGoals(
  SharedPreferences prefs,
  Iterable<MediaEntry> entries,
) async {
  final previous = completedMiauGoalIds(prefs);
  final eligible = readMiauGoals(prefs)
      .where((goal) => goal.progress(entries) >= goal.target)
      .toList();
  final fresh = eligible.where((goal) => !previous.contains(goal.id)).toList();
  if (fresh.isEmpty && eligible.length == previous.length) return [];
  if (!await prefs.setStringList(miauCompletedGoalsKey, [
    ...eligible.map((goal) => goal.id),
  ])) {
    return [];
  }
  return fresh;
}
