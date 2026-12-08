// lib/ordem_de_servico/widgets/mapa_ao_vivo.dart
//
// 🗺️ Peças do mapa ao vivo (Centro de Operações + Rastreamento):
//  • SnMapaEscuro  — tiles do OpenStreetMap em modo escuro (sem chave, sem custo):
//    mesmas imagens de sempre, só com um filtro de cor por cima (inverte +
//    gira o matiz) — é o "dark mode" clássico de mapa.
//  • SnLatLngTween — deixa o marcador DESLIZAR da posição antiga pra nova em vez
//    de "teleportar" a cada atualização (é o que faz parecer tempo real).
//  • MarcadorTecnico — bolinha com iniciais, anel na cor do status, onda de
//    "ao vivo" e uma setinha apontando pra onde ele está indo.
//  • MarcadorDestino — o pino da casa do cliente.
//  • rumoGraus / distanciaMetros — contas de geografia (sem pacote extra).
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import '../../design/sn_tokens.dart';
import '../../design/sn_effects.dart';

/// Filtro "inverter + girar matiz 180°" (igual ao `invert(1) hue-rotate(180deg)`
/// do CSS), escurecido ~18% pra não brilhar demais no tema escuro.
const List<double> _matrizMapaEscuro = <double>[
  0.471, -1.173, -0.118, 0, 209, //
  -0.349, -0.353, -0.118, 0, 209,
  -0.349, -1.173, 0.702, 0, 209,
  0, 0, 0, 1, 0,
];

/// Camada de tiles do OSM em modo escuro. Use como PRIMEIRO filho do FlutterMap.
class SnMapaEscuro extends StatelessWidget {
  final bool escuro;
  const SnMapaEscuro({super.key, this.escuro = true});

  @override
  Widget build(BuildContext context) {
    final tiles = TileLayer(
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: 'com.seenet.diagnostico',
      maxZoom: 19,
    );
    if (!escuro) return tiles;
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(_matrizMapaEscuro),
      child: tiles,
    );
  }
}

/// Crédito exigido pelo OpenStreetMap (canto do mapa).
class SnCreditoOSM extends StatelessWidget {
  const SnCreditoOSM({super.key});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomRight,
      child: Container(
        margin: const EdgeInsets.all(6),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Text('© OpenStreetMap',
            style: TextStyle(color: SnColors.textMuted, fontSize: 9.5)),
      ),
    );
  }
}

class SnLatLngTween extends Tween<LatLng> {
  SnLatLngTween({super.begin, super.end});

  @override
  LatLng lerp(double t) {
    final a = begin ?? end!;
    final b = end ?? begin!;
    return LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );
  }
}

/// Distância em metros (Haversine).
double distanciaMetros(LatLng a, LatLng b) {
  const r = 6371000.0;
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final la1 = a.latitude * math.pi / 180;
  final la2 = b.latitude * math.pi / 180;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(la1) * math.cos(la2) * math.sin(dLng / 2) * math.sin(dLng / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(h)));
}

