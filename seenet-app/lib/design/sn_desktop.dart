// lib/design/sn_desktop.dart
//
// 🖥️ Peças de PÁGINA do modo computador (web com janela larga).
//
// Estudo que guiou (dez/2026): Linear (L invertido, lista + detalhe, Ctrl+K),
// Vercel Geist (espaçamento em múltiplos de 4, raios 8/12, números tabulares,
// títulos com tracking negativo), Stripe (cabeçalho → filtros → tabela →
// painel de detalhe), Material 3 (layouts canônicos: lista-detalhe e painel
// de apoio 70/30), dispatch boards de field service (fila + detalhe + mapa) e
// boas práticas de tabela (hover na linha, ordenação visível, "limpar
// filtros" visível, nada escondido só no hover) e de estados vazios/carregando
// (esqueleto com o formato final, vazio sempre com próximo passo).
//
// Regra de ouro: NADA daqui aparece no celular. Cada tela pergunta
// `SnDesktop.of(context)` e só monta o layout de computador quando é true —
// o que só acontece dentro da moldura (DesktopShell).
import 'package:flutter/material.dart';
import 'sn_tokens.dart';
import 'sn_effects.dart';

// Quem importa as peças de página já leva as cores e os efeitos junto.
export 'sn_tokens.dart';
export 'sn_effects.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Escopo: "esta tela está dentro da moldura de computador?"
// ─────────────────────────────────────────────────────────────────────────────
class SnDesktop extends InheritedWidget {
  const SnDesktop({super.key, required super.child});

  /// true só dentro da moldura de computador. A largura da janela NÃO serve
  /// pra decidir isso (a moldura ocupa parte dela), por isso o escopo.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SnDesktop>() != null;

  @override
  bool updateShouldNotify(SnDesktop oldWidget) => false;
}

/// Espaçamentos (base 4px, como o Geist).
class SnSpace {
  SnSpace._();
  static const x1 = 4.0;
  static const x2 = 8.0;
  static const x3 = 12.0;
  static const x4 = 16.0;
  static const x5 = 20.0;
  static const x6 = 24.0;
  static const x8 = 32.0;
  static const x10 = 40.0;
}

// ─────────────────────────────────────────────────────────────────────────────
// SnPage — esqueleto de toda página: cabeçalho, barra de ferramentas e corpo
// ─────────────────────────────────────────────────────────────────────────────
class SnPage extends StatelessWidget {
  /// Rótulo pequeno acima do título (ex.: "SEGURANÇA"). Opcional.
  final String? eyebrow;
  final String titulo;
  final String? subtitulo;

  /// Botões à direita do título (ação principal por último).
  final List<Widget> acoes;

  /// Linha logo abaixo do cabeçalho: abas, busca, filtros.
  final Widget? toolbar;

  /// Conteúdo. Se [rolar] = false ele recebe a altura que sobrar (use pra
  /// tabelas/listas que rolam sozinhas e pra layouts lista + detalhe).
  final Widget child;
  final bool rolar;

  /// Largura máxima do conteúdo (null = ocupa tudo).
  final double? larguraMax;

  /// Acento de cor do brilho no topo (padrão: verde da marca).
  final Color acento;

  /// Telas "filhas" (abertas por cima de outra) mostram "← Voltar".
  final VoidCallback? onVoltar;
  final String textoVoltar;

  const SnPage({
    super.key,
    required this.titulo,
    required this.child,
    this.eyebrow,
    this.subtitulo,
    this.acoes = const [],
    this.toolbar,
    this.rolar = false,
    this.larguraMax = 1480,
    this.acento = SnColors.brand,
    this.onVoltar,
    this.textoVoltar = 'Voltar',
  });

  @override
  Widget build(BuildContext context) {
    final cabecalho = SnPageHeader(
      eyebrow: eyebrow,
      titulo: titulo,
      subtitulo: subtitulo,
      acoes: acoes,
      onVoltar: onVoltar,
      textoVoltar: textoVoltar,
    );

    Widget limitar(Widget w) => larguraMax == null
        ? w
        : Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(constraints: BoxConstraints(maxWidth: larguraMax!), child: w),
          );

    final Widget corpo;
    if (rolar) {
      corpo = SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(SnSpace.x8, 0, SnSpace.x8, SnSpace.x10),
        child: limitar(Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            cabecalho,
            if (toolbar != null) ...[toolbar!, const SizedBox(height: SnSpace.x5)],
            child,
          ],
        )),
      );
    } else {
      corpo = Padding(
        padding: const EdgeInsets.fromLTRB(SnSpace.x8, 0, SnSpace.x8, SnSpace.x6),
        child: limitar(Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            cabecalho,
            if (toolbar != null) ...[toolbar!, const SizedBox(height: SnSpace.x4)],
            Expanded(child: child),
          ],
        )),
      );
    }

    // Scaffold (e não só Material): sem ele os avisos de rodapé
    // (ScaffoldMessenger/SnackBar) ficariam escondidos na tela de baixo.
    return Scaffold(
      backgroundColor: SnColors.bg,
      body: Stack(children: [
        // Brilho suave no topo (dá profundidade sem "sujar" o conteúdo)
        Positioned(
          top: -220,
          left: 0,
          right: 0,
          height: 440,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.55, 0),
                  radius: 1.1,
                  colors: [acento.withValues(alpha: 0.07), acento.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(child: corpo),
      ]),
    );
  }
}

