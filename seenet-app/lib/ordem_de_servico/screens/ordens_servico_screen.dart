// lib/ordem_de_servico/screens/ordens_servico_screen.dart — HOME (REDESIGN)
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../controllers/ordem_servico_controller.dart';
import '../../models/ordem_servico_model.dart';
import '../widgets/os_card_widget.dart';
import '../../controllers/usuario_controller.dart';
import 'package:seenet/widgets/skeleton_loader.dart';
import 'executar_os_wizard_screen.dart';
import '../../design/sn_effects.dart';
import '../../design/sn_desktop.dart';
import '../../design/sn_tokens.dart';
import '../widgets/os_cliente_info.dart';
import 'package:flutter/services.dart';

class OrdensServicoScreen extends StatefulWidget {
  const OrdensServicoScreen({super.key});

  @override
  State<OrdensServicoScreen> createState() => _OrdensServicoScreenState();
}

class _OrdensServicoScreenState extends State<OrdensServicoScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final OrdemServicoController controller = Get.put(OrdemServicoController());

  final TextEditingController _buscaController = TextEditingController();
  final RxString _termoBusca = ''.obs;

  // Índices das abas. Nomeados porque a aba Retirada entrou no MEIO e empurrou
  // Concluídas de 2 pra 3 — número solto no código vira bug silencioso.
  static const int _abaRetirada = 2;
  static const int _abaConcluidas = 3;

  // Aba/seção ativa (0=Pendentes, 1=Em campo, 2=Retirada, 3=Concluídas).
  // Usada pra destacar o card de resumo correspondente.
  final RxInt _tabAtual = 0.obs;

  // ── 🔻 RETIRADA (assunto 90) tem ABA PRÓPRIA ────────────────────────────
  // Pedido do Vinícius: retirada não pode se misturar com as outras OS. Por
  // isso ela sai de "Pendentes"/"Em campo" e vive só na aba dela — senão a
  // mesma OS apareceria em dois lugares, que é justamente o que incomodava.
  // Retirada CONCLUÍDA continua em "Concluídas": aquela aba é histórico, e
  // deixar as concluídas aqui faria esta lista crescer pra sempre.

  /// Pendentes/reabertas, SEM as retiradas.
  List<OrdemServico> get _pendentes =>
      controller.osPendentes.where((o) => !o.isRetirada).toList();

  /// Em deslocamento/execução, SEM as retiradas.
  List<OrdemServico> get _emCampo =>
      controller.osEmExecucao.where((o) => !o.isRetirada).toList();

  /// Todas as retiradas ativas, em qualquer estágio (pendente ou em campo) —
  /// a aba é por TIPO de serviço, não por estado.
  List<OrdemServico> get _retiradas => [
        ...controller.osPendentes.where((o) => o.isRetirada),
        ...controller.osEmExecucao.where((o) => o.isRetirada),
      ];

  // ── FUNÇÕES INALTERADAS ──────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    // Mantém os cards de resumo em sincronia quando o usuário desliza as listas.
    _tabController.addListener(() {
      if (_tabAtual.value != _tabController.index) {
        _tabAtual.value = _tabController.index;
      }
    });
    _buscaController.addListener(() {
      _termoBusca.value = _buscaController.text;
      Future.delayed(const Duration(milliseconds: 500), () {
        if (_buscaController.text == _termoBusca.value) {
          controller.carregarOSsConcluidas(busca: _termoBusca.value);
        }
      });
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _buscaController.dispose();
    super.dispose();
  }

  // Primeiro nome do usuário (pra saudação no header da home).
  String _primeiroNome() {
    final nome = Get.find<UsuarioController>().nomeUsuario.trim();
    return nome.isEmpty ? 'técnico' : nome.split(' ').first;
  }

  // Iniciais do nome (1-2 letras) pro círculo de perfil.
  // Mesmo padrão do perfil_screen.dart.
  String _iniciais() {
    final nome = Get.find<UsuarioController>().nomeUsuario.trim();
    if (nome.isEmpty) return '?';
    return nome
        .split(' ')
        .where((p) => p.isNotEmpty)
        .map((p) => p[0])
        .take(2)
        .join()
        .toUpperCase();
  }

  // Data de hoje em português, ex.: "Quarta, 2 de jul".
  String _dataHoje() {
    final now = DateTime.now();
    const dias = [
      'Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'
    ];
    const meses = [
      'jan', 'fev', 'mar', 'abr', 'mai', 'jun',
      'jul', 'ago', 'set', 'out', 'nov', 'dez'
    ];
    return '${dias[now.weekday - 1]}, ${now.day} de ${meses[now.month - 1]}';
  }

  void _mostrarDetalhesOSConcluida(OrdemServico os) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF1A1A1A),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36, height: 4,
                decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.green.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.green.withOpacity(0.3)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle, color: Colors.green, size: 14),
                      SizedBox(width: 5),
                      Text('CONCLUÍDA',
                          style: TextStyle(color: Colors.green,
                              fontWeight: FontWeight.bold, fontSize: 11)),
                    ],
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white38),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text('OS #${os.numeroOs}',
                style: const TextStyle(color: Colors.white, fontSize: 20,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            _detalheRow(Icons.person_outline_rounded, os.clienteNome),
            if (os.clienteEndereco != null && os.clienteEndereco!.isNotEmpty)
              _detalheRow(Icons.location_on_outlined, os.clienteEndereco!),
            if (os.dataFim != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withOpacity(0.06)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today_outlined,
                        color: Color(0xFF00FF88), size: 18),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Concluída em',
                            style: TextStyle(color: Colors.white38, fontSize: 11)),
                        Text(_formatarData(os.dataFim!),
                            style: const TextStyle(color: Colors.white,
                                fontSize: 15, fontWeight: FontWeight.w500)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _detalheRow(IconData icon, String texto) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(icon, color: Colors.white38, size: 16),
          const SizedBox(width: 10),
          Expanded(child: Text(texto,
              style: const TextStyle(color: Colors.white70, fontSize: 14))),
        ],
      ),
    );
  }

  String _formatarData(DateTime data) =>
      '${data.day.toString().padLeft(2, '0')}/${data.month.toString().padLeft(2, '0')}/${data.year} às ${data.hour.toString().padLeft(2, '0')}:${data.minute.toString().padLeft(2, '0')}';

  Widget _buildListaOS(List<OrdemServico> ordens, String status) {
    if (ordens.isEmpty) return _buildEmptyState(status);

    return RefreshIndicator(
      onRefresh: () => controller.carregarMinhasOSs(),
      color: const Color(0xFF00FF88),
      // No celular continua a mesma lista; no computador vira colunas de cards.
      child: SnResponsiveCards(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        itemCount: ordens.length,
        itemBuilder: (context, index) {
          final os = ordens[index];
          return OSCardWidget(
            os: os,
            onTap: () =>
                Get.to(() => const ExecutarOSWizardScreen(), arguments: os),
          );
        },
      ),
    );
  }

  Widget _buildListaConcluidas() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1A1A1A),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withOpacity(0.07)),
            ),
            child: TextField(
              controller: _buscaController,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Buscar por nome do cliente...',
                hintStyle: const TextStyle(color: Colors.white24),
                prefixIcon: const Icon(Icons.search_rounded,
                    color: Colors.white38, size: 20),
                suffixIcon: Obx(() => _termoBusca.value.isNotEmpty
                    ? IconButton(
                  icon: const Icon(Icons.close_rounded,
                      color: Colors.white38, size: 18),
                  onPressed: () {
                    _buscaController.clear();
                    controller.carregarOSsConcluidas();
                  },
                )
                    : const SizedBox.shrink()),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
        ),
        Expanded(
          child: Obx(() {
            if (controller.isLoadingConcluidas.value) {
              return const OSSkeleton(itemCount: 3);
            }
            final lista = controller.osConcluidas;
            if (lista.isEmpty) {
              if (_termoBusca.value.isNotEmpty) {
                return _buildEmptySearch(_termoBusca.value);
              }
              return _buildEmptyState('concluida');
            }
            return RefreshIndicator(
              onRefresh: () =>
                  controller.carregarOSsConcluidas(busca: _termoBusca.value),
              color: const Color(0xFF00FF88),
              child: SnResponsiveCards(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                itemCount: lista.length,
                itemBuilder: (context, index) => OSCardWidget(
                  os: lista[index],
                  onTap: () => _mostrarDetalhesOSConcluida(lista[index]),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }

  Widget _buildEmptySearch(String termo) {
    return _buildVazio(
      Icons.search_off_rounded,
      'Nenhum resultado',
      'Nenhuma OS encontrada para "$termo"',
    );
  }

  Widget _buildEmptyState(String status) {
    final configs = {
      'pendente': [Icons.check_circle_outline_rounded, 'Nenhuma OS pendente',
        'Você não tem ordens de serviço pendentes.'],
      'em_execucao': [Icons.build_circle_outlined, 'Nenhuma OS em execução',
        'Você não está executando nenhuma OS.'],
      'retirada': [Icons.keyboard_return_rounded, 'Nenhuma retirada',
        'As OSs de retirada de equipamento aparecerão aqui.'],
      'concluida': [Icons.history_rounded, 'Nenhuma OS concluída',
        'As OSs finalizadas por você aparecerão aqui.'],
    };
    final c = configs[status]!;
    return _vazioAtualizavel(
        _buildVazio(c[0] as IconData, c[1] as String, c[2] as String));
  }

  Widget _buildErrorState(String erro) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline_rounded, size: 56,
                color: Colors.red.withOpacity(0.6)),
            const SizedBox(height: 16),
            const Text('Erro ao carregar OSs',
                style: TextStyle(color: Colors.white, fontSize: 18,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(erro,
                style: const TextStyle(color: Colors.white38, fontSize: 13),
                textAlign: TextAlign.center),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () => controller.carregarMinhasOSs(),
              icon: const Icon(Icons.refresh_rounded, color: Colors.black),
              label: const Text('Tentar novamente',
                  style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00FF88),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Tela vazia que AINDA aceita puxar pra baixo. Sem o ListView + physics
  // "AlwaysScrollable" o RefreshIndicator não tem o que rolar e o gesto morre.
  Widget _vazioAtualizavel(Widget filho) {
    return RefreshIndicator(
      onRefresh: _atualizarLista,
      color: const Color(0xFF00FF88),
      backgroundColor: const Color(0xFF1A1A1A),
      child: LayoutBuilder(
        builder: (context, constraints) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: constraints.maxHeight, child: filho),
          ],
        ),
      ),
    );
  }

  Widget _buildVazio(IconData icon, String titulo, String msg) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 56, color: Colors.white.withOpacity(0.06)),
            const SizedBox(height: 14),
            Text(titulo,
                style: const TextStyle(color: Colors.white, fontSize: 17,
                    fontWeight: FontWeight.bold),
                textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(msg,
                style: const TextStyle(color: Colors.white38, fontSize: 13),
                textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  // ── HEADER (saudação + resumo do dia) ────────────────────────

  @override
  Widget build(BuildContext context) {
    // 🖥️ No computador: painel de despacho (tabela + detalhe). No celular,
    // exatamente a tela de sempre (o código abaixo não mudou).
    if (SnDesktop.of(context)) return _buildDesktop(context);
    return Scaffold(
      backgroundColor: const Color(0xFF111111),
      body: Column(
        children: [
          _buildHeaderBar(context),
          _buildResumoCards(),

          // ── Conteúdo ────────────────────────────────────────
          Expanded(
            child: Obx(() {
              if (controller.isLoading.value) {
                return const OSSkeleton(itemCount: 3);
              }
              if (controller.erro.value.isNotEmpty) {
                return _buildErrorState(controller.erro.value);
              }
              return TabBarView(
                controller: _tabController,
                children: [
                  _buildListaOS(_pendentes, 'pendente'),
                  _buildListaOS(_emCampo, 'em_execucao'),
                  _buildListaOS(_retiradas, 'retirada'),
                  _buildListaConcluidas(),
                ],
              );
            }),
          ),
        ],
      ),
    );
  }


  // ═══════════════════════════════════════════════════════════════════════
  // 🖥️ MODO COMPUTADOR — painel de despacho
  //   cabeçalho → números do dia (filtram) → busca + prioridade → tabela
  //   + painel de detalhe à direita (lista-detalhe, como Linear/Stripe).
  // ═══════════════════════════════════════════════════════════════════════
  String? _selId;
  String _prioDesk = 'todas';
  String _buscaDesk = '';

  List<OrdemServico> _listaDaAba(int aba) {
    switch (aba) {
      case 0:
        return _pendentes;
      case 1:
        return _emCampo;
      case _abaRetirada:
        return _retiradas;
      default:
        return controller.osConcluidas.toList();
    }
  }

  static String _semAcento(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[áàâã]'), 'a')
      .replaceAll(RegExp('[éê]'), 'e')
      .replaceAll(RegExp('[í]'), 'i')
      .replaceAll(RegExp('[óôõ]'), 'o')
      .replaceAll(RegExp('[ú]'), 'u')
      .replaceAll('ç', 'c');

  List<OrdemServico> _filtrarDesk(List<OrdemServico> base) {
    final q = _semAcento(_buscaDesk.trim());
    return base.where((o) {
      if (_prioDesk != 'todas' && o.prioridade != _prioDesk) return false;
      if (q.isEmpty) return true;
      final alvo = _semAcento([
        o.numeroOs,
        o.clienteNome,
        o.nomeEstrutura ?? '',
        o.clienteLogin ?? '',
        o.clienteBairro ?? '',
        o.clienteCidade ?? '',
        o.clienteEndereco ?? '',
        o.tipoServico,
      ].join(' '));
      return alvo.contains(q);
    }).toList();
  }

  void _trocarAbaDesk(int i) {
    _tabAtual.value = i;
    if (_tabController.index != i) _tabController.index = i;
    setState(() => _selId = null);
    // Concluídas busca no servidor (o histórico não vem todo de uma vez).
    if (i == _abaConcluidas && _buscaController.text != _buscaDesk) {
      _buscaController.text = _buscaDesk;
    }
  }

  String _saudacao() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Bom dia';
    if (h < 18) return 'Boa tarde';
    return 'Boa noite';
  }

  static ({String texto, Color cor, IconData icone}) _statusInfo(String status) {
    switch (status) {
      case 'pendente':
        return (texto: 'Pendente', cor: SnColors.amber, icone: Icons.schedule_rounded);
      case 'reaberta':
        return (texto: 'Reaberta', cor: const Color(0xFFFF8A3D), icone: Icons.lock_open_rounded);
      case 'em_deslocamento':
        return (texto: 'Deslocando', cor: SnColors.blue, icone: Icons.directions_car_rounded);
      case 'em_execucao':
        return (texto: 'Em execução', cor: SnColors.cyan, icone: Icons.engineering_rounded);
      case 'concluida':
        return (texto: 'Concluída', cor: SnColors.brand, icone: Icons.check_circle_rounded);
      case 'reagendada':
        return (texto: 'Reagendada', cor: SnColors.purple, icone: Icons.event_repeat_rounded);
      case 'cancelada':
        return (texto: 'Cancelada', cor: SnColors.red, icone: Icons.block_rounded);
      default:
        return (texto: status, cor: SnColors.textMuted, icone: Icons.info_outline_rounded);
    }
  }

  static Color _corPrio(String p) {
    switch (p) {
      case 'urgente':
        return SnColors.red;
      case 'alta':
        return const Color(0xFFFF8A3D);
      case 'media':
        return SnColors.amber;
      case 'baixa':
        return SnColors.brand;
      default:
        return SnColors.textMuted;
    }
  }

  static String _rotuloPrio(String p) {
    switch (p) {
      case 'urgente':
        return 'Urgente';
      case 'alta':
        return 'Alta';
      case 'media':
        return 'Média';
      case 'baixa':
        return 'Baixa';
      default:
        return p.isEmpty ? '—' : p;
    }
  }

  static String _ha(DateTime? d) {
    if (d == null) return '—';
    final x = DateTime.now().difference(d);
    if (x.isNegative || x.inMinutes < 1) return 'agora';
    if (x.inMinutes < 60) return 'há ${x.inMinutes} min';
    if (x.inHours < 24) return 'há ${x.inHours} h';
    return 'há ${x.inDays} ${x.inDays == 1 ? 'dia' : 'dias'}';
  }

  static String _dataCurta(DateTime? d) {
    if (d == null) return '—';
    String dd(int v) => v.toString().padLeft(2, '0');
    return '${dd(d.day)}/${dd(d.month)} ${dd(d.hour)}:${dd(d.minute)}';
  }

  static Color _corSinal(OrdemServico o) {
    switch (o.nivelSinal) {
      case NivelSinal.bom:
        return SnColors.brand;
      case NivelSinal.atencao:
        return SnColors.amber;
      case NivelSinal.critico:
        return SnColors.red;
      case NivelSinal.desconhecido:
        return SnColors.textFaint;
    }
  }

  void _abrirExecucao(OrdemServico os) {
    Get.to(() => const ExecutarOSWizardScreen(), arguments: os);
  }

  Widget _buildDesktop(BuildContext context) {
    final usuario = Get.find<UsuarioController>();
    return Obx(() {
      final aba = _tabAtual.value;
      final concluidas = aba == _abaConcluidas;
      final carregando = concluidas ? controller.isLoadingConcluidas.value : controller.isLoading.value;
      final base = _listaDaAba(aba);
      final lista = _filtrarDesk(base);
      final sel = _selId == null ? null : lista.firstWhereOrNull((o) => o.id == _selId);

      final p = _pendentes.length;
      final e = _emCampo.length;
      final r = _retiradas.length;
      final c = controller.osConcluidas.length;
      final ativas = p + e + r;

      return SnPage(
        eyebrow: _dataHoje(),
        titulo: 'Ordens de Serviço',
        subtitulo: ativas == 0
            ? '${_saudacao()}, ${_primeiroNome()}. Nenhuma OS aberta no momento.'
            : '${_saudacao()}, ${_primeiroNome()}. $ativas OS ${ativas == 1 ? 'aberta' : 'abertas'} — $e em campo agora.',
        acoes: [
          if (usuario.isAdmin)
            SnBotao('Centro de Operações',
                icone: Icons.radar_rounded, onTap: () => Get.toNamed('/acompanhamento')),
          SnBotao.primario('Atualizar',
              icone: Icons.refresh_rounded,
              carregando: controller.isLoading.value || controller.isLoadingConcluidas.value,
              onTap: _atualizarLista),
        ],
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SnKpiGrade(larguraMin: 190, itens: [
            SnStatTile(
                rotulo: 'Pendentes',
                valor: p,
                icone: Icons.pending_actions_rounded,
                cor: SnColors.amber,
                detalhe: 'aguardando técnico',
                selecionado: aba == 0,
                onTap: () => _trocarAbaDesk(0)),
            SnStatTile(
                rotulo: 'Em campo',
                valor: e,
                icone: Icons.engineering_rounded,
                cor: SnColors.blue,
                detalhe: 'deslocando ou executando',
                selecionado: aba == 1,
                onTap: () => _trocarAbaDesk(1)),
            SnStatTile(
                rotulo: 'Retirada',
                valor: r,
                icone: Icons.keyboard_return_rounded,
                cor: OrdemServico.corRetirada,
                detalhe: 'recolher equipamento',
                selecionado: aba == _abaRetirada,
                onTap: () => _trocarAbaDesk(_abaRetirada)),
            SnStatTile(
                rotulo: 'Concluídas',
                valor: c,
                icone: Icons.task_alt_rounded,
                cor: SnColors.brand,
                detalhe: 'histórico recente',
                selecionado: concluidas,
                onTap: () => _trocarAbaDesk(_abaConcluidas)),
          ]),
          const SizedBox(height: SnSpace.x5),
          _toolbarDesk(base, lista.length, concluidas),
          const SizedBox(height: SnSpace.x3),
          Expanded(
            child: controller.erro.value.isNotEmpty && !concluidas
                ? SnSecao(
                    child: SnVazio(
                      icone: Icons.cloud_off_rounded,
                      cor: SnColors.red,
                      titulo: 'Não foi possível carregar as OS',
                      mensagem: controller.erro.value,
                      acao: SnBotao.primario('Tentar novamente',
                          icone: Icons.refresh_rounded, onTap: () => controller.carregarMinhasOSs()),
                    ),
                  )
                : SnSplit(
                    larguraDetalhe: 430,
                    principal: _tabelaDesk(lista, concluidas, carregando, aba),
                    detalhe: sel == null ? null : _detalheDesk(sel),
                  ),
          ),
        ]),
      );
    });
  }

  Widget _toolbarDesk(List<OrdemServico> base, int mostrando, bool concluidas) {
    int qtd(String prio) => base.where((o) => o.prioridade == prio).length;
    final filtrando = _prioDesk != 'todas' || _buscaDesk.isNotEmpty;
    return Row(children: [
      SnBusca(
        largura: 340,
        dica: concluidas ? 'Buscar no histórico (cliente)…' : 'Buscar cliente, nº da OS, bairro, login…',
        onChanged: (v) {
          setState(() => _buscaDesk = v);
          if (concluidas) _buscaController.text = v;
        },
      ),
      const SizedBox(width: SnSpace.x3),
      Expanded(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final pr in const ['todas', 'urgente', 'alta', 'media', 'baixa']) ...[
              SnChip(
                rotulo: pr == 'todas' ? 'Todas' : _rotuloPrio(pr),
                contagem: pr == 'todas' ? base.length : qtd(pr),
                cor: pr == 'todas' ? SnColors.textMuted : _corPrio(pr),
                selecionado: _prioDesk == pr,
                onTap: () => setState(() {
                  _prioDesk = pr;
                  _selId = null;
                }),
              ),
              const SizedBox(width: SnSpace.x2),
            ],
          ]),
        ),
      ),
      if (filtrando) ...[
        Text('$mostrando de ${base.length}', style: SnText.muted),
        const SizedBox(width: SnSpace.x2),
        SnBotao.fantasma('Limpar filtros',
            icone: Icons.filter_alt_off_rounded,
            onTap: () => setState(() {
                  _prioDesk = 'todas';
                  _selId = null;
                })),
      ],
    ]);
  }

  Widget _tabelaDesk(List<OrdemServico> lista, bool concluidas, bool carregando, int aba) {
    final vazio = (_buscaDesk.isNotEmpty || _prioDesk != 'todas')
        ? SnVazio(
            icone: Icons.search_off_rounded,
            cor: SnColors.textMuted,
            titulo: 'Nenhuma OS com esses filtros',
            mensagem: 'Tente outra busca ou limpe o filtro de prioridade.',
          )
        : SnVazio(
            icone: const [
              Icons.check_circle_outline_rounded,
              Icons.engineering_outlined,
              Icons.keyboard_return_rounded,
              Icons.history_rounded,
            ][aba.clamp(0, 3)],
            titulo: const [
              'Nada pendente por aqui',
              'Ninguém em campo agora',
              'Nenhuma retirada aberta',
              'Nenhuma OS concluída ainda',
            ][aba.clamp(0, 3)],
            mensagem: const [
              'Quando uma OS for atribuída, ela aparece nesta lista na hora.',
              'OS em deslocamento ou em execução aparecem aqui.',
              'As OS de retirada de equipamento ficam separadas nesta aba.',
              'As OS finalizadas aparecem aqui como histórico.',
            ][aba.clamp(0, 3)],
            acao: SnBotao('Atualizar', icone: Icons.refresh_rounded, onTap: _atualizarLista),
          );

    return SnTabela<OrdemServico>(
      itens: lista,
      carregando: carregando && lista.isEmpty,
      vazio: vazio,
      alturaLinha: 60,
      selecionado: (o) => o.id == _selId,
      corLateral: (o) => _corPrio(o.prioridade),
      onTap: (o) => setState(() => _selId = _selId == o.id ? null : o.id),
      rodape: (n) => '$n ${n == 1 ? 'ordem de serviço' : 'ordens de serviço'}'
          '${concluidas ? '' : ' · clique numa linha para ver os detalhes'}',
      acoes: concluidas
          ? null
          : (o) => SnIconButton(Icons.open_in_new_rounded,
              dica: 'Abrir execução', cor: SnColors.textMuted, onTap: () => _abrirExecucao(o)),
      larguraAcoes: 44,
      colunas: [
        SnColuna(
          titulo: 'OS',
          largura: 168,
          ordenarPor: (o) => o.numeroOs,
          celula: (o) => SnCelula('#${o.numeroOs}',
              mono: true, sub: concluidas ? _dataCurta(o.dataFim) : 'aberta ${_ha(o.dataAbertura)}'),
        ),
        SnColuna(
          titulo: 'Cliente',
          flex: 3,
          ordenarPor: (o) => o.clienteNome.toLowerCase(),
          celula: (o) => SnCelula(
            o.tipoOs == 'E' ? (o.nomeEstrutura ?? 'Estrutura #${o.idEstrutura}') : o.clienteNome,
            sub: o.tipoOs == 'E' ? 'Estrutura de rede' : (o.clienteLogin ?? o.clienteTelefone),
            lider: SnAvatar(
                nome: o.tipoOs == 'E' ? (o.nomeEstrutura ?? 'E') : o.clienteNome,
                cor: o.tipoOs == 'E' ? SnColors.blue : _statusInfo(o.status).cor,
                tamanho: 30),
          ),
        ),
        SnColuna(
          titulo: 'Serviço',
          opcional: true,
          flex: 3,
          ordenarPor: (o) => o.tipoServico.toLowerCase(),
          celula: (o) => SnCelula(o.tipoServico,
              sub: (o.observacoes ?? '').trim().replaceAll('\n', ' ')),
        ),
        SnColuna(
          titulo: 'Local',
          opcional: true,
          flex: 2,
          ordenarPor: (o) => '${o.clienteBairro ?? ''} ${o.clienteCidade ?? ''}'.toLowerCase(),
          celula: (o) => SnCelula((o.clienteBairro?.trim().isNotEmpty ?? false) ? o.clienteBairro! : '—',
              sub: o.clienteCidade),
        ),
        SnColuna(
          titulo: 'Status',
          largura: 126,
          ordenarPor: (o) => o.status,
          celula: (o) {
            final st = _statusInfo(o.status);
            return SnBadge(st.texto, cor: st.cor, ponto: true);
          },
        ),
        SnColuna(
          titulo: 'Prioridade',
          largura: 96,
          ordenarPor: (o) => const ['urgente', 'alta', 'media', 'baixa'].indexOf(o.prioridade),
          celula: (o) => Text(_rotuloPrio(o.prioridade),
              style: TextStyle(color: _corPrio(o.prioridade), fontSize: 12.5, fontWeight: FontWeight.w700)),
        ),
        SnColuna(
          titulo: 'Sinal',
          opcional: true,
          largura: 92,
          numerica: true,
          ordenarPor: (o) => o.sinalRx ?? -99,
          celula: (o) => o.temSinal
              ? Tooltip(
                  message: '${o.sinalExplicacao} · medido ${o.sinalIdadeTexto}',
                  child: Text(o.sinalFormatado.replaceAll(' dBm', ''),
                      style: SnText.mono.copyWith(color: o.sinalDesatualizado ? SnColors.textMuted : _corSinal(o))),
                )
              : const Text('—', style: TextStyle(color: SnColors.textFaint)),
        ),
      ],
    );
  }

  Widget _detalheDesk(OrdemServico os) {
    final st = _statusInfo(os.status);
    final concluida = os.status == 'concluida';
    return SnPainelDetalhe(
      key: ValueKey(os.id),
      onFechar: () => setState(() => _selId = null),
      topo: Wrap(spacing: 6, runSpacing: 6, children: [
        SnBadge(st.texto, cor: st.cor, icone: st.icone),
        SnBadge(_rotuloPrio(os.prioridade), cor: _corPrio(os.prioridade), ponto: true),
        if (os.isRetirada) const SnBadge('Retirada', cor: OrdemServico.corRetirada, icone: Icons.keyboard_return_rounded),
        if (os.tipoOs == 'E') const SnBadge('Estrutura', cor: SnColors.blue, icone: Icons.cell_tower_rounded),
        if (os.acessoBloqueado) const SnBadge('Acesso bloqueado', cor: SnColors.red, icone: Icons.lock_rounded),
      ]),
      titulo: 'OS #${os.numeroOs}',
      subtitulo: os.tipoServico,
      corpo: [
        if (os.observacoes != null && os.observacoes!.trim().isNotEmpty) ...[
          const SizedBox(height: SnSpace.x2),
          Container(
            padding: const EdgeInsets.all(SnSpace.x3),
            decoration: BoxDecoration(
              color: SnColors.amber.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(SnRadius.md),
              border: Border.all(color: SnColors.amber.withValues(alpha: 0.25)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.assignment_outlined, size: 16, color: SnColors.amber),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('O QUE FAZER', style: SnText.label.copyWith(color: SnColors.amber)),
                  const SizedBox(height: 4),
                  SelectableText(os.observacoes!.trim(),
                      style: const TextStyle(color: SnColors.text, fontSize: 13, height: 1.45)),
                ]),
              ),
            ]),
          ),
        ],
        if (os.tipoOs != 'E') ...[
          const SnRotuloGrupo('Cliente e rede'),
          const SizedBox(height: SnSpace.x1),
          OSClienteInfo(os: os, mostrarNome: true, detalharSinal: true),
        ] else ...[
          const SnRotuloGrupo('Estrutura'),
          SnInfoLinha(icone: Icons.cell_tower_rounded, rotulo: 'Nome', valor: os.nomeEstrutura),
          SnInfoLinha(icone: Icons.tag_rounded, rotulo: 'Código', valor: os.idEstrutura),
        ],
        const SnRotuloGrupo('Linha do tempo'),
        SnInfoLinha(icone: Icons.flag_outlined, rotulo: 'Aberta', valor: '${_dataCurta(os.dataAbertura)}  ·  ${_ha(os.dataAbertura)}'),
        if (os.dataInicio != null)
          SnInfoLinha(icone: Icons.play_circle_outline_rounded, rotulo: 'Início', valor: _dataCurta(os.dataInicio)),
        if (os.dataFim != null)
          SnInfoLinha(icone: Icons.task_alt_rounded, rotulo: 'Concluída', valor: _dataCurta(os.dataFim)),
        if (os.dataInicio != null && os.dataFim != null)
          SnInfoLinha(
              icone: Icons.timer_outlined,
              rotulo: 'Duração',
              valor: () {
                final d = os.dataFim!.difference(os.dataInicio!);
                return d.inHours > 0 ? '${d.inHours} h ${d.inMinutes % 60} min' : '${d.inMinutes} min';
              }()),
        if (os.status == 'em_execucao' && os.dataInicio != null)
          SnInfoLinha(
              icone: Icons.timer_outlined,
              rotulo: 'Em execução',
              valor: _ha(os.dataInicio).replaceFirst('há ', ''),
              corValor: SnColors.cyan),
      ],
      rodape: [
        if (!concluida)
          Expanded(
            child: SnBotao.primario('Abrir execução',
                icone: Icons.play_arrow_rounded, onTap: () => _abrirExecucao(os)),
          ),
        SnBotao('Copiar nº',
            icone: Icons.copy_rounded,
            onTap: () {
              Clipboard.setData(ClipboardData(text: os.numeroOs));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Número da OS copiado'),
                duration: Duration(seconds: 1),
              ));
            }),
      ],
    );
  }

  // Barra do topo no PADRÃO das outras telas (gradiente + título à esquerda),
  // com o círculo de perfil (cor por cargo) à direita. Sem logo, sem "voltar".
  Widget _buildHeaderBar(BuildContext context) {
    final usuario = Get.find<UsuarioController>();
    // Fundo do topo na cor do cargo (MESMO padrão da tela de EPI):
    // admin=marrom, gestor=azul, técnico=verde — sempre escurecendo pro #111.
    final corFundo = usuario.isAdmin
        ? const Color(0xFF2A1A08)
        : usuario.isGestorSeguranca
            ? const Color(0xFF0A1A2A)
            : const Color(0xFF0D2B1F);
    return Container(
      padding: EdgeInsets.only(
        top: MediaQuery.of(context).padding.top + 12,
        bottom: 16,
        left: 16,
        right: 16,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [corFundo, const Color(0xFF111111)],
          stops: const [0.0, 0.8],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _dataHoje(),
                  style: const TextStyle(
                      color: Colors.white38,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 2),
                Text(
                  'Olá, ${_primeiroNome()}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3),
                ),
              ],
            ),
          ),
          // Botão de ATUALIZAR sempre visível. Antes só dava pra atualizar
          // puxando a lista pra baixo — e sem nenhuma OS não havia o que puxar,
          // então o técnico ficava preso na tela vazia sem jeito de recarregar.
          Obx(() {
            final carregando = controller.isLoading.value ||
                controller.isLoadingConcluidas.value;
            if (carregando) {
              return const Padding(
                padding: EdgeInsets.only(left: 6),
                child: SizedBox(
                  width: 38,
                  height: 38,
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Color(0xFF00FF88)),
                    ),
                  ),
                ),
              );
            }
            return _headerAction(Icons.refresh_rounded, Colors.white70,
                'Atualizar OS', _atualizarLista);
          }),
          const SizedBox(width: 6),
          _profileCircle(usuario),
        ],
      ),
    );
  }

  // Recarrega a aba que está aberta (concluídas tem endpoint/busca próprios).
  // ⚠️ Concluídas é o índice 3 desde que a aba Retirada entrou no meio (era 2).
  Future<void> _atualizarLista() async {
    if (_tabAtual.value == _abaConcluidas) {
      await controller.carregarOSsConcluidas(busca: _termoBusca.value);
    } else {
      await controller.carregarMinhasOSs();
    }
  }

  // Círculo de perfil: inicial + borda na cor do cargo
  // (admin=laranja, gestor=azul, técnico=verde). Toca → abre o Perfil.
  Widget _profileCircle(UsuarioController usuario) {
    final cor = usuario.isAdmin
        ? const Color(0xFFFF9800)
        : usuario.isGestorSeguranca
            ? const Color(0xFF2196F3)
            : const Color(0xFF00FF88);
    return GestureDetector(
      onTap: () => Get.toNamed('/seguranca/perfil'),
      child: Container(
        width: 42,
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: cor.withOpacity(0.15),
          border: Border.all(color: cor, width: 2),
        ),
        child: Text(
          _iniciais(),
          style: TextStyle(
              color: cor, fontSize: 14, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  // Cards de resumo (dashboard) logo abaixo do topo. Tocar filtra a lista.
  Widget _buildResumoCards() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Obx(() {
        final p = _pendentes.length;
        final e = _emCampo.length;
        final r = _retiradas.length;
        final c = controller.osConcluidas.length;
        final ativa = _tabAtual.value;
        // ⚠️ Com 4 cards o espaço fica curto no celular (~80px cada num 375px),
        // por isso os vãos e o padding são menores que os de 3 cards. Os
        // rótulos têm ellipsis, então nada estoura em tela estreita.
        return Row(
          children: [
            _statCard(0, 'Pendentes', p, Icons.pending_actions_rounded,
                const Color(0xFFFFB020), ativa == 0),
            const SizedBox(width: 8),
            _statCard(1, 'Em campo', e, Icons.engineering_rounded,
                const Color(0xFF3B9EFF), ativa == 1),
            const SizedBox(width: 8),
            _statCard(_abaRetirada, 'Retirada', r, Icons.keyboard_return_rounded,
                OrdemServico.corRetirada, ativa == _abaRetirada),
            const SizedBox(width: 8),
            _statCard(_abaConcluidas, 'Concluídas', c, Icons.check_circle_rounded,
                const Color(0xFF00FF88), ativa == _abaConcluidas),
          ],
        );
      }),
    );
  }

  // Botão de ação do header (fundo translúcido pra combinar com o gradiente).
  Widget _headerAction(
      IconData icon, Color cor, String tooltip, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Material(
        color: Colors.white.withOpacity(0.06),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Tooltip(
            message: tooltip,
            child: Padding(
              padding: const EdgeInsets.all(9),
              child: Icon(icon, color: cor, size: 20),
            ),
          ),
        ),
      ),
    );
  }

  // Card de resumo: mostra a contagem e, ao tocar, troca a lista exibida.
  Widget _statCard(int index, String label, int count, IconData icon,
      Color cor, bool ativa) {
    return Expanded(
      child: GestureDetector(
        onTap: () => _tabController.animateTo(index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 9),
          decoration: BoxDecoration(
            color: ativa ? cor.withOpacity(0.16) : const Color(0xFF1A1A1A),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: ativa ? cor.withOpacity(0.65) : Colors.white.withOpacity(0.06),
              width: 1.4,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: cor, size: 20),
              const SizedBox(height: 8),
              Text(
                '$count',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    height: 1),
              ),
              const SizedBox(height: 2),
              // FittedBox pra "Concluídas" caber num card de ~80px em vez de
              // virar "Concl…" — encolhe a fonte só onde falta espaço.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  label,
                  maxLines: 1,
                  style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 11,
                      fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// OSSkeleton inalterado
class OSSkeleton extends StatelessWidget {
  final int itemCount;
  const OSSkeleton({super.key, this.itemCount = 3});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: itemCount,
      itemBuilder: (context, index) => Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A1A),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              SkeletonLoader(width: 50, height: 20,
                  borderRadius: BorderRadius.circular(8)),
              const Spacer(),
              SkeletonLoader(width: 80, height: 24,
                  borderRadius: BorderRadius.circular(12)),
            ]),
            const SizedBox(height: 12),
            SkeletonLoader(width: double.infinity, height: 20,
                borderRadius: BorderRadius.circular(8)),
            const SizedBox(height: 8),
            SkeletonLoader(width: 200, height: 16,
                borderRadius: BorderRadius.circular(8)),
          ],
        ),
      ),
    );
  }
}
