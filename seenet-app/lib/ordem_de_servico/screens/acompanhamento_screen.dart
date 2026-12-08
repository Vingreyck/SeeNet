// lib/ordem_de_servico/screens/acompanhamento_screen.dart
//
// 🛰️ CENTRO DE OPERAÇÕES (antigo "Acompanhamento") — dez/2026.
//
// Mesmo nome de classe e mesma rota (/acompanhamento): ninguém que abre esta
// tela precisa mudar. O que mudou:
//  • MAPA com TODOS os técnicos em campo ao mesmo tempo (antes era só lista).
//  • Marcador desliza suave entre posições (não "teleporta") e mostra a
//    DIREÇÃO em que o técnico está indo.
//  • Ao selecionar um técnico: casa do cliente no mapa, ROTA PELAS RUAS até lá,
//    distância e PREVISÃO DE CHEGADA (ETA), e a trilha que ele já percorreu.
//  • "Todos" × "Os meus": o admin vê a operação inteira, não só as OS em que
//    foi escolhido como responsável (precisa do backend novo; com o antigo o
//    filtro é ignorado e continua mostrando as dele).
//  • Situação em cores: azul deslocando · verde no local · âmbar sinal
//    atrasado · vermelho sem sinal. KPIs no topo filtram ao tocar.
//  • No computador: lista à esquerda + mapa grande. No celular: mapa em cima,
//    lista embaixo.
//
// Fontes de dado (todas já existiam, exceto a rota-destino):
//  GET /ordens-servico/acompanhamento[?escopo=todos]  (lista, a cada 15s)
//  WebSocket subscribe_geral                          (posição na hora)
//  GET /ordens-servico/:id/rota-destino               (rota + ETA, a cada 45s)
//  GET /ordens-servico/:id/trilha                     (rota percorrida, 30s)
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../design/sn_effects.dart';
import '../../design/sn_tokens.dart';
import '../../services/app_info.dart';
import '../../services/auth_service.dart';
import '../../services/realtime_socket_service.dart';
import '../widgets/mapa_ao_vivo.dart';
import 'rastreamento_mapa_screen.dart';