class SnPageHeader extends StatelessWidget {
  final String? eyebrow;
  final String titulo;
  final String? subtitulo;
  final List<Widget> acoes;
  final VoidCallback? onVoltar;
  final String textoVoltar;
  const SnPageHeader({
    super.key,
    required this.titulo,
    this.eyebrow,
    this.subtitulo,
    this.acoes = const [],
    this.onVoltar,
    this.textoVoltar = 'Voltar',
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: SnSpace.x6, bottom: SnSpace.x5),
      child: SnFadeSlideIn(
        duracao: SnMotion.base,
        deslocamento: 8,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (onVoltar != null) ...[
                    _LinkVoltar(texto: textoVoltar, onTap: onVoltar!),
                    const SizedBox(height: 10),
                  ],
                  if (eyebrow != null) ...[
                    Text(eyebrow!.toUpperCase(), style: SnText.label.copyWith(color: SnColors.textFaint)),
                    const SizedBox(height: 6),
                  ],
                  Text(titulo,
                      style: const TextStyle(
                          color: SnColors.text,
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.9,
                          height: 1.1)),
                  if (subtitulo != null) ...[
                    const SizedBox(height: 6),
                    Text(subtitulo!, style: SnText.muted.copyWith(fontSize: 13.5)),
                  ],
                ],
              ),
            ),
            if (acoes.isNotEmpty) ...[
              const SizedBox(width: SnSpace.x4),
              Wrap(spacing: SnSpace.x2, runSpacing: SnSpace.x2, children: acoes),
            ],
          ],
        ),
      ),
    );
  }
}

class _LinkVoltar extends StatefulWidget {
  final String texto;
  final VoidCallback onTap;
  const _LinkVoltar({required this.texto, required this.onTap});

  @override
  State<_LinkVoltar> createState() => _LinkVoltarState();
}

class _LinkVoltarState extends State<_LinkVoltar> {
  bool _h = false;
  @override
  Widget build(BuildContext context) {
    final cor = _h ? SnColors.text : SnColors.textMuted;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _h = true),
      onExit: (_) => setState(() => _h = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AnimatedSlide(
            duration: SnMotion.fast,
            offset: Offset(_h ? -0.15 : 0, 0),
            child: Icon(Icons.arrow_back_rounded, size: 15, color: cor),
          ),
          const SizedBox(width: 6),
          Text(widget.texto, style: TextStyle(color: cor, fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Botões
// ─────────────────────────────────────────────────────────────────────────────
enum SnBotaoTipo { primario, secundario, fantasma, perigo }

class SnBotao extends StatefulWidget {
  final String texto;
  final IconData? icone;
  final VoidCallback? onTap;
  final SnBotaoTipo tipo;
  final bool carregando;
  final String? dica;
  final Color? cor; // só pro primário (padrão: verde da marca)
  const SnBotao(
    this.texto, {
    super.key,
    this.icone,
    this.onTap,
    this.tipo = SnBotaoTipo.secundario,
    this.carregando = false,
    this.dica,
    this.cor,
  });

  const SnBotao.primario(this.texto, {super.key, this.icone, this.onTap, this.carregando = false, this.dica, this.cor})
      : tipo = SnBotaoTipo.primario;

  const SnBotao.fantasma(this.texto, {super.key, this.icone, this.onTap, this.carregando = false, this.dica})
      : tipo = SnBotaoTipo.fantasma,
        cor = null;

  @override
  State<SnBotao> createState() => _SnBotaoState();
}

class _SnBotaoState extends State<SnBotao> {
  bool _h = false;

  @override
  Widget build(BuildContext context) {
    final ativo = widget.onTap != null && !widget.carregando;
    final corBase = widget.cor ?? SnColors.brand;
    Color fundo;
    Color texto;
    Color borda;
    switch (widget.tipo) {
      case SnBotaoTipo.primario:
        fundo = _h ? Color.lerp(corBase, Colors.white, 0.12)! : corBase;
        texto = const Color(0xFF04110A);
        borda = Colors.transparent;
        break;
      case SnBotaoTipo.secundario:
        fundo = _h ? SnColors.surface3 : SnColors.surface2;
        texto = SnColors.text;
        borda = _h ? SnColors.borderStrong : SnColors.border;
        break;
      case SnBotaoTipo.fantasma:
        fundo = _h ? Colors.white.withValues(alpha: 0.05) : Colors.transparent;
        texto = _h ? SnColors.text : SnColors.textMuted;
        borda = Colors.transparent;
        break;
      case SnBotaoTipo.perigo:
        fundo = _h ? SnColors.red.withValues(alpha: 0.18) : SnColors.red.withValues(alpha: 0.10);
        texto = SnColors.red;
        borda = SnColors.red.withValues(alpha: 0.35);
        break;
    }

    final b = MouseRegion(
      cursor: ativo ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _h = true),
      onExit: (_) => setState(() => _h = false),
      child: GestureDetector(
        onTap: ativo ? widget.onTap : null,
        child: AnimatedOpacity(
          duration: SnMotion.fast,
          opacity: ativo || widget.carregando ? 1 : 0.45,
          child: AnimatedContainer(
            duration: SnMotion.fast,
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: fundo,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borda),
              boxShadow: widget.tipo == SnBotaoTipo.primario && _h
                  ? [BoxShadow(color: corBase.withValues(alpha: 0.35), blurRadius: 18, offset: const Offset(0, 4))]
                  : null,
            ),
            child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              if (widget.carregando)
                SizedBox(
                    width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: texto))
              else if (widget.icone != null)
                Icon(widget.icone, size: 16, color: texto),
              if ((widget.carregando || widget.icone != null) && widget.texto.isNotEmpty) const SizedBox(width: 8),
              if (widget.texto.isNotEmpty)
                Text(widget.texto,
                    style: TextStyle(color: texto, fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: -0.1)),
            ]),
          ),
        ),
      ),
    );
    return widget.dica != null ? Tooltip(message: widget.dica!, child: b) : b;
  }
}

