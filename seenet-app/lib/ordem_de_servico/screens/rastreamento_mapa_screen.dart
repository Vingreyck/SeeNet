// lib/ordem_de_servico/screens/rastreamento_mapa_screen.dart
//
// Mapa ao vivo de UM técnico (tela cheia). Mesmo construtor de sempre.
// dez/2026: mapa escuro, marcador que desliza e aponta a direção, casa do
// cliente + rota pelas ruas + previsão de chegada, e modo "seguir".
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import '../../design/sn_effects.dart';
import '../../design/sn_tokens.dart';
import '../../services/app_info.dart';
import '../../services/auth_service.dart';
import '../../services/realtime_socket_service.dart';
import '../widgets/mapa_ao_vivo.dart';

double? _num(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

/// Mapa ao vivo mostrando a posição do técnico em tempo real
class RastreamentoMapaScreen extends StatefulWidget {
  final String osId;
  final String tecnicoNome;
  final String numeroOs;
  final String clienteNome;

  const RastreamentoMapaScreen({
    super.key,
    required this.osId,
    required this.tecnicoNome,
    required this.numeroOs,
    required this.clienteNome,
  });

  @override
  State<RastreamentoMapaScreen> createState() => _RastreamentoMapaScreenState();
}

class _RastreamentoMapaScreenState extends State<RastreamentoMapaScreen> {
  final String baseUrl = 'https://seenet-production.up.railway.app/api';

  final MapController _mapController = MapController();
  Timer? _timer;
  Timer? _timerTrilha;
  Timer? _timerRota;
  Timer? _relogio;
  LatLng? _posicaoAtual;

  /// Rota percorrida, em TRECHOS. É uma lista de listas (e não uma linha só)
  /// porque a trilha guarda 7 dias: se o técnico voltou à mesma OS noutro dia,
  /// ligar o último ponto de um dia no primeiro do outro desenhava uma reta
  /// atravessando o mapa inteiro. Cada trecho vira uma polyline separada.
  List<List<LatLng>> _trechos = [];
  double? _velocidade;
  double? _rumo;
  bool _primeiraVez = true;
  bool _tecnicoChegou = false;
  bool _seguir = true;
  bool _mapaPronto = false;
  DateTime? _atualizadoEm;

  // Destino (casa do cliente) + rota pelas ruas + ETA
  LatLng? _destino;
  String? _fonteDestino;
  List<LatLng> _rota = [];
  double? _rotaDistancia;
  double? _rotaDuracao;
  bool _rotaEstimada = false;
  DateTime? _chegadaPrevista;

  final RealtimeSocketService _socket = RealtimeSocketService();
  StreamSubscription? _socketSub;

  Map<String, String> get _headers {
    final auth = Get.find<AuthService>();
    return {
      'Authorization': 'Bearer ${auth.token}',
      'X-Tenant-Code': auth.tenantCode ?? '',
      'Content-Type': 'application/json',
      ...AppInfo.header,
    };
  }

  @override
  void initState() {
    super.initState();
    _carregarLocalizacao();
    _carregarTrilha();
    _carregarRota();
    // 🔌 WebSocket: posição chega NA HORA (empurrada pelo backend a cada
    // update do técnico). O polling abaixo é só FALLBACK (rede que bloqueia
    // WS, app antigo sem esse recurso etc.).
    _socket.conectar();
    _socket.inscreverOS(widget.osId);
    _socketSub = _socket.posicoes.listen((msg) {
      if (msg['os_id'].toString() != widget.osId) return;
      final lat = _num(msg['latitude']);
      final lng = _num(msg['longitude']);
      if (lat == null || lng == null) return;
      _aplicarPosicao(
        lat: lat,
        lng: lng,
        velocidade: _num(msg['velocidade']),
        atualizadoEm: DateTime.tryParse(msg['atualizado_em']?.toString() ?? ''),
      );
    });
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _carregarLocalizacao());
    _timerTrilha = Timer.periodic(const Duration(seconds: 30), (_) => _carregarTrilha());
    // A rota pelas ruas muda devagar; recalcular a cada 45s basta (o backend
    // ainda tem cache curto pra não martelar o servidor de rotas).
    _timerRota = Timer.periodic(const Duration(seconds: 45), (_) => _carregarRota());
    _relogio = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timerTrilha?.cancel();
    _timerRota?.cancel();
    _relogio?.cancel();
    _socketSub?.cancel();
    _socket.fechar();
    _mapController.dispose();
    super.dispose();
  }

  /// Aplica uma posição nova (venha do WebSocket ou do polling HTTP) — mesma
  /// lógica de estado pros dois casos, pra não duplicar.
  void _aplicarPosicao({
    required double lat,
    required double lng,
    double? velocidade,
    DateTime? atualizadoEm,
    String? statusOs,
  }) {
    if (!mounted) return;
    final nova = LatLng(lat, lng);
    final antiga = _posicaoAtual;
    setState(() {
      if (antiga != null && distanciaMetros(antiga, nova) >= 8) _rumo = rumoGraus(antiga, nova);
      _posicaoAtual = nova;
      _velocidade = velocidade;
      if (statusOs != null) _tecnicoChegou = statusOs == 'em_execucao';
      _atualizadoEm = (atualizadoEm ?? DateTime.now()).toLocal();
    });

    if (!_mapaPronto) return;
    try {
      if (_primeiraVez) {
        _primeiraVez = false;
        _enquadrar();
      } else if (_seguir) {
        _mapController.move(nova, _mapController.camera.zoom);
      }
    } catch (_) {}
  }

  /// Mostra técnico + destino juntos (ou só o técnico, se não há destino).
  void _enquadrar() {
    final p = _posicaoAtual;
    if (p == null || !_mapaPronto) return;
    try {
      if (_destino != null && !_tecnicoChegou && distanciaMetros(p, _destino!) > 150) {
        _mapController.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds.fromPoints([p, _destino!]),
          padding: const EdgeInsets.fromLTRB(60, 140, 60, 230),
          maxZoom: 16,
        ));
      } else {
        _mapController.move(p, 16);
      }
    } catch (_) {}
  }

  /// Busca a rota percorrida (histórico de posições) pra desenhar a polyline.
  Future<void> _carregarTrilha() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/ordens-servico/${widget.osId}/trilha'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final corpo = json.decode(response.body);

        // O backend já manda os trechos prontos (limpos e separados). O ramo
        // do `data` plano é o retrocompatível: app novo com backend antigo
        // ainda desenha, só que como um trecho só.
        final List<dynamic>? segmentos = corpo['segmentos'];
        final List<List<LatLng>> trechos = [];

        if (segmentos != null) {
          for (final seg in segmentos) {
            final pontos = _paraLatLng(seg as List<dynamic>);
            if (pontos.length >= 2) trechos.add(pontos);
          }
        } else {
          final pontos = _paraLatLng(corpo['data'] ?? []);
          if (pontos.length >= 2) trechos.add(pontos);
        }

        if (mounted) setState(() => _trechos = trechos);
      }
    } catch (e) {
      debugPrint('⚠️ Erro ao carregar trilha: $e');
    }
  }

  /// 🎯 Rota pelas ruas até a casa do cliente + previsão de chegada.
  /// Backend antigo (sem a rota) responde 404 → a tela só não mostra o ETA.
  Future<void> _carregarRota() async {
    try {
      final r = await http
          .get(Uri.parse('$baseUrl/ordens-servico/${widget.osId}/rota-destino'), headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200 || !mounted) return;
      final j = json.decode(r.body) as Map<String, dynamic>;
      final destino = j['destino'] as Map?;
      final rota = j['rota'] as Map?;
      final tinhaDestino = _destino != null;
      setState(() {
        if (destino != null) {
          final lat = _num(destino['latitude']);
          final lng = _num(destino['longitude']);
          if (lat != null && lng != null) _destino = LatLng(lat, lng);
          _fonteDestino = destino['fonte']?.toString();
        }
        if (rota != null) {
          _rota = ((rota['pontos'] as List?) ?? const [])
              .whereType<Map>()
              .map((p) => LatLng(_num(p['latitude']) ?? 0, _num(p['longitude']) ?? 0))
              .toList();
          _rotaDistancia = _num(rota['distancia_m']);
          _rotaDuracao = _num(rota['duracao_s']);
          _rotaEstimada = rota['estimado'] == true;
          _chegadaPrevista = DateTime.tryParse(j['chegada_prevista']?.toString() ?? '')?.toLocal();
        } else {
          _rota = [];
          _rotaDistancia = null;
          _rotaDuracao = null;
          _chegadaPrevista = null;
        }
      });
      // Destino chegou depois da 1ª posição → reenquadra pra mostrar os dois.
      if (!tinhaDestino && _destino != null && _seguir) _enquadrar();
    } catch (_) {}
  }

  /// 🧭 Abre a posição ATUAL do técnico no Google Maps (app no celular, aba no
  /// navegador) — o admin usa pra traçar rota até ele ou ver a rua/bairro.
  ///
  /// Sem gate do `canLaunchUrl`: no Android 11+ ele falha por causa das
  /// `<queries>` do Manifest mesmo quando o link abre normal (mesma lição do
  /// botão de ligar pro cliente, no wizard).
  Future<void> _abrirNoMaps() async {
    final pos = _posicaoAtual;
    if (pos == null) return;

    final uri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=${pos.latitude},${pos.longitude}');
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('⚠️ Não deu pra abrir o Maps: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Não foi possível abrir o Maps'),
          backgroundColor: Colors.red,
        ));
      }
    }
  }

  List<LatLng> _paraLatLng(List<dynamic> pontos) => pontos
      .whereType<Map>()
      .map((p) => LatLng(_num(p['latitude']) ?? 0, _num(p['longitude']) ?? 0))
      .toList();

  /// Primeiro ponto da rota (bolinha de partida) — do trecho mais antigo.
  LatLng? get _inicioDaRota => _trechos.isEmpty ? null : _trechos.first.first;

  Future<void> _carregarLocalizacao() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/ordens-servico/${widget.osId}/location'),
        headers: _headers,
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body)['data'];
        final lat = _num(data['latitude']);
        final lng = _num(data['longitude']);
        if (lat == null || lng == null) return;
        final status = data['os_status'] ?? '';

        _aplicarPosicao(
          lat: lat,
          lng: lng,
          velocidade: _num(data['velocidade']),
          atualizadoEm: data['atualizado_em'] != null ? DateTime.tryParse(data['atualizado_em'].toString()) : null,
          statusOs: status,
        );
      } else if (response.statusCode == 404) {
        // Técnico parou de enviar (chegou ao local / encerrou)
        if (mounted) setState(() => _tecnicoChegou = true);
      }
    } catch (e) {
      debugPrint('⚠️ Erro ao carregar localização: $e');
    }
  }

  // ── Estado visual ────────────────────────────────────────────────────────
  EstadoTecnico get _estado {
    if (_posicaoAtual == null || _atualizadoEm == null) return EstadoTecnico.semSinal;
    final idade = DateTime.now().difference(_atualizadoEm!).inSeconds;
    final vivo = _tecnicoChegou ? 90 : 30;
    final atraso = _tecnicoChegou ? 300 : 120;
    if (idade < vivo) return _tecnicoChegou ? EstadoTecnico.noLocal : EstadoTecnico.deslocando;
    if (idade < atraso) return EstadoTecnico.atrasado;
    return EstadoTecnico.semSinal;
  }

  String get _textoIdade {
    if (_atualizadoEm == null) return 'aguardando GPS';
    final d = DateTime.now().difference(_atualizadoEm!);
    if (d.inSeconds < 20) return 'agora';
    if (d.inMinutes < 1) return 'há ${d.inSeconds}s';
    if (d.inMinutes < 60) return 'há ${d.inMinutes} min';
    return 'há ${d.inHours} h';
  }

  @override
  Widget build(BuildContext context) {
    final estado = _estado;
    final cor = _tecnicoChegou ? SnColors.brand : estado.cor;

    return Scaffold(
      backgroundColor: SnColors.bg,
      body: Stack(children: [
        // ── Mapa (fundo inteiro) ──────────────────────────────────────────
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _posicaoAtual ?? const LatLng(-10.9472, -37.0731),
            initialZoom: _posicaoAtual != null ? 16 : 10,
            backgroundColor: const Color(0xFF0B0E12),
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
            onMapReady: () {
              _mapaPronto = true;
              if (_posicaoAtual != null && _primeiraVez) {
                _primeiraVez = false;
                _enquadrar();
              }
            },
            onPositionChanged: (_, gesto) {
              if (gesto && _seguir) setState(() => _seguir = false);
            },
          ),
          children: [
            const SnMapaEscuro(),
            // 🛣️ Rota percorrida — uma polyline POR TRECHO.
            if (_trechos.isNotEmpty)
              PolylineLayer(polylines: [
                for (final trecho in _trechos)
                  Polyline(points: trecho, strokeWidth: 4, color: SnColors.blue.withValues(alpha: 0.8)),
              ]),
            // 🎯 Caminho que ainda falta (até a casa do cliente)
            if (!_tecnicoChegou && _rota.length >= 2)
              PolylineLayer(polylines: [
                Polyline(
                  points: _rota,
                  strokeWidth: 5,
                  color: SnColors.cyan,
                  borderStrokeWidth: 2.5,
                  borderColor: Colors.black.withValues(alpha: 0.55),
                  isDotted: _rotaEstimada,
                ),
              ]),
            if (_inicioDaRota != null)
              MarkerLayer(markers: [
                Marker(
                  point: _inicioDaRota!,
                  width: 16,
                  height: 16,
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: SnColors.blue,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                  ),
                ),
              ]),
            if (_destino != null)
              MarkerLayer(markers: [
                Marker(
                  point: _destino!,
                  width: MarcadorDestino.tamanho,
                  height: MarcadorDestino.tamanho,
                  child: MarcadorDestino(rotulo: _fonteDestino == 'chegada' ? 'Local da OS' : 'Cliente'),
                ),
              ]),
            if (_posicaoAtual != null)
              TweenAnimationBuilder<LatLng>(
                tween: SnLatLngTween(end: _posicaoAtual!),
                duration: const Duration(milliseconds: 1100),
                curve: Curves.easeInOutCubic,
                builder: (_, p, __) => MarkerLayer(markers: [
                  Marker(
                    point: p,
                    width: MarcadorTecnico.tamanho,
                    height: MarcadorTecnico.tamanho,
                    child: MarcadorTecnico(
                      nome: widget.tecnicoNome,
                      cor: cor,
                      aoVivo: estado == EstadoTecnico.deslocando || estado == EstadoTecnico.noLocal,
                      rumo: _tecnicoChegou ? null : _rumo,
                      selecionado: true,
                      mostrarNome: false,
                    ),
                  ),
                ]),
              ),
            const SnCreditoOSM(),
          ],
        ),

        // Esperando a 1ª posição
        if (_posicaoAtual == null)
          Center(
            child: SnPanel(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: SnColors.brand)),
                const SizedBox(width: 12),
                Text(_tecnicoChegou ? 'Técnico no local — GPS encerrado' : 'Aguardando localização do técnico…',
                    style: SnText.body),
              ]),
            ),
          ),

        // ── Topo: voltar + nome + status ────────────────────────────────
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              child: Container(
                padding: const EdgeInsets.fromLTRB(4, 6, 12, 8),
                decoration: BoxDecoration(
                  color: const Color(0xF20F1318),
                  borderRadius: BorderRadius.circular(SnRadius.lg),
                  border: Border.all(color: SnColors.borderStrong),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 20)],
                ),
                child: Row(children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded, color: SnColors.text),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(widget.tecnicoNome, maxLines: 1, overflow: TextOverflow.ellipsis, style: SnText.subtitle),
                      Text('OS #${widget.numeroOs} · ${widget.clienteNome}',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: SnText.muted),
                      const SizedBox(height: 4),
                      Row(children: [
                        SnPulseDot(cor: cor, tamanho: 6, ativo: estado != EstadoTecnico.semSinal),
                        const SizedBox(width: 2),
                        Flexible(
                          child: Text(
                            _tecnicoChegou
                                ? 'No local · $_textoIdade'
                                : (_posicaoAtual != null ? '${estado.rotulo} · $_textoIdade' : 'Aguardando GPS…'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: cor, fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 10),
                        // Mostra se o mapa está recebendo em TEMPO REAL (WebSocket)
                        // ou caiu no modo de reserva (atualiza a cada 15s).
                        Obx(() => Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(_socket.conectado.value ? Icons.bolt_rounded : Icons.sync_rounded,
                                  size: 13, color: _socket.conectado.value ? SnColors.brand : SnColors.textMuted),
                              const SizedBox(width: 2),
                              Text(_socket.conectado.value ? 'ao vivo' : 'a cada 15s',
                                  style: TextStyle(
                                      color: _socket.conectado.value ? SnColors.brand : SnColors.textMuted,
                                      fontSize: 11)),
                            ])),
                      ]),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),

        // ── Controles do mapa ───────────────────────────────────────────
        if (_posicaoAtual != null)
          Positioned(
            right: 12,
            top: MediaQuery.of(context).padding.top + 110,
            child: Column(children: [
              BotaoMapa(
                icone: Icons.my_location_rounded,
                dica: _seguir ? 'Seguindo o técnico' : 'Seguir o técnico',
                ativo: _seguir,
                onTap: () {
                  setState(() => _seguir = true);
                  _enquadrar();
                },
              ),
            ]),
          ),

        // ── Rodapé: chegada prevista + ações ────────────────────────────
        if (_posicaoAtual != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: _rodape(cor),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _rodape(Color cor) {
    String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final vel = _velocidade;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xF20F1318),
        borderRadius: BorderRadius.circular(SnRadius.lg),
        border: Border.all(color: cor.withValues(alpha: 0.45)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 26, offset: const Offset(0, 10))],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (!_tecnicoChegou)
          Row(children: [
            Expanded(
              child: _metrica('Chegada', _chegadaPrevista != null ? hhmm(_chegadaPrevista!) : '—',
                  _rotaDuracao != null ? '${_rotaEstimada ? '~' : ''}${formatarDuracao(_rotaDuracao)}' : 'sem previsão',
                  SnColors.cyan),
            ),
            Expanded(
              child: _metrica('Distância', formatarDistancia(_rotaDistancia),
                  _rotaDistancia != null ? (_rotaEstimada ? 'estimada' : 'pelas ruas') : '', SnColors.blue),
            ),
            Expanded(
              child: _metrica('Velocidade', vel != null && vel > 1 ? '${(vel * 3.6).round()}' : '0', 'km/h',
                  SnColors.text),
            ),
          ])
        else
          Row(children: [
            const Icon(Icons.check_circle_rounded, color: SnColors.brand, size: 20),
            const SizedBox(width: 8),
            const Expanded(child: Text('Técnico chegou ao local', style: SnText.subtitle)),
            Text(_textoIdade, style: SnText.muted),
          ]),
        if (!_tecnicoChegou && _destino == null) ...[
          const SizedBox(height: 6),
          const Text('Sem coordenada do cliente no IXC — sem previsão de chegada.', style: SnText.muted),
        ],
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: ElevatedButton.icon(
              onPressed: () {
                setState(() => _seguir = true);
                _enquadrar();
              },
              icon: const Icon(Icons.center_focus_strong_rounded, size: 18, color: Colors.black),
              label: const Text('Centralizar', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: SnColors.brand,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _abrirNoMaps,
              icon: const Icon(Icons.navigation_rounded, size: 18),
              label: const Text('Abrir no Maps', style: TextStyle(fontWeight: FontWeight.bold)),
              style: OutlinedButton.styleFrom(
                foregroundColor: SnColors.blue,
                side: const BorderSide(color: SnColors.blue),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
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
            child: Text(valor, style: SnText.number.copyWith(fontSize: 22, color: cor)),
          ),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: SnText.muted.copyWith(fontSize: 11)),
        ],
      );
}
