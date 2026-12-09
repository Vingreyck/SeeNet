// lib/admin/equipes_admin.view.dart — Administração → Equipes (/admin/equipes)
//
// O admin monta as equipes (nome + quem faz parte). O técnico também pode
// escolher a dele em Meu perfil → Minha equipe — então ninguém precisa mapear
// todo mundo sozinho. As equipes viram o filtro do Dashboard e do Centro de
// Operações. Uma pessoa pode estar em mais de uma equipe.
import 'package:flutter/material.dart';
import '../design/sn_desktop.dart';
import '../services/equipes_service.dart';

class EquipesAdminView extends StatefulWidget {
  const EquipesAdminView({super.key});

  @override
  State<EquipesAdminView> createState() => _EquipesAdminViewState();
}

class _EquipesAdminViewState extends State<EquipesAdminView> {
  ListaEquipes? _lista;
  List<PessoaEquipe> _pessoas = [];
  bool _carregando = true;
  bool _indisponivel = false;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() => _carregando = true);
    final r = await Future.wait([EquipesService.carregar(), EquipesService.pessoas()]);
    if (!mounted) return;
    setState(() {
      _lista = r[0] as ListaEquipes?;
      _pessoas = (r[1] as List<PessoaEquipe>?) ?? const [];
      _indisponivel = _lista == null;
      _carregando = false;
    });
  }

  void _aviso(String texto, {bool erro = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(texto),
      backgroundColor: erro ? SnColors.red : SnColors.surface3,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _editar([Equipe? equipe]) async {
    final editor = _EditorEquipe(equipe: equipe, pessoas: _pessoas, equipes: _lista?.equipes ?? const []);
    final bool? salvou;
    if (SnDesktop.of(context)) {
      salvou = await showDialog<bool>(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: SnColors.surface,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(SnRadius.lg),
            side: const BorderSide(color: SnColors.borderStrong),
          ),
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520, maxHeight: 720), child: editor),
        ),
      );
    } else {
      salvou = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: SnColors.surface,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(SnRadius.xl))),
        builder: (ctx) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: SizedBox(height: MediaQuery.sizeOf(ctx).height * 0.88, child: SafeArea(top: false, child: editor)),
        ),
      );
    }
    if (salvou == true) {
      _aviso(equipe == null ? 'Equipe criada' : 'Equipe salva');
      _carregar();
    }
  }

  Future<void> _apagar(Equipe e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: SnColors.surface,
        title: Text('Apagar "${e.nome}"?', style: SnText.subtitle),
        content: Text(
          e.membros.isEmpty
              ? 'A equipe está vazia.'
              : 'As ${e.membros.length} pessoa(s) saem desta equipe (continuam nas outras). Ninguém é apagado do sistema.',
          style: SnText.body,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: SnColors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Apagar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final erro = await EquipesService.apagar(e.id);
    if (!mounted) return;
    if (erro != null) return _aviso(erro, erro: true);
    _aviso('Equipe apagada');
    _carregar();
  }

  List<PessoaEquipe> get _tecnicosSemEquipe =>
      _pessoas.where((p) => p.tipo == 'tecnico' && p.equipeIds.isEmpty).toList();

  // ── Conteúdo (igual no computador e no celular) ─────────────────────────
  Widget _conteudo({required bool desktop}) {
    if (_carregando && _lista == null && !_indisponivel) {
      return const Padding(
        padding: EdgeInsets.all(40),
        child: Center(child: CircularProgressIndicator(color: SnColors.brand, strokeWidth: 2.5)),
      );
    }
    if (_indisponivel) {
      return const SizedBox(
        height: 380,
        child: SnVazio(
          icone: Icons.cloud_off_rounded,
          cor: SnColors.amber,
          titulo: 'Equipes ainda não disponíveis',
          mensagem: 'O servidor ainda não foi atualizado com as equipes (ou está sem conexão). '
              'Depois da atualização, esta tela funciona sozinha.',
        ),
      );
    }
    final equipes = _lista!.equipes;
    final semEquipe = _tecnicosSemEquipe;
    final cartoes = <Widget>[
      for (final e in equipes) _cartaoEquipe(e),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SnAviso(
        icone: Icons.lightbulb_outline_rounded,
        cor: SnColors.cyan,
        titulo: 'Os técnicos também podem escolher',
        mensagem: 'No "Meu perfil", em "Minha equipe", cada um escolhe a sua. Aqui você monta ou corrige.',
      ),
      const SizedBox(height: SnSpace.x4),
      if (equipes.isEmpty)
        SizedBox(
          height: 300,
          child: SnVazio(
            icone: Icons.groups_2_outlined,
            titulo: 'Nenhuma equipe ainda',
            mensagem: 'Crie uma equipe (ex.: "Robson e Junior") e marque quem faz parte.',
            acao: SnBotao.primario('Nova equipe', icone: Icons.add_rounded, onTap: () => _editar()),
          ),
        )
      else if (desktop)
        Wrap(spacing: SnSpace.x4, runSpacing: SnSpace.x4, children: [
          for (final c in cartoes) SizedBox(width: 360, child: c),
        ])
      else
        ...[for (final c in cartoes) Padding(padding: const EdgeInsets.only(bottom: 10), child: c)],
      if (equipes.isNotEmpty && semEquipe.isNotEmpty) ...[
        const SizedBox(height: SnSpace.x5),
        _blocoSemEquipe(semEquipe),
      ],
    ]);
  }

  Widget _cartaoEquipe(Equipe e) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: BoxDecoration(
        color: SnColors.surface2,
        borderRadius: BorderRadius.circular(SnRadius.md),
        border: Border.all(color: SnColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: SnColors.brand.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(SnRadius.sm),
            ),
            child: const Icon(Icons.groups_2_rounded, size: 18, color: SnColors.brand),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(e.nome,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: SnColors.text, fontSize: 15, fontWeight: FontWeight.w700)),
              Text('${e.membros.length} pessoa${e.membros.length == 1 ? '' : 's'}', style: SnText.muted),
            ]),
          ),
          IconButton(
            tooltip: 'Editar',
            onPressed: () => _editar(e),
            icon: const Icon(Icons.edit_outlined, size: 18, color: SnColors.textMuted),
          ),
          IconButton(
            tooltip: 'Apagar',
            onPressed: () => _apagar(e),
            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: SnColors.textMuted),
          ),
        ]),
        const SizedBox(height: 10),
        if (e.membros.isEmpty)
          const Text('Ninguém nesta equipe ainda.', style: SnText.muted)
        else
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final m in e.membros) _chipPessoa(m.nome, m.tipo),
          ]),
      ]),
    );
  }

  Widget _chipPessoa(String nome, String tipo, {Color? cor}) {
    final c = cor ?? SnColors.cargo(tipo);
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
      decoration: BoxDecoration(
        color: SnColors.surface3,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: SnColors.border),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        SnAvatar(nome: nome, cor: c, tamanho: 22),
        const SizedBox(width: 6),
        Text(nome, style: const TextStyle(color: SnColors.text, fontSize: 12.5)),
      ]),
    );
  }

  Widget _blocoSemEquipe(List<PessoaEquipe> semEquipe) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: SnColors.amber.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(SnRadius.md),
        border: Border.all(color: SnColors.amber.withValues(alpha: 0.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.person_off_outlined, size: 18, color: SnColors.amber),
          const SizedBox(width: 8),
          Text('${semEquipe.length} técnico${semEquipe.length == 1 ? '' : 's'} sem equipe',
              style: const TextStyle(color: SnColors.text, fontSize: 14, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 4),
        const Text('Edite uma equipe pra incluir, ou peça pra eles escolherem no perfil.', style: SnText.muted),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final p in semEquipe) _chipPessoa(p.nome, p.tipo, cor: SnColors.amber),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (SnDesktop.of(context)) {
      return SnPage(
        eyebrow: 'ADMINISTRAÇÃO',
        titulo: 'Equipes',
        subtitulo: 'Quem trabalha com quem. Vira o filtro do Dashboard e do Centro de Operações.',
        acento: SnColors.admin,
        rolar: true,
        onVoltar: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
        acoes: [
          SnBotao('Atualizar', icone: Icons.refresh_rounded, carregando: _carregando, onTap: _carregar),
          if (!_indisponivel) SnBotao.primario('Nova equipe', icone: Icons.add_rounded, onTap: () => _editar()),
        ],
        child: _conteudo(desktop: true),
      );
    }
    return Scaffold(
      backgroundColor: SnColors.bg,
      appBar: AppBar(
        backgroundColor: SnColors.bg,
        foregroundColor: SnColors.text,
        elevation: 0,
        title: const Text('Equipes', style: SnText.subtitle),
        actions: [
          IconButton(
            tooltip: 'Atualizar',
            onPressed: _carregar,
            icon: const Icon(Icons.refresh_rounded, color: SnColors.textMuted),
          ),
        ],
      ),
      floatingActionButton: _indisponivel
          ? null
          : FloatingActionButton.extended(
              backgroundColor: SnColors.brand,
              foregroundColor: Colors.black,
              onPressed: () => _editar(),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Nova equipe', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
      body: RefreshIndicator(
        color: SnColors.brand,
        onRefresh: _carregar,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [_conteudo(desktop: false)],
        ),
      ),
    );
  }
}