/// Botão só com ícone (ações de linha, fechar painel…).
class SnIconButton extends StatefulWidget {
  final IconData icone;
  final VoidCallback? onTap;
  final String? dica;
  final Color? cor;
  final double tamanho;
  const SnIconButton(this.icone, {super.key, this.onTap, this.dica, this.cor, this.tamanho = 32});

  @override
  State<SnIconButton> createState() => _SnIconButtonState();
}

class _SnIconButtonState extends State<SnIconButton> {
  bool _h = false;
  @override
  Widget build(BuildContext context) {
    final cor = widget.cor ?? SnColors.textMuted;
    final b = MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _h = true),
      onExit: (_) => setState(() => _h = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: SnMotion.fast,
          width: widget.tamanho,
          height: widget.tamanho,
          decoration: BoxDecoration(
            color: _h ? Colors.white.withValues(alpha: 0.06) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(widget.icone, size: widget.tamanho * 0.52, color: _h ? SnColors.text : cor),
        ),
      ),
    );
    return widget.dica != null ? Tooltip(message: widget.dica!, child: b) : b;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Abas segmentadas (com contagem) — substituem TabBar/cartões-aba no PC
// ─────────────────────────────────────────────────────────────────────────────
class SnSegmento {
  final String rotulo;
  final int? contagem;
  final Color cor;
  final IconData? icone;
  const SnSegmento(this.rotulo, {this.contagem, this.cor = SnColors.brand, this.icone});
}

