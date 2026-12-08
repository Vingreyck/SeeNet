// lib/login/loginview.view.dart — REDESIGN PREMIUM
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_storage/get_storage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';
import 'widgets/logarbutton.widget.dart';
import 'widgets/logintextfield.widget.dart';
import 'widgets/senhatextfield.dart';
import 'widgets/registrarbutton.widget.dart';
import 'widgets/codigoempresa_textfield.dart';
import 'loginview.controller.dart';
import '../design/sn_tokens.dart';
import '../design/sn_effects.dart';

class LoginView extends GetView<LoginController> {
  const LoginView({super.key});

  @override
  Widget build(BuildContext context) {
    // ✅ Disclosure localização — aparece só na primeira vez
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final jaViu = GetStorage().read<bool>('disclosure_location_visto') ?? false;
      if (!jaViu && context.mounted) {
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (_) => AlertDialog(
            backgroundColor: const Color(0xFF1A1A1A),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(children: [
              Icon(Icons.location_on_rounded, color: Color(0xFF00FF88)),
              SizedBox(width: 8),
              Text('Acesso à localização',
                  style: TextStyle(color: Colors.white, fontSize: 16)),
            ]),
            content: const Text(
              'O SeeNet rastreia sua localização em tempo real durante o '
                  'deslocamento até o cliente, mesmo com a tela desligada.\n\n'
                  'Isso permite que o gestor acompanhe sua posição no mapa ao vivo.\n\n'
                  'A localização é coletada somente durante ordens de serviço ativas.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            actions: [
              ElevatedButton(
                onPressed: () {
                  GetStorage().write('disclosure_location_visto', true);
                  Navigator.pop(context);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF00FF88),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                child: const Text('Entendi',
                    style: TextStyle(
                        color: Colors.black, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        );
      }
    });
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0A0A),
        // 🖥️ Computador (≥ 1000px): à esquerda a vitrine com o globo 3D; à
        // direita o MESMO formulário de sempre. No celular nada muda.
        body: LayoutBuilder(builder: (context, c) {
        final formulario = Stack(
          children: [
            // ── Fundo decorativo ──────────────────────────
            const _FundoDecorativo(),

            // ── Conteúdo ──────────────────────────────────
            SafeArea(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: MediaQuery.of(context).size.height -
                        MediaQuery.of(context).padding.top -
                        MediaQuery.of(context).padding.bottom,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 60),

                        // ── Logo ──────────────────────────
                        Center(child: _buildLogo()),

                        const SizedBox(height: 48),

                        // ── Headline ──────────────────────
                        const Text('Bem-vindo',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5)),
                        const SizedBox(height: 4),
                        const Text('Acesse sua conta para continuar',
                            style: TextStyle(
                                color: Colors.white38, fontSize: 14)),

                        const SizedBox(height: 36),

                        // ── Campos ────────────────────────
                        _wrapField(const LoginTextField()),
                        const SizedBox(height: 14),
                        _wrapField(const CodigoEmpresaTextField()),

                        const SizedBox(height: 32),

                        // ── Botão entrar ──────────────────
                        const LogarButton(),

                        const SizedBox(height: 36),

                        // ── Divisor ───────────────────────
                        Row(children: [
                          Expanded(child: Divider(
                              color: Colors.white.withOpacity(0.08),
                              thickness: 1)),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Text('ou',
                                style: TextStyle(
                                    color: Colors.white.withOpacity(0.25),
                                    fontSize: 12)),
                          ),
                          Expanded(child: Divider(
                              color: Colors.white.withOpacity(0.08),
                              thickness: 1)),
                        ]),

                        const SizedBox(height: 24),

                        // ── Criar conta ───────────────────
                        Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('Não tem uma conta? ',
                                  style: TextStyle(
                                      color: Colors.white.withOpacity(0.35),
                                      fontSize: 14)),
                              const RegistrarButton(),
                            ],
                          ),
                        ),

                        const SizedBox(height: 40),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
        if (c.maxWidth < 1000) return formulario;
        return Row(children: [
          const Expanded(child: _HeroLogin()),
          SizedBox(width: 480, child: formulario),
        ]);
        }),
      ),
    );
  }

  Widget _buildLogo() {
    return Column(
      children: [
        // Glow + ícone
        Stack(
          alignment: Alignment.center,
          children: [
            // Halo externo
            Container(
              width: 100, height: 100,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [
                  const Color(0xFF00FF88).withOpacity(0.18),
                  const Color(0xFF00FF88).withOpacity(0.04),
                  Colors.transparent,
                ]),
              ),
            ),
            // Círculo com borda
            Container(
              width: 72, height: 72,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF00FF88).withOpacity(0.08),
                border: Border.all(
                    color: const Color(0xFF00FF88).withOpacity(0.25),
                    width: 1.5),
              ),
              child: Center(
                child: SvgPicture.asset(
                    'assets/images/logo.svg', width: 40, height: 40),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Nome
        ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            colors: [Color(0xFFFFFFFF), Color(0xFF00FF88)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ).createShader(bounds),
          child: const Text('SeeNet',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 36,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -1.5)),
        ),
        const SizedBox(height: 4),
        Text('Gestão de Campo Inteligente',
            style: TextStyle(
                color: Colors.white.withOpacity(0.3),
                fontSize: 11,
                letterSpacing: 1.5)),
      ],
    );
  }

  Widget _wrapField(Widget field) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF00FF88).withOpacity(0.04),
            blurRadius: 20,
          ),
        ],
      ),
      child: field,
    );
  }
}

