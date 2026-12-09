// lib/widgets/filtro_equipes.dart — peças visuais das EQUIPES:
//  • BotaoFiltroEquipes   → "Equipes: Robson e Junior ▾" (Dashboard / Centro de Operações)
//  • abrirFiltroEquipes() → janela pra marcar uma ou mais equipes
//  • MinhaEquipeCard      → no perfil: o próprio técnico escolhe a equipe dele
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../design/sn_desktop.dart';
import '../services/equipes_service.dart';

/// Botão do filtro. [compacto] = só o ícone (cabeçalho do celular).
class BotaoFiltroEquipes extends StatelessWidget {
  final ListaEquipes? lista;
  final FiltroEquipes filtro;
  final ValueChanged<FiltroEquipes> onChanged;
  final bool compacto;

  const BotaoFiltroEquipes({
    super.key,
    required this.lista,
    required this.filtro,
    required this.onChanged,
    this.compacto = false,
  });

  Future<void> _abrir(BuildContext context) async {
    final novo = await abrirFiltroEquipes(context, lista: lista, atual: filtro);
    if (novo != null) onChanged(novo);
  }

  @override
  Widget build(BuildContext context) {
    final ativo = filtro.ativo;
    final cor = ativo ? SnColors.brand : SnColors.textMuted;
    final rotulo = filtro.rotulo(lista?.equipes ?? const []);
    if (compacto) {
      return IconButton(
        tooltip: 'Equipes: $rotulo',
        onPressed: () => _abrir(context),
        icon: Stack(clipBehavior: Clip.none, children: [
          Icon(Icons.groups_2_rounded, color: cor, size: 22),
          if (ativo)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(color: SnColors.brand, shape: BoxShape.circle),
              ),
            ),
        ]),
      );
    }
    return Tooltip(
      message: 'Escolher as equipes que aparecem',
      child: Material(
        color: ativo ? SnColors.brand.withValues(alpha: 0.12) : SnColors.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: ativo ? SnColors.brand.withValues(alpha: 0.55) : SnColors.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _abrir(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.groups_2_rounded, size: 16, color: cor),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 190),
                child: Text(rotulo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: ativo ? SnColors.text : SnColors.textMuted,
                        fontSize: 12.5,
                        fontWeight: ativo ? FontWeight.w700 : FontWeight.w500)),
              ),
              const SizedBox(width: 2),
              Icon(Icons.expand_more_rounded, size: 16, color: cor),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Janela de escolha das equipes. Devolve o filtro novo (null = cancelou).
Future<FiltroEquipes?> abrirFiltroEquipes(
  BuildContext context, {
  required ListaEquipes? lista,
  required FiltroEquipes atual,
}) {
  final conteudo = _SeletorEquipes(lista: lista, atual: atual);
  if (SnDesktop.of(context)) {
    return showDialog<FiltroEquipes>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: SnColors.surface,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SnRadius.lg),
          side: const BorderSide(color: SnColors.borderStrong),
        ),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460, maxHeight: 620), child: conteudo),
      ),
    );
  }
  return showModalBottomSheet<FiltroEquipes>(
    context: context,
    isScrollControlled: true,
    backgroundColor: SnColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(SnRadius.xl))),
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
      child: SafeArea(top: false, child: conteudo),
    ),
  );
}

class _SeletorEquipes extends StatefulWidget {
  final ListaEquipes? lista;
  final FiltroEquipes atual;
  const _SeletorEquipes({required this.lista, required this.atual});

  @override
  State<_SeletorEquipes> createState() => _SeletorEquipesState();
}

class _SeletorEquipesState extends State<_SeletorEquipes> {
  late final Set<int> _marcadas = {...widget.atual.equipes};
  late bool _semEquipe = widget.atual.semEquipe;

  void _gerenciar() {
    Navigator.of(context).pop();
    Get.toNamed('/admin/equipes');
  }