class SnSegmentos extends StatelessWidget {
  final List<SnSegmento> itens;
  final int selecionado;
  final ValueChanged<int> onChanged;
  const SnSegmentos({super.key, required this.itens, required this.selecionado, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: SnColors.surface,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: SnColors.border),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (int i = 0; i < itens.length; i++) _seg(i),
      ]),
    );
  }

  Widget _seg(int i) {
    final it = itens[i];
    final sel = i == selecionado;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => onChanged(i),
        child: AnimatedContainer(
          duration: SnMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: sel ? SnColors.surface3 : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: sel ? SnColors.borderStrong : Colors.transparent),
            boxShadow: sel
                ? [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 8, offset: const Offset(0, 2))]
                : null,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (it.icone != null) ...[
              Icon(it.icone, size: 14, color: sel ? it.cor : SnColors.textMuted),
              const SizedBox(width: 6),
            ] else ...[
              AnimatedContainer(
                duration: SnMotion.fast,
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                    color: sel ? it.cor : it.cor.withValues(alpha: 0.45), shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
            ],
            Text(it.rotulo,
                style: TextStyle(
                    color: sel ? SnColors.text : SnColors.textMuted,
                    fontSize: 12.5,
                    fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
            if (it.contagem != null) ...[
              const SizedBox(width: 7),
              Text('${it.contagem}',
                  style: SnText.mono.copyWith(fontSize: 11.5, color: sel ? it.cor : SnColors.textFaint)),
            ],
          ]),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Campo de busca
// ─────────────────────────────────────────────────────────────────────────────
class SnBusca extends StatefulWidget {
  final TextEditingController? controller;
  final String dica;
  final ValueChanged<String>? onChanged;
  final double largura;
  const SnBusca({super.key, this.controller, this.dica = 'Buscar…', this.onChanged, this.largura = 300});

  @override
  State<SnBusca> createState() => _SnBuscaState();
}

class _SnBuscaState extends State<SnBusca> {
  late final TextEditingController _c = widget.controller ?? TextEditingController();
  final _foco = FocusNode();

  @override
  void initState() {
    super.initState();
    _foco.addListener(() => setState(() {}));
    _c.addListener(_mudou);
  }

  void _mudou() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c.removeListener(_mudou);
    if (widget.controller == null) _c.dispose();
    _foco.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final focado = _foco.hasFocus;
    return AnimatedContainer(
      duration: SnMotion.fast,
      width: widget.largura,
      height: 36,
      decoration: BoxDecoration(
        color: SnColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: focado ? SnColors.brand.withValues(alpha: 0.5) : SnColors.border),
        boxShadow: focado ? [BoxShadow(color: SnColors.brand.withValues(alpha: 0.10), blurRadius: 0, spreadRadius: 3)] : null,
      ),
      child: Row(children: [
        const SizedBox(width: 10),
        Icon(Icons.search_rounded, size: 16, color: focado ? SnColors.text : SnColors.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _c,
            focusNode: _foco,
            onChanged: widget.onChanged,
            style: const TextStyle(color: SnColors.text, fontSize: 13),
            cursorColor: SnColors.brand,
            decoration: InputDecoration(
              isDense: true,
              hintText: widget.dica,
              hintStyle: const TextStyle(color: SnColors.textFaint, fontSize: 13),
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
            ),
          ),
        ),
        if (_c.text.isNotEmpty)
          SnIconButton(Icons.close_rounded, tamanho: 26, dica: 'Limpar', onTap: () {
            _c.clear();
            widget.onChanged?.call('');
          }),
        const SizedBox(width: 6),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Badge (pílula de status)
// ─────────────────────────────────────────────────────────────────────────────
class SnBadge extends StatelessWidget {
  final String texto;
  final Color cor;
  final IconData? icone;
  final bool ponto;
  const SnBadge(this.texto, {super.key, this.cor = SnColors.textMuted, this.icone, this.ponto = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cor.withValues(alpha: 0.30)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icone != null) ...[
          Icon(icone, size: 12, color: cor),
          const SizedBox(width: 4),
        ] else if (ponto) ...[
          Container(width: 6, height: 6, decoration: BoxDecoration(color: cor, shape: BoxShape.circle)),
          const SizedBox(width: 5),
        ],
        Text(texto,
            style: TextStyle(color: cor, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.1)),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Avatar com iniciais (cor do cargo)
// ─────────────────────────────────────────────────────────────────────────────
class SnAvatar extends StatelessWidget {
  final String nome;
  final Color cor;
  final double tamanho;
  const SnAvatar({super.key, required this.nome, this.cor = SnColors.brand, this.tamanho = 32});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: tamanho,
      height: tamanho,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cor.withValues(alpha: 0.30), cor.withValues(alpha: 0.08)],
        ),
        border: Border.all(color: cor.withValues(alpha: 0.55), width: 1.2),
      ),
      alignment: Alignment.center,
      child: Text(snIniciais(nome),
          style: TextStyle(color: cor, fontSize: tamanho * 0.36, fontWeight: FontWeight.w800)),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Seção (cartão com título) — o "bloco" padrão das páginas
// ─────────────────────────────────────────────────────────────────────────────
class SnSecao extends StatelessWidget {
  final String? titulo;
  final String? subtitulo;
  final IconData? icone;
  final Color corIcone;
  final List<Widget> acoes;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool expandir; // corpo ocupa a altura que sobrar (pra listas que rolam)
  const SnSecao({
    super.key,
    required this.child,
    this.titulo,
    this.subtitulo,
    this.icone,
    this.corIcone = SnColors.brand,
    this.acoes = const [],
    this.padding = const EdgeInsets.all(SnSpace.x5),
    this.expandir = false,
  });

  @override
  Widget build(BuildContext context) {
    final temCabecalho = titulo != null || acoes.isNotEmpty;
    final cab = temCabecalho
        ? Padding(
            padding: const EdgeInsets.fromLTRB(SnSpace.x5, SnSpace.x4, SnSpace.x4, 0),
            child: Row(children: [
              if (icone != null) ...[
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: corIcone.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(SnRadius.sm),
                  ),
                  child: Icon(icone, size: 15, color: corIcone),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (titulo != null) Text(titulo!, style: SnText.subtitle.copyWith(fontSize: 14)),
                  if (subtitulo != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitulo!, style: SnText.muted.copyWith(fontSize: 12)),
                  ],
                ]),
              ),
              ...acoes,
            ]),
          )
        : null;

    return Container(
      decoration: BoxDecoration(
        color: SnColors.surface,
        borderRadius: BorderRadius.circular(SnRadius.lg),
        border: Border.all(color: SnColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(SnRadius.lg),
        child: Column(
          mainAxisSize: expandir ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (cab != null) cab,
            if (expandir)
              Expanded(child: Padding(padding: padding, child: child))
            else
              Padding(padding: padding, child: child),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Linha chave → valor (painéis de detalhe)
// ─────────────────────────────────────────────────────────────────────────────
class SnInfoLinha extends StatelessWidget {
  final IconData? icone;
  final String rotulo;
  final String? valor;
  final Widget? valorWidget;
  final Color? corValor;
  const SnInfoLinha({super.key, required this.rotulo, this.valor, this.valorWidget, this.icone, this.corValor});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (icone != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icone, size: 15, color: SnColors.textFaint),
          ),
          const SizedBox(width: 10),
        ],
        SizedBox(
          width: 108,
          child: Text(rotulo, style: SnText.muted.copyWith(fontSize: 12.5)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: valorWidget ??
              SelectableText(
                (valor == null || valor!.trim().isEmpty) ? '—' : valor!,
                style: TextStyle(color: corValor ?? SnColors.text, fontSize: 13, height: 1.4),
              ),
        ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Estado vazio (sempre com um próximo passo, se houver)
// ─────────────────────────────────────────────────────────────────────────────
class SnVazio extends StatelessWidget {
  final IconData icone;
  final String titulo;
  final String? mensagem;
  final Widget? acao;
  final Color cor;
  const SnVazio({
    super.key,
    required this.icone,
    required this.titulo,
    this.mensagem,
    this.acao,
    this.cor = SnColors.brand,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(SnSpace.x8),
        child: SnFadeSlideIn(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [cor.withValues(alpha: 0.16), cor.withValues(alpha: 0.02)]),
                border: Border.all(color: cor.withValues(alpha: 0.22)),
              ),
              child: Icon(icone, size: 30, color: cor.withValues(alpha: 0.85)),
            ),
            const SizedBox(height: SnSpace.x4),
            Text(titulo, style: SnText.subtitle, textAlign: TextAlign.center),
            if (mensagem != null) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Text(mensagem!, style: SnText.muted, textAlign: TextAlign.center),
              ),
            ],
            if (acao != null) ...[const SizedBox(height: SnSpace.x5), acao!],
          ]),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Esqueleto (com o formato final, brilho suave)
// ─────────────────────────────────────────────────────────────────────────────
class SnSkeleton extends StatefulWidget {
  final double largura;
  final double altura;
  final double raio;
  const SnSkeleton({super.key, this.largura = double.infinity, this.altura = 12, this.raio = 6});

  @override
  State<SnSkeleton> createState() => _SnSkeletonState();
}

class _SnSkeletonState extends State<SnSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        final t = _c.value;
        return Container(
          width: widget.largura,
          height: widget.altura,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.raio),
            gradient: LinearGradient(
              begin: Alignment(-1.5 + t * 3, 0),
              end: Alignment(-0.5 + t * 3, 0),
              colors: const [SnColors.surface2, SnColors.surface3, SnColors.surface2],
            ),
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tabela de dados — cabeçalho fixo, hover, seleção, ordenação visível
// ─────────────────────────────────────────────────────────────────────────────
class SnColuna<T> {
  final String titulo;

  /// Largura fixa. Sem ela a coluna divide o espaço pelo [flex].
  final double? largura;
  final int flex;
  final bool numerica;
  final Widget Function(T item) celula;

  /// Se vier, a coluna fica ordenável (clique no título).
  final Comparable Function(T item)? ordenarPor;

  /// Coluna "de apoio": some sozinha quando falta largura (ex.: painel de
  /// detalhe aberto ao lado). As colunas principais nunca somem.
  final bool opcional;

  const SnColuna({
    required this.titulo,
    required this.celula,
    this.largura,
    this.flex = 1,
    this.numerica = false,
    this.ordenarPor,
    this.opcional = false,
  });
}

class SnTabela<T> extends StatefulWidget {
  final List<T> itens;
  final List<SnColuna<T>> colunas;
  final ValueChanged<T>? onTap;
  final bool Function(T item)? selecionado;
  final Widget? vazio;
  final bool carregando;
  final double alturaLinha;

  /// Barra de cor à esquerda da linha (ex.: prioridade). Opcional.
  final Color? Function(T item)? corLateral;

  /// Ações no fim da linha (sempre visíveis — nada escondido só no hover).
  final Widget Function(T item)? acoes;
  final double larguraAcoes;

  /// Rodapé (ex.: "12 itens").
  final String Function(int total)? rodape;

  const SnTabela({
    super.key,
    required this.itens,
    required this.colunas,
    this.onTap,
    this.selecionado,
    this.vazio,
    this.carregando = false,
    this.alturaLinha = 56,
    this.corLateral,
    this.acoes,
    this.larguraAcoes = 96,
    this.rodape,
  });

  @override
  State<SnTabela<T>> createState() => _SnTabelaState<T>();
}

class _SnTabelaState<T> extends State<SnTabela<T>> {
  int? _ordemCol;
  bool _asc = true;

  List<T> get _ordenados {
    if (_ordemCol == null) return widget.itens;
    final f = widget.colunas[_ordemCol!].ordenarPor;
    if (f == null) return widget.itens;
    final l = [...widget.itens];
    l.sort((a, b) {
      final r = f(a).compareTo(f(b));
      return _asc ? r : -r;
    });
    return l;
  }

  Widget _celula(SnColuna<T> c, Widget filho) {
    final alinhado = Align(alignment: c.numerica ? Alignment.centerRight : Alignment.centerLeft, child: filho);
    if (c.largura != null) return SizedBox(width: c.largura, child: alinhado);
    return Expanded(flex: c.flex, child: alinhado);
  }

  /// Largura mínima de uma coluna flexível — abaixo disso o texto vira "…".
  static const double _minFlex = 120;

  double _larguraNecessaria(List<int> vis) {
    var w = SnSpace.x5 * 2 + (widget.acoes != null ? widget.larguraAcoes : 0);
    for (int k = 0; k < vis.length; k++) {
      final c = widget.colunas[vis[k]];
      w += c.largura ?? _minFlex;
      if (k < vis.length - 1) w += SnSpace.x4;
    }
    return w;
  }

  /// Índices das colunas que cabem: tira as "opcionais" (da direita pra
  /// esquerda) até caber. As principais ficam sempre.
  List<int> _visiveis(double largura) {
    final vis = [for (int i = 0; i < widget.colunas.length; i++) i];
    for (int i = widget.colunas.length - 1; i >= 0 && _larguraNecessaria(vis) > largura; i--) {
      if (widget.colunas[i].opcional) vis.remove(i);
    }
    return vis;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final vis = _visiveis(c.maxWidth);
      final precisa = _larguraNecessaria(vis);
      final tabela = _tabela(vis);
      if (precisa <= c.maxWidth || !c.maxWidth.isFinite) return tabela;
      // Ainda não coube: rola de lado em vez de espremer a 1ª coluna a zero.
      return Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: precisa, height: c.maxHeight, child: tabela),
        ),
      );
    });
  }

  Widget _tabela(List<int> vis) {
    final itens = _ordenados;
    final cols = [for (final i in vis) widget.colunas[i]];
    return Container(
      decoration: BoxDecoration(
        color: SnColors.surface,
        borderRadius: BorderRadius.circular(SnRadius.lg),
        border: Border.all(color: SnColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(SnRadius.lg),
        child: Column(children: [
          // Cabeçalho
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: SnSpace.x5),
            decoration: const BoxDecoration(
              color: Color(0xFF0B0E12),
              border: Border(bottom: BorderSide(color: SnColors.border)),
            ),
            child: Row(children: [
              for (int k = 0; k < vis.length; k++) ...[
                _celula(widget.colunas[vis[k]], _cabecalho(vis[k])),
                if (k < vis.length - 1) const SizedBox(width: SnSpace.x4),
              ],
              if (widget.acoes != null) SizedBox(width: widget.larguraAcoes),
            ]),
          ),
          Expanded(
            child: widget.carregando
                ? _esqueleto(cols)
                : itens.isEmpty
                    ? (widget.vazio ?? const SnVazio(icone: Icons.inbox_outlined, titulo: 'Nada por aqui'))
                    : ListView.builder(
                        padding: EdgeInsets.zero,
                        itemCount: itens.length,
                        itemBuilder: (_, i) => _SnLinha<T>(
                          item: itens[i],
                          colunas: cols,
                          altura: widget.alturaLinha,
                          celula: _celula,
                          onTap: widget.onTap,
                          selecionado: widget.selecionado?.call(itens[i]) ?? false,
                          corLateral: widget.corLateral?.call(itens[i]),
                          acoes: widget.acoes,
                          larguraAcoes: widget.larguraAcoes,
                          ultima: i == itens.length - 1,
                        ),
                      ),
          ),
          if (widget.rodape != null && !widget.carregando && itens.isNotEmpty)
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: SnSpace.x5),
              alignment: Alignment.centerLeft,
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: SnColors.border))),
              child: Text(widget.rodape!(itens.length), style: SnText.muted.copyWith(fontSize: 12)),
            ),
        ]),
      ),
    );
  }

  Widget _cabecalho(int i) {
    final c = widget.colunas[i];
    final ord = c.ordenarPor != null;
    final ativo = _ordemCol == i;
    final txt = Text(c.titulo.toUpperCase(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: SnText.label.copyWith(
            fontSize: 10.5, color: ativo ? SnColors.text : SnColors.textFaint, letterSpacing: 0.9));
    if (!ord) return txt;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => setState(() {
          if (_ordemCol == i) {
            if (!_asc) {
              _ordemCol = null; // 3º clique volta à ordem original
              _asc = true;
            } else {
              _asc = false;
            }
          } else {
            _ordemCol = i;
            _asc = true;
          }
        }),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: txt),
          const SizedBox(width: 3),
          Icon(
            ativo ? (_asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded) : Icons.unfold_more_rounded,
            size: 12,
            color: ativo ? SnColors.brand : SnColors.textFaint,
          ),
        ]),
      ),
    );
  }

  Widget _esqueleto(List<SnColuna<T>> cols) {
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: 8,
      itemBuilder: (_, i) => Container(
        height: widget.alturaLinha,
        padding: const EdgeInsets.symmetric(horizontal: SnSpace.x5),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: SnColors.border))),
        child: Row(children: [
          for (int c = 0; c < cols.length; c++) ...[
            _celula(
                cols[c],
                SnSkeleton(
                    largura: c == 0 ? 120 : (c.isEven ? 90 : 140) * (1 - (i % 3) * 0.12), altura: 10)),
            if (c < cols.length - 1) const SizedBox(width: SnSpace.x4),
          ],
        ]),
      ),
    );
  }
}

