// lib/ordem_de_servico/screens/acompanhamento_screen.dart
//
// 🛰️ CENTRO DE OPERAÇÕES — POR TÉCNICO (refeito em 9/dez/2026).
//
// Mesmo nome de classe e mesma rota (/acompanhamento). O que mudou, e por quê
// (olhando a tela com os dados reais de 9/dez):
//  • UM CARTÃO E UM MARCADOR POR TÉCNICO, não por OS. Célio aparecia 2× porque
//    tinha 2 OS abertas; agora as OS ficam DENTRO do cartão dele. É como fazem
//    Onfleet, ServiceTitan e ServiceNow: o painel do despachante é por pessoa.
//  • OS PARADAS separadas ("resolver no IXC"): 12h+ sem GPS. Matheus contava
//    como "em campo" com uma OS de 23/nov. Não entram no mapa nem nos números.
//  • NINGUÉM SOME: quem está em campo e não manda GPS aparece como "Sem GPS"
//    (com a versão do app), e o mapa diz quantos estão fora dele.
//  • ALERTAS ("Atenção"): parada, sem GPS, sem sinal, execução longa,
//    deslocamento longo, 2 OS ao mesmo tempo e divergência com o IXC.
//  • STATUS NO IXC ao vivo (backend): OS finalizada/cancelada lá sai daqui na
//    hora; o painel mostra "No IXC: Em execução" e avisa divergências.
//  • Marcadores que se sobrepõem se ABREM EM LEQUE (com linha até o ponto real)
//    — ninguém fica escondido atrás de outro.
//  • Passar o mouse num cartão acende o técnico no mapa; ligar/WhatsApp direto.
//  • Tempo NA ETAPA ("Deslocando há 12 min") além da idade do GPS.
//
// Fontes de dado:
//  GET /ordens-servico/acompanhamento[?escopo=todos]  (lista, a cada 15s)
//  WebSocket subscribe_geral                          (posição na hora)
//  GET /ordens-servico/:id/rota-destino               (rota + ETA, 45s)
//  GET /ordens-servico/:id/trilha                     (rota percorrida, 30s)
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' hide Path;
import 'package:url_launcher/url_launcher.dart';
import '../../design/sn_effects.dart';
import '../../design/sn_tokens.dart';
import '../../services/app_info.dart';
import '../../services/auth_service.dart';
import '../../services/equipes_service.dart';
import '../../services/modo_painel.dart';
import '../../services/realtime_socket_service.dart';
import '../../widgets/filtro_equipes.dart';
import '../models/tecnico_campo.dart';
import '../widgets/mapa_ao_vivo.dart';
import 'rastreamento_mapa_screen.dart';

/// Filtros dos números do topo.
enum _Filtro { deslocando, noLocal, atencao }

extension _SituacaoVisual on SituacaoCampo {
  Color get cor {
    switch (this) {
      case SituacaoCampo.deslocando:
        return SnColors.blue;
      case SituacaoCampo.noLocal:
        return SnColors.brand;
      case SituacaoCampo.atrasado:
        return SnColors.amber;
      case SituacaoCampo.semSinal:
      case SituacaoCampo.semGps:
        return SnColors.red;
      case SituacaoCampo.parado:
        return SnColors.textMuted;
    }
  }

  String get rotulo {
    switch (this) {
      case SituacaoCampo.deslocando:
        return 'Deslocando';
      case SituacaoCampo.noLocal:
        return 'No local';
      case SituacaoCampo.atrasado:
        return 'Sinal atrasado';
      case SituacaoCampo.semSinal:
        return 'Sem sinal';
      case SituacaoCampo.semGps:
        return 'Sem GPS';
      case SituacaoCampo.parado:
        return 'Parado';
    }
  }

  IconData get icone {
    switch (this) {
      case SituacaoCampo.deslocando:
        return Icons.directions_car_rounded;
      case SituacaoCampo.noLocal:
        return Icons.handyman_rounded;
      case SituacaoCampo.atrasado:
        return Icons.schedule_rounded;
      case SituacaoCampo.semSinal:
        return Icons.signal_wifi_off_rounded;
      case SituacaoCampo.semGps:
        return Icons.location_disabled_rounded;
      case SituacaoCampo.parado:
        return Icons.pause_circle_outline_rounded;
    }
  }
}

class AcompanhamentoScreen extends StatefulWidget {
  const AcompanhamentoScreen({super.key});

  @override
  State<AcompanhamentoScreen> createState() => _AcompanhamentoScreenState();
}

class _AcompanhamentoScreenState extends State<AcompanhamentoScreen> {
  final String baseUrl = 'https://seenet-production.up.railway.app/api';
  static const _centroPadrao = LatLng(-10.9472, -37.0731); // Aracaju

  final _box = GetStorage();
  final MapController _map = MapController();
  final RealtimeSocketService _socket = RealtimeSocketService();
  final TextEditingController _busca = TextEditingController();
  StreamSubscription? _socketSub;

  /// Linhas cruas da API (uma por OS). A tela trabalha com [_tecnicos].
  List<Map<String, dynamic>> _linhas = [];
  List<TecnicoCampo> _tecnicos = [];
  bool _carregando = true;
  String? _erro;
  late bool _escopoTodos = _box.read<bool>('acomp_escopo_todos') ?? true;
  _Filtro? _filtro;
  bool _paradasAbertas = false;

  // 👥 Equipes: o admin escolhe quais equipes quer ver (lembrado no aparelho).
  ListaEquipes? _equipes;
  FiltroEquipes _filtroEq = EquipesService.lerFiltro();
  int _ocultosPorEquipe = 0;
  Timer? _timerEquipes;

  // Seleção (por TÉCNICO) e a OS dele que guia rota/trilha.
  String? _selId;
  String? _osRotaId;
  String? _hoverId;
  bool _seguir = true;
  LatLng? _destinoSel;
  String? _fonteDestino;
  List<LatLng> _rotaSel = [];
  double? _rotaDistancia;
  double? _rotaDuracao;
  bool _rotaEstimada = false;
  DateTime? _chegadaPrevista;
  List<List<LatLng>> _trilhaSel = [];

  final Map<String, double> _rumos = {};
  bool _mapaPronto = false;
  bool _jaEnquadrou = false;
  double _zoomLeque = -1;
  DateTime _ultimoGesto = DateTime.fromMillisecondsSinceEpoch(0);
  Set<String> _idsNoMapaAntes = {};

  Timer? _timerLista;
  Timer? _timerRota;
  Timer? _timerTrilha;
  Timer? _relogio;

  Map<String, String> get _headers {
    final auth = Get.find<AuthService>();
    return {
      'Authorization': 'Bearer ${auth.token}',
      'X-Tenant-Code': auth.tenantCode ?? '',
      'Content-Type': 'application/json',
      ...AppInfo.header,
    };
  }

