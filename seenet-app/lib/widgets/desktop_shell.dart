// lib/widgets/desktop_shell.dart
//
// 🖥️ Moldura de "sistema de computador" do SeeNet.
//
// Aparece SÓ com a janela larga (≥ 1100px — navegador no PC, tablet deitado).
// No celular o app continua exatamente como era (barra de baixo + menu).
//
//   ┌──────────┬───────────────────────────────────────────┐
//   │ SeeNet   │  Título da página        [Ctrl K] 🔔  (VS) │
//   │ ──────── ├───────────────────────────────────────────┤
//   │ Operações│                                           │
//   │  Início  │           conteúdo (as telas de sempre)   │
//   │  Centro  │                                           │
//   │ Comercial│                                           │
//   │  ...     │                                           │
//   └──────────┴───────────────────────────────────────────┘
//
// Ela recebe o Navigator do app como `child`, desenha a volta e avisa as
// telas (via `SnDesktop`) que estão no modo computador — cada tela então monta
// o SEU layout de computador (cabeçalho de página, tabela, painel de detalhe).
// No celular nada disso existe. A navegação usa as MESMAS rotas nomeadas.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import '../controllers/nav_controller.dart';
import '../controllers/usuario_controller.dart';
import '../design/sn_tokens.dart';
import '../design/sn_effects.dart';
import '../design/sn_desktop.dart';
import '../services/app_info.dart';
import '../services/auth_service.dart';

/// Rotas que NUNCA ganham a moldura (antes do login / layout próprio).
const _rotasSemShell = ['/splash', '/login', '/registro', '/web-admin'];

bool deveMostrarShell(String rota) => !_rotasSemShell.any((r) => rota == r || rota.startsWith('$r/'));

class _ItemNav {
  final String rota;
  final String titulo;
  final IconData icone;
  final String secao;
  final List<String> palavras;
  const _ItemNav(this.rota, this.titulo, this.icone, this.secao, [this.palavras = const []]);
}

List<_ItemNav> _itensDoUsuario(UsuarioController u) {
  final admin = u.isAdmin;
  final gestor = admin || u.isGestorSeguranca;
  final comercial = u.isComercial;
  return [
    if (!comercial) ...const [
      _ItemNav(
          '/ordens-servico', 'Ordens de Serviço', Icons.space_dashboard_rounded, 'Operações', ['inicio', 'home', 'os']),
    ],
    if (admin)
      const _ItemNav('/acompanhamento', 'Centro de Operações', Icons.radar_rounded, 'Operações',
          ['mapa', 'rastreamento', 'deslocamento', 'acompanhar', 'tecnicos']),
    // Diagnóstico (checklist + IA) é só do app de celular — fora do web.
    if (!comercial && !kIsWeb)
      const _ItemNav('/checklist', 'Diagnóstico', Icons.troubleshoot_rounded, 'Operações', ['checklist']),
    if (!comercial)
      const _ItemNav('/seguranca', 'EPI / EPC', Icons.health_and_safety_rounded, 'Segurança', ['requisicao']),
    if (gestor) ...const [
      _ItemNav('/dds/gestor', 'DDS', Icons.campaign_rounded, 'Segurança', ['dialogo']),
      _ItemNav('/dds/historico', 'Histórico de DDS', Icons.history_edu_rounded, 'Segurança'),
      _ItemNav('/seguranca/gestao', 'Gestão de Requisições', Icons.inventory_2_rounded, 'Segurança', ['epi']),
      _ItemNav('/seguranca/relatorio-epi', 'Relatório de EPI', Icons.picture_as_pdf_rounded, 'Segurança', ['pdf']),
      _ItemNav('/usuarios-gestao', 'Equipe', Icons.groups_rounded, 'Segurança', ['usuarios', 'gestao']),
    ],
    if (u.podeVerComercial)
      const _ItemNav('/comercial', 'Banco de Horas', Icons.schedule_rounded, 'Comercial',
          ['ponto', 'vr', 'pontomais', 'horas', 'saldo']),
    if (admin) ...const [
      _ItemNav('/admin/dashboard', 'Dashboard', Icons.insights_rounded, 'Administração', ['produtividade']),
      _ItemNav('/admin/usuarios', 'Usuários', Icons.manage_accounts_rounded, 'Administração'),
      _ItemNav('/admin/equipes', 'Equipes', Icons.groups_2_rounded, 'Administração', ['times', 'grupos', 'filtro']),
      _ItemNav('/admin/checkmarks', 'Checkmarks', Icons.checklist_rounded, 'Administração'),
      _ItemNav('/admin/categorias', 'Categorias', Icons.category_rounded, 'Administração'),
      _ItemNav('/admin/logs', 'Logs de Auditoria', Icons.policy_rounded, 'Administração'),
    ],
  ];
}

