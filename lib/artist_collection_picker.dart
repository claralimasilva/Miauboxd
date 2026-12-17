// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'artist_collection_plan.dart';
import 'collections.dart';
import 'library.dart';

Future<bool> chooseArtistCollection(
  BuildContext context, List<MediaEntry> works, ArtistCollectionSave save,
) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final collections = decodeCollections(prefs.getString('media_collections_v1') ?? '[]');
    if (!context.mounted) return false;
    final choice = await showDialog<(String?, String?)>(
      context: context,
      builder: (_) => _ArtistCollectionPicker(collections: collections, count: works.length),
    );
    if (choice == null || !context.mounted) return false;
    return await save(works, choice.$1, choice.$2);
  } catch (_) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível carregar as coleções.')));
    return false;
  }
}

class _ArtistCollectionPicker extends StatefulWidget {
  const _ArtistCollectionPicker({required this.collections, required this.count});
  final List<MediaCollection> collections;
  final int count;
  @override
  State<_ArtistCollectionPicker> createState() => _ArtistCollectionPickerState();
}

class _ArtistCollectionPickerState extends State<_ArtistCollectionPicker> {
  String? selected;
  final name = TextEditingController();
  @override
  void dispose() { name.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Adicionar à coleção'),
    content: SizedBox(width: 360, child: SingleChildScrollView(child: Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${widget.count} obras selecionadas. As que ainda não estão na biblioteca serão adicionadas à lista de desejos.'),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: selected ?? '',
          isExpanded: true,
          decoration: const InputDecoration(labelText:'Coleção'),
          items: [
            const DropdownMenuItem(value:'',child:Text('Criar nova coleção')),
            for(final c in widget.collections)
              DropdownMenuItem(value:c.id,child:Text(c.title,overflow:TextOverflow.ellipsis)),
          ],
          onChanged:(value)=>setState(()=>selected=value),
        ),
        if (selected == null || selected!.isEmpty)
          TextField(controller:name, maxLength:120,
            decoration:const InputDecoration(labelText:'Nome da coleção'),
            onChanged:(_)=>setState((){})),
      ],
    ))),
    actions: [
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancelar')),
      FilledButton(
        onPressed: (selected == null || selected!.isEmpty) && name.text.trim().isEmpty
          ? null : ()=>Navigator.pop(context, (selected == null || selected!.isEmpty ? null : selected,
            selected == null || selected!.isEmpty ? name.text.trim() : null)),
        child:const Text('Adicionar'),
      ),
    ],
  );
}