class _SnLinha<T> extends StatefulWidget {
  final T item;
  final List<SnColuna<T>> colunas;
  final double altura;
  final Widget Function(SnColuna<T>, Widget) celula;
  final ValueChanged<T>? onTap;
  final bool selecionado;
  final Color? corLateral;
  final Widget Function(T item)? acoes;
  final double larguraAcoes;
  final bool ultima;
  const _SnLinha({
    required this.item,
    required this.colunas,
    required this.altura,
    required this.celula,
    required this.onTap,
    required this.selecionado,
    required this.corLateral,
    required this.acoes,
    required this.larguraAcoes,
    required this.ultima,
  });

  @override
  State<_SnLinha<T>> createState() => _SnLinhaState<T>();
}

class _SnLinhaState<T> extends State<_SnLinha<T>> {
  bool _h = false;

  @override
  Widget build(BuildContext context) {
    final sel = widget.selecionado;
    return MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _h = true),
      onExit: (_) => setState(() => _h = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap == null ? null : () => widget.onTap!(widget.item),
        child: AnimatedContainer(
          duration: SnMotion.instant,
          height: widget.altura,
          decoration: BoxDecoration(
            color: sel
                ? SnColors.brand.withValues(alpha: 0.06)
                : (_h ? Colors.white.withValues(alpha: 0.025) : Colors.transparent),
            border: widget.ultima ? null : const Border(bottom: BorderSide(color: SnColors.border)),
          ),
          child: Stack(children: [
            if (sel || widget.corLateral != null)
              Positioned(
                left: 0,
                top: sel ? 0 : 14,
                bottom: sel ? 0 : 14,
                child: Container(
                  width: sel ? 2.5 : 2,
                  decoration: BoxDecoration(
                    color: sel ? SnColors.brand : widget.corLateral!.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SnSpace.x5),
              child: Row(children: [
                for (int i = 0; i < widget.colunas.length; i++) ...[
                  widget.celula(widget.colunas[i], widget.colunas[i].celula(widget.item)),
                  if (i < widget.colunas.length - 1) const SizedBox(width: SnSpace.x4),
                ],
                if (widget.acoes != null)
                  SizedBox(
                    width: widget.larguraAcoes,
                    child: Align(alignment: Alignment.centerRight, child: widget.acoes!(widget.item)),
                  ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Texto principal + secundário numa célula de tabela.
class SnCelula extends StatelessWidget {
  final String titulo;
  final String? sub;
  final Widget? lider;
  final bool mono;
  const SnCelula(this.titulo, {super.key, this.sub, this.lider, this.mono = false});

  @override
  Widget build(BuildContext context) {
    final col = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(titulo,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: mono
                ? SnText.mono.copyWith(fontSize: 13)
                : const TextStyle(color: SnColors.text, fontSize: 13, fontWeight: FontWeight.w600)),
        if (sub != null && sub!.trim().isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(sub!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: SnColors.textMuted, fontSize: 12)),
        ],
      ],
    );
    if (lider == null) return col;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      lider!,
      const SizedBox(width: 10),
      Flexible(child: col),
    ]);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Lista + painel de detalhe (layout canônico lista-detalhe)
// ─────────────────────────────────────────────────────────────────────────────
class SnSplit extends StatelessWidget {
  final Widget principal;
  final Widget? detalhe;
  final double larguraDetalhe;
  const SnSplit({super.key, required this.principal, this.detalhe, this.larguraDetalhe = 420});

  @override
  Widget build(BuildContext context) {
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: principal),
      AnimatedSwitcher(
        duration: SnMotion.base,
        switchInCurve: SnMotion.enter,
        transitionBuilder: (c, a) => SizeTransition(
          sizeFactor: a,
          axis: Axis.horizontal,
          axisAlignment: -1,
          child: FadeTransition(opacity: a, child: c),
        ),
        child: detalhe == null
            ? const SizedBox.shrink(key: ValueKey('sem-detalhe'))
            : Padding(
                key: const ValueKey('detalhe'),
                padding: const EdgeInsets.only(left: SnSpace.x4),
                child: SizedBox(width: larguraDetalhe, child: detalhe),
              ),
      ),
    ]);
  }
}

/// Painel de detalhe (lado direito): cabeçalho fixo + corpo que rola + rodapé.
class SnPainelDetalhe extends StatelessWidget {
  final Widget? topo; // badges acima do título
  final String titulo;
  final String? subtitulo;
  final VoidCallback? onFechar;
  final List<Widget> corpo;
  final List<Widget> rodape;
  const SnPainelDetalhe({
    super.key,
    required this.titulo,
    required this.corpo,
    this.topo,
    this.subtitulo,
    this.onFechar,
    this.rodape = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: SnColors.surface,
        borderRadius: BorderRadius.circular(SnRadius.lg),
        border: Border.all(color: SnColors.borderStrong),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 30, offset: const Offset(0, 12))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(SnRadius.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.fromLTRB(SnSpace.x5, SnSpace.x4, SnSpace.x3, SnSpace.x4),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: SnColors.border)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (topo != null) ...[topo!, const SizedBox(height: 10)],
                  SelectableText(titulo, style: SnText.title.copyWith(fontSize: 18)),
                  if (subtitulo != null) ...[
                    const SizedBox(height: 3),
                    Text(subtitulo!, style: SnText.muted),
                  ],
                ]),
              ),
              if (onFechar != null) SnIconButton(Icons.close_rounded, dica: 'Fechar (Esc)', onTap: onFechar),
            ]),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(SnSpace.x5, SnSpace.x3, SnSpace.x5, SnSpace.x5),
              children: corpo,
            ),
          ),
          if (rodape.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(SnSpace.x4),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: SnColors.border))),
              child: Row(children: [
                for (int i = 0; i < rodape.length; i++) ...[
                  if (i > 0) const SizedBox(width: SnSpace.x2),
                  rodape[i],
                ],
              ]),
            ),
        ]),
      ),
    );
  }
}