  // ── Ciclo de vida ────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    _carregar();
    _carregarEquipes();
    _timerEquipes = Timer.periodic(const Duration(minutes: 2), (_) => _carregarEquipes());
    // 🔌 WebSocket: posição chega NA HORA. O polling de 15s continua como
    // reserva e é quem traz técnico NOVO entrando/saindo de campo.
    _socket.conectar();
    _socket.inscreverGeral();
    _socketSub = _socket.posicoes.listen(_aplicarPosicao);
    _timerLista = Timer.periodic(const Duration(seconds: 15), (_) => _carregar());
    // Atualiza "há 40s" e as situações (ao vivo → atrasado) sem dado novo.
    _relogio = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(_reagrupar);
    });
  }

  @override
  void dispose() {
    _timerLista?.cancel();
    _timerRota?.cancel();
    _timerTrilha?.cancel();
    _relogio?.cancel();
    _timerEquipes?.cancel();
    _socketSub?.cancel();
    _socket.fechar();
    _busca.dispose();
    _map.dispose();
    super.dispose();
  }

  // ── Dados ────────────────────────────────────────────────────────────────
  void _reagrupar() {
    final antes = {for (final t in _tecnicos) t.id: t.posicao};
    final todos = agruparPorTecnico(_linhas, DateTime.now());
    // Filtro de equipe: só quando as equipes carregaram (servidor sem o
    // recurso = mostra todo mundo, como antes).
    final eq = _equipes;
    if (eq != null && _filtroEq.ativo) {
      final mapa = eq.equipesDoUsuario;
      _tecnicos = todos.where((t) => _filtroEq.aceita(t.id, mapa)).toList();
    } else {
      _tecnicos = todos;
    }
    _ocultosPorEquipe = todos.length - _tecnicos.length;
    for (final t in _tecnicos) {
      final a = antes[t.id];
      final b = t.posicao;
      if (a != null && b != null && distanciaMetros(a, b) >= 8) _rumos[t.id] = rumoGraus(a, b);
    }
    final sel = _sel;
    if (_selId != null && sel == null) {
      _limparSelecao(); // terminou as OS / saiu de campo
    } else if (sel != null && sel.principal.id != _osRotaId) {
      // A OS que ele está fazendo mudou (terminou uma, começou outra).
      _osRotaId = sel.principal.id;
      _destinoSel = sel.principal.destino;
      _fonteDestino = sel.principal.destinoFonte;
      _rotaSel = [];
      _trilhaSel = [];
      Future.microtask(() {
        _carregarRota();
        _carregarTrilha();
      });
    }
  }

  Future<void> _carregar() async {
    try {
      final uri = Uri.parse('$baseUrl/ordens-servico/acompanhamento')
          .replace(queryParameters: _escopoTodos ? {'escopo': 'todos'} : null);
      final r = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) {
        if (mounted) setState(() => _erro = 'Erro ${r.statusCode} ao carregar');
        return;
      }
      final data = json.decode(r.body);
      final novos = List<Map<String, dynamic>>.from(data['data'] ?? []);
      if (!mounted) return;
      setState(() {
        _linhas = novos;
        _carregando = false;
        _erro = null;
        _reagrupar();
      });
      _enquadrarSePreciso();
    } catch (e) {
      if (mounted) {
        setState(() {
          _carregando = false;
          if (_linhas.isEmpty) _erro = 'Sem conexão com o servidor';
        });
      }
    }
  }

  /// Posição nova vinda do WebSocket (chega por OS).
  void _aplicarPosicao(Map<String, dynamic> msg) {
    final osId = msg['os_id']?.toString();
    if (osId == null || !mounted) return;
    final i = _linhas.indexWhere((t) => t['id'].toString() == osId);
    if (i == -1) return;
    setState(() {
      _linhas[i] = {
        ..._linhas[i],
        'latitude': msg['latitude'],
        'longitude': msg['longitude'],
        'velocidade': msg['velocidade'],
        'atualizado_em': msg['atualizado_em'],
      };
      _reagrupar();
    });
    final sel = _sel;
    if (sel != null && _seguir && sel.posicao != null && _mapaPronto && sel.oss.any((o) => o.id == osId)) {
      try {
        _map.move(sel.posicao!, _map.camera.zoom);
      } catch (_) {}
    }
  }

  // ── Seleção / rota ───────────────────────────────────────────────────────
  TecnicoCampo? get _sel => _selId == null ? null : _tecnicos.firstWhereOrNull((t) => t.id == _selId);

  void _selecionar(TecnicoCampo t) {
    if (_selId == t.id) {
      _focar(t);
      return;
    }
    setState(() {
      _limparSelecao();
      _selId = t.id;
      _osRotaId = t.principal.id;
      _seguir = true;
      _destinoSel = t.principal.destino;
      _fonteDestino = t.principal.destinoFonte;
    });
    _focar(t);
    _carregarRota();
    _carregarTrilha();
    _timerRota = Timer.periodic(const Duration(seconds: 45), (_) => _carregarRota());
    _timerTrilha = Timer.periodic(const Duration(seconds: 30), (_) => _carregarTrilha());
  }

  void _limparSelecao() {
    _timerRota?.cancel();
    _timerTrilha?.cancel();
    _selId = null;
    _osRotaId = null;
    _destinoSel = null;
    _fonteDestino = null;
    _rotaSel = [];
    _rotaDistancia = null;
    _rotaDuracao = null;
    _rotaEstimada = false;
    _chegadaPrevista = null;
    _trilhaSel = [];
  }

  void _focar(TecnicoCampo t) {
    if (!_mapaPronto) return;
    final p = t.posicao;
    final dest = _destinoSel;
    try {
      if (p != null && dest != null && t.principal.deslocando && !t.soParadas && distanciaMetros(p, dest) > 150) {
        _map.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds.fromPoints([p, dest]),
          padding: const EdgeInsets.fromLTRB(70, 90, 70, 230),
          maxZoom: 16,
        ));
      } else if (p != null && !t.soParadas) {
        _map.move(p, 16);
      } else if (dest != null) {
        _map.move(dest, 15);
      }
    } catch (_) {}
  }

  Future<void> _carregarRota() async {
    final id = _osRotaId;
    final tec = _selId;
    if (id == null) return;
    try {
      final r = await http
          .get(Uri.parse('$baseUrl/ordens-servico/$id/rota-destino'), headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200 || !mounted || _osRotaId != id || _selId != tec) return;
      final j = json.decode(r.body) as Map<String, dynamic>;
      final destino = j['destino'] as Map?;
      final rota = j['rota'] as Map?;
      setState(() {
        if (destino != null) {
          final lat = numCampo(destino['latitude']);
          final lng = numCampo(destino['longitude']);
          if (lat != null && lng != null) _destinoSel = LatLng(lat, lng);
          _fonteDestino = destino['fonte']?.toString();
        }
        if (rota != null) {
          _rotaSel = ((rota['pontos'] as List?) ?? const [])
              .whereType<Map>()
              .map((p) => LatLng(numCampo(p['latitude']) ?? 0, numCampo(p['longitude']) ?? 0))
              .toList();
          _rotaDistancia = numCampo(rota['distancia_m']);
          _rotaDuracao = numCampo(rota['duracao_s']);
          _rotaEstimada = rota['estimado'] == true;
          _chegadaPrevista = DateTime.tryParse(j['chegada_prevista']?.toString() ?? '')?.toLocal();
        } else {
          _rotaSel = [];
          _rotaDistancia = null;
          _rotaDuracao = null;
          _chegadaPrevista = null;
        }
      });
    } catch (_) {}
  }

  Future<void> _carregarTrilha() async {
    final id = _osRotaId;
    if (id == null) return;
    try {
      final r = await http
          .get(Uri.parse('$baseUrl/ordens-servico/$id/trilha'), headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200 || !mounted || _osRotaId != id) return;
      final corpo = json.decode(r.body);
      List<LatLng> conv(List<dynamic> l) =>
          l.whereType<Map>().map((p) => LatLng(numCampo(p['latitude']) ?? 0, numCampo(p['longitude']) ?? 0)).toList();
      final trechos = <List<LatLng>>[];
      final segs = corpo['segmentos'] as List?;
      if (segs != null) {
        for (final s in segs) {
          final pts = conv(s as List);
          if (pts.length >= 2) trechos.add(pts);
        }
      } else {
        final pts = conv((corpo['data'] as List?) ?? const []);
        if (pts.length >= 2) trechos.add(pts);
      }
      setState(() => _trilhaSel = trechos);
    } catch (_) {}
  }

  /// Enquadra na 1ª vez e, depois, sempre que um técnico NOVO entra no mapa —
  /// desde que o admin não esteja mexendo no mapa nem com alguém selecionado.
  void _enquadrarSePreciso() {
    if (!_mapaPronto) return;
    final ids = _tecnicos.where((t) => t.noMapa).map((t) => t.id).toSet();
    final novo = ids.difference(_idsNoMapaAntes).isNotEmpty;
    _idsNoMapaAntes = ids;
    if (ids.isEmpty) return;
    final parado = DateTime.now().difference(_ultimoGesto) > const Duration(seconds: 60);
    if (!_jaEnquadrou || (novo && _selId == null && parado)) {
      _jaEnquadrou = true;
      _enquadrarTodos();
    }
  }

  void _enquadrarTodos() {
    if (!_mapaPronto) return;
    final pts = _visiveis.where((t) => t.noMapa).map((t) => t.posicao!).toList();
    try {
      if (pts.isEmpty) {
        _map.move(_centroPadrao, 9);
      } else if (pts.length == 1) {
        _map.move(pts.first, 15);
      } else {
        _map.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(pts),
          padding: const EdgeInsets.all(90),
          maxZoom: 15,
        ));
      }
    } catch (_) {}
    setState(() => _seguir = false);
  }

  Future<void> _carregarEquipes() async {
    final l = await EquipesService.carregar();
    if (!mounted || l == null) return;
    setState(() {
      _equipes = l;
      _filtroEq = _filtroEq.limpo(l.equipes); // equipe apagada sai do filtro
      _reagrupar();
    });
  }

  void _aplicarFiltroEquipes(FiltroEquipes f) {
    EquipesService.salvarFiltro(f);
    setState(() {
      _filtroEq = f;
      _reagrupar();
      _jaEnquadrou = false; // reenquadra no grupo novo
      _idsNoMapaAntes = {};
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _enquadrarSePreciso();
    });
    _carregarEquipes(); // pega mudanças feitas em "Gerenciar equipes"
  }

  String? _nomeEquipeDe(TecnicoCampo t) {
    final eq = _equipes;
    if (eq == null) return null;
    final nomes = eq.nomesDe(eq.equipesDoUsuario[t.id] ?? const {});
    return nomes.isEmpty ? null : nomes;
  }

  Widget _botaoEquipes({bool compacto = false}) => BotaoFiltroEquipes(
        lista: _equipes,
        filtro: _filtroEq,
        compacto: compacto,
        onChanged: _aplicarFiltroEquipes,
      );

  void _trocarEscopo(bool todos) {
    if (_escopoTodos == todos) return;
    setState(() {
      _escopoTodos = todos;
      _carregando = true;
    });
    _box.write('acomp_escopo_todos', todos);
    _jaEnquadrou = false;
    _idsNoMapaAntes = {};
    _carregar();
  }

  Future<void> _abrirUrl(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  void _abrirRastreamento(TecnicoCampo t) {
    final o = t.principal;
    Get.to(() => RastreamentoMapaScreen(
          osId: o.id,
          tecnicoNome: t.nome,
          numeroOs: o.numero,
          clienteNome: o.cliente,
        ));
  }

  // ── Filtros ──────────────────────────────────────────────────────────────
  List<TecnicoCampo> get _visiveis {
    final q = _busca.text.trim().toLowerCase();
    return _tecnicos.where((t) {
      switch (_filtro) {
        case _Filtro.deslocando:
          if (t.soParadas || !t.principal.deslocando) return false;
          break;
        case _Filtro.noLocal:
          if (t.soParadas || !t.principal.emExecucao) return false;
          break;
        case _Filtro.atencao:
          if (t.alertas.isEmpty) return false;
          break;
        case null:
          break;
      }
      return q.isEmpty || t.textoBusca.contains(q);
    }).toList();
  }

  int get _emCampo => _tecnicos.where((t) => !t.soParadas).length;
  int get _deslocando => _tecnicos.where((t) => !t.soParadas && t.principal.deslocando).length;
  int get _noLocal => _tecnicos.where((t) => !t.soParadas && t.principal.emExecucao).length;
  int get _comAlerta => _tecnicos.where((t) => t.alertas.isNotEmpty).length;
  int get _osParadas => _tecnicos.fold(0, (s, t) => s + t.paradas.length);
  int get _noMapa => _tecnicos.where((t) => t.noMapa).length;
  int get _semGps => _tecnicos.where((t) => t.situacao == SituacaoCampo.semGps).length;

  void _alternarFiltro(_Filtro? f) => setState(() => _filtro = (f == null || _filtro == f) ? null : f);

  // ── BUILD ────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    // "Voltar" com um técnico aberto fecha o painel, em vez de sair da tela.
    return PopScope(
      canPop: _selId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selId != null) setState(_limparSelecao);
      },
      child: Scaffold(
        backgroundColor: SnColors.bg,
        body: SafeArea(
          child: LayoutBuilder(builder: (context, c) {
            final split = c.maxWidth >= SnBreakpoints.split;
            if (split) {
              return Row(children: [
                SizedBox(width: 404, child: _painelLateral()),
                const VerticalDivider(width: 1, color: SnColors.border),
                Expanded(child: _mapa(split: true)),
              ]);
            }
            return Column(children: [
              _cabecalho(),
              _chipsFiltro(),
              SizedBox(height: (c.maxHeight * 0.42).clamp(240.0, 440.0), child: _mapa(split: false)),
              // Celular: o painel do técnico escolhido entra NO LUGAR da lista
              // (por cima do mapa ele cobria o próprio técnico e a rota).
              Expanded(
                child: _sel != null
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: SnFadeSlideIn(
                            key: ValueKey('painel-m-${_sel!.id}'),
                            duracao: SnMotion.base,
                            child: _painelSelecionado(_sel!),
                          ),
                        ),
                      )
                    : _lista(padding: const EdgeInsets.fromLTRB(12, 10, 12, 16)),
              ),
            ]);
          }),
        ),
      ),
    );
  }

  // ── Painel lateral (computador) ─────────────────────────────────────────
  Widget _painelLateral() {
    return Container(
      color: SnColors.surface,
      child: Column(children: [
        _cabecalho(comFiltroEquipe: false),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
          child: LayoutBuilder(builder: (context, c) {
            final w = (c.maxWidth - 10) / 2;
            Widget tile(_Filtro? f, String rot, int n, IconData ic, Color cor, String det) => SizedBox(
                  width: w,
                  child: SnStatTile(
                    rotulo: rot,
                    valor: n,
                    icone: ic,
                    cor: cor,
                    detalhe: det,
                    selecionado: f != null && _filtro == f,
                    onTap: () => _alternarFiltro(f),
                  ),
                );
            return Wrap(spacing: 10, runSpacing: 10, children: [
              tile(null, 'Em campo', _emCampo, Icons.groups_rounded, SnColors.text,
                  '$_noMapa no mapa${_semGps > 0 ? ' · $_semGps sem GPS' : ''}'),
              tile(_Filtro.deslocando, 'Deslocando', _deslocando, Icons.directions_car_rounded, SnColors.blue,
                  'a caminho'),
              tile(_Filtro.noLocal, 'No local', _noLocal, Icons.handyman_rounded, SnColors.brand, 'executando'),
              tile(
                  _Filtro.atencao,
                  'Atenção',
                  _comAlerta,
                  Icons.warning_amber_rounded,
                  _comAlerta > 0 ? SnColors.amber : SnColors.textMuted,
                  _osParadas > 0 ? '$_osParadas OS parada(s)' : 'tudo em ordem'),
            ]);
          }),
        ),
        _campoBusca(comEquipes: true),
        const SizedBox(height: 4),
        Expanded(child: _lista(padding: const EdgeInsets.fromLTRB(12, 6, 12, 16))),
      ]),
    );
  }

  Widget _cabecalho({bool comFiltroEquipe = true}) {
    final desktop = MediaQuery.sizeOf(context).width >= SnBreakpoints.desktop;
    final podeVoltar = Navigator.of(context).canPop();
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 14, 8),
      child: Row(children: [
        if (!desktop && podeVoltar)
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back_rounded, color: SnColors.text),
          )
        else
          const SizedBox(width: 6),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (!desktop)
              const FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text('Centro de Operações', maxLines: 1, style: SnText.subtitle),
              ),
            Obx(() {
              final vivo = _socket.conectado.value;
              return Row(children: [
                SnPulseDot(cor: vivo ? SnColors.brand : SnColors.textMuted, tamanho: 6, ativo: vivo),
                const SizedBox(width: 2),
                Flexible(
                  child: Text(vivo ? 'Tempo real' : 'Atualiza a cada 15s',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: vivo ? SnColors.brand : SnColors.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                ),
              ]);
            }),
          ]),
        ),
        if (comFiltroEquipe) _botaoEquipes(compacto: true),
        _seletorEscopo(),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Atualizar',
          onPressed: () {
            setState(() => _carregando = true);
            _carregar();
          },
          icon: _carregando
              ? const SizedBox(
                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: SnColors.brand))
              : const Icon(Icons.refresh_rounded, color: SnColors.textMuted, size: 20),
        ),
        // Modo painel não tem barra lateral: o "Sair" fica aqui.
        if (ModoPainel.ativo)
          IconButton(
            tooltip: 'Sair',
            onPressed: () => Get.find<AuthService>().logout(),
            icon: const Icon(Icons.logout_rounded, color: SnColors.textMuted, size: 20),
          ),
      ]),
    );
  }

  Widget _seletorEscopo() {
    Widget op(String rot, bool todos) {
      final sel = _escopoTodos == todos;
      return GestureDetector(
        onTap: () => _trocarEscopo(todos),
        child: AnimatedContainer(
          duration: SnMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: sel ? SnColors.brand.withValues(alpha: 0.14) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(rot,
              style: TextStyle(
                  color: sel ? SnColors.brand : SnColors.textMuted,
                  fontSize: 12,
                  fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: SnColors.surface2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: SnColors.border),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [op('Todos', true), op('Os meus', false)]),
    );
  }

  /// Celular: os 4 números lado a lado (cabem em 360px, ao contrário de
  /// chips roláveis, que escondiam o "Atenção" fora da tela).
  Widget _chipsFiltro() {
    final itens = <(_Filtro?, String, Color, int)>[
      (null, 'Em campo', SnColors.text, _emCampo),
      (_Filtro.deslocando, 'Deslocando', SnColors.blue, _deslocando),
      (_Filtro.noLocal, 'No local', SnColors.brand, _noLocal),
      (_Filtro.atencao, 'Atenção', _comAlerta > 0 ? SnColors.amber : SnColors.textMuted, _comAlerta),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Row(children: [
        for (var i = 0; i < itens.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(child: _kpiCompacto(itens[i].$1, itens[i].$2, itens[i].$3, itens[i].$4)),
        ],
      ]),
    );
  }

  Widget _kpiCompacto(_Filtro? f, String rotulo, Color cor, int n) {
    final sel = _filtro == f;
    return GestureDetector(
      // No celular o painel ocupa o lugar da lista: escolher um filtro volta pra lista.
      onTap: () => setState(() {
        _filtro = f;
        if (_selId != null) _limparSelecao();
      }),
      child: AnimatedContainer(
        duration: SnMotion.fast,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        decoration: BoxDecoration(
          color: sel ? cor.withValues(alpha: 0.12) : SnColors.surface2,
          borderRadius: BorderRadius.circular(SnRadius.md),
          border: Border.all(color: sel ? cor.withValues(alpha: 0.6) : SnColors.border),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('$n', style: SnText.number.copyWith(fontSize: 18, color: cor)),
          const SizedBox(height: 1),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(rotulo,
                maxLines: 1,
                style: TextStyle(
                    color: sel ? SnColors.text : SnColors.textMuted,
                    fontSize: 11,
                    fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
          ),
        ]),
      ),
    );
  }

  Widget _campoBusca({bool comEquipes = false}) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
        child: Row(children: [
          Expanded(child: _campoBuscaTexto()),
          if (comEquipes) ...[const SizedBox(width: 8), _botaoEquipes()],
        ]),
      );

  Widget _campoBuscaTexto() => SizedBox(
          height: 38,
          child: TextField(
            controller: _busca,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(color: SnColors.text, fontSize: 13),
            cursorColor: SnColors.brand,
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Técnico, cliente ou nº da OS…',
              hintStyle: const TextStyle(color: SnColors.textFaint, fontSize: 13),
              prefixIcon: const Icon(Icons.search_rounded, size: 18, color: SnColors.textMuted),
              filled: true,
              fillColor: SnColors.surface2,
              contentPadding: const EdgeInsets.symmetric(vertical: 9),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: SnColors.border)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: SnColors.brand.withValues(alpha: 0.6))),
            ),
          ),
        );

  // ── Lista ────────────────────────────────────────────────────────────────
  Widget _lista({required EdgeInsets padding}) {
    if (_carregando && _linhas.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: SnColors.brand, strokeWidth: 2.5));
    }
    if (_erro != null && _linhas.isEmpty) {
      return _vazio(Icons.cloud_off_rounded, _erro!, 'Puxe pra baixo ou toque em atualizar.');
    }
    if (_tecnicos.isEmpty && _ocultosPorEquipe > 0) {
      return _vazio(
        Icons.groups_2_outlined,
        'Ninguém de ${_filtroEq.rotulo(_equipes?.equipes ?? const [])} em campo agora',
        '$_ocultosPorEquipe técnico(s) de outras equipes estão em campo.',
        acao: TextButton.icon(
          onPressed: () => _aplicarFiltroEquipes(FiltroEquipes.todos),
          icon: const Icon(Icons.groups_rounded, size: 18, color: SnColors.brand),
          label: const Text('Ver todas as equipes', style: TextStyle(color: SnColors.brand)),
        ),
      );
    }
    if (_tecnicos.isEmpty) {
      return _vazio(
          Icons.location_off_rounded,
          'Nenhum técnico em campo',
          _escopoTodos
              ? 'Quando um técnico iniciar o deslocamento de uma OS, ele aparece aqui e no mapa.'
              : 'Aqui aparecem as OS em que o técnico escolheu você como responsável. Toque em "Todos" pra ver a operação inteira.');
    }
    final vis = _visiveis;
    if (vis.isEmpty) {
      return _vazio(_filtro == _Filtro.atencao ? Icons.verified_rounded : Icons.filter_alt_off_rounded,
          _filtro == _Filtro.atencao ? 'Nada pedindo atenção' : 'Ninguém nesse filtro', '');
    }

    final filhos = <Widget>[];
    if (_filtro == _Filtro.atencao) {
      // Caixa de entrada de alertas: um item por problema, do mais grave.
      // Do mais grave; no mesmo nível, quem está EM CAMPO agora vem antes das
      // OS paradas (essas são "dever de casa" no IXC, não urgência).
      final base = <(TecnicoCampo, AlertaCampo)>[
        for (final t in vis)
          for (final a in t.alertas) (t, a),
      ];
      final itens = [...base]..sort((x, y) {
          final g = x.$2.gravidade.index.compareTo(y.$2.gravidade.index);
          if (g != 0) return g;
          final p = (x.$1.soParadas ? 1 : 0).compareTo(y.$1.soParadas ? 1 : 0);
          if (p != 0) return p;
          return base.indexOf(x).compareTo(base.indexOf(y)); // estável
        });
      for (final it in itens) {
        filhos.add(_itemAlerta(it.$1, it.$2));
      }
    } else {
      int prioridade(TecnicoCampo t) => t.alertas.isNotEmpty ? 0 : 1;
      List<TecnicoCampo> ordenar(Iterable<TecnicoCampo> l) => l.toList()
        ..sort((a, b) {
          final p = prioridade(a).compareTo(prioridade(b));
          return p != 0 ? p : a.nome.toLowerCase().compareTo(b.nome.toLowerCase());
        });
      final desl = ordenar(vis.where((t) => !t.soParadas && t.principal.deslocando));
      final local = ordenar(vis.where((t) => !t.soParadas && t.principal.emExecucao));
      final parados = ordenar(vis.where((t) => t.soParadas));

      void secao(String titulo, Color cor, List<TecnicoCampo> l) {
        if (l.isEmpty) return;
        filhos.add(_cabecalhoSecao(titulo, l.length, cor));
        for (final t in l) {
          filhos.add(_cardTecnico(t));
        }
      }

      secao('A caminho', SnColors.blue, desl);
      secao('No cliente', SnColors.brand, local);
      if (parados.isNotEmpty) {
        filhos.add(_cabecalhoParadas(parados));
        if (_paradasAbertas) {
          for (final t in parados) {
            filhos.add(_cardTecnico(t));
          }
        }
      }
    }

    return RefreshIndicator(
      color: SnColors.brand,
      backgroundColor: SnColors.surface2,
      onRefresh: _carregar,
      child: ListView(
        // Chave por filtro/escopo: trocar o filtro volta a lista pro TOPO
        // (senão ela ficava rolada lá embaixo, mostrando o vazio).
        key: ValueKey('lista-$_filtro-$_escopoTodos'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: padding,
        children: [
          for (var i = 0; i < filhos.length; i++)
            SnFadeSlideIn(
              key: ValueKey('li-${filhos[i].key ?? i}'),
              atraso: Duration(milliseconds: (i.clamp(0, 10)) * 30),
              child: filhos[i],
            ),
        ],
      ),
    );
  }

  Widget _cabecalhoSecao(String titulo, int n, Color cor) => Padding(
        key: ValueKey('sec-$titulo'),
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Row(children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: cor, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Text(titulo.toUpperCase(), style: SnText.label.copyWith(fontSize: 10.5, letterSpacing: 0.8)),
          const SizedBox(width: 6),
          Text('$n', style: SnText.label.copyWith(fontSize: 10.5, color: SnColors.textFaint)),
        ]),
      );

  Widget _cabecalhoParadas(List<TecnicoCampo> parados) {
    final n = parados.fold<int>(0, (s, t) => s + t.paradas.length);
    return Padding(
      key: const ValueKey('sec-paradas'),
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      child: Material(
        color: SnColors.amber.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(SnRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(SnRadius.md),
          onTap: () => setState(() => _paradasAbertas = !_paradasAbertas),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(SnRadius.md),
              border: Border.all(color: SnColors.amber.withValues(alpha: 0.35)),
            ),
            child: Row(children: [
              const Icon(Icons.pause_circle_outline_rounded, size: 18, color: SnColors.amber),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('$n OS parada${n == 1 ? '' : 's'} · ${parados.length} técnico${parados.length == 1 ? '' : 's'}',
                      style: const TextStyle(color: SnColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  const Text('Mais de 12 h sem GPS. Não contam como "em campo". Resolva no IXC.',
                      style: TextStyle(color: SnColors.textMuted, fontSize: 11.5)),
                ]),
              ),
              Icon(_paradasAbertas ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: SnColors.textMuted),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _vazio(IconData ic, String titulo, String texto, {Widget? acao}) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(32),
        children: [
          const SizedBox(height: 20),
          Icon(ic, size: 46, color: SnColors.textFaint),
          const SizedBox(height: 12),
          Text(titulo, textAlign: TextAlign.center, style: SnText.subtitle.copyWith(color: SnColors.textMuted)),
          if (texto.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(texto, textAlign: TextAlign.center, style: SnText.muted),
          ],
          if (acao != null) ...[const SizedBox(height: 12), Center(child: acao)],
        ],
      );

  /// "Deslocando há 12 min" / "No local há 1 h 20" / "OS parada há 16 dias".
  String _textoEtapa(TecnicoCampo t) {
    final d = t.tempoNaEtapa;
    final tempo = d != null ? ' há ${formatarTempoCampo(d)}' : '';
    if (t.soParadas) return 'Parado$tempo';
    return '${t.principal.deslocando ? 'Deslocando' : 'No local'}$tempo';
  }

  /// Etiqueta do GPS à direita do cartão.
  Widget _etiquetaGps(TecnicoCampo t) {
    final cor = t.situacao.cor;
    if (t.soParadas) return const SizedBox.shrink();
    if (t.aoVivo) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        SnPulseDot(cor: cor, tamanho: 5),
        Text('ao vivo', style: TextStyle(color: cor, fontSize: 10.5, fontWeight: FontWeight.w700)),
      ]);
    }
    final idade = t.idadeGps;
    final txt = idade == null ? 'sem GPS' : 'GPS ${formatarTempoCampo(idade)}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(t.situacao.icone, size: 11, color: cor),
        const SizedBox(width: 3),
        Text(txt, style: TextStyle(color: cor, fontSize: 10.5, fontWeight: FontWeight.w700)),
      ]),
    );
  }

  Widget _avatar(TecnicoCampo t, {double tamanho = 40}) {
    final cor = t.situacao.cor;
    return SizedBox(
      width: tamanho + 4,
      height: tamanho + 4,
      child: Stack(clipBehavior: Clip.none, children: [
        Container(
          width: tamanho,
          height: tamanho,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: cor.withValues(alpha: 0.12),
            border: Border.all(color: cor, width: 1.8),
          ),
          alignment: Alignment.center,
          child: Text(snIniciais(t.nome),
              style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: tamanho * 0.33)),
        ),
        if (t.oss.length > 1)
          Positioned(
            right: -2,
            bottom: -2,
            child: Tooltip(
              message: '${t.oss.length} OS abertas',
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: SnColors.surface3,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: SnColors.borderStrong),
                ),
                child: Text('${t.oss.length}',
                    style: const TextStyle(color: SnColors.text, fontSize: 10, fontWeight: FontWeight.w800)),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _cardTecnico(TecnicoCampo t) {
    final sel = t.id == _selId;
    final hover = t.id == _hoverId;
    final cor = t.situacao.cor;
    final o = t.principal;
    final vel = o.velocidade;
    final dist = o.distanciaDestino;
    final meu = _escopoTodos && t.souResponsavel;
    final alertas = t.alertas;
    final alerta = alertas.isNotEmpty ? alertas.first : null;
    final corAlerta = alerta?.gravidade == GravidadeAlerta.alta ? SnColors.red : SnColors.amber;

    return Padding(
      key: ValueKey('tec-${t.id}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hoverId = t.id),
        onExit: (_) {
          if (_hoverId == t.id) setState(() => _hoverId = null);
        },
        child: GestureDetector(
          onTap: () => _selecionar(t),
          child: AnimatedContainer(
            duration: SnMotion.base,
            curve: SnMotion.enter,
            padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
            decoration: BoxDecoration(
              color: sel
                  ? cor.withValues(alpha: 0.09)
                  : hover
                      ? SnColors.surface3
                      : SnColors.surface2,
              borderRadius: BorderRadius.circular(SnRadius.md),
              border: Border.all(color: sel ? cor.withValues(alpha: 0.6) : SnColors.border, width: sel ? 1.4 : 1),
              boxShadow: sel ? [BoxShadow(color: cor.withValues(alpha: 0.15), blurRadius: 18)] : null,
            ),
            child: Opacity(
              opacity: t.soParadas ? 0.78 : 1,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _avatar(t),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Flexible(
                        child: Text(t.nome,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: SnColors.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
                      ),
                      if (meu) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: SnColors.admin.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text('SUA',
                              style: TextStyle(color: SnColors.admin, fontSize: 9, fontWeight: FontWeight.w800)),
                        ),
                      ],
                      const Spacer(),
                      _etiquetaGps(t),
                    ]),
                    const SizedBox(height: 3),
                    Row(children: [
                      Icon(
                          t.soParadas
                              ? SituacaoCampo.parado.icone
                              : (o.deslocando ? Icons.directions_car_rounded : Icons.handyman_rounded),
                          size: 12,
                          color: cor),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '${_textoEtapa(t)}'
                          '${t.aoVivo && o.deslocando && vel != null && vel > 1 ? ' · ${(vel * 3.6).round()} km/h' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: cor, fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 3),
                    Text(
                      'OS #${o.numero} · ${o.cliente}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SnText.muted.copyWith(fontSize: 11.5),
                    ),
                    if (!t.soParadas && o.deslocando && dist != null && t.posicao != null) ...[
                      const SizedBox(height: 3),
                      Text('a ${formatarDistancia(dist)} do cliente (linha reta)',
                          style: SnText.muted.copyWith(fontSize: 11, color: SnColors.cyan.withValues(alpha: 0.85))),
                    ],
                    if (alerta != null) ...[
                      const SizedBox(height: 6),
                      Row(children: [
                        Icon(Icons.warning_amber_rounded, size: 13, color: corAlerta),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            alertas.length > 1 ? '${alerta.titulo}  (+${alertas.length - 1})' : alerta.titulo,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: corAlerta, fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ]),
                    ],
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _itemAlerta(TecnicoCampo t, AlertaCampo a) {
    final cor = a.gravidade == GravidadeAlerta.alta ? SnColors.red : SnColors.amber;
    return Padding(
      key: ValueKey('al-${t.id}-${a.titulo}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: SnColors.surface2,
        borderRadius: BorderRadius.circular(SnRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(SnRadius.md),
          onTap: () => _selecionar(t),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(SnRadius.md),
              border: Border(left: BorderSide(color: cor, width: 3)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _avatar(t, tamanho: 32),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.nome,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SnText.muted.copyWith(fontSize: 11, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(a.titulo, style: TextStyle(color: cor, fontSize: 13, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(a.detalhe, style: SnText.muted.copyWith(fontSize: 11.5)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  // ── Mapa ─────────────────────────────────────────────────────────────────
  /// Abre em LEQUE os marcadores que ficariam um em cima do outro na tela
  /// (no zoom atual). Devolve a posição de DESENHO de cada técnico; a posição
  /// real continua marcada com um pontinho e uma linha até o marcador.
  Map<String, LatLng> _leque(List<TecnicoCampo> ts) {
    final res = {for (final t in ts) t.id: t.posicao!};
    if (!_mapaPronto || ts.length < 2) return res;
    try {
      final cam = _map.camera;
      final z = cam.zoom;
      const raio = 46.0;
      final ordem = [...ts]..sort((a, b) => a.id.compareTo(b.id));
      final pts = {for (final t in ordem) t.id: cam.project(t.posicao!, z)};
      final grupos = <List<String>>[];
      for (final t in ordem) {
        final p = pts[t.id]!;
        final g = grupos.firstWhereOrNull((g) => g.any((o) => pts[o]!.distanceTo(p) < raio));
        if (g != null) {
          g.add(t.id);
        } else {
          grupos.add([t.id]);
        }
      }
      for (final g in grupos) {
        if (g.length < 2) continue;
        double cx = 0, cy = 0;
        for (final id in g) {
          cx += pts[id]!.x;
          cy += pts[id]!.y;
        }
        cx /= g.length;
        cy /= g.length;
        final r = math.max(38.0, 50.0 * g.length / (2 * math.pi));
        for (var i = 0; i < g.length; i++) {
          final ang = -math.pi / 2 + 2 * math.pi * i / g.length;
          res[g[i]] = cam.unproject(math.Point(cx + r * math.cos(ang), cy + r * math.sin(ang)), z);
        }
      }
    } catch (_) {}
    return res;
  }

  Widget _mapa({required bool split}) {
    final noMapa = _visiveis.where((t) => t.noMapa).toList();
    final sel = _sel;
    // O selecionado e o "passando o mouse" são desenhados por último (por cima).
    noMapa.sort((a, b) {
      int peso(TecnicoCampo t) => t.id == _selId ? 2 : (t.id == _hoverId ? 1 : 0);
      return peso(a).compareTo(peso(b));
    });
    final desenho = _leque(noMapa);
    final deslocados = noMapa.where((t) => distanciaMetros(desenho[t.id]!, t.posicao!) > 1).toList();
    final foraDoMapa = _tecnicos.where((t) => !t.soParadas && t.posicao == null).length;

    return Stack(children: [
      FlutterMap(
        mapController: _map,
        options: MapOptions(
          initialCenter: _centroPadrao,
          initialZoom: 9,
          backgroundColor: const Color(0xFF0B0E12),
          interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
          onMapReady: () {
            _mapaPronto = true;
            _enquadrarSePreciso();
            setState(() => _zoomLeque = _map.camera.zoom);
          },
          onPositionChanged: (pos, gesto) {
            if (gesto) {
              _ultimoGesto = DateTime.now();
              if (_seguir && _selId != null) setState(() => _seguir = false);
            }
            final z = pos.zoom;
            if (z != null && (z - _zoomLeque).abs() > 0.08) setState(() => _zoomLeque = z);
          },
          onTap: (_, __) {
            if (_selId != null) setState(_limparSelecao);
          },
        ),
        children: [
          const SnMapaEscuro(),
          if (_trilhaSel.isNotEmpty)
            PolylineLayer(polylines: [
              for (final tr in _trilhaSel)
                Polyline(points: tr, strokeWidth: 4, color: SnColors.blue.withValues(alpha: 0.75)),
            ]),
          if (_rotaSel.length >= 2)
            PolylineLayer(polylines: [
              Polyline(
                points: _rotaSel,
                strokeWidth: 5,
                color: SnColors.cyan,
                borderStrokeWidth: 2.5,
                borderColor: Colors.black.withValues(alpha: 0.55),
                isDotted: _rotaEstimada,
              ),
            ]),
          // Linha do marcador "aberto em leque" até onde o técnico está de verdade.
          if (deslocados.isNotEmpty) ...[
            PolylineLayer(polylines: [
              for (final t in deslocados)
                Polyline(
                  points: [t.posicao!, desenho[t.id]!],
                  strokeWidth: 1.5,
                  color: t.situacao.cor.withValues(alpha: 0.55),
                ),
            ]),
            CircleLayer(circles: [
              for (final t in deslocados)
                CircleMarker(
                  point: t.posicao!,
                  radius: 4,
                  color: t.situacao.cor,
                  borderColor: Colors.black.withValues(alpha: 0.6),
                  borderStrokeWidth: 1.5,
                ),
            ]),
          ],
          if (_destinoSel != null && !_tecnicoJaNoDestino(sel))
            MarkerLayer(markers: [
              Marker(
                point: _destinoSel!,
                width: MarcadorDestino.tamanho,
                height: MarcadorDestino.tamanho,
                child: MarcadorDestino(rotulo: _fonteDestino == 'chegada' ? 'Local da OS' : 'Cliente'),
              ),
            ]),
          for (final t in noMapa)
            TweenAnimationBuilder<LatLng>(
              key: ValueKey('mk-${t.id}'),
              tween: SnLatLngTween(end: desenho[t.id]!),
              duration: const Duration(milliseconds: 900),
              curve: Curves.easeInOutCubic,
              builder: (_, p, __) => MarkerLayer(markers: [
                Marker(
                  point: p,
                  width: _MarcadorCampo.tamanho,
                  height: _MarcadorCampo.tamanho,
                  child: _MarcadorCampo(
                    tecnico: t,
                    rumo: t.principal.deslocando && t.aoVivo ? _rumos[t.id] : null,
                    destaque: t.id == _selId || t.id == _hoverId,
                    onTap: () => _selecionar(t),
                  ),
                ),
              ]),
            ),
          const SnCreditoOSM(),
        ],
      ),
      // Controles
      Positioned(
        top: 12,
        right: 12,
        child: Column(children: [
          BotaoMapa(icone: Icons.zoom_out_map_rounded, dica: 'Ver todos', onTap: _enquadrarTodos),
          const SizedBox(height: 8),
          if (sel != null && !sel.soParadas && sel.posicao != null)
            BotaoMapa(
              icone: Icons.my_location_rounded,
              dica: _seguir ? 'Seguindo o técnico' : 'Seguir o técnico',
              ativo: _seguir,
              onTap: () {
                setState(() => _seguir = true);
                _focar(sel);
              },
            ),
        ]),
      ),
      Positioned(
        top: 12,
        left: 12,
        right: 64,
        child: Align(
          alignment: Alignment.topLeft,
          child: Obx(() {
            final vivo = _socket.conectado.value;
            final partes = <String>[
              if (_filtroEq.ativo && _equipes != null) _filtroEq.rotulo(_equipes!.equipes),
              '$_noMapa no mapa',
              if (foraDoMapa > 0) '$foraDoMapa sem GPS',
              if (_osParadas > 0) '$_osParadas parada${_osParadas == 1 ? '' : 's'}',
            ];
            return _pilulaMapa(
              '${partes.join(' · ')}${vivo ? ' · ao vivo' : ''}',
              vivo,
              onTap: (foraDoMapa > 0 || _osParadas > 0) ? () => _alternarFiltro(_Filtro.atencao) : null,
            );
          }),
        ),
      ),
      if (split && sel == null) const Positioned(right: 12, bottom: 30, child: _Legenda()),
      if (!_carregando && _tecnicos.isEmpty) Center(child: _pilulaMapa('Nenhum técnico em campo agora', false)),
      if (sel != null && split)
        Positioned(
          left: 12,
          right: 12,
          bottom: 14,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
              child: SnFadeSlideIn(
                key: ValueKey('painel-${sel.id}'),
                duracao: SnMotion.base,
                child: _painelSelecionado(sel),
              ),
            ),
          ),
        ),
    ]);
  }

  /// Executando e a menos de 200 m do destino: o marcador da casa ficaria em
  /// cima do técnico e só atrapalha.
  bool _tecnicoJaNoDestino(TecnicoCampo? t) {
    final p = t?.posicao;
    final d = _destinoSel;
    if (t == null || p == null || d == null || t.soParadas || t.principal.deslocando) return false;
    return distanciaMetros(p, d) < 200;
  }

  Widget _pilulaMapa(String texto, bool vivo, {VoidCallback? onTap}) => Material(
        color: const Color(0xE6101419),
        shape: const StadiumBorder(side: BorderSide(color: SnColors.borderStrong)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (vivo)
                const SnPulseDot(tamanho: 6)
              else
                const Icon(Icons.info_outline_rounded, size: 14, color: SnColors.textMuted),
              const SizedBox(width: 4),
              Flexible(
                child: Text(texto,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: SnColors.text, fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ),
      );

  // ── Painel do técnico selecionado ────────────────────────────────────────
  Widget _painelSelecionado(TecnicoCampo t) {
    final cor = t.situacao.cor;
    final o = t.principal;
    final pos = t.posicao;
    final vel = o.velocidade;
    final inicio = o.inicioEtapa;
    String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final whats = linkWhatsAppCampo(t.telefone);
    final tel = (t.telefone ?? '').replaceAll(RegExp(r'[^\d+]'), '');

    final metricas = <Widget>[
      if (t.soParadas) ...[
        _metrica('Parado há', inicio != null ? formatarTempoCampo(DateTime.now().difference(inicio)) : '—', 'sem GPS',
            SnColors.textMuted),
        _metrica('No IXC', o.ixcStatusTexto ?? '—', o.ixcStatusTexto != null ? 'conferido agora' : 'não conferido',
            SnColors.text),
      ] else if (o.deslocando) ...[
        _metrica(
            'Chegada',
            _chegadaPrevista != null ? hhmm(_chegadaPrevista!) : '—',
            _rotaDuracao != null ? '${_rotaEstimada ? '~' : ''}${formatarDuracao(_rotaDuracao)}' : 'calculando…',
            SnColors.cyan),
        _metrica('Distância', formatarDistancia(_rotaDistancia ?? o.distanciaDestino),
            _rotaDistancia != null ? (_rotaEstimada ? 'estimada' : 'pelas ruas') : 'linha reta', SnColors.blue),
        _metrica(
            'Velocidade', t.aoVivo && vel != null && vel > 1 ? '${(vel * 3.6).round()}' : '0', 'km/h', SnColors.text),
      ] else ...[
        _metrica('No local desde', inicio != null ? hhmm(inicio) : '—',
            inicio != null ? 'há ${formatarTempoCampo(DateTime.now().difference(inicio))}' : '', SnColors.brand),
        _metrica('GPS', t.idadeGps != null ? formatarTempoCampo(t.idadeGps!) : 'nenhum',
            t.aoVivo ? 'modo econômico' : t.situacao.rotulo.toLowerCase(), cor),
      ],
    ];

    final outras = t.oss.where((x) => x.id != o.id).toList();
    final alertas = t.alertas;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xF20F1318),
        borderRadius: BorderRadius.circular(SnRadius.lg),
        border: Border.all(color: cor.withValues(alpha: 0.5)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 30, offset: const Offset(0, 12)),
          BoxShadow(color: cor.withValues(alpha: 0.12), blurRadius: 30),
        ],
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            _avatar(t, tamanho: 36),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.nome, maxLines: 1, overflow: TextOverflow.ellipsis, style: SnText.subtitle),
                Text(
                  [
                    _textoEtapa(t),
                    if (_nomeEquipeDe(t) != null) _nomeEquipeDe(t)!,
                    if (t.versaoApp != null && t.versaoApp!.isNotEmpty) 'app ${t.versaoApp}',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: SnText.muted,
                ),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: cor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: cor.withValues(alpha: 0.5)),
              ),
              child: Text(t.situacao.rotulo, style: TextStyle(color: cor, fontSize: 11, fontWeight: FontWeight.w700)),
            ),
            IconButton(
              tooltip: 'Fechar',
              onPressed: () => setState(_limparSelecao),
              icon: const Icon(Icons.close_rounded, size: 18, color: SnColors.textMuted),
            ),
          ]),
          const SizedBox(height: 8),
          _linhaOs(o, principal: true),
          if (o.endereco.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text('📍 ${o.endereco}', maxLines: 1, overflow: TextOverflow.ellipsis, style: SnText.muted),
          ],
          const SizedBox(height: 10),
          Row(children: [for (final m in metricas) Expanded(child: m)]),
          if (!t.soParadas && o.deslocando && _destinoSel == null) ...[
            const SizedBox(height: 6),
            const Text('Sem coordenada do cliente no IXC — sem previsão de chegada.', style: SnText.muted),
          ],
          if (alertas.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final a in alertas.take(6)) _alertaPainel(a),
          ],
          if (outras.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('OUTRAS OS DELE', style: SnText.label.copyWith(fontSize: 9.5)),
            const SizedBox(height: 4),
            for (final x in outras) _linhaOs(x),
          ],
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (tel.length >= 8) _acao(Icons.call_rounded, 'Ligar', () => _abrirUrl('tel:$tel'), destaque: true),
            if (whats != null) _acao(Icons.chat_rounded, 'WhatsApp', () => _abrirUrl(whats)),
            if (!t.soParadas) _acao(Icons.open_in_full_rounded, 'Tela cheia', () => _abrirRastreamento(t)),
            if (pos != null && _destinoSel != null && o.deslocando && !t.soParadas)
              _acao(Icons.alt_route_rounded, 'Rota no Maps', () {
                _abrirUrl('https://www.google.com/maps/dir/?api=1'
                    '&origin=${pos.latitude},${pos.longitude}'
                    '&destination=${_destinoSel!.latitude},${_destinoSel!.longitude}&travelmode=driving');
              }),
            if (pos != null && !t.soParadas)
              _acao(Icons.navigation_rounded, 'Abrir no Maps', () {
                _abrirUrl('https://www.google.com/maps/search/?api=1&query=${pos.latitude},${pos.longitude}');
              }),
          ]),
        ]),
      ),
    );
  }

  /// Uma OS dentro do painel: número, cliente e situação no IXC.
  Widget _linhaOs(OsCampo o, {bool principal = false}) {
    final agora = DateTime.now();
    final parada = o.parada(agora);
    final ini = o.inicioEtapa;
    final estado = parada
        ? 'parada há ${ini != null ? formatarTempoCampo(agora.difference(ini)) : '?'}'
        : (o.deslocando ? 'deslocando' : 'no local');
    final ixc = o.ixcStatusTexto;
    final ixcCor = o.ixcOutroTecnico || o.ixcNaoEncontrada || o.ixcDivergente ? SnColors.amber : SnColors.textMuted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(principal ? Icons.assignment_rounded : Icons.assignment_outlined,
            size: 14, color: parada ? SnColors.amber : SnColors.textMuted),
        const SizedBox(width: 6),
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(
                  text: 'OS #${o.numero}',
                  style: const TextStyle(color: SnColors.text, fontWeight: FontWeight.w700, fontSize: 12)),
              TextSpan(text: ' · ${o.cliente}', style: const TextStyle(color: SnColors.textMuted, fontSize: 12)),
              if (!principal || parada)
                TextSpan(
                    text: ' · $estado',
                    style: TextStyle(color: parada ? SnColors.amber : SnColors.textMuted, fontSize: 12)),
              if (ixc != null) TextSpan(text: '  ·  IXC: $ixc', style: TextStyle(color: ixcCor, fontSize: 11.5)),
            ]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ]),
    );
  }

  Widget _alertaPainel(AlertaCampo a) {
    final cor = a.gravidade == GravidadeAlerta.alta ? SnColors.red : SnColors.amber;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(SnRadius.sm),
        border: Border.all(color: cor.withValues(alpha: 0.3)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.warning_amber_rounded, size: 15, color: cor),
        const SizedBox(width: 6),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a.titulo, style: TextStyle(color: cor, fontSize: 12, fontWeight: FontWeight.w700)),
            Text(a.detalhe, style: SnText.muted.copyWith(fontSize: 11.5)),
          ]),
        ),
      ]),
    );
  }

  Widget _metrica(String rot, String valor, String sub, Color cor) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(rot.toUpperCase(), style: SnText.label.copyWith(fontSize: 9.5)),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(valor, style: SnText.number.copyWith(fontSize: 20, color: cor)),
          ),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: SnText.muted.copyWith(fontSize: 11)),
        ],
      );

  Widget _acao(IconData ic, String rot, VoidCallback onTap, {bool destaque = false}) => Material(
        color: destaque ? SnColors.brand : SnColors.surface3,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(ic, size: 16, color: destaque ? Colors.black : SnColors.text),
              const SizedBox(width: 6),
              Text(rot,
                  style: TextStyle(
                      color: destaque ? Colors.black : SnColors.text, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      );
}

/// Marcador do técnico no Centro de Operações: anel na cor da situação, onda
/// "ao vivo", seta de direção, nº de OS e, sem sinal, há quanto tempo.
class _MarcadorCampo extends StatelessWidget {
  final TecnicoCampo tecnico;
  final double? rumo;
  final bool destaque;
  final VoidCallback onTap;

  const _MarcadorCampo({required this.tecnico, required this.rumo, required this.destaque, required this.onTap});

  static const double tamanho = 84;

  @override
  Widget build(BuildContext context) {
    final t = tecnico;
    final cor = t.situacao.cor;
    final d = destaque ? 40.0 : 34.0;
    final idade = t.idadeGps;
    final rotulo =
        t.aoVivo || idade == null ? snPrimeiroNome(t.nome) : '${snPrimeiroNome(t.nome)} · ${formatarTempoCampo(idade)}';
    return Tooltip(
      message: '${t.nome} — ${t.situacao.rotulo}',
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: SizedBox(
            width: tamanho,
            height: tamanho,
            child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
              if (t.aoVivo) SnPulseDot(cor: cor, tamanho: d * 0.95),
              if (rumo != null)
                Transform.rotate(
                  angle: rumo! * math.pi / 180,
                  child: SizedBox(
                    width: d + 22,
                    height: d + 22,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: CustomPaint(size: const Size(14, 10), painter: _SetaCampo(cor)),
                    ),
                  ),
                ),
              AnimatedContainer(
                duration: SnMotion.base,
                width: d,
                height: d,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF0E1218),
                  border: Border.all(color: cor, width: destaque ? 3 : 2.2),
                  boxShadow: [
                    BoxShadow(
                        color: cor.withValues(alpha: destaque ? 0.7 : (t.aoVivo ? 0.45 : 0.2)),
                        blurRadius: destaque ? 18 : 10),
                    BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 6, offset: const Offset(0, 2)),
                  ],
                ),
                alignment: Alignment.center,
                child: Text(snIniciais(t.nome),
                    style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: d * 0.34, letterSpacing: -0.3)),
              ),
              if (t.oss.length > 1)
                Positioned(
                  top: tamanho / 2 - d / 2 - 6,
                  right: tamanho / 2 - d / 2 - 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      color: SnColors.amber,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.black.withValues(alpha: 0.6)),
                    ),
                    child: Text('${t.oss.length}',
                        style: const TextStyle(color: Colors.black, fontSize: 9.5, fontWeight: FontWeight.w900)),
                  ),
                ),
              Positioned(
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xE60B0E13),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: cor.withValues(alpha: 0.5)),
                  ),
                  child: Text(rotulo,
                      style: TextStyle(
                          color: t.aoVivo ? SnColors.text : cor, fontSize: 10.5, fontWeight: FontWeight.w700)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _SetaCampo extends CustomPainter {
  final Color cor;
  _SetaCampo(this.cor);

  @override
  void paint(Canvas canvas, Size s) {
    final p = Path()
      ..moveTo(s.width / 2, 0)
      ..lineTo(s.width, s.height)
      ..lineTo(s.width / 2, s.height * 0.7)
      ..lineTo(0, s.height)
      ..close();
    canvas.drawPath(p, Paint()..color = cor);
  }

  @override
  bool shouldRepaint(covariant _SetaCampo old) => old.cor != cor;
}

/// Legenda das cores (canto do mapa, no computador).
class _Legenda extends StatelessWidget {
  const _Legenda();

  @override
  Widget build(BuildContext context) {
    Widget item(SituacaoCampo s) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: s.cor, width: 2)),
            ),
            const SizedBox(width: 6),
            Text(s.rotulo, style: const TextStyle(color: SnColors.textMuted, fontSize: 11)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
      decoration: BoxDecoration(
        color: const Color(0xE6101419),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: SnColors.borderStrong),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        item(SituacaoCampo.deslocando),
        item(SituacaoCampo.noLocal),
        item(SituacaoCampo.atrasado),
        item(SituacaoCampo.semSinal),
      ]),
    );
  }
}
