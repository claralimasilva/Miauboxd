import 'miau_awards.dart';

class AwardResultEntry {
  const AwardResultEntry(
    this.workId,
    this.title,
    this.votes,
    this.percent,
    this.winner,
  );
  final String workId, title;
  final int votes;
  final double percent;
  final bool winner;
  factory AwardResultEntry.fromJson(Map<String, dynamic> json) =>
      AwardResultEntry(
        json['work_id'] as String,
        json['title'] as String,
        json['votes'] as int,
        (json['percent'] as num).toDouble(),
        json['winner'] == true,
      );
}

class AwardCategoryResult {
  const AwardCategoryResult(this.category, this.total, this.entries);
  final AwardCategory category;
  final int total;
  final List<AwardResultEntry> entries;
  Iterable<AwardResultEntry> get winners => entries.where((e) => e.winner);
  factory AwardCategoryResult.fromJson(Map<String, dynamic> json) {
    final rows = json['nominees'] as List;
    if (rows.length > 200) throw const FormatException('Invalid results');
    return AwardCategoryResult(
      AwardCategory.values.firstWhere((c) => c.key == json['category']),
      json['total'] as int,
      rows
          .map((r) => AwardResultEntry.fromJson(r as Map<String, dynamic>))
          .toList(),
    );
  }
}

class AwardPublishedResults {
  const AwardPublishedResults(this.year, this.publishedAt, this.categories);
  final int year;
  final DateTime publishedAt;
  final List<AwardCategoryResult> categories;
  factory AwardPublishedResults.fromJson(Map<String, dynamic> json) {
    final rows = json['categories'] as List;
    if (rows.length != AwardCategory.values.length) {
      throw const FormatException('Invalid category count');
    }
    final categories = rows
        .map((r) => AwardCategoryResult.fromJson(r as Map<String, dynamic>))
        .toList();
    if (categories.map((c) => c.category).toSet().length !=
        AwardCategory.values.length) {
      throw const FormatException('Duplicate category');
    }
    return AwardPublishedResults(
      json['year'] as int,
      DateTime.parse(json['published_at'] as String),
      categories,
    );
  }
}
