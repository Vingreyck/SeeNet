// lib/design/sn_effects.dart
//
// ✨ Efeitos visuais reutilizáveis (todos sem pacote novo — só Flutter puro,
// pra não exigir release novo nas lojas por causa de dependência).
//
//  • SnTilt3D          cartão que inclina em 3D seguindo o mouse (+ brilho)
//  • SnGlobe3D         globo 3D de pontos girando com arcos de conexão
//  • SnAuroraBackground fundo vivo (manchas de luz + grade) bem leve
//  • SnFadeSlideIn     entrada escalonada (stagger)
//  • SnPulseDot        bolinha "ao vivo" com onda
//  • SnCountUp         número que sobe até o valor
//  • SnPanel / SnStatTile / SnChip  peças de interface
//  • SnResponsiveCards lista no celular, colunas no computador
//
// Acessibilidade: se o sistema pedir "reduzir movimento"
// (MediaQuery.disableAnimations), as animações contínuas param.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'sn_tokens.dart';

bool _semMovimento(BuildContext c) => MediaQuery.maybeDisableAnimationsOf(c) ?? false;

// ─────────────────────────────────────────────────────────────────────────────
// SnTilt3D — inclinação 3D no hover (só com mouse; no toque fica parado)
// ─────────────────────────────────────────────────────────────────────────────
class SnTilt3D extends StatefulWidget {
  final Widget child;
  final double maxGraus;
  final double escalaHover;
  final BorderRadius borderRadius;
  final bool brilho;
  final VoidCallback? onTap;

  const SnTilt3D({
    super.key,
    required this.child,
    this.maxGraus = 7,
    this.escalaHover = 1.015,
    this.borderRadius = const BorderRadius.all(Radius.circular(SnRadius.lg)),
    this.brilho = true,
    this.onTap,
  });

  @override
  State<SnTilt3D> createState() => _SnTilt3DState();
}

class _SnTilt3DState extends State<SnTilt3D> {
  Offset _pos = Offset.zero; // -1..1
  bool _hover = false;

  void _mover(PointerEvent e, Size tamanho) {
    if (tamanho.isEmpty) return;
    final dx = (e.localPosition.dx / tamanho.width) * 2 - 1;
    final dy = (e.localPosition.dy / tamanho.height) * 2 - 1;
    setState(() => _pos = Offset(dx.clamp(-1.0, 1.0), dy.clamp(-1.0, 1.0)));
  }