  @override
  Widget build(BuildContext context) {
    final lista = widget.lista;
    final equipes = lista?.equipes ?? const <Equipe>[];
    final nada = _marcadas.isEmpty && !_semEquipe;

    Widget opcao({
      required bool marcado,
      required String titulo,
      String? detalhe,
      required VoidCallback onTap,
      IconData icone = Icons.groups_2_rounded,
    }) =>
        Material(
          color: marcado ? SnColors.brand.withValues(alpha: 0.08) : Colors.transparent,
          borderRadius: BorderRadius.circular(SnRadius.md),
          child: InkWell(
            borderRadius: BorderRadius.circular(SnRadius.md),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
              child: Row(children: [
                AnimatedContainer(
                  duration: SnMotion.fast,
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: marcado ? SnColors.brand : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: marcado ? SnColors.brand : SnColors.borderStrong, width: 1.6),
                  ),
                  child: marcado ? const Icon(Icons.check_rounded, size: 16, color: Colors.black) : null,
                ),
                const SizedBox(width: 12),
                Icon(icone, size: 18, color: marcado ? SnColors.brand : SnColors.textMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(titulo,
                        style: const TextStyle(color: SnColors.text, fontSize: 14, fontWeight: FontWeight.w600)),
                    if (detalhe != null && detalhe.isNotEmpty)
                      Text(detalhe,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: SnText.muted.copyWith(fontSize: 11.5)),
                  ]),
                ),
              ]),
            ),
          ),
        );

    String detalheDe(Equipe e) {
      if (e.membros.isEmpty) return 'Ninguém ainda';
      final nomes = e.membros.map((m) => m.nome.split(' ').first).toList();
      final mostra = nomes.take(4).join(', ');
      return nomes.length > 4 ? '$mostra e mais ${nomes.length - 4}' : mostra;
    }

    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 12, 4),
        child: Row(children: [
          const Expanded(child: Text('Equipes que aparecem', style: SnText.subtitle)),
          IconButton(
            tooltip: 'Fechar',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, color: SnColors.textMuted, size: 20),
          ),
        ]),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
        child: Text('Marque uma ou mais. Sem nada marcado, aparece todo mundo.', style: SnText.muted),
      ),
      if (lista == null)
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Text(
            'As equipes ainda não estão disponíveis no servidor. Assim que o servidor for atualizado, elas aparecem aqui.',
            style: SnText.body,
          ),
        )
      else
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            children: [
              if (equipes.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
                  child: Text(
                    lista.podeGerenciar
                        ? 'Nenhuma equipe criada ainda. Toque em "Gerenciar equipes" pra criar.'
                        : 'Nenhuma equipe criada ainda.',
                    style: SnText.body,
                  ),
                ),
              for (final e in equipes)
                opcao(
                  marcado: _marcadas.contains(e.id),
                  titulo: e.nome,
                  detalhe: detalheDe(e),
                  onTap: () => setState(() => _marcadas.contains(e.id) ? _marcadas.remove(e.id) : _marcadas.add(e.id)),
                ),
              if (equipes.isNotEmpty)
                opcao(
                  marcado: _semEquipe,
                  titulo: 'Sem equipe',
                  detalhe: 'Quem ainda não está em nenhuma equipe',
                  icone: Icons.person_off_outlined,
                  onTap: () => setState(() => _semEquipe = !_semEquipe),
                ),
            ],
          ),
        ),
      const Divider(height: 1, color: SnColors.border),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
          if (lista?.podeGerenciar == true)
            TextButton.icon(
              onPressed: _gerenciar,
              icon: const Icon(Icons.edit_outlined, size: 16, color: SnColors.textMuted),
              label: const Text('Gerenciar equipes', style: TextStyle(color: SnColors.textMuted)),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(FiltroEquipes.todos),
            child: const Text('Ver todos', style: TextStyle(color: SnColors.text)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: SnColors.brand, foregroundColor: Colors.black),
            onPressed: lista == null
                ? null
                : () => Navigator.of(context).pop(
                      nada ? FiltroEquipes.todos : FiltroEquipes(equipes: {..._marcadas}, semEquipe: _semEquipe),
                    ),
            child: const Text('Aplicar', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ]),
      ),
    ]);
  }
}

