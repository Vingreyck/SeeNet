// lib/admin/dashboard_admin.view.dart — REDESIGN
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import '../services/auth_service.dart';
import '../services/equipes_service.dart';
import '../widgets/filtro_equipes.dart';
import '../design/sn_desktop.dart';
import 'dashboard_filtros.dart';

class DashboardAdminView extends StatefulWidget {
  const DashboardAdminView({super.key});

  @override
  State<DashboardAdminView> createState() => _DashboardAdminViewState();
}

class _DashboardAdminViewState extends State<DashboardAdminView>
    with SingleTickerProviderStateMixin {
  final String baseUrl = 'https://seenet-production.up.railway.app/api';
  bool isLoading = true;
  Map<String, dynamic>? dados;

  late AnimationController _fadeCtrl;

  // 👥 Filtro por equipe (lembrado no aparelho, o mesmo do Centro de Operações).
  ListaEquipes? _equipes;
  FiltroEquipes _filtroEq = EquipesService.lerFiltro();
  int _pedido = 0; // descarta resposta velha se o filtro mudar no meio

  // 📅 Período e 🏷️ assunto (valem só enquanto a tela está aberta).
  FiltroPeriodo _periodo = FiltroPeriodo.padrao;
  final Set<String> _assuntos = {};
  List<AssuntoDash> _opcoesAssunto = const [];

  Map<String, String> get _consulta => {
        ..._filtroEq.query,
        ..._periodo.query(DateTime.now()),
        if (_assuntos.isNotEmpty) 'assuntos': (_assuntos.toList()..sort()).join(','),
      };

  void _mudouFiltro() {
    setState(() {});
    _carregar();
  }

  Future<void> _abrirAssuntos() async {
    final r = await escolherAssuntos(context, opcoes: _opcoesAssunto, marcados: _assuntos);
    if (r == null) return;
    _assuntos
      ..clear()
      ..addAll(r);
    _mudouFiltro();
  }

  Widget _barraFiltros() => BarraFiltrosDashboard(
        periodo: _periodo,
        assuntos: _assuntos,
        onPeriodo: (p) {
          _periodo = p;
          _mudouFiltro();
        },
        onAssuntos: _abrirAssuntos,
        onLimparAssuntos: () {
          _assuntos.clear();
          _mudouFiltro();
        },
      );

  String get _nomePeriodo => _periodo.rotulo(DateTime.now()).toLowerCase();

  Map<String, String> get _headers {
    final auth = Get.find<AuthService>();
    return {
      'Authorization': 'Bearer ${auth.token}',
      'X-Tenant-Code': auth.tenantCode ?? '',
    };
  }

  // ── FUNÇÕES INALTERADAS ──────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _fadeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 500));
    _carregar();
    _carregarEquipes();
  }

  Future<void> _carregarEquipes() async {
    final l = await EquipesService.carregar();
    if (!mounted || l == null) return;
    final limpo = _filtroEq.limpo(l.equipes); // equipe apagada sai do filtro
    final mudou = limpo.equipes.length != _filtroEq.equipes.length;
    setState(() {
      _equipes = l;
      _filtroEq = limpo;
    });
    if (mudou) {
      EquipesService.salvarFiltro(limpo);
      _carregar();
    }
  }

  void _aplicarFiltroEquipes(FiltroEquipes f) {
    EquipesService.salvarFiltro(f);
    setState(() => _filtroEq = f);
    _carregar();
    _carregarEquipes(); // pega mudanças feitas em "Gerenciar equipes"
  }

  /// "Robson e Junior · 4 pessoas" quando o servidor aplicou o filtro.
  String? get _textoFiltro {
    if (!_filtroEq.ativo || _equipes == null) return null;
    final f = dados?['filtro_equipe'];
    final rot = _filtroEq.rotulo(_equipes!.equipes);
    if (f is Map && f['pessoas'] != null) {
      final n = int.tryParse('${f['pessoas']}') ?? 0;
      return '$rot · $n pessoa${n == 1 ? '' : 's'}';
    }
    return rot;
  }

  Widget _botaoEquipes({bool compacto = false}) => BotaoFiltroEquipes(
        lista: _equipes,
        filtro: _filtroEq,
        compacto: compacto,
        onChanged: _aplicarFiltroEquipes,
      );

  @override
  void dispose() {
    _fadeCtrl.dispose();
    super.dispose();
  }

  Future<void> _carregar() async {
    final meu = ++_pedido;
    try {
      setState(() => isLoading = true);
      final uri = Uri.parse('$baseUrl/ordens-servico/dashboard');
      final response = await http.get(
        uri.replace(queryParameters: _consulta),
        headers: _headers,
      );
      if (meu != _pedido) return; // o filtro mudou enquanto carregava
      if (response.statusCode == 200) {
        final body = json.decode(response.body);
        if (mounted) {
          setState(() {
            dados = body['data'];
            _opcoesAssunto = AssuntoDash.ler(dados?['por_assunto']);
          });
          _fadeCtrl.forward(from: 0);
        }
      }
    } catch (e) {
      // ignore
    } finally {
      if (mounted && meu == _pedido) setState(() => isLoading = false);
    }
  }

  // ── BUILD ────────────────────────────────────────────────────

  // ═══════════════════════════════════════════════════════════════════════
  // 🖥️ MODO COMPUTADOR — painel de indicadores (o celular segue igual)
  // ═══════════════════════════════════════════════════════════════════════
  static const _statusDesk = [
    ('pendente', 'Pendentes', Icons.schedule_rounded, SnColors.amber),
    ('em_deslocamento', 'Deslocando', Icons.directions_car_rounded, SnColors.blue),
    ('em_execucao', 'Em execução', Icons.build_rounded, SnColors.cyan),
    ('concluida', 'Concluídas', Icons.check_circle_rounded, SnColors.brand),
    ('cancelada', 'Canceladas', Icons.cancel_rounded, SnColors.red),
  ];

  int _int(dynamic v) => int.tryParse('${v ?? 0}') ?? 0;

  Widget _buildDesktop(BuildContext context) {
    final d = dados;
    final porStatus = <String, int>{};
    for (final i in (d?['por_status'] as List? ?? const [])) {
      final st = (i['status'] ?? '').toString();
      if (st.isEmpty) continue;
      porStatus[st] = (porStatus[st] ?? 0) + _int(i['total']);
    }
    final porTec = <String, Map<String, int>>{};
    for (final i in (d?['por_tecnico'] as List? ?? const [])) {
      final nome = (i['tecnico'] ?? '—').toString();
      final st = (i['status'] ?? '').toString();
      porTec.putIfAbsent(nome, () => {});
      porTec[nome]![st] = (porTec[nome]![st] ?? 0) + _int(i['total']);
    }
    final prod = (d?['produtividade'] as List? ?? const []).cast<Map>();
    final dias = _int(d?['dias_decorridos']).clamp(1, 31);
    final osMes = porTec.values.fold<int>(0, (t, m) => t + m.values.fold<int>(0, (a, b) => a + b));
    final concluidasMes = prod.fold<int>(0, (t, p) => t + _int(p['concluidas']));
    double? mediaPond(String campo) {
      var soma = 0.0, peso = 0;
      for (final p in prod) {
        final v = p[campo];
        if (v == null) continue;
        final n = _int(p['concluidas']);
        soma += (v as num) * n;
        peso += n;
      }
      return peso == 0 ? null : soma / peso;
    }

    final deslMed = mediaPond('media_deslocamento_min');
    final execMed = mediaPond('media_execucao_min');

    return SnPage(
      eyebrow: 'ADMINISTRAÇÃO',
      titulo: 'Dashboard',
      subtitulo: [
        d?['mes_referencia'] != null
            ? 'Indicadores de ${d!['mes_referencia']}.'
            : 'Indicadores das ordens de serviço do período.',
        if (_assuntos.isNotEmpty) 'Assuntos filtrados: ${_assuntos.length}.',
        if (_textoFiltro != null) 'Equipe: $_textoFiltro.',
      ].join(' '),
      acento: SnColors.admin,
      rolar: true,
      onVoltar: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
      acoes: [
        _botaoEquipes(),
        SnBotao.primario('Atualizar', icone: Icons.refresh_rounded, carregando: isLoading, onTap: _carregar),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _barraFiltros(),
        const SizedBox(height: SnSpace.x4),
        isLoading && d == null
          ? Column(children: [
              const SnSkeleton(altura: 96, raio: 16),
              const SizedBox(height: SnSpace.x4),
              Row(children: const [
                Expanded(child: SnSkeleton(altura: 220, raio: 16)),
                SizedBox(width: SnSpace.x4),
                Expanded(child: SnSkeleton(altura: 220, raio: 16)),
              ]),
            ])
          : d == null
              ? SizedBox(
                  height: 380,
                  child: SnVazio(
                    icone: Icons.cloud_off_rounded,
                    cor: SnColors.amber,
                    titulo: 'Não deu para carregar os indicadores',
                    mensagem: 'Verifique a conexão e tente de novo.',
                    acao: SnBotao.primario('Tentar de novo', icone: Icons.refresh_rounded, onTap: _carregar),
                  ),
                )
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SnKpiGrade(itens: [
                    SnStatTile(
                        rotulo: 'OS abertas no período',
                        valor: osMes,
                        icone: Icons.assignment_outlined,
                        cor: SnColors.blue),
                    SnStatTile(
                        rotulo: 'Concluídas no período',
                        valor: concluidasMes,
                        detalhe: '${(concluidasMes / dias).toStringAsFixed(1).replaceAll('.', ',')} por dia',
                        icone: Icons.task_alt_rounded,
                        cor: SnColors.brand),
                    // Mesma conta da tabela de produtividade (ignora OS
                    // esquecida aberta por dias). A média "crua" do servidor
                    // (tempo_medio_horas) misturava esses casos e dava 2 h
                    // contra 16 min da tabela — números brigando na tela.
                    SnStatTile(
                        rotulo: 'Execução média',
                        valor: 0,
                        valorTexto: _fmtMin(execMed),
                        detalhe: 'da chegada até finalizar',
                        icone: Icons.timer_outlined,
                        cor: SnColors.cyan),
                    SnStatTile(
                        rotulo: 'Concluídas no prazo',
                        valor: 0,
                        valorTexto: '${d['taxa_conclusao_prazo'] ?? 0}%',
                        detalhe: 'das OS agendadas do período',
                        icone: Icons.verified_outlined,
                        cor: SnColors.amber),
                  ]),
                  const SizedBox(height: SnSpace.x4),
                  IntrinsicHeight(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(flex: 3, child: _deskSituacao(porStatus)),
                      const SizedBox(width: SnSpace.x4),
                      Expanded(flex: 2, child: _deskRitmo(deslMed, execMed, concluidasMes, dias)),
                    ]),
                  ),
                  const SizedBox(height: SnSpace.x4),
                  _deskPorEquipeEAssunto(d),
                  const SizedBox(height: SnSpace.x4),
                  _deskProdutividade(prod, dias),
                  const SizedBox(height: SnSpace.x4),
                  _deskPorTecnico(porTec),
                ]),
      ]),
    );
  }

  /// "Quantas instalações cada equipe fez" = filtra o assunto lá em cima e olha
  /// a lista de equipes; e a lista de assuntos mostra o que mais foi feito.
  Widget _deskPorEquipeEAssunto(Map<String, dynamic> d) {
    final equipes = (d['por_equipe'] as List? ?? const []).cast<Map>();
    final semEquipe = d['sem_equipe_concluidas'] == null ? null : _int(d['sem_equipe_concluidas']);
    final assuntos = AssuntoDash.ler(d['por_assunto']);
    final linhasEq = <(String, int, String)>[
      for (final e in equipes)
        ('${e['equipe']}', _int(e['concluidas']),
            '${_int(e['tecnicos'])} ${_int(e['tecnicos']) == 1 ? 'técnico' : 'técnicos'}'),
      if (semEquipe != null && semEquipe > 0) ('Sem equipe', semEquipe, 'técnicos fora de equipes'),
    ];
    final quando = _nomePeriodo;
    final filtroTxt = _assuntos.isEmpty ? 'todos os assuntos' : '${_assuntos.length} assunto(s) escolhido(s)';
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: SnSecao(
            titulo: 'Concluídas por equipe',
            subtitulo: '$quando · $filtroTxt',
            icone: Icons.groups_2_rounded,
            corIcone: SnColors.blue,
            child: _listaBarras(
              linhasEq,
              vazio: 'Nenhuma OS concluída por equipe neste período.',
              cor: SnColors.blue,
            ),
          ),
        ),
        const SizedBox(width: SnSpace.x4),
        Expanded(
          child: SnSecao(
            titulo: 'Por assunto',
            subtitulo: 'OS concluídas em $quando · toque em "Todos os assuntos" pra filtrar',
            icone: Icons.sell_outlined,
            corIcone: SnColors.amber,
            child: _listaBarras(
              [for (final a in assuntos.take(12)) (a.rotulo, a.concluidas, 'ID ${a.id}')],
              vazio: 'Nenhuma OS concluída neste período.',
              cor: SnColors.amber,
            ),
          ),
        ),
      ]),
    );
  }

  Widget _listaBarras(List<(String, int, String)> linhas, {required String vazio, required Color cor}) {
    if (linhas.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(vazio, style: const TextStyle(color: SnColors.textMuted, fontSize: 13)),
      );
    }
    final maior = linhas.fold<int>(1, (m, l) => l.$2 > m ? l.$2 : m);
    return Column(children: [
      for (final l in linhas)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            Expanded(
              flex: 5,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.$1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                Text(l.$3, style: const TextStyle(color: SnColors.textMuted, fontSize: 11)),
              ]),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 4,
              child: LayoutBuilder(builder: (_, c) => Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: (c.maxWidth * l.$2 / maior).clamp(4.0, c.maxWidth),
                      height: 10,
                      decoration: BoxDecoration(
                        color: cor.withValues(alpha: 0.75),
                        borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                      ),
                    ),
                  )),
            ),
            SizedBox(
              width: 44,
              child: Text('${l.$2}', textAlign: TextAlign.right, style: SnText.mono),
            ),
          ]),
        ),
    ]);
  }

  /// Uma barra só, dividida por situação (parte de um todo) + legenda com números.
  Widget _deskSituacao(Map<String, int> porStatus) {
    final total = porStatus.values.fold<int>(0, (a, b) => a + b);
    final itens = [
      for (final s in _statusDesk)
        if ((porStatus[s.$1] ?? 0) > 0) (s, porStatus[s.$1]!),
    ];
    return SnSecao(
      titulo: 'Situação de todas as OS',
      subtitulo: '$total no total',
      icone: Icons.donut_large_rounded,
      corIcone: SnColors.blue,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (total == 0)
          const Text('Sem OS registradas.', style: SnText.muted)
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 14,
              child: Row(children: [
                for (int i = 0; i < itens.length; i++) ...[
                  if (i > 0) const SizedBox(width: 2),
                  Expanded(
                    flex: (itens[i].$2 * 1000 ~/ total).clamp(1, 1000),
                    child: Tooltip(
                      message: '${itens[i].$1.$2}: ${itens[i].$2} '
                          '(${(itens[i].$2 * 100 / total).toStringAsFixed(0)}%)',
                      child: Container(color: itens[i].$1.$4),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        const SizedBox(height: SnSpace.x5),
        Wrap(spacing: SnSpace.x6, runSpacing: SnSpace.x4, children: [
          for (final s in _statusDesk)
            SizedBox(
              width: 132,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Icon(s.$3, size: 15, color: s.$4),
                ),
                const SizedBox(width: 8),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${porStatus[s.$1] ?? 0}', style: SnText.number.copyWith(fontSize: 20)),
                  Text(
                      total == 0
                          ? s.$2
                          : '${s.$2} · ${((porStatus[s.$1] ?? 0) * 100 / total).toStringAsFixed(0)}%',
                      style: SnText.muted.copyWith(fontSize: 11.5)),
                ]),
              ]),
            ),
        ]),
      ]),
    );
  }

  Widget _deskRitmo(double? desl, double? exec, int concluidas, int dias) {
    Widget linha(IconData i, String rotulo, String valor, String dica) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: SnColors.surface3, borderRadius: BorderRadius.circular(10)),
              child: Icon(i, size: 16, color: SnColors.textMuted),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(rotulo, style: const TextStyle(color: SnColors.text, fontSize: 13, fontWeight: FontWeight.w600)),
                Text(dica, style: SnText.muted.copyWith(fontSize: 11.5)),
              ]),
            ),
            Text(valor, style: SnText.number.copyWith(fontSize: 20)),
          ]),
        );
    return SnSecao(
      titulo: 'Ritmo da equipe no mês',
      icone: Icons.speed_rounded,
      corIcone: SnColors.cyan,
      child: Column(children: [
        linha(Icons.directions_car_outlined, 'Deslocamento médio', _fmtMin(desl), 'da saída até chegar no cliente'),
        linha(Icons.route_outlined, 'Atendimento completo', _fmtMin(desl == null && exec == null ? null : (desl ?? 0) + (exec ?? 0)),
            'da saída até finalizar (média)'),
        linha(Icons.calendar_today_outlined, 'Dias contados', '$dias', 'dias do mês até hoje'),
      ]),
    );
  }

  Widget _deskProdutividade(List<Map> prod, int dias) {
    final maxConc = prod.fold<int>(1, (m, p) => _int(p['concluidas']) > m ? _int(p['concluidas']) : m);
    final altura = 40.0 + 52.0 * (prod.isEmpty ? 3 : prod.length) + 44.0;
    return SnSecao(
      titulo: 'Produtividade por técnico',
      subtitulo: 'OS concluídas no mês e tempos médios',
      icone: Icons.leaderboard_rounded,
      corIcone: SnColors.brand,
      padding: const EdgeInsets.fromLTRB(SnSpace.x3, SnSpace.x3, SnSpace.x3, SnSpace.x3),
      child: SizedBox(
        height: altura.clamp(220.0, 900.0),
        child: SnTabela<Map>(
          itens: prod,
          alturaLinha: 52,
          rodape: (n) => '$n ${n == 1 ? 'técnico' : 'técnicos'} com OS concluída',
          vazio: const SnVazio(
            icone: Icons.insights_outlined,
            titulo: 'Nenhuma OS concluída neste mês ainda',
            mensagem: 'Os números aparecem conforme as OS forem finalizadas.',
          ),
          colunas: [
            SnColuna(
              titulo: 'Técnico',
              flex: 3,
              ordenarPor: (p) => (p['tecnico'] ?? '').toString().toLowerCase(),
              celula: (p) => SnCelula((p['tecnico'] ?? '—').toString(),
                  lider: SnAvatar(nome: (p['tecnico'] ?? '?').toString(), cor: SnColors.tecnico, tamanho: 30)),
            ),
            SnColuna(
              titulo: 'Concluídas',
              flex: 3,
              ordenarPor: (p) => _int(p['concluidas']),
              celula: (p) {
                final n = _int(p['concluidas']);
                return Row(children: [
                  SizedBox(
                    width: 28,
                    child: Text('$n', style: SnText.mono, textAlign: TextAlign.right),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LayoutBuilder(builder: (_, c) {
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: Tooltip(
                          message: '$n ${n == 1 ? 'OS concluída' : 'OS concluídas'}',
                          child: Container(
                            width: (c.maxWidth * n / maxConc).clamp(4.0, c.maxWidth),
                            height: 10,
                            decoration: BoxDecoration(
                              color: SnColors.brand.withValues(alpha: 0.75),
                              borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ]);
              },
            ),
            SnColuna(
              titulo: 'OS por dia',
              largura: 110,
              numerica: true,
              ordenarPor: (p) => _int(p['concluidas']),
              celula: (p) => Text((_int(p['concluidas']) / dias).toStringAsFixed(1).replaceAll('.', ','),
                  style: SnText.mono),
            ),
            SnColuna(
              titulo: 'Deslocamento',
              largura: 130,
              numerica: true,
              ordenarPor: (p) => (p['media_deslocamento_min'] as num?) ?? 99999,
              celula: (p) => Text(_fmtMin(p['media_deslocamento_min']), style: SnText.mono),
            ),
            SnColuna(
              titulo: 'Execução',
              largura: 120,
              numerica: true,
              ordenarPor: (p) => (p['media_execucao_min'] as num?) ?? 99999,
              celula: (p) => Text(_fmtMin(p['media_execucao_min']), style: SnText.mono),
            ),
          ],
        ),
      ),
    );
  }

  Widget _deskPorTecnico(Map<String, Map<String, int>> porTec) {
    final linhas = porTec.entries.toList()
      ..sort((a, b) => b.value.values.fold<int>(0, (x, y) => x + y).compareTo(a.value.values.fold<int>(0, (x, y) => x + y)));
    final maxTotal = linhas.isEmpty ? 1 : linhas.first.value.values.fold<int>(0, (x, y) => x + y).clamp(1, 1 << 30);
    return SnSecao(
      titulo: 'OS do mês por técnico',
      subtitulo: 'Cada barra mostra como estão as OS abertas no mês',
      icone: Icons.stacked_bar_chart_rounded,
      corIcone: SnColors.blue,
      acoes: [
        Wrap(spacing: 14, children: [
          for (final s in _statusDesk)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                  width: 10, height: 10, decoration: BoxDecoration(color: s.$4, borderRadius: BorderRadius.circular(3))),
              const SizedBox(width: 5),
              Text(s.$2, style: SnText.muted.copyWith(fontSize: 11.5)),
            ]),
        ]),
      ],
      child: linhas.isEmpty
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: SnSpace.x4),
              child: Text('Nenhuma OS aberta neste mês.', style: SnText.muted),
            )
          : Column(children: [
              for (final l in linhas)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    SizedBox(
                      width: 210,
                      child: Text(l.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: SnColors.text, fontSize: 13)),
                    ),
                    Expanded(
                      child: LayoutBuilder(builder: (_, c) {
                        final total = l.value.values.fold<int>(0, (x, y) => x + y);
                        final larg = c.maxWidth * total / maxTotal;
                        final partes = [
                          for (final s in _statusDesk)
                            if ((l.value[s.$1] ?? 0) > 0) (s, l.value[s.$1]!),
                        ];
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: SizedBox(
                            width: larg.clamp(6.0, c.maxWidth),
                            height: 14,
                            child: ClipRRect(
                              borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                              child: Row(children: [
                                for (int i = 0; i < partes.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 2),
                                  Expanded(
                                    flex: partes[i].$2,
                                    child: Tooltip(
                                      message: '${l.key} — ${partes[i].$1.$2}: ${partes[i].$2}',
                                      child: Container(color: partes[i].$1.$4),
                                    ),
                                  ),
                                ],
                              ]),
                            ),
                          ),
                        );
                      }),
                    ),
                    SizedBox(
                      width: 48,
                      child: Text('${l.value.values.fold<int>(0, (x, y) => x + y)}',
                          textAlign: TextAlign.right, style: SnText.mono),
                    ),
                  ]),
                ),
            ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (SnDesktop.of(context)) return _buildDesktop(context);
    return Scaffold(
      backgroundColor: const Color(0xFF111111),
      body: Column(
        children: [
          // ── Header ──────────────────────────────────────────
          Container(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top + 12,
              bottom: 16, left: 8, right: 16,
            ),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF1A1A2A), Color(0xFF111111)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_rounded,
                      color: Colors.white),
                  onPressed: () => Navigator.pop(context),
                ),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00FF88).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: const Color(0xFF00FF88).withOpacity(0.2)),
                  ),
                  child: const Icon(Icons.bar_chart_rounded,
                      color: Color(0xFF00FF88), size: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Dashboard',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3)),
                      if (dados?['mes_referencia'] != null)
                        Text(dados!['mes_referencia'],
                            style: const TextStyle(
                                color: Colors.white38, fontSize: 11)),
                      if (_textoFiltro != null)
                        Text('Equipe: $_textoFiltro',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Color(0xFF00FF88), fontSize: 11)),
                    ],
                  ),
                ),
                _botaoEquipes(compacto: true),
                IconButton(
                  icon: const Icon(Icons.refresh_rounded,
                      color: Colors.white38, size: 20),
                  onPressed: _carregar,
                ),
              ],
            ),
          ),

          // ── Corpo ────────────────────────────────────────────
          Expanded(
            child: isLoading
                ? const Center(
                child: CircularProgressIndicator(
                    color: Color(0xFF00FF88), strokeWidth: 2.5))
                : dados == null
                ? _buildVazio()
                : FadeTransition(
              opacity: _fadeCtrl,
              child: RefreshIndicator(
                onRefresh: _carregar,
                color: const Color(0xFF00FF88),
                child: SingleChildScrollView(
                  physics:
                  const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment:
                    CrossAxisAlignment.start,
                    children: [
                      _barraFiltros(),
                      const SizedBox(height: 16),
                      _buildMetricasResumo(),
                      const SizedBox(height: 16),
                      _buildStatusCards(),
                      const SizedBox(height: 20),
                      _buildSectionHeader(
                          'OSs por Técnico',
                          Icons.people_outline_rounded),
                      const SizedBox(height: 10),
                      _buildTecnicosTable(),
                      const SizedBox(height: 20),
                      _buildSectionHeader(
                          'Produtividade do mês',
                          Icons.speed_rounded),
                      const SizedBox(height: 10),
                      _buildProdutividadeTable(),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVazio() {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.bar_chart_rounded, size: 56,
              color: Colors.white12),
          SizedBox(height: 12),
          Text('Sem dados disponíveis',
              style: TextStyle(color: Colors.white38, fontSize: 15)),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String titulo, IconData icon) {
    return Row(
      children: [
        Icon(icon, color: Colors.white38, size: 16),
        const SizedBox(width: 8),
        Text(titulo,
            style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
                fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _buildMetricasResumo() {
    return Row(
      children: [
        Expanded(
          child: _metricCard(
            '${dados!['tempo_medio_horas'] ?? '0'}h',
            'Tempo médio',
            Icons.timer_outlined,
            Colors.blue,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _metricCard(
            '${dados!['taxa_conclusao_prazo'] ?? 0}%',
            'No prazo',
            Icons.check_circle_outline_rounded,
            const Color(0xFF00FF88),
          ),
        ),
      ],
    );
  }

  Widget _metricCard(
      String valor, String label, IconData icon, Color cor) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cor.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cor.withOpacity(0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: cor, size: 20),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(valor,
                  style: TextStyle(
                      color: cor,
                      fontSize: 22,
                      fontWeight: FontWeight.w800)),
              Text(label,
                  style: const TextStyle(
                      color: Colors.white38, fontSize: 11)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCards() {
    final porStatus =
        dados!['por_status'] as List<dynamic>? ?? [];
    final statusConfig = {
      'pendente': {
        'label': 'Pendentes',
        'cor': Colors.orange,
        'icon': Icons.schedule_rounded
      },
      'em_deslocamento': {
        'label': 'Deslocando',
        'cor': Colors.blue,
        'icon': Icons.directions_car_rounded
      },
      'em_execucao': {
        'label': 'Em Execução',
        'cor': const Color(0xFF00FF88),
        'icon': Icons.build_rounded
      },
      'concluida': {
        'label': 'Concluídas',
        'cor': Colors.green,
        'icon': Icons.check_circle_rounded
      },
      'cancelada': {
        'label': 'Canceladas',
        'cor': Colors.red,
        'icon': Icons.cancel_rounded
      },
    };

    final Map<String, int> totais = {};
    for (final item in porStatus) {
      totais[item['status'] as String] =
          int.tryParse(item['total'].toString()) ?? 0;
    }

    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.05,
      children: statusConfig.entries.map((entry) {
        final cfg = entry.value;
        final total = totais[entry.key] ?? 0;
        final cor = cfg['cor'] as Color;

        return Container(
          decoration: BoxDecoration(
            color: const Color(0xFF181818),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cor.withOpacity(0.2)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(cfg['icon'] as IconData, color: cor, size: 20),
              const SizedBox(height: 6),
              Text('$total',
                  style: TextStyle(
                      color: cor,
                      fontSize: 22,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(cfg['label'] as String,
                  style: const TextStyle(
                      color: Colors.white38, fontSize: 9),
                  textAlign: TextAlign.center),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildTecnicosTable() {
    final porTecnico =
        dados!['por_tecnico'] as List<dynamic>? ?? [];
    final Map<String, Map<String, int>> agrupado = {};
    for (final item in porTecnico) {
      final nome   = item['tecnico'] as String;
      final status = item['status'] as String;
      final total  = int.tryParse(item['total'].toString()) ?? 0;
      agrupado.putIfAbsent(nome, () => {});
      agrupado[nome]![status] = total;
    }

    if (agrupado.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF181818),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Center(
          child: Text('Nenhum dado disponível',
              style: TextStyle(color: Colors.white38)),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withOpacity(0.06)),
      ),
      child: Column(
        children: agrupado.entries.map((entry) {
          final nome       = entry.key;
          final statusMap  = entry.value;
          final total      = statusMap.values.fold(0, (a, b) => a + b);
          final concluidas = statusMap['concluida'] ?? 0;
          final pendentes  = statusMap['pendente'] ?? 0;
          final emExecucao = statusMap['em_execucao'] ?? 0;
          final iniciais   = nome.trim().split(' ')
              .where((p) => p.isNotEmpty)
              .map((p) => p[0])
              .take(2)
              .join()
              .toUpperCase();

          return Container(
            padding: const EdgeInsets.symmetric(
                horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                    color: Colors.white.withOpacity(0.05)),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 36, height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF00FF88).withOpacity(0.12),
                    border: Border.all(
                        color: const Color(0xFF00FF88).withOpacity(0.3)),
                  ),
                  child: Center(
                    child: Text(iniciais,
                        style: const TextStyle(
                            color: Color(0xFF00FF88),
                            fontWeight: FontWeight.bold,
                            fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(nome,
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w500,
                              fontSize: 13)),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 5, runSpacing: 4,
                        children: [
                          _pill('$concluidas conc.', Colors.green),
                          if (emExecucao > 0)
                            _pill('$emExecucao exec.',
                                const Color(0xFF00FF88)),
                          if (pendentes > 0)
                            _pill('$pendentes pend.', Colors.orange),
                        ],
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.06),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text('$total total',
                      style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _pill(String label, Color cor) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: cor.withOpacity(0.12),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(label,
        style: TextStyle(color: cor, fontSize: 10)),
  );

  // ── PRODUTIVIDADE (OSs concluídas no mês, tempos médios reais) ──
  // Dados do backend: concluidas, media_deslocamento_min (deslocar→chegar),
  // media_execucao_min (chegar→finalizar), dias_decorridos (p/ OSs/dia).

  String _fmtMin(dynamic min) {
    if (min == null) return '—';
    final m = (min as num).round();
    if (m < 60) return '${m}min';
    final h = m ~/ 60;
    final r = m % 60;
    return r == 0 ? '${h}h' : '${h}h${r.toString().padLeft(2, '0')}';
  }

  Widget _buildProdutividadeTable() {
    final produtividade =
        dados!['produtividade'] as List<dynamic>? ?? [];
    final diasDecorridos =
        int.tryParse('${dados!['dias_decorridos'] ?? 1}') ?? 1;

    if (produtividade.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF181818),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Center(
          child: Text('Nenhuma OS concluída no mês ainda',
              style: TextStyle(color: Colors.white38)),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withOpacity(0.06)),
      ),
      child: Column(
        children: [
          // Cabeçalho da tabela
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Colors.white.withOpacity(0.05)),
              ),
            ),
            child: const Row(
              children: [
                Expanded(
                    flex: 3,
                    child: Text('Técnico',
                        style: TextStyle(color: Colors.white38, fontSize: 10))),
                Expanded(
                    child: Text('Concl.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white38, fontSize: 10))),
                Expanded(
                    child: Text('OS/dia',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white38, fontSize: 10))),
                Expanded(
                    child: Text('🚗 Desl.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white38, fontSize: 10))),
                Expanded(
                    child: Text('🔧 Exec.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white38, fontSize: 10))),
              ],
            ),
          ),
          ...produtividade.map((p) {
            final concluidas =
                int.tryParse('${p['concluidas'] ?? 0}') ?? 0;
            final porDia = concluidas / diasDecorridos;
            return Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                border: Border(
                  bottom:
                      BorderSide(color: Colors.white.withOpacity(0.05)),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Text(p['tecnico'] ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w500)),
                  ),
                  Expanded(
                    child: Text('$concluidas',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Color(0xFF00FF88),
                            fontSize: 12,
                            fontWeight: FontWeight.bold)),
                  ),
                  Expanded(
                    child: Text(porDia.toStringAsFixed(1),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12)),
                  ),
                  Expanded(
                    child: Text(_fmtMin(p['media_deslocamento_min']),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.blue, fontSize: 12)),
                  ),
                  Expanded(
                    child: Text(_fmtMin(p['media_execucao_min']),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.orange, fontSize: 12)),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}