  @override
  Widget build(BuildContext context) {
    final parado = _semMovimento(context);
    return LayoutBuilder(builder: (context, c) {
      final tamanho = Size(c.maxWidth.isFinite ? c.maxWidth : 0, c.maxHeight.isFinite ? c.maxHeight : 0);
      final rad = widget.maxGraus * math.pi / 180;
      final ativo = _hover && !parado;
      final m = Matrix4.identity()..setEntry(3, 2, 0.0012);
      if (ativo) {
        m.multiply(Matrix4.rotationX(-_pos.dy * rad));
        m.multiply(Matrix4.rotationY(_pos.dx * rad));
        m.multiply(Matrix4.diagonal3Values(widget.escalaHover, widget.escalaHover, 1));
      }
      return MouseRegion(
        cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _pos = Offset.zero;
        }),
        onHover: (e) => _mover(e, context.size ?? tamanho),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: ativo ? const Duration(milliseconds: 90) : SnMotion.base,
            curve: SnMotion.enter,
            transform: m,
            transformAlignment: Alignment.center,
            child: Stack(
              children: [
                widget.child,
                if (widget.brilho)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        duration: SnMotion.fast,
                        opacity: ativo ? 1 : 0,
                        child: ClipRRect(
                          borderRadius: widget.borderRadius,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(_pos.dx, _pos.dy),
                                radius: 0.9,
                                colors: [
                                  Colors.white.withValues(alpha: 0.10),
                                  Colors.white.withValues(alpha: 0.0),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SnGlobe3D — globo de pontos em 3D (projeção perspectiva), com arcos de
// conexão e pulsos de luz viajando. Reage ao mouse (gira um pouco a mais).
// ─────────────────────────────────────────────────────────────────────────────
class SnGlobe3D extends StatefulWidget {
  final double tamanho;
  final Color cor;
  final Color corArco;
  final int pontos;
  const SnGlobe3D({
    super.key,
    this.tamanho = 420,
    this.cor = SnColors.brand,
    this.corArco = SnColors.cyan,
    this.pontos = 520,
  });

  @override
  State<SnGlobe3D> createState() => _SnGlobe3DState();
}

class _V3 {
  final double x, y, z;
  const _V3(this.x, this.y, this.z);
}

class _SnGlobe3DState extends State<SnGlobe3D> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: const Duration(seconds: 48))..repeat();
  late final List<_V3> _esfera = _fibonacci(widget.pontos);
  late final List<List<_V3>> _arcos = _gerarArcos();
  double _mouseX = 0; // -1..1
  double _mouseY = 0;

  static List<_V3> _fibonacci(int n) {
    final pts = <_V3>[];
    final phi = math.pi * (3 - math.sqrt(5));
    for (int i = 0; i < n; i++) {
      final y = 1 - (i / (n - 1)) * 2;
      final r = math.sqrt(1 - y * y);
      final th = phi * i;
      pts.add(_V3(math.cos(th) * r, y, math.sin(th) * r));
    }
    return pts;
  }

  List<List<_V3>> _gerarArcos() {
    final rnd = math.Random(7);
    final arcos = <List<_V3>>[];
    for (int k = 0; k < 9; k++) {
      final a = _esfera[rnd.nextInt(_esfera.length)];
      final b = _esfera[rnd.nextInt(_esfera.length)];
      final pts = <_V3>[];
      // slerp entre a e b, levantando o meio do arco acima da superfície
      final dot = (a.x * b.x + a.y * b.y + a.z * b.z).clamp(-1.0, 1.0);
      final om = math.acos(dot);
      if (om < 0.35) continue; // perto demais: arco some
      for (int i = 0; i <= 28; i++) {
        final t = i / 28;
        final s1 = math.sin((1 - t) * om) / math.sin(om);
        final s2 = math.sin(t * om) / math.sin(om);
        final alt = 1 + 0.22 * math.sin(math.pi * t) * (om / math.pi + 0.4);
        pts.add(_V3((a.x * s1 + b.x * s2) * alt, (a.y * s1 + b.y * s2) * alt,
            (a.z * s1 + b.z * s2) * alt));
      }
      arcos.add(pts);
    }
    return arcos;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parado = _semMovimento(context);
    if (parado) _ctrl.stop();
    return MouseRegion(
      onHover: (e) {
        final s = widget.tamanho;
        setState(() {
          _mouseX = ((e.localPosition.dx / s) * 2 - 1).clamp(-1.0, 1.0);
          _mouseY = ((e.localPosition.dy / s) * 2 - 1).clamp(-1.0, 1.0);
        });
      },
      onExit: (_) => setState(() {
        _mouseX = 0;
        _mouseY = 0;
      }),
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (_, __) => CustomPaint(
            size: Size.square(widget.tamanho),
            painter: _GlobePainter(
              esfera: _esfera,
              arcos: _arcos,
              rotY: _ctrl.value * 2 * math.pi + _mouseX * 0.5,
              rotX: -0.38 + _mouseY * 0.18,
              t: _ctrl.value,
              cor: widget.cor,
              corArco: widget.corArco,
            ),
          ),
        ),
      ),
    );
  }
}

class _GlobePainter extends CustomPainter {
  final List<_V3> esfera;
  final List<List<_V3>> arcos;
  final double rotY, rotX, t;
  final Color cor, corArco;
  _GlobePainter({
    required this.esfera,
    required this.arcos,
    required this.rotY,
    required this.rotX,
    required this.t,
    required this.cor,
    required this.corArco,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final raio = size.shortestSide * 0.40;
    const foco = 3.2;
    final cy = math.cos(rotY), sy = math.sin(rotY);
    final cx = math.cos(rotX), sx = math.sin(rotX);

    // gira (Y depois X) e projeta em perspectiva
    (Offset, double, double) proj(_V3 p) {
      final x1 = p.x * cy + p.z * sy;
      final z1 = -p.x * sy + p.z * cy;
      final y2 = p.y * cx - z1 * sx;
      final z2 = p.y * sx + z1 * cx;
      final escala = foco / (foco - z2);
      return (Offset(c.dx + x1 * raio * escala, c.dy + y2 * raio * escala), z2, escala);
    }

    // halo atrás do globo
    canvas.drawCircle(
      c,
      raio * 1.25,
      Paint()
        ..shader = RadialGradient(colors: [
          cor.withValues(alpha: 0.16),
          cor.withValues(alpha: 0.04),
          Colors.transparent,
        ], stops: const [0, 0.55, 1])
            .createShader(Rect.fromCircle(center: c, radius: raio * 1.25)),
    );

    // contorno sutil
    canvas.drawCircle(
      c,
      raio * 1.0,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = cor.withValues(alpha: 0.10),
    );

    // pontos (de trás pra frente, os da frente mais fortes)
    final ponto = Paint();
    for (final p in esfera) {
      final (o, z, esc) = proj(p);
      final frente = (z + 1) / 2; // 0 (fundo) .. 1 (frente)
      ponto.color = cor.withValues(alpha: 0.08 + 0.72 * frente * frente);
      canvas.drawCircle(o, (0.55 + 1.15 * frente) * esc, ponto);
    }

    // arcos + pulso viajando
    final linha = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.2;
    for (int k = 0; k < arcos.length; k++) {
      final arco = arcos[k];
      final path = Path();
      double zMed = 0;
      for (int i = 0; i < arco.length; i++) {
        final (o, z, _) = proj(arco[i]);
        zMed += z;
        if (i == 0) {
          path.moveTo(o.dx, o.dy);
        } else {
          path.lineTo(o.dx, o.dy);
        }
      }
      zMed /= arco.length;
      final vis = ((zMed + 1) / 2).clamp(0.0, 1.0);
      linha.color = corArco.withValues(alpha: 0.10 + 0.45 * vis);
      canvas.drawPath(path, linha);

      // pulso: posição ao longo do arco, defasada por arco
      final fase = ((t * 6) + k / arcos.length) % 1.0;
      final idx = (fase * (arco.length - 1)).floor();
      final (op, zp, _) = proj(arco[idx]);
      final vp = ((zp + 1) / 2).clamp(0.0, 1.0);
      canvas.drawCircle(op, 2.4, Paint()..color = Colors.white.withValues(alpha: 0.35 + 0.6 * vp));
      canvas.drawCircle(
          op, 7, Paint()..color = corArco.withValues(alpha: 0.10 + 0.25 * vp));
    }
  }

  @override
  bool shouldRepaint(covariant _GlobePainter old) =>
      old.rotY != rotY || old.rotX != rotX || old.t != t;
}

// ─────────────────────────────────────────────────────────────────────────────
// SnAuroraBackground — manchas de luz se movendo devagar + grade de pontos.
// Gradiente radial (barato) em vez de blur (caro no navegador).
// ─────────────────────────────────────────────────────────────────────────────
class SnAuroraBackground extends StatefulWidget {
  final Widget? child;
  final List<Color> cores;
  final bool grade;
  const SnAuroraBackground({
    super.key,
    this.child,
    this.cores = const [SnColors.brand, SnColors.blue, SnColors.purple],
    this.grade = true,
  });

  @override
  State<SnAuroraBackground> createState() => _SnAuroraBackgroundState();
}

class _SnAuroraBackgroundState extends State<SnAuroraBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: const Duration(seconds: 26))..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_semMovimento(context)) _ctrl.stop();
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (_, __) => CustomPaint(
              painter: _AuroraPainter(_ctrl.value, widget.cores, widget.grade),
            ),
          ),
        ),
        if (widget.child != null) widget.child!,
      ],
    );
  }
}