/// Título de grupo dentro do painel de detalhe.
class SnRotuloGrupo extends StatelessWidget {
  final String texto;
  const SnRotuloGrupo(this.texto, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: SnSpace.x5, bottom: SnSpace.x1),
      child: Text(texto.toUpperCase(), style: SnText.label.copyWith(color: SnColors.textFaint)),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Grade de KPIs (cards de número no topo das páginas)
// ─────────────────────────────────────────────────────────────────────────────
class SnKpiGrade extends StatelessWidget {
  final List<Widget> itens;
  final double larguraMin;
  const SnKpiGrade({super.key, required this.itens, this.larguraMin = 200});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      const gap = SnSpace.x3;
      final col = ((c.maxWidth + gap) / (larguraMin + gap)).floor().clamp(1, itens.length);
      final w = (c.maxWidth - gap * (col - 1)) / col;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (int i = 0; i < itens.length; i++)
            SizedBox(
              width: w,
              child: SnFadeSlideIn(atraso: Duration(milliseconds: 40 * i), child: itens[i]),
            ),
        ],
      );
    });
  }
}

/// Grade responsiva de cartões (ex.: requisições, produtos) que rola sozinha.
class SnGrade extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double larguraMin;
  final double espaco;
  final EdgeInsets padding;
  const SnGrade({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.larguraMin = 340,
    this.espaco = SnSpace.x3,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final util = c.maxWidth - padding.horizontal;
      final col = ((util + espaco) / (larguraMin + espaco)).floor().clamp(1, 6);
      final w = (util - espaco * (col - 1)) / col;
      return SingleChildScrollView(
        padding: padding,
        child: Wrap(
          spacing: espaco,
          runSpacing: espaco,
          children: [
            for (int i = 0; i < itemCount; i++) SizedBox(width: w, child: itemBuilder(context, i)),
          ],
        ),
      );
    });
  }
}