/// Cartão "Minha equipe" do perfil: a própria pessoa escolhe a equipe dela.
/// Some sozinho se o servidor ainda não tiver equipes (ou nenhuma foi criada).
class MinhaEquipeCard extends StatefulWidget {
  final EdgeInsetsGeometry margem;
  const MinhaEquipeCard({super.key, this.margem = EdgeInsets.zero});

  @override
  State<MinhaEquipeCard> createState() => _MinhaEquipeCardState();
}

class _MinhaEquipeCardState extends State<MinhaEquipeCard> {
  ListaEquipes? _lista;
  bool _salvando = false;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    final l = await EquipesService.carregar();
    if (mounted) setState(() => _lista = l);
  }

  Future<void> _escolher() async {
    final lista = _lista;
    if (lista == null) return;
    final marcadas = {...lista.minhasEquipeIds};
    final escolhidas = await showModalBottomSheet<Set<int>>(
      context: context,
      backgroundColor: SnColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(SnRadius.xl))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: SafeArea(
            top: false,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 18, 20, 4),
                child: Text('Em quais equipes você está?', style: SnText.subtitle),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('Pode marcar mais de uma. Os gestores usam isso pra acompanhar cada equipe.',
                    style: SnText.muted),
              ),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final e in lista.equipes)
                    CheckboxListTile(
                      value: marcadas.contains(e.id),
                      activeColor: SnColors.brand,
                      checkColor: Colors.black,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(e.nome, style: const TextStyle(color: SnColors.text)),
                      subtitle: Text('${e.membros.length} pessoa${e.membros.length == 1 ? '' : 's'}',
                          style: SnText.muted.copyWith(fontSize: 11.5)),
                      onChanged: (v) => setSheet(() => v == true ? marcadas.add(e.id) : marcadas.remove(e.id)),
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Cancelar', style: TextStyle(color: SnColors.textMuted)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: SnColors.brand, foregroundColor: Colors.black),
                    onPressed: () => Navigator.of(ctx).pop({...marcadas}),
                    child: Text(marcadas.isEmpty ? 'Ficar sem equipe' : 'Salvar',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
    if (escolhidas == null) return;
    final iguais = escolhidas.length == lista.minhasEquipeIds.length && escolhidas.containsAll(lista.minhasEquipeIds);
    if (iguais) return;
    setState(() => _salvando = true);
    final erro = await EquipesService.escolherMinhas(escolhidas);
    if (!mounted) return;
    setState(() => _salvando = false);
    if (erro != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(erro), backgroundColor: SnColors.red));
      return;
    }
    await _carregar();
  }

  @override
  Widget build(BuildContext context) {
    final lista = _lista;
    if (lista == null || lista.equipes.isEmpty) return const SizedBox.shrink();
    final minha = lista.nomesDe(lista.minhasEquipeIds);
    final semEquipe = minha.isEmpty;
    return Padding(
      padding: widget.margem,
      child: Material(
        color: SnColors.surface2,
        borderRadius: BorderRadius.circular(SnRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(SnRadius.md),
          onTap: _salvando ? null : _escolher,
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(SnRadius.md),
              border: Border.all(
                  color: semEquipe ? SnColors.amber.withValues(alpha: 0.45) : SnColors.border),
            ),
            child: Row(children: [
              Icon(Icons.groups_2_rounded, size: 20, color: semEquipe ? SnColors.amber : SnColors.brand),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(lista.minhasEquipeIds.length > 1 ? 'MINHAS EQUIPES' : 'MINHA EQUIPE', style: SnText.label),
                  const SizedBox(height: 2),
                  Text(semEquipe ? 'Toque para escolher' : minha,
                      style: TextStyle(
                          color: semEquipe ? SnColors.amber : SnColors.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                ]),
              ),
              _salvando
                  ? const SizedBox(
                      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: SnColors.brand))
                  : const Icon(Icons.chevron_right_rounded, color: SnColors.textMuted),
            ]),
          ),
        ),
      ),
    );
  }
}