class _AuroraPainter extends CustomPainter {
  final double t;
  final List<Color> cores;
  final bool grade;
  _AuroraPainter(this.t, this.cores, this.grade);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = SnColors.bg);
    final a = t * 2 * math.pi;
    final blobs = [
      (Offset(size.width * (0.18 + 0.08 * math.sin(a)), size.height * (0.22 + 0.06 * math.cos(a * 2))), size.shortestSide * 0.75, 0.16),
      (Offset(size.width * (0.82 + 0.06 * math.cos(a)), size.height * (0.30 + 0.08 * math.sin(a))), size.shortestSide * 0.65, 0.12),
      (Offset(size.width * (0.55 + 0.10 * math.sin(a * 0.7)), size.height * (0.92 + 0.05 * math.cos(a))), size.shortestSide * 0.85, 0.10),
    ];
    for (int i = 0; i < blobs.length; i++) {
      final (centro, raio, alfa) = blobs[i];
      final cor = cores[i % cores.length];
      canvas.drawCircle(
        centro,
        raio,
        Paint()
          ..shader = RadialGradient(colors: [
            cor.withValues(alpha: alfa),
            cor.withValues(alpha: 0),
          ]).createShader(Rect.fromCircle(center: centro, radius: raio)),
      );
    }
    if (grade) {
      final p = Paint()..color = Colors.white.withValues(alpha: 0.035);
      const passo = 28.0;
      for (double x = passo / 2; x < size.width; x += passo) {
        for (double y = passo / 2; y < size.height; y += passo) {
          canvas.drawCircle(Offset(x, y), 0.8, p);
        }
      }
    }
    // vinheta nas bordas (foco no centro)
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          radius: 1.1,
          colors: [Colors.transparent, SnColors.bg.withValues(alpha: 0.85)],
          stops: const [0.55, 1],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant _AuroraPainter old) => old.t != t;
}