// ── Fundo animado ────────────────────────────────────────────────
class _FundoDecorativo extends StatefulWidget {
  const _FundoDecorativo();

  @override
  State<_FundoDecorativo> createState() => _FundoDecorativoState();
}

class _FundoDecorativoState extends State<_FundoDecorativo>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(seconds: 8))
      ..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) => CustomPaint(
        size: MediaQuery.of(context).size,
        painter: _FundoPainter(_ctrl.value),
      ),
    );
  }
}

class _FundoPainter extends CustomPainter {
  final double t;
  _FundoPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    // Blob verde top-right
    final p1 = Paint()
      ..color = const Color(0xFF00FF88).withOpacity(0.07)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 80);
    canvas.drawCircle(
      Offset(size.width * 0.85, size.height * 0.05 + t * 30),
      120, p1,
    );

    // Blob verde bottom-left
    final p2 = Paint()
      ..color = const Color(0xFF00FF88).withOpacity(0.04)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 100);
    canvas.drawCircle(
      Offset(size.width * 0.1, size.height * 0.85 - t * 20),
      100, p2,
    );

    // Grade de pontos
    final dotPaint = Paint()
      ..color = Colors.white.withOpacity(0.025);
    const spacing = 32.0;
    for (double x = 0; x < size.width; x += spacing) {
      for (double y = 0; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), 1, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FundoPainter old) => old.t != t;
}

// ── Vitrine do login no computador ────────────────────────────────
// Globo 3D girando (rede/fibra), luz de fundo e o que o sistema faz.
class _HeroLogin extends StatelessWidget {
  const _HeroLogin();

  @override
  Widget build(BuildContext context) {
    const recursos = [
      (Icons.radar_rounded, 'Centro de Operações', 'Equipe no mapa em tempo real, rota e previsão de chegada'),
      (Icons.assignment_turned_in_rounded, 'Ordens de serviço', 'Do deslocamento ao fechamento no IXC, com fotos e assinatura'),
      (Icons.health_and_safety_rounded, 'Segurança do trabalho', 'EPI, APR e DDS com assinatura digital'),
      (Icons.schedule_rounded, 'Comercial', 'Banco de horas da equipe integrado ao ponto'),
    ];
    return ClipRect(
      child: SnAuroraBackground(
        child: LayoutBuilder(builder: (context, c) {
          final globo = (c.maxHeight * 0.62).clamp(280.0, 560.0);
          return Stack(children: [
            Positioned(
              right: -globo * 0.18,
              top: (c.maxHeight - globo) / 2,
              child: SnFadeSlideIn(
                duracao: SnMotion.lazy,
                deslocamento: 0,
                child: SnGlobe3D(tamanho: globo),
              ),
            ),
            // Escurece a esquerda pra o texto ficar legível por cima do globo
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [
                      SnColors.bg.withValues(alpha: 0.92),
                      SnColors.bg.withValues(alpha: 0.35),
                      Colors.transparent,
                    ], stops: const [0, 0.55, 1]),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(56, 48, 40, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      width: 40,
                      height: 40,
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: SnColors.brand.withValues(alpha: 0.12),
                        border: Border.all(color: SnColors.brand.withValues(alpha: 0.35)),
                      ),
                      child: SvgPicture.asset('assets/images/logo.svg'),
                    ),
                    const SizedBox(width: 12),
                    const Text('SeeNet',
                        style: TextStyle(
                            color: SnColors.text, fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                  ]),
                  const Spacer(),
                  SnFadeSlideIn(
                    atraso: const Duration(milliseconds: 120),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: ShaderMask(
                        shaderCallback: (r) => const LinearGradient(
                          colors: [SnColors.text, SnColors.brand],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ).createShader(r),
                        child: const Text('Sua operação de campo,\nao vivo.',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 46,
                                height: 1.05,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -1.6)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SnFadeSlideIn(
                    atraso: const Duration(milliseconds: 220),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: const Text(
                        'Técnicos, ordens de serviço, segurança e equipe — tudo num só lugar, '
                        'integrado ao IXC.',
                        style: TextStyle(color: SnColors.textMuted, fontSize: 15, height: 1.45),
                      ),
                    ),
                  ),
                  const SizedBox(height: 30),
                  for (int i = 0; i < recursos.length; i++)
                    SnFadeSlideIn(
                      atraso: Duration(milliseconds: 320 + i * 90),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Row(children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: SnColors.surface2.withValues(alpha: 0.8),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: SnColors.border),
                            ),
                            child: Icon(recursos[i].$1, size: 18, color: SnColors.brand),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(recursos[i].$2,
                                  style: const TextStyle(
                                      color: SnColors.text, fontSize: 14, fontWeight: FontWeight.w700)),
                              Text(recursos[i].$3, style: SnText.muted),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                  const Spacer(),
                  const Text('© SeeNet · Gestão de campo para provedores', style: TextStyle(color: SnColors.textFaint, fontSize: 12)),
                ],
              ),
            ),
          ]);
        }),
      ),
    );
  }
}