/// Criar / editar uma equipe: nome + quem faz parte.
class _EditorEquipe extends StatefulWidget {
  final Equipe? equipe;
  final List<PessoaEquipe> pessoas;
  final List<Equipe> equipes;
  const _EditorEquipe({required this.equipe, required this.pessoas, required this.equipes});

  @override
  State<_EditorEquipe> createState() => _EditorEquipeState();
}

class _EditorEquipeState extends State<_EditorEquipe> {
  late final TextEditingController _nome = TextEditingController(text: widget.equipe?.nome ?? '');
  final TextEditingController _busca = TextEditingController();
  late final Set<String> _marcados = {...?widget.equipe?.membros.map((m) => m.id)};
  bool _salvando = false;
  String? _erro;

  @override
  void dispose() {
    _nome.dispose();
    _busca.dispose();
    super.dispose();
  }

  String _semAcento(String s) {
    const de = 'áàâãäéèêëíìîïóòôõöúùûüçÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ';
    const para = 'aaaaaeeeeiiiiooooouuuucAAAAAEEEEIIIIOOOOOUUUUC';
    final b = StringBuffer();
    for (final ch in s.split('')) {
      final i = de.indexOf(ch);
      b.write(i >= 0 ? para[i] : ch);
    }
    return b.toString().toLowerCase();
  }