const _titulosExtras = {
  '/notificacoes': 'Notificações',
  '/seguranca/perfil': 'Meu perfil',
  '/seguranca/requisicao': 'Nova requisição de EPI',
  '/seguranca/minhas': 'Minhas requisições',
  '/seguranca/registro-manual': 'Registro manual de EPI',
  '/checklist/items': 'Checklist',
  '/diagnostico': 'Diagnóstico',
  '/ExecutarOSWizardScreen': 'Execução da OS',
  '/RastreamentoMapaScreen': 'Rastreamento ao vivo',
};

/// Moldura (barra lateral + barra superior + área de conteúdo).
class DesktopShell extends StatefulWidget {
  final Widget child;
  const DesktopShell({super.key, required this.child});

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  final _box = GetStorage();
  late bool _recolhida = _box.read<bool>('sidebar_recolhida') ?? false;
  bool _paletaAberta = false;

  NavController get _nav => Get.find<NavController>();
  UsuarioController get _usuario => Get.find<UsuarioController>();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_teclas);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_teclas);
    super.dispose();
  }

  bool _teclas(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final kb = HardwareKeyboard.instance;
    if (e.logicalKey == LogicalKeyboardKey.keyK && (kb.isControlPressed || kb.isMetaPressed)) {
      setState(() => _paletaAberta = !_paletaAberta);
      return true;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape && _paletaAberta) {
      setState(() => _paletaAberta = false);
      return true;
    }
    return false;
  }

  /// Navega mantendo a pilha curta: volta até a tela-base e abre o destino
  /// por cima (assim o botão "voltar" das telas continua funcionando — ele
  /// cai na tela-base, nunca numa tela preta de pilha vazia).
  void _navegar(String rota) {
    setState(() => _paletaAberta = false);
    if (Get.currentRoute == rota) return;
    final navigator = Get.key.currentState;
    if (navigator == null) {
      Get.toNamed(rota);
      return;
    }
    String? base;
    navigator.popUntil((r) {
      if (r.isFirst) {
        base = r.settings.name;
        return true;
      }
      return false;
    });
    if (base != rota) Get.toNamed(rota);
  }

  void _sair() {
    setState(() => _paletaAberta = false);
    try {
      Get.find<AuthService>().logout();
    } catch (e) {
      if (kDebugMode) debugPrint('Erro logout: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Overlay(
      initialEntries: [
        OverlayEntry(
          builder: (context) => Scaffold(
            backgroundColor: SnColors.bg,
            body: ValueListenableBuilder<String>(
              valueListenable: _nav.rotaAtualNotifier,
              builder: (context, rota, _) {
                final itens = _itensDoUsuario(_usuario);
                return Stack(
                  children: [
                    Row(
                      children: [
                        _Sidebar(
                          itens: itens,
                          rotaAtual: rota,
                          recolhida: _recolhida,
                          usuario: _usuario,
                          onNavegar: _navegar,
                          onBuscar: () => setState(() => _paletaAberta = true),
                          onAlternar: () {
                            setState(() => _recolhida = !_recolhida);
                            _box.write('sidebar_recolhida', _recolhida);
                          },
                          onSair: _sair,
                        ),
                        Expanded(
                          child: Column(
                            children: [
                              _TopBar(
                                rota: rota,
                                itens: itens,
                                usuario: _usuario,
                                onBuscar: () => setState(() => _paletaAberta = true),
                                onNavegar: _navegar,
                                onSair: _sair,
                              ),
                              Expanded(child: _AreaConteudo(child: widget.child)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (_paletaAberta)
                      _PaletaComandos(
                        itens: itens,
                        onEscolher: _navegar,
                        onFechar: () => setState(() => _paletaAberta = false),
                        onSair: _sair,
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Área de conteúdo: painel elevado (L invertido, como o Linear). Ocupa a
// largura toda — cada tela decide sua largura útil (SnPage / SnColunaForm).
// ─────────────────────────────────────────────────────────────────────────────
class _AreaConteudo extends StatelessWidget {
  final Widget child;
  const _AreaConteudo({required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 10, 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: SnColors.bg,
          borderRadius: BorderRadius.circular(SnRadius.lg),
          border: Border.all(color: SnColors.border),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 24, offset: const Offset(0, 8)),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(SnRadius.lg),
          child: LayoutBuilder(builder: (context, c) {
            final mq = MediaQuery.of(context);
            // As telas leem MediaQuery.size pra se ajustar — então elas
            // precisam "ver" o tamanho da ÁREA, não o da janela inteira.
            return MediaQuery(
              data: mq.copyWith(
                size: Size(c.maxWidth, c.maxHeight),
                padding: EdgeInsets.zero,
                viewPadding: EdgeInsets.zero,
              ),
              child: SnDesktop(child: child),
            );
          }),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barra lateral
// ─────────────────────────────────────────────────────────────────────────────
class _Sidebar extends StatelessWidget {
  final List<_ItemNav> itens;
  final String rotaAtual;
  final bool recolhida;
  final UsuarioController usuario;
  final ValueChanged<String> onNavegar;
  final VoidCallback onBuscar;
  final VoidCallback onAlternar;
  final VoidCallback onSair;

  const _Sidebar({
    required this.itens,
    required this.rotaAtual,
    required this.recolhida,
    required this.usuario,
    required this.onNavegar,
    required this.onBuscar,
    required this.onAlternar,
    required this.onSair,
  });

  @override
  Widget build(BuildContext context) {
    final largura = recolhida ? 72.0 : 252.0;
    final secoes = <String, List<_ItemNav>>{};
    for (final i in itens) {
      secoes.putIfAbsent(i.secao, () => []).add(i);
    }

    return AnimatedContainer(
      duration: SnMotion.base,
      curve: SnMotion.enter,
      width: largura,
      // O conteúdo já é desenhado na largura FINAL e a animação só "revela"
      // (sem isso, ao expandir, o texto aparecia antes da barra crescer e transbordava).
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: largura,
          maxWidth: largura,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Marca
              SizedBox(
                height: 64,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: recolhida ? 0 : 18),
                  child: Row(
                    mainAxisAlignment: recolhida ? MainAxisAlignment.center : MainAxisAlignment.start,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [SnColors.brand.withValues(alpha: 0.22), SnColors.blue.withValues(alpha: 0.10)],
                          ),
                          border: Border.all(color: SnColors.brand.withValues(alpha: 0.35)),
                          boxShadow: [BoxShadow(color: SnColors.brand.withValues(alpha: 0.18), blurRadius: 18)],
                        ),
                        padding: const EdgeInsets.all(6),
                        child: SvgPicture.asset('assets/images/logo.svg'),
                      ),
                      if (!recolhida) ...[
                        const SizedBox(width: 11),
                        const Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('SeeNet',
                                  style: TextStyle(
                                      color: SnColors.text,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4)),
                              Text('Gestão de campo', style: TextStyle(color: SnColors.textMuted, fontSize: 11)),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              // Busca (abre a paleta Ctrl+K)
              Padding(
                padding: EdgeInsets.fromLTRB(recolhida ? 14 : 14, 4, recolhida ? 14 : 14, 10),
                child: _HoverBox(
                  onTap: onBuscar,
                  tooltip: recolhida ? 'Buscar (Ctrl+K)' : null,
                  child: Container(
                    height: 36,
                    padding: EdgeInsets.symmetric(horizontal: recolhida ? 0 : 10),
                    decoration: BoxDecoration(
                      color: SnColors.surface2,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: SnColors.border),
                    ),
                    child: Row(
                      mainAxisAlignment: recolhida ? MainAxisAlignment.center : MainAxisAlignment.start,
                      children: [
                        const Icon(Icons.search_rounded, size: 17, color: SnColors.textMuted),
                        if (!recolhida) ...[
                          const SizedBox(width: 8),
                          const Expanded(
                              child: Text('Buscar…', style: TextStyle(color: SnColors.textMuted, fontSize: 13))),
                          const _Atalho('Ctrl K'),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              // Itens
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 8),
                  children: [
                    for (final e in secoes.entries) ...[
                      if (!recolhida)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(22, 14, 16, 6),
                          child: Text(e.key.toUpperCase(), style: SnText.label.copyWith(color: SnColors.textFaint)),
                        )
                      else
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8, horizontal: 22),
                          child: Divider(height: 1, color: SnColors.border),
                        ),
                      for (final item in e.value)
                        _ItemSidebar(
                          item: item,
                          ativo: rotaAtual == item.rota,
                          recolhida: recolhida,
                          onTap: () => onNavegar(item.rota),
                        ),
                    ],
                  ],
                ),
              ),
              // Rodapé: usuário + recolher
              const Divider(height: 1, color: SnColors.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                child: Obx(() {
                  final nome = usuario.nomeUsuario;
                  final cor = SnColors.cargo(usuario.tipoUsuario);
                  return _HoverBox(
                    onTap: () => onNavegar('/seguranca/perfil'),
                    tooltip: recolhida ? nome : null,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Row(
                        mainAxisAlignment: recolhida ? MainAxisAlignment.center : MainAxisAlignment.start,
                        children: [
                          _Avatar(nome: nome, cor: cor, tamanho: 34),
                          if (!recolhida) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(nome,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: SnColors.text, fontSize: 13, fontWeight: FontWeight.w600)),
                                  Text(SnColors.cargoLabel(usuario.tipoUsuario),
                                      style: TextStyle(color: cor, fontSize: 11, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Sair',
                              onPressed: onSair,
                              icon: const Icon(Icons.logout_rounded, size: 17, color: SnColors.textMuted),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: Row(
                  mainAxisAlignment: recolhida ? MainAxisAlignment.center : MainAxisAlignment.spaceBetween,
                  children: [
                    if (!recolhida)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(AppInfo.versao.isEmpty ? 'SeeNet' : 'v${AppInfo.versao}',
                            style: const TextStyle(color: SnColors.textFaint, fontSize: 11)),
                      ),
                    IconButton(
                      tooltip: recolhida ? 'Expandir menu' : 'Recolher menu',
                      onPressed: onAlternar,
                      icon: Icon(
                          recolhida
                              ? Icons.keyboard_double_arrow_right_rounded
                              : Icons.keyboard_double_arrow_left_rounded,
                          size: 18,
                          color: SnColors.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ItemSidebar extends StatefulWidget {
  final _ItemNav item;
  final bool ativo;
  final bool recolhida;
  final VoidCallback onTap;
  const _ItemSidebar({required this.item, required this.ativo, required this.recolhida, required this.onTap});

  @override
  State<_ItemSidebar> createState() => _ItemSidebarState();
}

class _ItemSidebarState extends State<_ItemSidebar> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ativo = widget.ativo;
    final cor = ativo ? SnColors.text : (_hover ? SnColors.text : SnColors.textMuted);
    final conteudo = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: SnMotion.fast,
          height: 38,
          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 1.5),
          padding: EdgeInsets.symmetric(horizontal: widget.recolhida ? 0 : 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: ativo
                ? SnColors.brand.withValues(alpha: 0.10)
                : (_hover ? Colors.white.withValues(alpha: 0.04) : Colors.transparent),
            border: Border.all(color: ativo ? SnColors.brand.withValues(alpha: 0.22) : Colors.transparent),
          ),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (ativo && !widget.recolhida)
                Positioned(
                  left: -10,
                  child: Container(
                    width: 3,
                    height: 18,
                    decoration: BoxDecoration(
                      color: SnColors.brand,
                      borderRadius: BorderRadius.circular(3),
                      boxShadow: [BoxShadow(color: SnColors.brand.withValues(alpha: 0.7), blurRadius: 8)],
                    ),
                  ),
                ),
              Row(
                mainAxisAlignment: widget.recolhida ? MainAxisAlignment.center : MainAxisAlignment.start,
                children: [
                  Icon(widget.item.icone, size: 18, color: ativo ? SnColors.brand : cor),
                  if (!widget.recolhida) ...[
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(widget.item.titulo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: cor, fontSize: 13.5, fontWeight: ativo ? FontWeight.w600 : FontWeight.w500)),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
    return widget.recolhida ? Tooltip(message: widget.item.titulo, preferBelow: false, child: conteudo) : conteudo;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barra superior
// ─────────────────────────────────────────────────────────────────────────────
class _TopBar extends StatelessWidget {
  final String rota;
  final List<_ItemNav> itens;
  final UsuarioController usuario;
  final VoidCallback onBuscar;
  final ValueChanged<String> onNavegar;
  final VoidCallback onSair;
  const _TopBar({
    required this.rota,
    required this.itens,
    required this.usuario,
    required this.onBuscar,
    required this.onNavegar,
    required this.onSair,
  });

  @override
  Widget build(BuildContext context) {
    final item = itens.firstWhereOrNull((i) => i.rota == rota);
    final titulo = item?.titulo ?? _titulosExtras[rota] ?? 'SeeNet';
    final secao = item?.secao ?? '';
    return SizedBox(
      height: 54,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 16, 0),
        child: Row(
          children: [
            // Trilha "Seção / Página" — o título GRANDE fica no cabeçalho da
            // própria página (aqui é só orientação, sem repetir o título).
            Expanded(
              child: AnimatedSwitcher(
                duration: SnMotion.base,
                transitionBuilder: (c, a) => FadeTransition(opacity: a, child: c),
                child: Row(
                  key: ValueKey(rota),
                  children: [
                    if (item != null) ...[
                      Icon(item.icone, size: 15, color: SnColors.textFaint),
                      const SizedBox(width: 8),
                    ],
                    if (secao.isNotEmpty) ...[
                      Text(secao, style: const TextStyle(color: SnColors.textFaint, fontSize: 13)),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Text('/', style: TextStyle(color: SnColors.textFaint, fontSize: 13)),
                      ),
                    ],
                    Flexible(
                      child: Text(titulo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: SnColors.text, fontSize: 13, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
            ),
            _HoverBox(
              onTap: onBuscar,
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: SnColors.surface2,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: SnColors.border),
                ),
                child: const Row(children: [
                  Icon(Icons.bolt_rounded, size: 16, color: SnColors.brand),
                  SizedBox(width: 6),
                  Text('Ir para…', style: TextStyle(color: SnColors.textMuted, fontSize: 12.5)),
                  SizedBox(width: 10),
                  _Atalho('Ctrl K'),
                ]),
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'Notificações',
              onPressed: () => onNavegar('/notificacoes'),
              icon: const Icon(Icons.notifications_none_rounded, color: SnColors.textMuted, size: 21),
            ),
            const SizedBox(width: 2),
            // Avatar → perfil. (Sem PopupMenuButton de propósito: a moldura fica
            // ACIMA do Navigator do app, e menus/popup precisam de um Navigator.
            // Sair fica no rodapé da barra lateral e na paleta Ctrl+K.)
            Obx(() => _HoverBox(
                  onTap: () => onNavegar('/seguranca/perfil'),
                  tooltip: 'Meu perfil',
                  child: _Avatar(nome: usuario.nomeUsuario, cor: SnColors.cargo(usuario.tipoUsuario), tamanho: 32),
                )),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Paleta de comandos (Ctrl+K) — digite e Enter
// ─────────────────────────────────────────────────────────────────────────────
class _PaletaComandos extends StatefulWidget {
  final List<_ItemNav> itens;
  final ValueChanged<String> onEscolher;
  final VoidCallback onFechar;
  final VoidCallback onSair;
  const _PaletaComandos({
    required this.itens,
    required this.onEscolher,
    required this.onFechar,
    required this.onSair,
  });

  @override
  State<_PaletaComandos> createState() => _PaletaComandosState();
}

class _PaletaComandosState extends State<_PaletaComandos> {
  final _ctrl = TextEditingController();
  final _foco = FocusNode();
  int _sel = 0;

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[áàâã]'), 'a')
      .replaceAll(RegExp('[éê]'), 'e')
      .replaceAll(RegExp('[í]'), 'i')
      .replaceAll(RegExp('[óôõ]'), 'o')
      .replaceAll(RegExp('[ú]'), 'u')
      .replaceAll('ç', 'c');

  List<_ItemNav> get _todos => [
        ...widget.itens,
        const _ItemNav('/notificacoes', 'Notificações', Icons.notifications_none_rounded, 'Conta'),
        const _ItemNav('/seguranca/perfil', 'Meu perfil', Icons.person_outline_rounded, 'Conta'),
        const _ItemNav('#sair', 'Sair da conta', Icons.logout_rounded, 'Conta', ['logout']),
      ];

  List<_ItemNav> get _filtrados {
    final q = _norm(_ctrl.text.trim());
    if (q.isEmpty) return _todos;
    return _todos.where((i) => _norm('${i.titulo} ${i.secao} ${i.palavras.join(' ')}').contains(q)).toList();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _foco.requestFocus());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _foco.dispose();
    super.dispose();
  }

  void _executar(_ItemNav i) {
    if (i.rota == '#sair') {
      widget.onSair();
    } else {
      widget.onEscolher(i.rota);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lista = _filtrados;
    if (_sel >= lista.length) _sel = lista.isEmpty ? 0 : lista.length - 1;
    return Positioned.fill(
      child: GestureDetector(
        onTap: widget.onFechar,
        child: Container(
          color: Colors.black.withValues(alpha: 0.55),
          alignment: const Alignment(0, -0.55),
          child: GestureDetector(
            onTap: () {}, // não fecha clicando dentro
            child: SnFadeSlideIn(
              duracao: SnMotion.base,
              deslocamento: -10,
              child: Material(
                color: Colors.transparent,
                child: Container(
                  width: 560,
                  constraints: const BoxConstraints(maxHeight: 440),
                  decoration: BoxDecoration(
                    color: SnColors.surface2,
                    borderRadius: BorderRadius.circular(SnRadius.xl),
                    border: Border.all(color: SnColors.borderStrong),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withValues(alpha: 0.6), blurRadius: 60, offset: const Offset(0, 24)),
                      BoxShadow(color: SnColors.brand.withValues(alpha: 0.06), blurRadius: 40),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Focus(
                        onKeyEvent: (_, e) {
                          if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
                          if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
                            setState(() => _sel = (_sel + 1).clamp(0, lista.isEmpty ? 0 : lista.length - 1));
                            return KeyEventResult.handled;
                          }
                          if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
                            setState(() => _sel = (_sel - 1).clamp(0, lista.isEmpty ? 0 : lista.length - 1));
                            return KeyEventResult.handled;
                          }
                          if (e.logicalKey == LogicalKeyboardKey.enter && lista.isNotEmpty) {
                            _executar(lista[_sel]);
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
                          child: Row(children: [
                            const Icon(Icons.search_rounded, color: SnColors.textMuted, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: _ctrl,
                                focusNode: _foco,
                                onChanged: (_) => setState(() => _sel = 0),
                                style: const TextStyle(color: SnColors.text, fontSize: 15),
                                cursorColor: SnColors.brand,
                                decoration: const InputDecoration(
                                  hintText: 'Para onde você quer ir?',
                                  hintStyle: TextStyle(color: SnColors.textFaint),
                                  border: InputBorder.none,
                                ),
                              ),
                            ),
                            const _Atalho('Esc'),
                          ]),
                        ),
                      ),
                      const Divider(height: 1, color: SnColors.border),
                      Flexible(
                        child: lista.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(28),
                                child: Text('Nada encontrado', style: SnText.muted),
                              )
                            : ListView.builder(
                                shrinkWrap: true,
                                padding: const EdgeInsets.all(8),
                                itemCount: lista.length,
                                itemBuilder: (_, i) {
                                  final it = lista[i];
                                  final sel = i == _sel;
                                  return MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    onEnter: (_) => setState(() => _sel = i),
                                    child: GestureDetector(
                                      onTap: () => _executar(it),
                                      child: AnimatedContainer(
                                        duration: SnMotion.instant,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: sel ? SnColors.brand.withValues(alpha: 0.10) : Colors.transparent,
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Row(children: [
                                          Icon(it.icone,
                                              size: 18,
                                              color: it.rota == '#sair'
                                                  ? SnColors.red
                                                  : (sel ? SnColors.brand : SnColors.textMuted)),
                                          const SizedBox(width: 12),
                                          Expanded(
                                              child: Text(it.titulo,
                                                  style: const TextStyle(color: SnColors.text, fontSize: 14))),
                                          Text(it.secao,
                                              style: const TextStyle(color: SnColors.textFaint, fontSize: 12)),
                                          if (sel) ...[
                                            const SizedBox(width: 10),
                                            const Icon(Icons.keyboard_return_rounded,
                                                size: 15, color: SnColors.textMuted),
                                          ],
                                        ]),
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                        decoration: const BoxDecoration(
                          border: Border(top: BorderSide(color: SnColors.border)),
                        ),
                        child: const Row(children: [
                          _Atalho('↑ ↓'),
                          SizedBox(width: 6),
                          Text('navegar', style: TextStyle(color: SnColors.textFaint, fontSize: 11.5)),
                          SizedBox(width: 14),
                          _Atalho('Enter'),
                          SizedBox(width: 6),
                          Text('abrir', style: TextStyle(color: SnColors.textFaint, fontSize: 11.5)),
                        ]),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Peças pequenas
// ─────────────────────────────────────────────────────────────────────────────
class _Atalho extends StatelessWidget {
  final String texto;
  const _Atalho(this.texto);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: SnColors.surface3,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: SnColors.borderStrong),
      ),
      child:
          Text(texto, style: const TextStyle(color: SnColors.textMuted, fontSize: 10.5, fontWeight: FontWeight.w600)),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String nome;
  final Color cor;
  final double tamanho;
  const _Avatar({required this.nome, required this.cor, this.tamanho = 34});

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
          colors: [cor.withValues(alpha: 0.32), cor.withValues(alpha: 0.10)],
        ),
        border: Border.all(color: cor.withValues(alpha: 0.6), width: 1.4),
      ),
      alignment: Alignment.center,
      child:
          Text(snIniciais(nome), style: TextStyle(color: cor, fontSize: tamanho * 0.36, fontWeight: FontWeight.w800)),
    );
  }
}

class _HoverBox extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  final String? tooltip;
  const _HoverBox({required this.child, required this.onTap, this.tooltip});

  @override
  State<_HoverBox> createState() => _HoverBoxState();
}

class _HoverBoxState extends State<_HoverBox> {
  bool _h = false;

  @override
  Widget build(BuildContext context) {
    final w = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _h = true),
      onExit: (_) => setState(() => _h = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedOpacity(
          duration: SnMotion.instant,
          opacity: _h ? 1 : 0.88,
          child: widget.child,
        ),
      ),
    );
    return widget.tooltip != null ? Tooltip(message: widget.tooltip!, child: w) : w;
  }
}
