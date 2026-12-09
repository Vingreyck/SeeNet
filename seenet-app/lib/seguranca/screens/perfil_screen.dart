// lib/seguranca/screens/perfil_screen.dart — REDESIGN v2 (calendar)
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:convert';
import '../controllers/seguranca_controller.dart';
import 'package:http/http.dart' as http;
import '../../services/auth_service.dart';
import '../../controllers/usuario_controller.dart';
import '../../widgets/pdf_viewer_screen.dart';
import '../../services/app_info.dart';
import '../../design/sn_desktop.dart';
import '../../widgets/filtro_equipes.dart';
import 'dart:typed_data';

class PerfilScreen extends StatefulWidget {
  const PerfilScreen({super.key});

  @override
  State<PerfilScreen> createState() => _PerfilScreenState();
}

class _PerfilScreenState extends State<PerfilScreen>
    with SingleTickerProviderStateMixin {
  int? _anoFiltro;
  int? _mesFiltro;
  int _abaAtual = 0; // mantido para compatibilidade

  final controller = Get.find<SegurancaController>();
  final usuario = Get.find<UsuarioController>();

  late AnimationController _fadeCtrl;

  // Calendário
  int _anoSel = DateTime.now().year;
  int _mesSel = DateTime.now().month;
  String? _diaSelecionado;
  List<Map<String, dynamic>> _episNoDia = [];

  // O histórico de EPI é a parte mais pesada da tela (seletor de ano, de mês,
  // grade do calendário e detalhe do dia). Fica recolhido por padrão — o
  // resumo continua visível e quem precisa do detalhe abre. É o padrão de
  // "revelação progressiva" que apps de perfil usam pra não virar um paredão.
  bool _historicoAberto = false;

  // ── FUNÇÕES INALTERADAS ──────────────────────────────────────

  @override
  void initState() {
    super.initState();
    controller.carregarPerfil();
    controller.carregarMinhasRequisicoes();
    _fadeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 500));
    _fadeCtrl.forward();
  }

  @override
  void dispose() {
    _fadeCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _historicoRecebidos =>
      controller.minhasRequisicoes
          .where((r) => r['status'] == 'concluida')
          .toList();

  String _formatarData(String? data) {
    if (data == null) return '--';
    try {
      final dt = DateTime.parse(data).toLocal();
      return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
    } catch (_) {
      return '--';
    }
  }

  String _dia(String? data) {
    if (data == null) return '--';
    try {
      return DateTime.parse(data).toLocal().day.toString().padLeft(2, '0');
    } catch (_) {
      return '--';
    }
  }

  String _mesAno(String? data) {
    if (data == null) return '--';
    try {
      final dt = DateTime.parse(data).toLocal();
      const meses = ['Jan','Fev','Mar','Abr','Mai','Jun',
        'Jul','Ago','Set','Out','Nov','Dez'];
      return '${meses[dt.month - 1]} ${dt.year}';
    } catch (_) {
      return '--';
    }
  }

  Future<void> _gerarPDFFiltrado() async {
    final auth = Get.find<AuthService>();
    final tecnicoId = controller.perfilData.value?['id'];
    if (tecnicoId == null) return;
    final params = <String>[];
    if (_mesFiltro != null) params.add('mes=$_mesFiltro');
    if (_anoFiltro != null) params.add('ano=$_anoFiltro');
    final query = params.isNotEmpty ? '?${params.join('&')}' : '';
    final url =
        'https://seenet-production.up.railway.app/api/seguranca/relatorio-epi/$tecnicoId$query';
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Gerando PDF do período...'),
      backgroundColor: Color(0xFF00FF88),
    ));
    try {
      final response = await http.get(Uri.parse(url), headers: {
        'Authorization': 'Bearer ${auth.token}',
        'X-Tenant-Code': auth.tenantCode ?? '',
      });
      if (response.statusCode == 200 && mounted) {
        await abrirVisualizadorPdf(context, response.bodyBytes,
            titulo: 'Relatório de EPI');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Erro: $e'), backgroundColor: Colors.red));
      }
    }
  }

  Future<void> _alterarFoto() async {
    final picker = ImagePicker();
    final image = await picker.pickImage(
        source: ImageSource.camera, imageQuality: 70, maxWidth: 400);
    if (image != null) {
      final bytes = await image.readAsBytes();
      final base64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      final ok = await controller.atualizarFoto(base64);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok ? '✅ Foto atualizada!' : 'Erro ao atualizar foto'),
          backgroundColor: ok ? const Color(0xFF00C853) : Colors.red,
        ));
      }
    }
  }

  // ── Calendário helpers ───────────────────────────────────────

  /// Datas com EPI recebido no formato 'YYYY-MM-DD'
  Set<String> get _datasComEpi {
    final datas = <String>{};
    for (final r in _historicoRecebidos) {
      final raw = r['data_entrega'] ?? r['data_criacao'];
      if (raw == null) continue;
      try {
        final dt = DateTime.parse(raw).toLocal();
        datas.add(
          '${dt.year}-${dt.month.toString().padLeft(2,'0')}-${dt.day.toString().padLeft(2,'0')}',
        );
      } catch (_) {}
    }
    return datas;
  }

  Set<int> get _diasComEpiNoMes {
    final dias = <int>{};
    for (final key in _datasComEpi) {
      final parts = key.split('-');
      if (parts.length == 3) {
        final ano = int.tryParse(parts[0]);
        final mes = int.tryParse(parts[1]);
        final dia = int.tryParse(parts[2]);
        if (ano == _anoSel && mes == _mesSel && dia != null) dias.add(dia);
      }
    }
    return dias;
  }

  void _selecionarDia(int dia) {
    final key =
        '$_anoSel-${_mesSel.toString().padLeft(2,'0')}-${dia.toString().padLeft(2,'0')}';
    final lista = _historicoRecebidos.where((r) {
      final raw = r['data_entrega'] ?? r['data_criacao'];
      if (raw == null) return false;
      try {
        final dt = DateTime.parse(raw).toLocal();
        final k =
            '${dt.year}-${dt.month.toString().padLeft(2,'0')}-${dt.day.toString().padLeft(2,'0')}';
        return k == key;
      } catch (_) {
        return false;
      }
    }).toList();
    setState(() { _diaSelecionado = key; _episNoDia = lista; });
  }

  // ── BUILD ────────────────────────────────────────────────────

  // ═══════════════════════════════════════════════════════════════════════
  // 🖥️ MODO COMPUTADOR — cartão da pessoa + ano de EPI de uma vez
  // ═══════════════════════════════════════════════════════════════════════
  Uint8List? _fotoBytes;
  String? _fotoDe;

  Uint8List? _bytesFoto(String? b64) {
    if (b64 == null || b64.isEmpty) return null;
    if (b64 != _fotoDe) {
      _fotoDe = b64;
      try {
        _fotoBytes = base64Decode(b64.replaceFirst(RegExp(r'^data:image/\w+;base64,'), ''));
      } catch (_) {
        _fotoBytes = null;
      }
    }
    return _fotoBytes;
  }

  static const _nomesMes = [
    '', 'Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho',
    'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro'
  ];

  Widget _buildDesktop(BuildContext context) {
    final corTipo = usuario.isAdmin
        ? SnColors.admin
        : usuario.isGestorSeguranca
            ? SnColors.gestorSeg
            : SnColors.tecnico;
    return Obx(() {
      final perfil = controller.perfilData.value;
      final stats = controller.statsData.value ?? const <String, dynamic>{};
      // lê a lista aqui pra o Obx reagir quando as requisições chegarem
      final recebidos = controller.minhasRequisicoes.where((r) => r['status'] == 'concluida').length;
      final nome = (perfil?['nome'] ?? '').toString();
      final tipo = (perfil?['tipo_usuario'] ?? 'tecnico').toString();
      final cargo = switch (tipo) {
        'administrador' => 'Administrador',
        'gestor_seguranca' => 'Gestor de segurança',
        'comercial' => 'Comercial',
        _ => 'Técnico',
      };

      return SnPage(
        eyebrow: 'MINHA CONTA',
        titulo: 'Meu perfil',
        subtitulo: 'Seus dados e o histórico dos EPIs que você recebeu.',
        acento: corTipo,
        onVoltar: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
        acoes: [
          SnBotao('Atualizar', icone: Icons.refresh_rounded, onTap: () {
            controller.carregarPerfil();
            controller.carregarMinhasRequisicoes();
          }),
        ],
        child: perfil == null
            ? const Center(child: SizedBox(width: 420, child: SnSkeleton(altura: 220, raio: 16)))
            : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(
                  width: 340,
                  child: SingleChildScrollView(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _deskCartaoEu(perfil, nome, cargo, corTipo),
                      const SizedBox(height: SnSpace.x4),
                      // 👥 Técnico escolhe a própria equipe (some se não houver equipes)
                      if (usuario.tipoUsuario == 'tecnico')
                        const MinhaEquipeCard(margem: EdgeInsets.only(bottom: SnSpace.x4)),
                      SnSecao(
                        titulo: 'Dados da conta',
                        icone: Icons.badge_outlined,
                        corIcone: SnColors.textMuted,
                        child: Column(children: [
                          SnInfoLinha(rotulo: 'E-mail', valor: (perfil['email'] ?? '').toString()),
                          SnInfoLinha(rotulo: 'Empresa', valor: (perfil['empresa'] ?? '').toString()),
                          SnInfoLinha(rotulo: 'Membro desde', valor: _formatarData(perfil['data_criacao'] as String?)),
                          if (perfil['ultimo_login'] != null)
                            SnInfoLinha(rotulo: 'Último acesso', valor: _formatarData(perfil['ultimo_login'] as String?)),
                        ]),
                      ),
                      const SizedBox(height: SnSpace.x4),
                      Center(
                        child: Text(
                          AppInfo.versao.isEmpty ? 'SeeNet' : 'SeeNet · versão ${AppInfo.versao}',
                          style: SnText.muted.copyWith(color: SnColors.textFaint, fontSize: 11.5),
                        ),
                      ),
                    ]),
                  ),
                ),
                const SizedBox(width: SnSpace.x5),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SnKpiGrade(larguraMin: 170, itens: [
                        SnStatTile(rotulo: 'EPIs recebidos', valor: recebidos, icone: Icons.inventory_2_outlined, cor: SnColors.brand),
                        SnStatTile(rotulo: 'Concluídas', valor: num.tryParse('${stats['aprovadas'] ?? 0}') ?? 0, icone: Icons.verified_outlined, cor: SnColors.cyan),
                        SnStatTile(rotulo: 'Pendentes', valor: num.tryParse('${stats['pendentes'] ?? 0}') ?? 0, icone: Icons.hourglass_top_rounded, cor: SnColors.amber),
                        SnStatTile(rotulo: 'Recusadas', valor: num.tryParse('${stats['recusadas'] ?? 0}') ?? 0, icone: Icons.block_rounded, cor: SnColors.red),
                      ]),
                      const SizedBox(height: SnSpace.x5),
                      _deskAnoEpi(corTipo),
                    ]),
                  ),
                ),
              ]),
      );
    });
  }

  Widget _deskCartaoEu(Map<String, dynamic> perfil, String nome, String cargo, Color cor) {
    final foto = _bytesFoto(perfil['foto_perfil'] as String?);
    return Container(
      padding: const EdgeInsets.all(SnSpace.x5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(SnRadius.lg),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [cor.withValues(alpha: 0.13), SnColors.surface],
        ),
        border: Border.all(color: cor.withValues(alpha: 0.25)),
      ),
      child: Column(children: [
        Stack(clipBehavior: Clip.none, children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: cor.withValues(alpha: 0.6), width: 2),
              boxShadow: [BoxShadow(color: cor.withValues(alpha: 0.25), blurRadius: 24)],
            ),
            child: foto != null
                ? ClipOval(child: Image.memory(foto, width: 88, height: 88, fit: BoxFit.cover, gaplessPlayback: true))
                : SnAvatar(nome: nome, cor: cor, tamanho: 88),
          ),
          Positioned(
            right: -2,
            bottom: -2,
            child: SnIconButton(Icons.photo_camera_outlined, dica: 'Trocar foto', onTap: _alterarFoto, tamanho: 30),
          ),
        ]),
        const SizedBox(height: SnSpace.x3),
        Text(nome, textAlign: TextAlign.center, style: SnText.title.copyWith(fontSize: 19)),
        const SizedBox(height: 6),
        SnBadge(cargo, cor: cor),
      ]),
    );
  }

  Widget _deskAnoEpi(Color cor) {
    final datas = _datasComEpi;
    final anos = {DateTime.now().year, for (final d in datas) int.tryParse(d.split('-')[0]) ?? DateTime.now().year}
        .toList()
      ..sort((a, b) => b.compareTo(a));
    final noAno = datas.where((d) => d.startsWith('$_anoSel-')).length;
    return SnSecao(
      titulo: 'Histórico de EPI',
      subtitulo: noAno == 0
          ? 'Nenhuma entrega em $_anoSel'
          : '$noAno ${noAno == 1 ? 'dia com entrega' : 'dias com entrega'} em $_anoSel — clique num dia marcado',
      icone: Icons.calendar_month_rounded,
      corIcone: SnColors.brand,
      acoes: [
        SnSegmentos(
          itens: [for (final a in anos.take(4)) SnSegmento('$a')],
          selecionado: anos.take(4).toList().indexOf(_anoSel).clamp(0, 3),
          onChanged: (i) => setState(() {
            _anoSel = anos[i];
            _diaSelecionado = null;
            _episNoDia = [];
          }),
        ),
      ],
      child: LayoutBuilder(builder: (context, c) {
        const gap = SnSpace.x3;
        final temDetalhe = _diaSelecionado != null && _episNoDia.isNotEmpty;
        final largGrade = temDetalhe ? c.maxWidth - 300 - SnSpace.x4 : c.maxWidth;
        final col = largGrade > 820 ? 4 : 3;
        final w = (largGrade - gap * (col - 1)) / col;
        final grade = Wrap(spacing: gap, runSpacing: gap, children: [
          for (int m = 1; m <= 12; m++) SizedBox(width: w, child: _deskMesEpi(m, datas)),
        ]);
        if (!temDetalhe) return grade;
        final p = _diaSelecionado!.split('-');
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: largGrade, child: grade),
          const SizedBox(width: SnSpace.x4),
          SizedBox(
            width: 300,
            child: Container(
              padding: const EdgeInsets.all(SnSpace.x4),
              decoration: BoxDecoration(
                color: SnColors.surface2,
                borderRadius: BorderRadius.circular(SnRadius.md),
                border: Border.all(color: SnColors.brand.withValues(alpha: 0.25)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text('${p[2]}/${p[1]}/${p[0]}', style: SnText.subtitle),
                  const Spacer(),
                  SnIconButton(Icons.close_rounded,
                      dica: 'Fechar', tamanho: 28, onTap: () => setState(() => _diaSelecionado = null)),
                ]),
                const SizedBox(height: SnSpace.x2),
                for (final r in _episNoDia) ...[
                  Text('Requisição #${r['id'].toString().padLeft(5, '0')}',
                      style: SnText.mono.copyWith(color: SnColors.textMuted)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 5, runSpacing: 5, children: [
                    for (final e in (r['epis_solicitados'] is List ? r['epis_solicitados'] as List : [r['epis_solicitados']]))
                      if (e != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: SnColors.surface3,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: SnColors.border),
                          ),
                          child: Text('$e', style: const TextStyle(color: SnColors.text, fontSize: 11.5)),
                        ),
                  ]),
                  const SizedBox(height: SnSpace.x3),
                ],
              ]),
            ),
          ),
        ]);
      }),
    );
  }

  Widget _deskMesEpi(int mes, Set<String> datas) {
    final prefixo = '$_anoSel-${mes.toString().padLeft(2, '0')}-';
    final dias = {
      for (final d in datas)
        if (d.startsWith(prefixo)) int.tryParse(d.split('-')[2]) ?? 0
    };
    final diasNoMes = DateTime(_anoSel, mes + 1, 0).day;
    final offset = DateTime(_anoSel, mes, 1).weekday % 7;
    return Container(
      padding: const EdgeInsets.all(SnSpace.x3),
      decoration: BoxDecoration(
        color: SnColors.surface2,
        borderRadius: BorderRadius.circular(SnRadius.md),
        border: Border.all(color: dias.isNotEmpty ? SnColors.brand.withValues(alpha: 0.22) : SnColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(_nomesMes[mes], style: const TextStyle(color: SnColors.text, fontSize: 12.5, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (dias.isNotEmpty) SnBadge('${dias.length}', cor: SnColors.brand),
        ]),
        const SizedBox(height: 6),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 3,
          crossAxisSpacing: 3,
          children: [
            for (int i = 0; i < offset; i++) const SizedBox.shrink(),
            for (int d = 1; d <= diasNoMes; d++)
              Builder(builder: (_) {
                final tem = dias.contains(d);
                final chave = '$prefixo${d.toString().padLeft(2, '0')}';
                final sel = _diaSelecionado == chave;
                final cel = Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tem ? SnColors.brand.withValues(alpha: sel ? 0.9 : 0.22) : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text('$d',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: tem ? FontWeight.w800 : FontWeight.w500,
                        color: tem ? (sel ? Colors.black : SnColors.brand) : SnColors.textFaint,
                      )),
                );
                if (!tem) return cel;
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () {
                      _mesSel = mes;
                      _selecionarDia(d);
                    },
                    child: cel,
                  ),
                );
              }),
          ],
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (SnDesktop.of(context)) return _buildDesktop(context);
    final corTipo = usuario.isAdmin
        ? const Color(0xFFFF9800)
        : usuario.isGestorSeguranca
        ? const Color(0xFF2196F3)
        : const Color(0xFF00FF88);

    return Scaffold(
      backgroundColor: const Color(0xFF111111),
      body: Obx(() {
        final perfil = controller.perfilData.value;
        final stats  = controller.statsData.value;

        if (perfil == null) {
          return const Center(
            child: CircularProgressIndicator(
                color: Color(0xFF00FF88), strokeWidth: 2.5),
          );
        }

        final nome     = perfil['nome'] as String? ?? '';
        final fotoB64  = perfil['foto_perfil'] as String?;
        final tipo     = perfil['tipo_usuario'] as String? ?? 'tecnico';
        final iniciais = nome.trim().split(' ')
            .where((p) => p.isNotEmpty)
            .map((p) => p[0])
            .take(2)
            .join()
            .toUpperCase();

        return CustomScrollView(
          slivers: [
            // ── SliverAppBar ────────────────────────────────
            SliverAppBar(
              expandedHeight: 220,
              pinned: true,
              backgroundColor: const Color(0xFF111111),
              leading: IconButton(
                icon: const Icon(Icons.arrow_back_rounded,
                    color: Colors.white),
                onPressed: () => Navigator.of(context).pop(),
              ),
              flexibleSpace: FlexibleSpaceBar(
                background: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            corTipo.withOpacity(0.22),
                            corTipo.withOpacity(0.05),
                            const Color(0xFF111111),
                          ],
                          stops: const [0, 0.55, 1],
                        ),
                      ),
                    ),
                    SafeArea(
                      child: FadeTransition(
                        opacity: _fadeCtrl,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(height: 32),
                            GestureDetector(
                              onTap: _alterarFoto,
                              child: Stack(
                                children: [
                                  Container(
                                    width: 78, height: 78,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: LinearGradient(colors: [
                                        corTipo.withOpacity(0.3),
                                        corTipo.withOpacity(0.1),
                                      ]),
                                      border: Border.all(
                                          color: corTipo.withOpacity(0.5),
                                          width: 2),
                                    ),
                                    child: fotoB64 != null
                                        ? ClipOval(
                                      child: Image.memory(
                                          base64Decode(fotoB64.split(',').last),
                                          fit: BoxFit.cover),
                                    )
                                        : Center(
                                      child: Text(iniciais,
                                          style: TextStyle(
                                              color: corTipo,
                                              fontSize: 24,
                                              fontWeight: FontWeight.w800)),
                                    ),
                                  ),
                                  Positioned(
                                    bottom: 0, right: 0,
                                    child: Container(
                                      width: 24, height: 24,
                                      decoration: BoxDecoration(
                                        color: corTipo,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                            color: const Color(0xFF111111),
                                            width: 2),
                                      ),
                                      child: const Icon(Icons.camera_alt_rounded,
                                          size: 12, color: Colors.black),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(nome,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.3)),
                            const SizedBox(height: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 4),
                              decoration: BoxDecoration(
                                color: corTipo.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                    color: corTipo.withOpacity(0.3)),
                              ),
                              child: Text(
                                tipo == 'administrador'
                                    ? 'ADMINISTRADOR'
                                    : tipo == 'gestor_seguranca'
                                    ? 'GESTOR DE SEGURANÇA'
                                    : 'TÉCNICO',
                                style: TextStyle(
                                    color: corTipo,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── EPI: resumo em cards (mesmo padrão da tela inicial) ──
            if (stats != null) ...[
              _secao('EPI', 'Equipamentos de proteção'),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                  child: _buildResumoEpi(stats),
                ),
              ),
            ],

            // ── Conta ───────────────────────────────────────
            _secao('Conta', null),
            // 👥 Técnico escolhe a própria equipe (some se não houver equipes)
            if (usuario.tipoUsuario == 'tecnico')
              const SliverToBoxAdapter(
                child: MinhaEquipeCard(margem: EdgeInsets.fromLTRB(16, 0, 16, 10)),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                child: _buildInfoCard(perfil),
              ),
            ),

            // ── Histórico de EPI (recolhido por padrão) ──────
            _secao('Histórico', null),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                child: _buildHistorico(corTipo),
              ),
            ),

            // ── Rodapé com a versão real do app ─────────────
            SliverToBoxAdapter(child: _buildRodape()),
          ],
        );
      }),
    );
  }

  // ── Blocos da tela ───────────────────────────────────────────

  /// Cabeçalho de seção: dá hierarquia à página em vez de empilhar cards
  /// soltos. É o mesmo recurso que apps de perfil usam pra guiar a leitura.
  SliverToBoxAdapter _secao(String titulo, String? subtitulo) =>
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(titulo.toUpperCase(),
                  style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1)),
              if (subtitulo != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(subtitulo,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white24, fontSize: 11)),
                ),
              ],
            ],
          ),
        ),
      );

  /// Resumo de EPI em 3 cards — mesmo formato dos cards da tela inicial,
  /// pra tela de perfil não parecer de outro aplicativo.
  Widget _buildResumoEpi(Map<String, dynamic> stats) {
    final total = stats['total'] ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _cardResumo('Concluídas', '${stats['aprovadas'] ?? 0}',
                Icons.check_circle_rounded, const Color(0xFF00FF88)),
            const SizedBox(width: 10),
            _cardResumo('Pendentes', '${stats['pendentes'] ?? 0}',
                Icons.schedule_rounded, const Color(0xFFFFB020)),
            const SizedBox(width: 10),
            _cardResumo('Recusadas', '${stats['recusadas'] ?? 0}',
                Icons.cancel_rounded, const Color(0xFFFF6B6B)),
          ],
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text('$total requisição(ões) no total',
              style: const TextStyle(color: Colors.white38, fontSize: 11)),
        ),
      ],
    );
  }

  Widget _cardResumo(String label, String valor, IconData icone, Color cor) =>
      Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF181818),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cor.withOpacity(0.22)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icone, color: cor, size: 18),
              const SizedBox(height: 10),
              Text(valor,
                  style: TextStyle(
                      color: cor, fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(label,
                  style: const TextStyle(color: Colors.white38, fontSize: 11)),
            ],
          ),
        ),
      );

  /// Histórico recolhível: o resumo fica sempre visível e o calendário
  /// (seletor de ano/mês, grade e detalhe do dia) abre ao tocar.
  Widget _buildHistorico(Color cor) {
    final total = _historicoRecebidos.length;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.06)),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(() => _historicoAberto = !_historicoAberto),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: cor.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: cor.withOpacity(0.2)),
                    ),
                    child: Icon(Icons.calendar_month_rounded, color: cor, size: 17),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Entregas de EPI',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(
                            total == 0
                                ? 'Nenhuma entrega registrada'
                                : '$total entrega(s) • toque para ver o calendário',
                            style: const TextStyle(
                                color: Colors.white38, fontSize: 11)),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: _historicoAberto ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.keyboard_arrow_down_rounded,
                        color: Colors.white38, size: 22),
                  ),
                ],
              ),
            ),
          ),
          if (_historicoAberto) ...[
            Divider(color: Colors.white.withOpacity(0.05), height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
              child: Column(
                children: [
                  _buildHeaderCalendario(cor),
                  const SizedBox(height: 10),
                  _buildSeletorMes(cor),
                  const SizedBox(height: 10),
                  _buildCalendario(cor),
                  if (_diaSelecionado != null && _episNoDia.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _buildDetalhesDia(cor),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Versão real do app (a mesma que vai pro backend). Discreta, no rodapé —
  /// é onde o usuário procura quando perguntam "qual versão você está usando?".
  Widget _buildRodape() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 28, 16, 36),
        child: Center(
          child: Text(
            AppInfo.versao.isEmpty ? 'SeeNet' : 'SeeNet · versão ${AppInfo.versao}',
            style: TextStyle(color: Colors.white.withOpacity(0.18), fontSize: 11),
          ),
        ),
      );

  // ── Info card ────────────────────────────────────────────────

  Widget _buildInfoCard(Map<String, dynamic> perfil) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.06)),
      ),
      child: Column(
        children: [
          _infoRow(Icons.email_outlined, 'E-mail', perfil['email'] ?? '--', isFirst: true),
          _divider(),
          _infoRow(Icons.business_outlined, 'Empresa', perfil['empresa'] ?? '--'),
          _divider(),
          _infoRow(Icons.calendar_today_outlined, 'Membro desde',
              _formatarData(perfil['data_criacao'])),
          if (perfil['ultimo_login'] != null) ...[
            _divider(),
            _infoRow(Icons.access_time_rounded, 'Último acesso',
                _formatarData(perfil['ultimo_login'])),
          ],
        ],
      ),
    );
  }

  Widget _infoRow(IconData icon, String label, String value,
      {bool isFirst = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Icon(icon, color: Colors.white24, size: 16),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        color: Colors.white38, fontSize: 10)),
                const SizedBox(height: 2),
                Text(value,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 14)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _divider() => Divider(
      color: Colors.white.withOpacity(0.05),
      height: 1, indent: 44);

  // ── Calendário ───────────────────────────────────────────────

  Widget _buildHeaderCalendario(Color cor) {
    final total = _historicoRecebidos.length;
    final noAno = _historicoRecebidos.where((r) {
      final raw = r['data_entrega'] ?? r['data_criacao'];
      if (raw == null) return false;
      try { return DateTime.parse(raw).toLocal().year == _anoSel; }
      catch (_) { return false; }
    }).length;

    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: cor.withOpacity(0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cor.withOpacity(0.2)),
          ),
          child: Icon(Icons.calendar_month_rounded, color: cor, size: 17),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Histórico de EPIs',
                style: TextStyle(color: Colors.white, fontSize: 14,
                    fontWeight: FontWeight.w600)),
            Text('$noAno entrega(s) em $_anoSel • $total total',
                style: const TextStyle(color: Colors.white38, fontSize: 11)),
          ],
        ),
        const Spacer(),
        // Seletor de ano
        Row(
          children: List.generate(3, (i) {
            final ano = DateTime.now().year - i;
            final sel = _anoSel == ano;
            return GestureDetector(
              onTap: () => setState(() {
                _anoSel = ano;
                _diaSelecionado = null;
              }),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                margin: const EdgeInsets.only(left: 5),
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: sel ? cor.withOpacity(0.15) : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: sel ? cor : Colors.white12),
                ),
                child: Text('$ano',
                    style: TextStyle(
                        color: sel ? cor : Colors.white38,
                        fontSize: 11,
                        fontWeight: sel
                            ? FontWeight.bold
                            : FontWeight.normal)),
              ),
            );
          }),
        ),
      ],
    );
  }

  Widget _buildSeletorMes(Color cor) {
    const meses = ['','Jan','Fev','Mar','Abr','Mai','Jun',
      'Jul','Ago','Set','Out','Nov','Dez'];

    return SizedBox(
      height: 34,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: 12,
        itemBuilder: (_, i) {
          final mes = i + 1;
          final sel = _mesSel == mes;
          final temEpi = _historicoRecebidos.any((r) {
            final raw = r['data_entrega'] ?? r['data_criacao'];
            if (raw == null) return false;
            try {
              final dt = DateTime.parse(raw).toLocal();
              return dt.year == _anoSel && dt.month == mes;
            } catch (_) { return false; }
          });

          return Padding(
            padding: const EdgeInsets.only(right: 7),
            child: GestureDetector(
              onTap: () => setState(() {
                _mesSel = mes;
                _diaSelecionado = null;
              }),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(
                    horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: sel
                      ? cor.withOpacity(0.14)
                      : const Color(0xFF181818),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: sel ? cor : Colors.white12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(meses[mes],
                        style: TextStyle(
                            color: sel ? cor : Colors.white54,
                            fontSize: 12,
                            fontWeight: sel
                                ? FontWeight.bold
                                : FontWeight.normal)),
                    if (temEpi) ...[
                      const SizedBox(width: 4),
                      Container(
                        width: 5, height: 5,
                        decoration: BoxDecoration(
                            color: cor, shape: BoxShape.circle),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildCalendario(Color cor) {
    const diasSemana = ['Dom','Seg','Ter','Qua','Qui','Sex','Sáb'];
    final primeiroDia = DateTime(_anoSel, _mesSel, 1);
    final ultimoDia = DateTime(_anoSel, _mesSel + 1, 0);
    final diasComEpi = _diasComEpiNoMes;
    final offset = primeiroDia.weekday % 7;
    final hoje = DateTime.now();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.06)),
      ),
      child: Column(
        children: [
          // Cabeçalho dias da semana
          Row(
            children: diasSemana.map((d) => Expanded(
              child: Center(
                child: Text(d,
                    style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11,
                        fontWeight: FontWeight.bold)),
              ),
            )).toList(),
          ),
          const SizedBox(height: 8),

          // Grid de dias
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate:
            const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: 1.1,
            ),
            itemCount: offset + ultimoDia.day,
            itemBuilder: (_, i) {
              if (i < offset) return const SizedBox.shrink();
              final dia = i - offset + 1;
              final temEpi = diasComEpi.contains(dia);
              final key =
                  '$_anoSel-${_mesSel.toString().padLeft(2,'0')}-${dia.toString().padLeft(2,'0')}';
              final isSel = _diaSelecionado == key;
              final isHoje = dia == hoje.day &&
                  _mesSel == hoje.month &&
                  _anoSel == hoje.year;

              return GestureDetector(
                onTap: temEpi ? () => _selecionarDia(dia) : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: isSel
                        ? cor
                        : temEpi
                        ? cor.withOpacity(0.18)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    border: isHoje && !temEpi
                        ? Border.all(color: Colors.white24)
                        : null,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('$dia',
                          style: TextStyle(
                              color: isSel
                                  ? Colors.black
                                  : temEpi
                                  ? cor
                                  : Colors.white38,
                              fontSize: 13,
                              fontWeight: temEpi || isHoje
                                  ? FontWeight.bold
                                  : FontWeight.normal)),
                      if (temEpi)
                        Container(
                          width: 4, height: 4,
                          margin: const EdgeInsets.only(top: 1),
                          decoration: BoxDecoration(
                            color: isSel
                                ? Colors.black54
                                : cor,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),

          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Container(
                  width: 10, height: 10,
                  decoration: BoxDecoration(
                      color: cor.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(2))),
              const SizedBox(width: 5),
              Text('EPI recebido',
                  style: TextStyle(color: Colors.white38,
                      fontSize: 10)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDetalhesDia(Color cor) {
    final partes = _diaSelecionado!.split('-');
    final dataStr = '${partes[2]}/${partes[1]}/${partes[0]}';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cor.withOpacity(0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.event_available_rounded, color: cor, size: 16),
              const SizedBox(width: 8),
              Text('EPIs em $dataStr',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 12),
          ..._episNoDia.map((req) {
            final epis = req['epis_solicitados'];
            final List<String> episLista =
            epis is List ? epis.cast<String>() : [];
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF111111),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white.withOpacity(0.06)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 5, runSpacing: 5,
                    children: episLista.map((e) => Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: cor.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: cor.withOpacity(0.2)),
                      ),
                      child: Text(e,
                          style: TextStyle(color: cor, fontSize: 11)),
                    )).toList(),
                  ),
                  if (req['id_requisicao_ixc'] != null) ...[
                    const SizedBox(height: 6),
                    Text('IXC Req. #${req['id_requisicao_ixc']}',
                        style: const TextStyle(
                            color: Colors.white38, fontSize: 10)),
                  ],
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}