  Future<void> _salvar() async {
    final nome = _nome.text.trim();
    if (nome.length < 2) {
      setState(() => _erro = 'Dê um nome pra equipe (ex.: "Robson e Junior").');
      return;
    }
    setState(() {
      _salvando = true;
      _erro = null;
    });
    final membros = _marcados.toList();
    final erro = widget.equipe == null
        ? await EquipesService.criar(nome, membros)
        : await EquipesService.editar(widget.equipe!.id, nome: nome, membros: membros);
    if (!mounted) return;
    if (erro != null) {
      setState(() {
        _salvando = false;
        _erro = erro;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final q = _semAcento(_busca.text.trim());
    final nomeEquipe = {for (final e in widget.equipes) e.id: e.nome};
    // Técnicos primeiro (são eles que vão pra campo), depois os outros cargos.
    final lista = widget.pessoas.where((p) => q.isEmpty || _semAcento(p.nome).contains(q)).toList()
      ..sort((a, b) {
        final ta = a.tipo == 'tecnico' ? 0 : 1;
        final tb = b.tipo == 'tecnico' ? 0 : 1;
        return ta != tb ? ta.compareTo(tb) : _semAcento(a.nome).compareTo(_semAcento(b.nome));
      });

    InputDecoration deco(String dica, {IconData? icone}) => InputDecoration(
          hintText: dica,
          hintStyle: const TextStyle(color: SnColors.textFaint),
          prefixIcon: icone == null ? null : Icon(icone, size: 18, color: SnColors.textMuted),
          isDense: true,
          filled: true,
          fillColor: SnColors.surface2,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: SnColors.border)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: SnColors.brand.withValues(alpha: 0.6))),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 12, 8),
        child: Row(children: [
          Expanded(
            child: Text(widget.equipe == null ? 'Nova equipe' : 'Editar equipe', style: SnText.subtitle),
          ),
          IconButton(
            tooltip: 'Fechar',
            onPressed: () => Navigator.of(context).pop(false),
            icon: const Icon(Icons.close_rounded, color: SnColors.textMuted, size: 20),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
        child: TextField(
          controller: _nome,
          maxLength: 60,
          style: const TextStyle(color: SnColors.text),
          cursorColor: SnColors.brand,
          decoration: deco('Nome da equipe (ex.: Robson e Junior)', icone: Icons.groups_2_outlined)
              .copyWith(counterText: ''),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
        child: Row(children: [
          Text('QUEM FAZ PARTE · ${_marcados.length}', style: SnText.label),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
        child: TextField(
          controller: _busca,
          onChanged: (_) => setState(() {}),
          style: const TextStyle(color: SnColors.text, fontSize: 13.5),
          cursorColor: SnColors.brand,
          decoration: deco('Buscar pessoa…', icone: Icons.search_rounded),
        ),
      ),
      Expanded(
        child: lista.isEmpty
            ? const Center(child: Text('Ninguém com esse nome', style: SnText.muted))
            : ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: lista.length,
                itemBuilder: (_, i) {
                  final p = lista[i];
                  final marcado = _marcados.contains(p.id);
                  // Pode estar em várias: mostra as OUTRAS (ela continua nelas).
                  final outras = [
                    for (final id in p.equipeIds)
                      if (id != widget.equipe?.id && nomeEquipe[id] != null) nomeEquipe[id]!,
                  ];
                  final outra = outras.isEmpty ? null : outras.join(', ');
                  return CheckboxListTile(
                    value: marcado,
                    dense: true,
                    activeColor: SnColors.brand,
                    checkColor: Colors.black,
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (v) => setState(() => v == true ? _marcados.add(p.id) : _marcados.remove(p.id)),
                    title: Text(p.nome, style: const TextStyle(color: SnColors.text, fontSize: 14)),
                    subtitle: Text(
                      [
                        SnColors.cargoLabel(p.tipo),
                        if (outra != null) marcado ? 'também em: $outra' : 'está em: $outra',
                      ].join(' · '),
                      style: const TextStyle(color: SnColors.textMuted, fontSize: 11.5),
                    ),
                  );
                },
              ),
      ),
      if (_erro != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
          child: Text(_erro!, style: const TextStyle(color: SnColors.red, fontSize: 12.5)),
        ),
      const Divider(height: 18, color: SnColors.border),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(
            onPressed: _salvando ? null : () => Navigator.of(context).pop(false),
            child: const Text('Cancelar', style: TextStyle(color: SnColors.textMuted)),
          ),
          const SizedBox(width: 8),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: SnColors.brand, foregroundColor: Colors.black),
            onPressed: _salvando ? null : _salvar,
            child: _salvando
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                : const Text('Salvar', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ]),
      ),
    ]);
  }
}