/// Quadro de "formulário" centralizado (forms não ficam bonitos esticados).
class SnColunaForm extends StatelessWidget {
  final Widget child;
  final double largura;
  const SnColunaForm({super.key, required this.child, this.largura = 760});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: largura), child: child),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Aviso em faixa (alertas no topo da página) — com ação opcional
// ─────────────────────────────────────────────────────────────────────────────
class SnAviso extends StatelessWidget {
  final IconData icone;
  final String titulo;
  final String? mensagem;
  final List<String> itens;
  final Color cor;
  final Widget? acao;
  const SnAviso({
    super.key,
    required this.icone,
    required this.titulo,
    this.mensagem,
    this.itens = const [],
    this.cor = SnColors.amber,
    this.acao,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(SnSpace.x4, SnSpace.x3, SnSpace.x3, SnSpace.x3),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(SnRadius.md),
        border: Border.all(color: cor.withValues(alpha: 0.28)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: cor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
          child: Icon(icone, color: cor, size: 18),
        ),
        const SizedBox(width: SnSpace.x3),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(titulo, style: TextStyle(color: cor, fontSize: 13.5, fontWeight: FontWeight.w700)),
            if (mensagem != null) ...[
              const SizedBox(height: 2),
              Text(mensagem!, style: SnText.muted),
            ],
            if (itens.isNotEmpty) ...[
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final i in itens)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: cor.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(i, style: TextStyle(color: cor.withValues(alpha: 0.9), fontSize: 11.5)),
                  ),
              ]),
            ],
          ]),
        ),
        if (acao != null) ...[const SizedBox(width: SnSpace.x3), acao!],
      ]),
    );
  }
}