// ─────────────────────────────────────────────────────────────────────────────
// SnFadeSlideIn — entra subindo e aparecendo (use `atraso` pra escalonar)
// ─────────────────────────────────────────────────────────────────────────────
class SnFadeSlideIn extends StatefulWidget {
  final Widget child;
  final Duration atraso;
  final Duration duracao;
  final double deslocamento;
  const SnFadeSlideIn({
    super.key,
    required this.child,
    this.atraso = Duration.zero,
    this.duracao = SnMotion.slow,
    this.deslocamento = 14,
  });

  @override
  State<SnFadeSlideIn> createState() => _SnFadeSlideInState();
}

class _SnFadeSlideInState extends State<SnFadeSlideIn> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: widget.duracao);

  @override
  void initState() {
    super.initState();
    Future.delayed(widget.atraso, () {
      if (mounted) _ctrl.forward();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_semMovimento(context)) return widget.child;
    final curva = CurvedAnimation(parent: _ctrl, curve: SnMotion.enter);
    return AnimatedBuilder(
      animation: curva,
      builder: (_, child) => Opacity(
        opacity: curva.value,
        child: Transform.translate(
          offset: Offset(0, (1 - curva.value) * widget.deslocamento),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SnPulseDot — bolinha com onda (estado "ao vivo")
// ─────────────────────────────────────────────────────────────────────────────
class SnPulseDot extends StatefulWidget {
  final Color cor;
  final double tamanho;
  final bool ativo;
  const SnPulseDot({super.key, this.cor = SnColors.brand, this.tamanho = 8, this.ativo = true});

  @override
  State<SnPulseDot> createState() => _SnPulseDotState();
}

class _SnPulseDotState extends State<SnPulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.tamanho;
    final animar = widget.ativo && !_semMovimento(context);
    return SizedBox(
      width: s * 2.6,
      height: s * 2.6,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) {
          final v = animar ? _ctrl.value : 0.0;
          return Stack(alignment: Alignment.center, children: [
            if (animar)
              Container(
                width: s + s * 1.6 * v,
                height: s + s * 1.6 * v,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.cor.withValues(alpha: 0.35 * (1 - v)),
                ),
              ),
            Container(
              width: s,
              height: s,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.cor,
                boxShadow: [BoxShadow(color: widget.cor.withValues(alpha: 0.6), blurRadius: s)],
              ),
            ),
          ]);
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SnCountUp — número animado até o valor
// ─────────────────────────────────────────────────────────────────────────────
class SnCountUp extends StatelessWidget {
  final num valor;
  final TextStyle estilo;
  final String Function(num v)? formatar;
  final Duration duracao;
  const SnCountUp({
    super.key,
    required this.valor,
    this.estilo = SnText.number,
    this.formatar,
    this.duracao = const Duration(milliseconds: 900),
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: valor.toDouble()),
      duration: _semMovimento(context) ? Duration.zero : duracao,
      curve: Curves.easeOutExpo,
      builder: (_, v, __) => Text(
        formatar != null ? formatar!(v) : v.round().toString(),
        style: estilo,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SnPanel — painel em camada (superfície + borda + brilho no topo)
// ─────────────────────────────────────────────────────────────────────────────
class SnPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? corBorda;
  final Color cor;
  final double raio;
  const SnPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.corBorda,
    this.cor = SnColors.surface2,
    this.raio = SnRadius.lg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(raio),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.lerp(cor, Colors.white, 0.025)!, cor],
        ),
        border: Border.all(color: corBorda ?? SnColors.border),
      ),
      child: child,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SnStatTile — KPI com ícone, número animado e linha de luz no topo
// ─────────────────────────────────────────────────────────────────────────────
class SnStatTile extends StatelessWidget {
  final String rotulo;
  final num valor;
  final String? valorTexto; // se vier, substitui o número animado
  final String? detalhe;
  final IconData icone;
  final Color cor;
  final bool selecionado;
  final VoidCallback? onTap;
  const SnStatTile({
    super.key,
    required this.rotulo,
    required this.valor,
    required this.icone,
    required this.cor,
    this.valorTexto,
    this.detalhe,
    this.selecionado = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SnTilt3D(
      maxGraus: 5,
      onTap: onTap,
      child: AnimatedContainer(
        duration: SnMotion.base,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(SnRadius.lg),
          color: selecionado ? cor.withValues(alpha: 0.10) : SnColors.surface2,
          border: Border.all(
              color: selecionado ? cor.withValues(alpha: 0.55) : SnColors.border,
              width: selecionado ? 1.4 : 1),
          boxShadow: selecionado
              ? [BoxShadow(color: cor.withValues(alpha: 0.18), blurRadius: 24, offset: const Offset(0, 8))]
              : null,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: -12,
              left: 0,
              right: 0,
              child: Container(
                height: 1.5,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [
                    cor.withValues(alpha: 0),
                    cor.withValues(alpha: 0.9),
                    cor.withValues(alpha: 0),
                  ]),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: cor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(SnRadius.sm),
                    ),
                    child: Icon(icone, color: cor, size: 15),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(rotulo.toUpperCase(),
                        style: SnText.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ]),
                const SizedBox(height: 10),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: valorTexto != null
                      ? Text(valorTexto!, style: SnText.number.copyWith(color: cor))
                      : SnCountUp(valor: valor, estilo: SnText.number),
                ),
                if (detalhe != null) ...[
                  const SizedBox(height: 2),
                  Text(detalhe!, style: SnText.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SnChip — filtro com contagem e cor
// ─────────────────────────────────────────────────────────────────────────────
class SnChip extends StatelessWidget {
  final String rotulo;
  final int? contagem;
  final Color cor;
  final bool selecionado;
  final VoidCallback onTap;
  final IconData? icone;
  const SnChip({
    super.key,
    required this.rotulo,
    required this.onTap,
    this.contagem,
    this.cor = SnColors.brand,
    this.selecionado = false,
    this.icone,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: SnMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selecionado ? cor.withValues(alpha: 0.14) : SnColors.surface2,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
                color: selecionado ? cor.withValues(alpha: 0.6) : SnColors.border),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icone != null) ...[
              Icon(icone, size: 14, color: selecionado ? cor : SnColors.textMuted),
              const SizedBox(width: 6),
            ] else ...[
              Container(
                  width: 7, height: 7,
                  decoration: BoxDecoration(color: cor, shape: BoxShape.circle)),
              const SizedBox(width: 7),
            ],
            Text(rotulo,
                style: TextStyle(
                    color: selecionado ? SnColors.text : SnColors.textMuted,
                    fontSize: 12.5,
                    fontWeight: selecionado ? FontWeight.w700 : FontWeight.w500)),
            if (contagem != null) ...[
              const SizedBox(width: 7),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selecionado ? cor.withValues(alpha: 0.25) : SnColors.surface3,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text('$contagem', style: SnText.mono.copyWith(fontSize: 11)),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SnResponsiveCards — no celular é a MESMA ListView de antes; no computador
// vira colunas (Wrap), sem exigir altura fixa dos cartões.
// ─────────────────────────────────────────────────────────────────────────────
class SnResponsiveCards extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsets padding;
  final double larguraMinCartao;
  final double espaco;
  const SnResponsiveCards({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 16),
    this.larguraMinCartao = 430,
    this.espaco = 14,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final util = c.maxWidth - padding.horizontal;
      final colunas = (util / larguraMinCartao).floor().clamp(1, 4);
      if (colunas <= 1) {
        return ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: padding,
          itemCount: itemCount,
          itemBuilder: itemBuilder,
        );
      }
      final largura = (util - espaco * (colunas - 1)) / colunas;
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: padding,
        child: Wrap(
          spacing: espaco,
          runSpacing: 0,
          children: [
            for (int i = 0; i < itemCount; i++)
              SizedBox(width: largura, child: itemBuilder(context, i)),
          ],
        ),
      );
    });
  }
}