double? _num(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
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

  List<Map<String, dynamic>> _itens = [];
  bool _carregando = true;
  String? _erro;
  late bool _escopoTodos = _box.read<bool>('acomp_escopo_todos') ?? true;
  EstadoTecnico? _filtro;

  // Seleção
  String? _selId;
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
    // 🔌 WebSocket: posição chega NA HORA. O polling de 15s continua como
    // reserva e é quem traz técnico NOVO entrando/saindo de campo.
    _socket.conectar();
    _socket.inscreverGeral();
    _socketSub = _socket.posicoes.listen(_aplicarPosicao);
    _timerLista = Timer.periodic(const Duration(seconds: 15), (_) => _carregar());
    // Só pra atualizar os textos "há 40s" sem precisar de dado novo.
    _relogio = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timerLista?.cancel();
    _timerRota?.cancel();
    _timerTrilha?.cancel();
    _relogio?.cancel();
    _socketSub?.cancel();
    _socket.fechar();
    _busca.dispose();
    _map.dispose();
    super.dispose();
  }

  // ── Dados ────────────────────────────────────────────────────────────────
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
      for (final n in novos) {
        final id = n['id'].toString();
        final antigo = _itens.firstWhereOrNull((t) => t['id'].toString() == id);
        if (antigo != null) _atualizarRumo(id, _posDe(antigo), _posDe(n));
      }
      if (!mounted) return;
      setState(() {
        _itens = novos;
        _carregando = false;
        _erro = null;
        if (_selId != null && !_itens.any((t) => t['id'].toString() == _selId)) {
          _limparSelecao(); // terminou a OS / saiu de campo
        }
      });
      _enquadrarNaPrimeiraVez();
    } catch (e) {
      if (mounted) {
        setState(() {
          _carregando = false;
          if (_itens.isEmpty) _erro = 'Sem conexão com o servidor';
        });
      }
    }
  }

  /// Posição nova vinda do WebSocket.
  void _aplicarPosicao(Map<String, dynamic> msg) {
    final osId = msg['os_id']?.toString();
    if (osId == null || !mounted) return;
    final i = _itens.indexWhere((t) => t['id'].toString() == osId);
    if (i == -1) return;
    final antes = _posDe(_itens[i]);
    setState(() {
      _itens[i] = {
        ..._itens[i],
        'latitude': msg['latitude'],
        'longitude': msg['longitude'],
        'velocidade': msg['velocidade'],
        'atualizado_em': msg['atualizado_em'],
      };
    });
    final depois = _posDe(_itens[i]);
    _atualizarRumo(osId, antes, depois);
    if (osId == _selId && _seguir && depois != null && _mapaPronto) {
      try {
        _map.move(depois, _map.camera.zoom);
      } catch (_) {}
    }
  }

  void _atualizarRumo(String id, LatLng? a, LatLng? b) {
    if (a == null || b == null) return;
    if (distanciaMetros(a, b) >= 8) _rumos[id] = rumoGraus(a, b);
  }

  LatLng? _posDe(Map<String, dynamic> t) {
    final lat = _num(t['latitude']);
    final lng = _num(t['longitude']);
    if (lat == null || lng == null) return null;
    if (lat.abs() < 0.0001 && lng.abs() < 0.0001) return null;
    return LatLng(lat, lng);
  }

  Duration? _idade(Map<String, dynamic> t) {
    final dt = DateTime.tryParse(t['atualizado_em']?.toString() ?? '');
    if (dt == null) return null;
    final d = DateTime.now().difference(dt.toLocal());
    return d.isNegative ? Duration.zero : d;
  }

  /// Mesmos limiares de antes: em EXECUÇÃO o GPS roda em modo econômico
  /// (envio ~60s), então a régua é mais folgada.
  EstadoTecnico _estado(Map<String, dynamic> t) {
    final emExecucao = t['status'] == 'em_execucao';
    final idade = _idade(t);
    if (_posDe(t) == null || idade == null) return EstadoTecnico.semSinal;
    final vivo = emExecucao ? 90 : 30;
    final atraso = emExecucao ? 300 : 120;
    if (idade.inSeconds < vivo) return emExecucao ? EstadoTecnico.noLocal : EstadoTecnico.deslocando;
    if (idade.inSeconds < atraso) return EstadoTecnico.atrasado;
    return EstadoTecnico.semSinal;
  }

  String _textoIdade(Map<String, dynamic> t) {
    final idade = _idade(t);
    if (idade == null) return t['status'] == 'em_deslocamento' ? 'aguardando GPS' : 'sem GPS';
    if (idade.inSeconds < 20) return 'agora';
    if (idade.inMinutes < 1) return 'há ${idade.inSeconds}s';
    if (idade.inMinutes < 60) return 'há ${idade.inMinutes} min';
    return 'há ${idade.inHours} h';
  }

  // ── Seleção / rota ───────────────────────────────────────────────────────
  void _selecionar(Map<String, dynamic> t) {
    final id = t['id'].toString();
    if (_selId == id) {
      _focar(t);
      return;
    }
    setState(() {
      _limparSelecao();
      _selId = id;
      _seguir = true;
      final dLat = _num(t['destino_latitude']);
      final dLng = _num(t['destino_longitude']);
      if (dLat != null && dLng != null) {
        _destinoSel = LatLng(dLat, dLng);
        _fonteDestino = t['destino_fonte']?.toString();
      }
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
    _destinoSel = null;
    _fonteDestino = null;
    _rotaSel = [];
    _rotaDistancia = null;
    _rotaDuracao = null;
    _rotaEstimada = false;
    _chegadaPrevista = null;
    _trilhaSel = [];
  }

  Map<String, dynamic>? get _sel =>
      _selId == null ? null : _itens.firstWhereOrNull((t) => t['id'].toString() == _selId);

  void _focar(Map<String, dynamic> t) {
    if (!_mapaPronto) return;
    final p = _posDe(t);
    final dest = _destinoSel;
    try {
      if (p != null && dest != null && t['status'] == 'em_deslocamento' && distanciaMetros(p, dest) > 150) {
        _map.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds.fromPoints([p, dest]),
          padding: const EdgeInsets.fromLTRB(70, 90, 70, 190),
          maxZoom: 16,
        ));
      } else if (p != null) {
        _map.move(p, 16);
      } else if (dest != null) {
        _map.move(dest, 15);
      }
    } catch (_) {}
  }

  Future<void> _carregarRota() async {
    final id = _selId;
    if (id == null) return;
    try {
      final r = await http
          .get(Uri.parse('$baseUrl/ordens-servico/$id/rota-destino'), headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200 || !mounted || _selId != id) return; // 404 = backend antigo
      final j = json.decode(r.body) as Map<String, dynamic>;
      final destino = j['destino'] as Map?;
      final rota = j['rota'] as Map?;
      setState(() {
        if (destino != null) {
          final lat = _num(destino['latitude']);
          final lng = _num(destino['longitude']);
          if (lat != null && lng != null) _destinoSel = LatLng(lat, lng);
          _fonteDestino = destino['fonte']?.toString();
        }
        if (rota != null) {
          _rotaSel = ((rota['pontos'] as List?) ?? const [])
              .whereType<Map>()
              .map((p) => LatLng(_num(p['latitude']) ?? 0, _num(p['longitude']) ?? 0))
              .toList();
          _rotaDistancia = _num(rota['distancia_m']);
          _rotaDuracao = _num(rota['duracao_s']);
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
    final id = _selId;
    if (id == null) return;
    try {
      final r = await http
          .get(Uri.parse('$baseUrl/ordens-servico/$id/trilha'), headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200 || !mounted || _selId != id) return;
      final corpo = json.decode(r.body);
      List<LatLng> conv(List<dynamic> l) => l
          .whereType<Map>()
          .map((p) => LatLng(_num(p['latitude']) ?? 0, _num(p['longitude']) ?? 0))
          .toList();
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

  void _enquadrarNaPrimeiraVez() {
    if (_jaEnquadrou || !_mapaPronto) return;
    final pts = _itens.map(_posDe).whereType<LatLng>().toList();
    if (pts.isEmpty) return;
    _jaEnquadrou = true;
    _enquadrarTodos();
  }

  void _enquadrarTodos() {
    if (!_mapaPronto) return;
    final pts = _visiveis.map(_posDe).whereType<LatLng>().toList();
    try {
      if (pts.isEmpty) {
        _map.move(_centroPadrao, 9);
      } else if (pts.length == 1) {
        _map.move(pts.first, 15);
      } else {
        _map.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(pts),
          padding: const EdgeInsets.all(80),
          maxZoom: 15,
        ));
      }
    } catch (_) {}
    setState(() => _seguir = false);
  }

  void _trocarEscopo(bool todos) {
    if (_escopoTodos == todos) return;
    setState(() {
      _escopoTodos = todos;
      _carregando = true;
    });
    _box.write('acomp_escopo_todos', todos);
    _jaEnquadrou = false;
    _carregar();
  }

  Future<void> _abrirNoMaps(LatLng p) async {
    final uri = Uri.parse('https://www.google.com/maps/search/?api=1&query=${p.latitude},${p.longitude}');
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _rotaNoMaps(LatLng origem, LatLng destino) async {
    final uri = Uri.parse('https://www.google.com/maps/dir/?api=1'
        '&origin=${origem.latitude},${origem.longitude}'
        '&destination=${destino.latitude},${destino.longitude}&travelmode=driving');
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  void _abrirRastreamento(Map<String, dynamic> t) {
    Get.to(() => RastreamentoMapaScreen(
          osId: t['id'].toString(),
          tecnicoNome: t['tecnico_nome'] ?? '',
          numeroOs: t['numero_os']?.toString() ?? '',
          clienteNome: t['cliente_nome'] ?? '',
        ));
  }

  // ── Filtros ──────────────────────────────────────────────────────────────
  List<Map<String, dynamic>> get _visiveis {
    final q = _busca.text.trim().toLowerCase();
    return _itens.where((t) {
      if (_filtro != null && _estado(t) != _filtro) return false;
      if (q.isEmpty) return true;
      final alvo = '${t['tecnico_nome'] ?? ''} ${t['cliente_nome'] ?? ''} ${t['numero_os'] ?? ''}'.toLowerCase();
      return alvo.contains(q);
    }).toList();
  }

  int _conta(EstadoTecnico e) => _itens.where((t) => _estado(t) == e).length;

  // ── BUILD ────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SnColors.bg,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, c) {
          final split = c.maxWidth >= SnBreakpoints.split;
          if (split) {
            return Row(children: [
              SizedBox(width: 392, child: _painelLateral(compacto: false)),
              const VerticalDivider(width: 1, color: SnColors.border),
              Expanded(child: _mapa(split: true)),
            ]);
          }
          return Column(children: [
            _cabecalho(),
            _chipsFiltro(),
            SizedBox(height: (c.maxHeight * 0.44).clamp(240.0, 460.0), child: _mapa(split: false)),
            Expanded(child: _lista(padding: const EdgeInsets.fromLTRB(12, 10, 12, 16))),
          ]);
        }),
      ),
    );
  }

  // ── Painel lateral (computador) ─────────────────────────────────────────
  Widget _painelLateral({required bool compacto}) {
    return Container(
      color: SnColors.surface,
      child: Column(children: [
        _cabecalho(),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
          child: LayoutBuilder(builder: (context, c) {
            final w = (c.maxWidth - 10) / 2;
            Widget tile(EstadoTecnico? e, String rot, int n, IconData ic, Color cor, String det) => SizedBox(
                  width: w,
                  child: SnStatTile(
                    rotulo: rot,
                    valor: n,
                    icone: ic,
                    cor: cor,
                    detalhe: det,
                    selecionado: e != null && _filtro == e,
                    onTap: () => setState(() => _filtro = (e == null || _filtro == e) ? null : e),
                  ),
                );
            return Wrap(spacing: 10, runSpacing: 10, children: [
              tile(null, 'Em campo', _itens.length, Icons.groups_rounded, SnColors.text,
                  _escopoTodos ? 'toda a operação' : 'as suas OS'),
              tile(EstadoTecnico.deslocando, 'Deslocando', _conta(EstadoTecnico.deslocando),
                  Icons.directions_car_rounded, SnColors.blue, 'a caminho'),
              tile(EstadoTecnico.noLocal, 'No local', _conta(EstadoTecnico.noLocal), Icons.handyman_rounded,
                  SnColors.brand, 'executando'),
              tile(EstadoTecnico.semSinal, 'Sem sinal', _conta(EstadoTecnico.semSinal) + _conta(EstadoTecnico.atrasado),
                  Icons.signal_wifi_off_rounded, SnColors.red, '${_conta(EstadoTecnico.atrasado)} atrasado(s)'),
            ]);
          }),
        ),
        _campoBusca(),
        const SizedBox(height: 4),
        Expanded(child: _lista(padding: const EdgeInsets.fromLTRB(12, 6, 12, 16))),
      ]),
    );
  }

  Widget _cabecalho() {
    final desktop = MediaQuery.sizeOf(context).width >= SnBreakpoints.desktop;
    final podeVoltar = Navigator.of(context).canPop();
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 14, 8),
      child: Column(children: [
        Row(children: [
          if (!desktop && podeVoltar)
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_back_rounded, color: SnColors.text),
            )
          else
            const SizedBox(width: 6),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (!desktop) const Text('Centro de Operações', style: SnText.subtitle),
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
        ]),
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

  Widget _chipsFiltro() {
    final itens = <(EstadoTecnico?, String, Color, int)>[
      (null, 'Todos', SnColors.text, _itens.length),
      (EstadoTecnico.deslocando, 'Deslocando', SnColors.blue, _conta(EstadoTecnico.deslocando)),
      (EstadoTecnico.noLocal, 'No local', SnColors.brand, _conta(EstadoTecnico.noLocal)),
      (EstadoTecnico.atrasado, 'Atrasado', SnColors.amber, _conta(EstadoTecnico.atrasado)),
      (EstadoTecnico.semSinal, 'Sem sinal', SnColors.red, _conta(EstadoTecnico.semSinal)),
    ];
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
        children: [
          for (final i in itens)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: SnChip(
                rotulo: i.$2,
                contagem: i.$4,
                cor: i.$3,
                selecionado: _filtro == i.$1,
                onTap: () => setState(() => _filtro = i.$1),
              ),
            ),
        ],
      ),
    );
  }

  Widget _campoBusca() => Padding(
        padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
        child: SizedBox(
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
        ),
      );

  // ── Lista ────────────────────────────────────────────────────────────────
  Widget _lista({required EdgeInsets padding}) {
    if (_carregando && _itens.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: SnColors.brand, strokeWidth: 2.5));
    }
    if (_erro != null && _itens.isEmpty) {
      return _vazio(Icons.cloud_off_rounded, _erro!, 'Puxe pra baixo ou toque em atualizar.');
    }
    final lista = _visiveis;
    if (_itens.isEmpty) {
      return _vazio(
          Icons.location_off_rounded,
          'Nenhum técnico em campo',
          _escopoTodos
              ? 'Quando um técnico iniciar o deslocamento de uma OS, ele aparece aqui e no mapa.'
              : 'Aqui aparecem as OS em que o técnico escolheu você como responsável. Toque em "Todos" pra ver a operação inteira.');
    }
    if (lista.isEmpty) return _vazio(Icons.filter_alt_off_rounded, 'Ninguém nesse filtro', '');
    return RefreshIndicator(
      color: SnColors.brand,
      backgroundColor: SnColors.surface2,
      onRefresh: _carregar,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: padding,
        itemCount: lista.length,
        itemBuilder: (_, i) {
          final t = lista[i];
          return SnFadeSlideIn(
            key: ValueKey('card-${t['id']}'),
            atraso: Duration(milliseconds: (i.clamp(0, 10)) * 35),
            child: _cardTecnico(t),
          );
        },
      ),
    );
  }

  Widget _vazio(IconData ic, String titulo, String texto) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(32),
        children: [
          const SizedBox(height: 20),
          Icon(ic, size: 46, color: SnColors.textFaint),
          const SizedBox(height: 12),
          Text(titulo, textAlign: TextAlign.center, style: SnText.subtitle.copyWith(color: SnColors.textMuted)),
          const SizedBox(height: 6),
          Text(texto, textAlign: TextAlign.center, style: SnText.muted),
        ],
      );

  Widget _cardTecnico(Map<String, dynamic> t) {
    final id = t['id'].toString();
    final sel = id == _selId;
    final estado = _estado(t);
    final cor = estado.cor;
    final deslocando = t['status'] == 'em_deslocamento';
    final vel = _num(t['velocidade']);
    final dist = _num(t['distancia_destino_m']);
    final meu = _escopoTodos && t['sou_responsavel'] == true;
    final nome = (t['tecnico_nome'] ?? '').toString();

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => _selecionar(t),
          child: AnimatedContainer(
            duration: SnMotion.base,
            curve: SnMotion.enter,
            padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
            decoration: BoxDecoration(
              color: sel ? cor.withValues(alpha: 0.09) : SnColors.surface2,
              borderRadius: BorderRadius.circular(SnRadius.md),
              border: Border.all(color: sel ? cor.withValues(alpha: 0.6) : SnColors.border, width: sel ? 1.4 : 1),
              boxShadow: sel ? [BoxShadow(color: cor.withValues(alpha: 0.15), blurRadius: 18)] : null,
            ),
            child: Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: cor.withValues(alpha: 0.12),
                  border: Border.all(color: cor, width: 1.8),
                ),
                alignment: Alignment.center,
                child: Text(snIniciais(nome),
                    style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: 13)),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(
                      child: Text(nome,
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
                  ]),
                  const SizedBox(height: 2),
                  Row(children: [
                    Icon(deslocando ? Icons.directions_car_rounded : Icons.handyman_rounded, size: 12, color: cor),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '${deslocando ? 'Deslocando' : 'No local'} · ${_textoIdade(t)}'
                        '${deslocando && vel != null && vel > 1 ? ' · ${(vel * 3.6).round()} km/h' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: cor, fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 3),
                  Text(
                    'OS #${t['numero_os'] ?? ''} · ${t['cliente_nome'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SnText.muted.copyWith(fontSize: 11.5),
                  ),
                  if (deslocando && dist != null) ...[
                    const SizedBox(height: 3),
                    Text('a ${formatarDistancia(dist)} do cliente (linha reta)',
                        style: SnText.muted.copyWith(fontSize: 11, color: SnColors.cyan.withValues(alpha: 0.85))),
                  ],
                ]),
              ),
              IconButton(
                tooltip: 'Abrir rastreamento em tela cheia',
                onPressed: () => _abrirRastreamento(t),
                icon: const Icon(Icons.open_in_full_rounded, size: 17, color: SnColors.textMuted),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  // ── Mapa ─────────────────────────────────────────────────────────────────
  Widget _mapa({required bool split}) {
    final visiveis = _visiveis;
    final sel = _sel;
    // O selecionado é desenhado por último (fica por cima dos outros).
    final ordem = [
      ...visiveis.where((t) => t['id'].toString() != _selId),
      if (sel != null) sel,
    ];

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
            _enquadrarNaPrimeiraVez();
          },
          onPositionChanged: (pos, gesto) {
            if (gesto && _seguir && _selId != null) setState(() => _seguir = false);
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
          if (_destinoSel != null)
            MarkerLayer(markers: [
              Marker(
                point: _destinoSel!,
                width: MarcadorDestino.tamanho,
                height: MarcadorDestino.tamanho,
                child: MarcadorDestino(rotulo: _fonteDestino == 'chegada' ? 'Local da OS' : 'Cliente'),
              ),
            ]),
          for (final t in ordem)
            if (_posDe(t) != null)
              TweenAnimationBuilder<LatLng>(
                key: ValueKey('mk-${t['id']}'),
                tween: SnLatLngTween(end: _posDe(t)!),
                duration: const Duration(milliseconds: 1100),
                curve: Curves.easeInOutCubic,
                builder: (_, p, __) {
                  final id = t['id'].toString();
                  final estado = _estado(t);
                  return MarkerLayer(markers: [
                    Marker(
                      point: p,
                      width: MarcadorTecnico.tamanho,
                      height: MarcadorTecnico.tamanho,
                      child: MarcadorTecnico(
                        nome: (t['tecnico_nome'] ?? '').toString(),
                        cor: estado.cor,
                        aoVivo: estado == EstadoTecnico.deslocando || estado == EstadoTecnico.noLocal,
                        rumo: t['status'] == 'em_deslocamento' ? _rumos[id] : null,
                        selecionado: id == _selId,
                        onTap: () => _selecionar(t),
                      ),
                    ),
                  ]);
                },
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
          if (sel != null) ...[
            BotaoMapa(
              icone: Icons.my_location_rounded,
              dica: _seguir ? 'Seguindo o técnico' : 'Seguir o técnico',
              ativo: _seguir,
              onTap: () {
                setState(() => _seguir = true);
                _focar(sel);
              },
            ),
            const SizedBox(height: 8),
          ],
        ]),
      ),
      if (split)
        Positioned(
          top: 12,
          left: 12,
          child: Obx(() => _pilulaMapa(
                _socket.conectado.value ? '${_itens.length} em campo · ao vivo' : '${_itens.length} em campo',
                _socket.conectado.value,
              )),
        ),
      if (!_carregando && _itens.isEmpty)
        Center(child: _pilulaMapa('Nenhum técnico em campo agora', false)),
      if (sel != null)
        Positioned(
          left: 12,
          right: 12,
          bottom: 14,
          child: Align(
            alignment: split ? Alignment.bottomLeft : Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: SnFadeSlideIn(
                key: ValueKey('painel-${sel['id']}'),
                duracao: SnMotion.base,
                child: _painelSelecionado(sel, compacto: !split),
              ),
            ),
          ),
        ),
    ]);
  }

  Widget _pilulaMapa(String texto, bool vivo) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xE6101419),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: SnColors.borderStrong),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (vivo) const SnPulseDot(tamanho: 6) else const Icon(Icons.info_outline_rounded, size: 14, color: SnColors.textMuted),
          const SizedBox(width: 4),
          Text(texto, style: const TextStyle(color: SnColors.text, fontSize: 12, fontWeight: FontWeight.w600)),
        ]),
      );

  /// Cartão flutuante do técnico selecionado: ETA, distância, velocidade e ações.
  Widget _painelSelecionado(Map<String, dynamic> t, {required bool compacto}) {
    final estado = _estado(t);
    final cor = estado.cor;
    final deslocando = t['status'] == 'em_deslocamento';
    final pos = _posDe(t);
    final vel = _num(t['velocidade']);
    final inicio = DateTime.tryParse(t['data_inicio']?.toString() ?? '')?.toLocal();
    String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

    final metricas = <Widget>[
      if (deslocando) ...[
        _metrica('Chegada', _chegadaPrevista != null ? hhmm(_chegadaPrevista!) : '—',
            _rotaDuracao != null ? '${_rotaEstimada ? '~' : ''}${formatarDuracao(_rotaDuracao)}' : 'calculando…',
            SnColors.cyan),
        _metrica('Distância', formatarDistancia(_rotaDistancia ?? _num(t['distancia_destino_m'])),
            _rotaDistancia != null ? (_rotaEstimada ? 'estimada' : 'pelas ruas') : 'linha reta', SnColors.blue),
        _metrica('Velocidade', vel != null && vel > 1 ? '${(vel * 3.6).round()}' : '0', 'km/h', SnColors.text),
      ] else ...[
        _metrica('No local desde', inicio != null ? hhmm(inicio) : '—',
            inicio != null ? 'há ${DateTime.now().difference(inicio).inMinutes} min' : '', SnColors.brand),
        _metrica('Sinal', _textoIdade(t), 'GPS econômico', cor),
      ],
    ];

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: const Color(0xF20F1318),
        borderRadius: BorderRadius.circular(SnRadius.lg),
        border: Border.all(color: cor.withValues(alpha: 0.5)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 30, offset: const Offset(0, 12)),
          BoxShadow(color: cor.withValues(alpha: 0.12), blurRadius: 30),
        ],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((t['tecnico_nome'] ?? '').toString(),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: SnText.subtitle),
              Text('OS #${t['numero_os'] ?? ''} · ${t['cliente_nome'] ?? ''}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: SnText.muted),
            ]),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: cor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: cor.withValues(alpha: 0.5)),
            ),
            child: Text(estado.rotulo, style: TextStyle(color: cor, fontSize: 11, fontWeight: FontWeight.w700)),
          ),
          IconButton(
            tooltip: 'Fechar',
            onPressed: () => setState(_limparSelecao),
            icon: const Icon(Icons.close_rounded, size: 18, color: SnColors.textMuted),
          ),
        ]),
        if (!compacto && (t['cliente_endereco'] ?? '').toString().isNotEmpty) ...[
          const SizedBox(height: 2),
          Text('📍 ${t['cliente_endereco']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: SnText.muted),
        ],
        const SizedBox(height: 10),
        Row(children: [for (final m in metricas) Expanded(child: m)]),
        if (deslocando && _destinoSel == null) ...[
          const SizedBox(height: 6),
          const Text('Sem coordenada do cliente no IXC — sem previsão de chegada.', style: SnText.muted),
        ],
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _acao(Icons.open_in_full_rounded, 'Tela cheia', () => _abrirRastreamento(t), destaque: true),
          if (pos != null && _destinoSel != null && deslocando)
            _acao(Icons.alt_route_rounded, 'Rota no Maps', () => _rotaNoMaps(pos, _destinoSel!)),
          if (pos != null) _acao(Icons.navigation_rounded, 'Abrir no Maps', () => _abrirNoMaps(pos)),
        ]),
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