/// Cartão de ação grande (atalhos de página). Inclina levemente no mouse.
class SnCartaoAcao extends StatelessWidget {
  final IconData icone;
  final String titulo;
  final String descricao;
  final Color cor;
  final VoidCallback? onTap;
  final bool bloqueado;
  final String? selo;
  const SnCartaoAcao({
    super.key,
    required this.icone,
    required this.titulo,
    required this.descricao,
    this.cor = SnColors.brand,
    this.onTap,
    this.bloqueado = false,
    this.selo,
  });

  @override
  Widget build(BuildContext context) {
    final c = bloqueado ? SnColors.textFaint : cor;
    return SnTilt3D(
      maxGraus: 4,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(SnSpace.x5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(SnRadius.lg),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [c.withValues(alpha: 0.10), SnColors.surface],
          ),
          border: Border.all(color: c.withValues(alpha: 0.22)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: c.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.withValues(alpha: 0.25)),
              ),
              child: Icon(bloqueado ? Icons.lock_outline_rounded : icone, color: c, size: 20),
            ),
            const Spacer(),
            if (selo != null) SnBadge(selo!, cor: c),
            if (selo == null) Icon(Icons.arrow_outward_rounded, size: 18, color: c.withValues(alpha: 0.7)),
          ]),
          const SizedBox(height: SnSpace.x4),
          Text(titulo,
              style: TextStyle(
                  color: bloqueado ? SnColors.textMuted : SnColors.text,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2)),
          const SizedBox(height: 4),
          Text(descricao, style: SnText.muted, maxLines: 2, overflow: TextOverflow.ellipsis),
        ]),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Campo de formulário (rótulo em cima, ajuda embaixo) — padrão dos forms
// ─────────────────────────────────────────────────────────────────────────────
InputDecoration snDecoracaoCampo({String? dica, IconData? icone, Widget? sufixo}) {
  OutlineInputBorder borda(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: c, width: w),
      );
  return InputDecoration(
    hintText: dica,
    hintStyle: const TextStyle(color: SnColors.textFaint, fontSize: 13.5),
    isDense: true,
    filled: true,
    fillColor: SnColors.surface2,
    counterText: '',
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    prefixIcon: icone == null ? null : Icon(icone, size: 17, color: SnColors.textMuted),
    suffixIcon: sufixo,
    enabledBorder: borda(SnColors.borderStrong),
    border: borda(SnColors.borderStrong),
    focusedBorder: borda(SnColors.brand.withValues(alpha: 0.7), 1.4),
  );
}

class SnCampo extends StatelessWidget {
  final String rotulo;
  final TextEditingController? controller;
  final String? valorInicial;
  final String? dica;
  final String? ajuda;
  final IconData? icone;
  final bool obrigatorio;
  final int maxLinhas;
  final int? maxLength;
  final TextInputType? teclado;
  final ValueChanged<String>? onChanged;
  final bool somenteLeitura;
  const SnCampo({
    super.key,
    required this.rotulo,
    this.controller,
    this.valorInicial,
    this.dica,
    this.ajuda,
    this.icone,
    this.obrigatorio = false,
    this.maxLinhas = 1,
    this.maxLength,
    this.teclado,
    this.onChanged,
    this.somenteLeitura = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text(rotulo, style: const TextStyle(color: SnColors.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
        if (obrigatorio) const Text('  *', style: TextStyle(color: SnColors.red, fontSize: 12.5)),
      ]),
      const SizedBox(height: 7),
      TextFormField(
        controller: controller,
        initialValue: controller == null ? valorInicial : null,
        readOnly: somenteLeitura,
        onChanged: onChanged,
        maxLines: maxLinhas,
        maxLength: maxLength,
        keyboardType: teclado,
        cursorColor: SnColors.brand,
        style: const TextStyle(color: SnColors.text, fontSize: 13.5),
        decoration: snDecoracaoCampo(dica: dica, icone: icone),
      ),
      if (ajuda != null) ...[
        const SizedBox(height: 6),
        Text(ajuda!, style: SnText.muted.copyWith(fontSize: 11.5)),
      ],
    ]);
  }
}

/// Grupo de opções em pílulas (escolha única), pra formulários.
class SnOpcoes<T> extends StatelessWidget {
  final List<T> opcoes;
  final T selecionado;
  final String Function(T) rotulo;
  final ValueChanged<T> onChanged;
  final Color cor;
  const SnOpcoes({
    super.key,
    required this.opcoes,
    required this.selecionado,
    required this.rotulo,
    required this.onChanged,
    this.cor = SnColors.brand,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final o in opcoes)
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => onChanged(o),
            child: AnimatedContainer(
              duration: SnMotion.fast,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: o == selecionado ? cor.withValues(alpha: 0.13) : SnColors.surface2,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: o == selecionado ? cor.withValues(alpha: 0.6) : SnColors.borderStrong),
              ),
              child: Text(rotulo(o),
                  style: TextStyle(
                    color: o == selecionado ? cor : SnColors.textMuted,
                    fontSize: 13,
                    fontWeight: o == selecionado ? FontWeight.w700 : FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  )),
            ),
          ),
        ),
    ]);
  }
}