/// Rumo (0° = norte, 90° = leste) de [a] para [b].
double rumoGraus(LatLng a, LatLng b) {
  final la1 = a.latitude * math.pi / 180;
  final la2 = b.latitude * math.pi / 180;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final y = math.sin(dLng) * math.cos(la2);
  final x = math.cos(la1) * math.sin(la2) - math.sin(la1) * math.cos(la2) * math.cos(dLng);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// "1,2 km" / "350 m".
String formatarDistancia(num? metros) {
  if (metros == null) return '—';
  if (metros >= 1000) return '${(metros / 1000).toStringAsFixed(metros >= 10000 ? 0 : 1).replaceAll('.', ',')} km';
  return '${metros.round()} m';
}

/// "12 min" / "1 h 05".
String formatarDuracao(num? segundos) {
  if (segundos == null) return '—';
  final min = (segundos / 60).round();
  if (min < 1) return '< 1 min';
  if (min < 60) return '$min min';
  return '${min ~/ 60} h ${(min % 60).toString().padLeft(2, '0')}';
}

/// Situação visual de um técnico no mapa.
enum EstadoTecnico { deslocando, noLocal, atrasado, semSinal }

extension EstadoTecnicoCor on EstadoTecnico {
  Color get cor {
    switch (this) {
      case EstadoTecnico.deslocando:
        return SnColors.blue;
      case EstadoTecnico.noLocal:
        return SnColors.brand;
      case EstadoTecnico.atrasado:
        return SnColors.amber;
      case EstadoTecnico.semSinal:
        return SnColors.red;
    }
  }

  String get rotulo {
    switch (this) {
      case EstadoTecnico.deslocando:
        return 'Em deslocamento';
      case EstadoTecnico.noLocal:
        return 'No local';
      case EstadoTecnico.atrasado:
        return 'Sinal atrasado';
      case EstadoTecnico.semSinal:
        return 'Sem sinal';
    }
  }
}

/// Marcador do técnico: anel na cor do estado, iniciais, onda "ao vivo" e
/// seta de direção (quando ele está andando).
class MarcadorTecnico extends StatelessWidget {
  final String nome;
  final Color cor;
  final bool aoVivo;
  final double? rumo; // graus; null = parado/sem direção
  final bool selecionado;
  final bool mostrarNome;
  final VoidCallback? onTap;

  const MarcadorTecnico({
    super.key,
    required this.nome,
    required this.cor,
    this.aoVivo = true,
    this.rumo,
    this.selecionado = false,
    this.mostrarNome = true,
    this.onTap,
  });

  static const double tamanho = 76;

  @override
  Widget build(BuildContext context) {
    final d = selecionado ? 40.0 : 34.0;
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
        child: SizedBox(
          width: tamanho,
          height: tamanho,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              if (aoVivo) SnPulseDot(cor: cor, tamanho: d * 0.95),
              if (rumo != null)
                Transform.rotate(
                  angle: rumo! * math.pi / 180,
                  child: SizedBox(
                    width: d + 22,
                    height: d + 22,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: CustomPaint(size: const Size(14, 10), painter: _SetaPainter(cor)),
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
                  border: Border.all(color: cor, width: selecionado ? 3 : 2.2),
                  boxShadow: [
                    BoxShadow(color: cor.withValues(alpha: selecionado ? 0.7 : 0.45), blurRadius: selecionado ? 18 : 10),
                    BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 6, offset: const Offset(0, 2)),
                  ],
                ),
                alignment: Alignment.center,
                child: Text(snIniciais(nome),
                    style: TextStyle(
                        color: cor, fontWeight: FontWeight.w800, fontSize: d * 0.34, letterSpacing: -0.3)),
              ),
              if (mostrarNome)
                Positioned(
                  bottom: -4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xE60B0E13),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: cor.withValues(alpha: 0.5)),
                    ),
                    child: Text(snPrimeiroNome(nome),
                        style: const TextStyle(
                            color: SnColors.text, fontSize: 10.5, fontWeight: FontWeight.w700)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SetaPainter extends CustomPainter {
  final Color cor;
  _SetaPainter(this.cor);

  @override
  void paint(Canvas canvas, Size s) {
    final p = Path()
      ..moveTo(s.width / 2, 0)
      ..lineTo(s.width, s.height)
      ..lineTo(s.width / 2, s.height * 0.72)
      ..lineTo(0, s.height)
      ..close();
    canvas.drawShadow(p, Colors.black, 2, false);
    canvas.drawPath(p, Paint()..color = cor);
  }

  @override
  bool shouldRepaint(covariant _SetaPainter old) => old.cor != cor;
}

/// Pino do destino (casa do cliente).
class MarcadorDestino extends StatelessWidget {
  final String? rotulo;
  const MarcadorDestino({super.key, this.rotulo});

  static const double tamanho = 64;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: tamanho,
      height: tamanho,
      child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: SnColors.cyan,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: [BoxShadow(color: SnColors.cyan.withValues(alpha: 0.6), blurRadius: 14)],
          ),
          child: const Icon(Icons.home_rounded, color: Color(0xFF062A33), size: 17),
        ),
        if (rotulo != null)
          Positioned(
            bottom: -2,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xE60B0E13),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: SnColors.cyan.withValues(alpha: 0.5)),
              ),
              child: Text(rotulo!,
                  style: const TextStyle(color: SnColors.cyan, fontSize: 10, fontWeight: FontWeight.w700)),
            ),
          ),
      ]),
    );
  }
}

/// Botão redondo flutuante por cima do mapa.
class BotaoMapa extends StatelessWidget {
  final IconData icone;
  final String dica;
  final VoidCallback onTap;
  final bool ativo;
  const BotaoMapa({super.key, required this.icone, required this.dica, required this.onTap, this.ativo = false});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: dica,
      child: Material(
        color: ativo ? SnColors.brand.withValues(alpha: 0.18) : const Color(0xE6101419),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: ativo ? SnColors.brand.withValues(alpha: 0.6) : SnColors.borderStrong),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icone, size: 19, color: ativo ? SnColors.brand : SnColors.text),
          ),
        ),
      ),
    );
  }
}
