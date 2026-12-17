// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'artist_catalog.dart';
import 'artist_collection_plan.dart';
import 'artist_page.dart';
import 'artist_statistics.dart';
import 'library.dart';

class ArtistStatisticsPage extends StatefulWidget {
  const ArtistStatisticsPage({super.key, required this.entries, required this.prefs,
    this.onOpenWork,this.onAddToCollection,this.onFavoriteChanged});
  final List<MediaEntry> entries;
  final SharedPreferences prefs;
  final Future<void> Function(MediaEntry)? onOpenWork;
  final ArtistCollectionSave? onAddToCollection;
  final VoidCallback? onFavoriteChanged;

  @override
  State<ArtistStatisticsPage> createState() => _ArtistStatisticsPageState();
}

class _ArtistStatisticsPageState extends State<ArtistStatisticsPage> {
  late final List<MediaEntry> entries = decodeLibrary(encodeLibrary(widget.entries));
  Map<String,List<ArtistCredit>>? index;
  final reports = <(int?,int?,MediaKind?,ArtistRole?),ArtistStatistics>{};
  int period = 0;
  int year = DateTime.now().year, month = DateTime.now().month;
  MediaKind? category;
  ArtistRole? role;
  int limit = 30;
  bool busy = true;

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    final result = await ArtistCreditIndex.read(widget.prefs);
    if (!mounted) return;
    setState(() { index=result; reports.clear(); busy=false; });
  }

  ArtistStatistics get stats {
    final key=(period==0?null:year,period==2?month:null,category,role);
    final cached=reports[key];
    if(cached!=null) return cached;
    final report=ArtistStatistics.build(entries,index ?? {},year:key.$1,month:key.$2,kind:category,role:role);
    if(reports.length>=12) reports.remove(reports.keys.first);
    return reports[key]=report;
  }

  void changePeriod(int delta) => setState(() {
    final next=DateTime(year,period==2?month+delta:month);
    if(period==1) { year+=delta; } else {year=next.year;month=next.month;}
    limit=30;
  });

  @override
  Widget build(BuildContext context) {
    final now=DateTime.now();
    final canNext=period==1?year<now.year:DateTime(year,month).isBefore(DateTime(now.year,now.month));
    final report=busy?null:stats;
    return Scaffold(
      appBar:AppBar(title:const Text('Artistas mais assistidos')),
      body:ListView(
        padding:const EdgeInsets.all(16),
        children:[
          SegmentedButton<int>(
            segments:const [
              ButtonSegment(value:0,label:Text('Total')),
              ButtonSegment(value:1,label:Text('Anual')),
              ButtonSegment(value:2,label:Text('Mensal')),
            ],
            selected:{period},onSelectionChanged:(v)=>setState((){period=v.single;limit=30;}),
          ),
          if(period!=0) Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[
            IconButton(tooltip:'Período anterior',onPressed:()=>changePeriod(-1),icon:const Icon(Icons.chevron_left)),
            Text(period==1?'$year':'${month.toString().padLeft(2,'0')}/$year'),
            IconButton(tooltip:'Próximo período',onPressed:canNext?()=>changePeriod(1):null,icon:const Icon(Icons.chevron_right)),
          ]),
          const SizedBox(height:12),
          Wrap(spacing:8,runSpacing:4,children:[
            ChoiceChip(label:const Text('Todas as obras'),selected:category==null,onSelected:(_)=>setState((){category=null;limit=30;})),
            for(final kind in [MediaKind.film,MediaKind.series,MediaKind.anime])
              ChoiceChip(label:Text(artistWorkCategory(kind)),selected:category==kind,onSelected:(_)=>setState((){category=kind;limit=30;})),
          ]),
          const SizedBox(height:8),
          Wrap(spacing:8,runSpacing:4,children:[
            ChoiceChip(label:const Text('Todas as funções'),selected:role==null,onSelected:(_)=>setState((){role=null;limit=30;})),
            for(final value in ArtistRole.values)
              ChoiceChip(label:Text(artistRoleLabel(value)),selected:role==value,onSelected:(_)=>setState((){role=value;limit=30;})),
          ]),
          const SizedBox(height:12),
          if(report==null) const LinearProgressIndicator()
          else ...[
            Text('${report.covered} de ${report.total} obras concluídas com créditos disponíveis.',
              style:Theme.of(context).textTheme.titleSmall),
            const SizedBox(height:4),
            const Text('Ranking parcial: usa somente créditos já consultados no catálogo. Não baixa elencos automaticamente.'),
            if(period!=0) const Text('Considera obras atualmente concluídas com atividade registrada no período; não é a data de conclusão.'),
            const SizedBox(height:12),
            if(report.rows.isEmpty) const Text('Nenhum artista encontrado para estes filtros.'),
            for(final (position,row) in report.rows.take(limit).indexed)
              Card(child:ListTile(
                leading:CircleAvatar(child:Text('${position+1}')),
                title:Text(row.artist.name),
                subtitle:Text(role==null?'Obras distintas':artistRoleLabel(row.artist.role)),
                trailing:Text('${row.count}'),
                onTap:() async {
                  await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>ArtistPage(
                    artist:row.artist,onOpenWork:widget.onOpenWork,onAddToCollection:widget.onAddToCollection,onFavoriteChanged:widget.onFavoriteChanged,
                  )));
                  // Explicit return from a filmography may add new cached credits.
                  if(mounted) await load();
                },
              )),
            if(report.rows.length>limit)
              TextButton(onPressed:()=>setState(()=>limit+=30),child:const Text('Ver mais artistas')),
          ],
        ],
      ),
    );
  }
}
