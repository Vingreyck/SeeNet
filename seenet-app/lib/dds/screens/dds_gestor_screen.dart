// lib/dds/screens/dds_gestor_screen.dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:url_launcher/url_launcher.dart';
import '../../design/sn_desktop.dart';
import '../controllers/dds_controller.dart';
import '../services/dds_service.dart';

class DdsGestorScreen extends StatefulWidget {
  const DdsGestorScreen({super.key});

  @override
  State<DdsGestorScreen> createState() => _DdsGestorScreenState();
}

class _DdsGestorScreenState extends State<DdsGestorScreen>
    with SingleTickerProviderStateMixin {
  final _ctrl = Get.find<DdsController>();
  final _service = Get.find<DdsService>();
  String? _linkMeet;
  final _linkMeetCtrl = TextEditingController();
  late TabController _tabCtrl;

  // Formulário
  final _temaCtrl = TextEditingController();
  int _duracaoMinutos = 15;
  String _localDds = 'BBNet Up Provedor';

  // Sessão ativa (timer local)
  Timer? _timerLocal;
  int _segundosRestantes = 0;

  // Config responsável
  Map<String, dynamic>? _config;
  bool _loadingConfig = true;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _carregarSessaoAtiva();
    _carregarConfig();
  }

  Future<void> _carregarSessaoAtiva() async {
    await _ctrl.verificarSessaoAtiva();
    final sessao = _ctrl.sessaoAtiva.value;
    if (sessao != null) {
      _segundosRestantes = sessao['segundos_restantes'] as int? ?? 0;
      _iniciarTimerLocal();
    }
  }

  Future<void> _carregarConfig() async {
    final c = await _service.buscarConfig();
    if (mounted) setState(() { _config = c; _loadingConfig = false; });
  }

  void _iniciarTimerLocal() {
    _timerLocal?.cancel();
    _timerLocal = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_segundosRestantes <= 0) {
        t.cancel();
        _ctrl.verificarSessaoAtiva(); // recarrega para pegar status 'expirado'
        return;
      }
      setState(() => _segundosRestantes--);
    });
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _temaCtrl.dispose();
    _linkMeetCtrl.dispose(); // ← mover para antes do super
    _timerLocal?.cancel();
    _timerPresencas?.cancel();
    super.dispose();         // ← super sempre por último
  }

  String get _timerStr {
    final m = (_segundosRestantes ~/ 60).toString().padLeft(2, '0');
    final s = (_segundosRestantes % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // ── Abrir sessão ───────────────────────────────────────────
  Future<void> _abrirSessao() async {
    if (_temaCtrl.text.trim().isEmpty) {
      Get.snackbar('Atenção', 'Informe o tema do DDS',
          backgroundColor: Colors.orange, colorText: Colors.white);
      return;
    }

    final result = await _ctrl.criarSessao(
      tema: _temaCtrl.text.trim(),
      duracaoMinutos: _duracaoMinutos,
      localDds: _localDds,
      linkMeet: _linkMeetCtrl.text.trim().isEmpty
          ? null
          : _linkMeetCtrl.text.trim(),
    );

    if (result['success'] == true) {
      _temaCtrl.clear();
      _linkMeetCtrl.clear();
      _segundosRestantes = _duracaoMinutos * 60;
      _iniciarTimerLocal();
      if (_timerPresencas != null) _atualizarPresencas();
      Get.snackbar('DDS aberto!', 'Os técnicos já podem assinar a presença.',
          backgroundColor: const Color(0xFF00FF88), colorText: Colors.black);
    } else {
      Get.snackbar('Erro', result['error'] ?? 'Falha ao abrir DDS',
          backgroundColor: Colors.red, colorText: Colors.white);
    }
  }

  Future<void> _encerrarSessao() async {
    final sessaoId = _ctrl.sessaoAtiva.value?['id'] as int?;
    if (sessaoId == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF2A2A2A),
        title: const Text('Encerrar DDS?', style: TextStyle(color: Colors.white)),
        content: const Text('Os técnicos não poderão mais assinar esta sessão.',
            style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar', style: TextStyle(color: Colors.white54))),
          ElevatedButton(onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('Encerrar', style: TextStyle(color: Colors.white))),
        ],
      ),
    );

    if (confirm == true) {
      _timerLocal?.cancel();
      await _ctrl.encerrarSessao(sessaoId);
      setState(() => _segundosRestantes = 0);
      if (_timerPresencas != null) _atualizarPresencas();
      Get.snackbar('Sessão encerrada', 'DDS finalizado com sucesso.',
          backgroundColor: Colors.orange, colorText: Colors.white);
    }
  }

  // ── Upload assinatura do responsável ───────────────────────
  Future<void> _uploadAssinaturaResponsavel() async {
    final picker = ImagePicker();
    final img = await picker.pickImage(source: ImageSource.gallery, imageQuality: 80);
    if (img == null) return;

    final bytes = await img.readAsBytes();
    final base64Str = 'data:image/jpeg;base64,${base64Encode(bytes)}';

    final result = await _service.salvarConfig({
      'responsavel_assinatura': base64Str,
    });

    if (result['success'] == true) {
      setState(() => _config = { ...?_config, 'responsavel_assinatura': base64Str });
      Get.snackbar('Salvo!', 'Assinatura do responsável atualizada.',
          backgroundColor: const Color(0xFF00FF88), colorText: Colors.black);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (SnDesktop.of(context)) return _buildDesktop(context);
    return Scaffold(
      backgroundColor: const Color(0xFF1A1A1A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2A2A2A),
        title: const Text('DDS', style: TextStyle(color: Colors.white)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        bottom: TabBar(
          controller: _tabCtrl,
          indicatorColor: const Color(0xFF00FF88),
          labelColor: const Color(0xFF00FF88),
          unselectedLabelColor: Colors.white38,
          tabs: const [
            Tab(text: 'Sessão'),
            Tab(text: 'Configurações'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          _buildAbaSessao(),
          _buildAbaConfig(),
        ],
      ),
    );
  }

  // ── Aba Sessão ─────────────────────────────────────────────
  Widget _buildAbaSessao() {
    return Obx(() {
      final sessaoAtiva = _ctrl.sessaoAtiva.value;
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sessaoAtiva != null)
              _buildCardSessaoAtiva(sessaoAtiva)
            else
              _buildFormNovaSessao(),
          ],
        ),
      );
    });
  }

  Widget _buildFormNovaSessao() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Nova Sessão de DDS',
            style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text('Preencha os dados e abra a sessão. Os técnicos receberão o popup automaticamente ao fazer login.',
            style: TextStyle(color: Colors.white38, fontSize: 12)),
        const SizedBox(height: 24),

        // Tema
        const Text('Tema do DDS *', style: TextStyle(color: Colors.white54, fontSize: 13)),
        const SizedBox(height: 8),
        TextField(
          controller: _temaCtrl,
          style: const TextStyle(color: Colors.white, fontSize: 15),
          maxLength: 200,
          decoration: InputDecoration(
            hintText: 'Ex: Higiene Pessoal, Choque Elétrico...',
            hintStyle: const TextStyle(color: Colors.white24),
            filled: true,
            fillColor: const Color(0xFF2A2A2A),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            counterStyle: const TextStyle(color: Colors.white24),
          ),
        ),

        const SizedBox(height: 16),

        // Local
        const Text('Local', style: TextStyle(color: Colors.white54, fontSize: 13)),
        const SizedBox(height: 8),
        TextField(
          style: const TextStyle(color: Colors.white, fontSize: 15),
          controller: TextEditingController(text: _localDds),
          onChanged: (v) => _localDds = v,
          decoration: InputDecoration(
            filled: true,
            fillColor: const Color(0xFF2A2A2A),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),

        const SizedBox(height: 16),

        const SizedBox(height: 16),
        const Text('Link do Google Meet (opcional)',
            style: TextStyle(color: Colors.white54, fontSize: 13)),
        const SizedBox(height: 8),
        TextField(
          controller: _linkMeetCtrl,
          style: const TextStyle(color: Colors.white, fontSize: 14),
          onChanged: (v) => _linkMeet = v,
          decoration: InputDecoration(
            hintText: 'https://meet.google.com/xxx-xxxx-xxx',
            hintStyle: const TextStyle(color: Colors.white24),
            prefixIcon: const Icon(Icons.video_call, color: Colors.white38),
            filled: true,
            fillColor: const Color(0xFF2A2A2A),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),

        // Duração
        const Text('Tempo de assinatura', style: TextStyle(color: Colors.white54, fontSize: 13)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [5, 10, 15, 20, 30, 45, 60].map((m) {
            final sel = _duracaoMinutos == m;
            return GestureDetector(
              onTap: () => setState(() => _duracaoMinutos = m),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: sel ? const Color(0xFF00FF88).withOpacity(0.15) : const Color(0xFF2A2A2A),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: sel ? const Color(0xFF00FF88) : Colors.white12,
                  ),
                ),
                child: Text('${m}min',
                    style: TextStyle(
                      color: sel ? const Color(0xFF00FF88) : Colors.white54,
                      fontWeight: sel ? FontWeight.bold : FontWeight.normal,
                    )),
              ),
            );
          }).toList(),
        ),

        const SizedBox(height: 32),

        Obx(() => SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _ctrl.isSending.value ? null : _abrirSessao,
            icon: _ctrl.isSending.value
                ? const SizedBox(width: 18, height: 18,
                child: CircularProgressIndicator(color: Colors.black, strokeWidth: 2))
                : const Icon(Icons.play_arrow_rounded, color: Colors.black),
            label: const Text('Abrir Sessão de DDS',
                style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 16)),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF00FF88),
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        )),
      ],
    );
  }

  Widget _buildCardSessaoAtiva(Map<String, dynamic> sessao) {
    final tema = sessao['tema'] as String? ?? '';
    final timerColor = _segundosRestantes > 120
        ? const Color(0xFF00FF88)
        : _segundosRestantes > 30 ? Colors.orange : Colors.red;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Card principal
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF2A2A2A),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF00FF88).withOpacity(0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF00FF88).withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(width: 8, height: 8,
                            decoration: const BoxDecoration(
                                color: Color(0xFF00FF88), shape: BoxShape.circle)),
                        const SizedBox(width: 6),
                        const Text('AO VIVO',
                            style: TextStyle(color: Color(0xFF00FF88),
                                fontSize: 11, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  const Spacer(),
                  // Timer grande
                  Text(_timerStr,
                      style: TextStyle(
                        color: timerColor, fontSize: 28, fontWeight: FontWeight.bold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      )),
                ],
              ),
              const SizedBox(height: 16),
              const Text('Tema:', style: TextStyle(color: Colors.white38, fontSize: 12)),
              const SizedBox(height: 4),
              Text(tema,
                  style: const TextStyle(color: Colors.white, fontSize: 16,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text('Local: ${sessao['local_dds'] ?? 'BBNet Up Provedor'}',
                  style: const TextStyle(color: Colors.white54, fontSize: 13)),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Botão encerrar
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _encerrarSessao,
            icon: const Icon(Icons.stop_circle_outlined, color: Colors.red),
            label: const Text('Encerrar Sessão',
                style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: Colors.red),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),

        const SizedBox(height: 24),

        // Dica
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.blue.withOpacity(0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.blue.withOpacity(0.2)),
          ),
          child: const Row(
            children: [
              Icon(Icons.info_outline, color: Colors.blue, size: 18),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Os técnicos verão o popup de assinatura ao abrir o app. Quando o tempo acabar, a sessão é encerrada automaticamente.',
                  style: TextStyle(color: Colors.blue, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Aba Configurações ──────────────────────────────────────
  Widget _buildAbaConfig() {
    if (_loadingConfig) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF00FF88)));
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Responsável Técnico de Segurança',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          const Text('Esses dados aparecem no rodapé dos documentos PDF de DDS.',
              style: TextStyle(color: Colors.white38, fontSize: 12)),
          const SizedBox(height: 20),

          _buildConfigField('Nome', _config?['responsavel_nome'] ?? ''),
          _buildConfigField('Cargo', _config?['responsavel_cargo'] ?? ''),
          _buildConfigField('Registro 1', _config?['responsavel_registro1'] ?? ''),
          _buildConfigField('Registro 2', _config?['responsavel_registro2'] ?? ''),

          const SizedBox(height: 16),

          // Assinatura
          const Text('Assinatura do Responsável',
              style: TextStyle(color: Colors.white54, fontSize: 13)),
          const SizedBox(height: 10),

          if (_config?['responsavel_assinatura'] != null) ...[
            Container(
              height: 80,
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF00FF88).withOpacity(0.3)),
              ),
              child: Builder(builder: (_) {
                try {
                  final clean = (_config!['responsavel_assinatura'] as String)
                      .replaceFirst(RegExp(r'^data:image/\w+;base64,'), '');
                  return Image.memory(base64Decode(clean), fit: BoxFit.contain);
                } catch (_) {
                  return const Center(child: Text('Assinatura salva',
                      style: TextStyle(color: Colors.black54)));
                }
              }),
            ),
            const SizedBox(height: 10),
          ],

          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _uploadAssinaturaResponsavel,
              icon: Icon(
                _config?['responsavel_assinatura'] != null
                    ? Icons.refresh : Icons.upload_file,
                color: const Color(0xFF00FF88),
              ),
              label: Text(
                _config?['responsavel_assinatura'] != null
                    ? 'Substituir assinatura' : 'Enviar assinatura (imagem)',
                style: const TextStyle(color: Color(0xFF00FF88)),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFF00FF88)),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 🖥️ MODO COMPUTADOR — painel do DDS com presença ao vivo
  // (o celular continua com as abas de sempre, nada abaixo é usado lá)
  // ═══════════════════════════════════════════════════════════════════════
  Timer? _timerPresencas;
  List<Map<String, dynamic>> _presencas = [];
  int? _presencasSessaoId;
  final Map<String, Uint8List?> _fotosPresenca = {};
  Uint8List? _assinaturaBytes;
  String? _assinaturaDe;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Só no PC: a lista de presença se atualiza sozinha a cada 10 s.
    if (_timerPresencas == null && SnDesktop.of(context)) {
      _timerPresencas = Timer.periodic(const Duration(seconds: 10), (_) => _atualizarPresencas());
      Future.delayed(const Duration(milliseconds: 600), _atualizarPresencas);
    }
  }

  Future<void> _atualizarPresencas() async {
    final id = _ctrl.sessaoAtiva.value?['id'] as int?;
    if (id == null) {
      if (_presencas.isNotEmpty && mounted) setState(() => _presencas = []);
      return;
    }
    final data = await _service.buscarParticipantes(id);
    if (!mounted || data == null) return;
    final lista = (data['participantes'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    for (final p in lista) {
      final chave = '$id-${p['id']}';
      if (_fotosPresenca.containsKey(chave)) continue;
      final b64 = (p['foto_base64'] ?? p['assinatura_base64']) as String?;
      Uint8List? bytes;
      if (b64 != null && b64.isNotEmpty) {
        try {
          bytes = base64Decode(b64.replaceFirst(RegExp(r'^data:image/\w+;base64,'), ''));
        } catch (_) {}
      }
      _fotosPresenca[chave] = bytes;
    }
    setState(() {
      _presencas = lista;
      _presencasSessaoId = id;
    });
  }

  Uint8List? _bytesAssinatura() {
    final s = _config?['responsavel_assinatura'] as String?;
    if (s == null) return null;
    if (s != _assinaturaDe) {
      _assinaturaDe = s;
      try {
        _assinaturaBytes = base64Decode(s.replaceFirst(RegExp(r'^data:image/\w+;base64,'), ''));
      } catch (_) {
        _assinaturaBytes = null;
      }
    }
    return _assinaturaBytes;
  }

  Future<void> _abrirLinkMeet(String link) async {
    var l = link.trim();
    if (!l.contains('://')) l = 'https://$l';
    final uri = Uri.tryParse(l);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      Get.snackbar('Não abriu', 'Copie o link e abra no navegador: $link',
          backgroundColor: Colors.orange, colorText: Colors.white);
    }
  }

  String _horaDe(dynamic data) {
    if (data == null) return '--:--';
    try {
      final d = DateTime.parse(data.toString()).toLocal();
      return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return '--:--';
    }
  }

  Widget _buildDesktop(BuildContext context) {
    return Obx(() {
      final sessao = _ctrl.sessaoAtiva.value;
      final ativa = sessao != null;
      return SnPage(
        eyebrow: 'SEGURANÇA DO TRABALHO',
        titulo: 'DDS',
        subtitulo: ativa
            ? 'Sessão aberta — acompanhe quem já assinou, em tempo real.'
            : 'Diálogo Diário de Segurança: você abre a sessão e os técnicos assinam pelo app.',
        acento: SnColors.cyan,
        rolar: true,
        acoes: [
          SnBotao.fantasma('Histórico de DDS',
              icone: Icons.history_edu_rounded, onTap: () => Get.toNamed('/dds/historico')),
          SnBotao('Atualizar', icone: Icons.refresh_rounded, onTap: () async {
            await _carregarSessaoAtiva();
            _atualizarPresencas();
          }),
        ],
        child: LayoutBuilder(builder: (context, c) {
          final principal = ativa ? _deskSessaoAtiva(sessao) : _deskNovaSessao();
          if (c.maxWidth < 1000) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              principal,
              const SizedBox(height: SnSpace.x4),
              _deskResponsavel(),
            ]);
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: principal),
            const SizedBox(width: SnSpace.x5),
            SizedBox(width: 360, child: _deskResponsavel()),
          ]);
        }),
      );
    });
  }

  // ── Sem sessão: formulário + como funciona ─────────────────────────────
  Widget _deskNovaSessao() {
    final enviando = _ctrl.isSending.value;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SnSecao(
        titulo: 'Abrir nova sessão',
        subtitulo: 'Assim que abrir, o técnico recebe o aviso para assinar ao entrar no app.',
        icone: Icons.campaign_rounded,
        corIcone: SnColors.cyan,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SnCampo(
            rotulo: 'Tema do DDS',
            obrigatorio: true,
            controller: _temaCtrl,
            maxLength: 200,
            icone: Icons.title_rounded,
            dica: 'Ex.: Trabalho em altura, choque elétrico, uso correto do EPI…',
          ),
          const SizedBox(height: SnSpace.x4),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: SnCampo(
                rotulo: 'Local',
                valorInicial: _localDds,
                onChanged: (v) => _localDds = v,
                icone: Icons.place_outlined,
              ),
            ),
            const SizedBox(width: SnSpace.x4),
            Expanded(
              child: SnCampo(
                rotulo: 'Link do Google Meet',
                controller: _linkMeetCtrl,
                onChanged: (v) => _linkMeet = v,
                icone: Icons.video_call_outlined,
                dica: 'meet.google.com/xxx-xxxx-xxx',
                ajuda: 'Opcional. Pode colar o convite inteiro, o sistema acha o link.',
              ),
            ),
          ]),
          const SizedBox(height: SnSpace.x5),
          const Text('Tempo para assinar',
              style: TextStyle(color: SnColors.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          SnOpcoes<int>(
            opcoes: const [5, 10, 15, 20, 30, 45, 60],
            selecionado: _duracaoMinutos,
            rotulo: (m) => '$m min',
            cor: SnColors.cyan,
            onChanged: (m) => setState(() => _duracaoMinutos = m),
          ),
          const SizedBox(height: SnSpace.x6),
          Container(height: 1, color: SnColors.border),
          const SizedBox(height: SnSpace.x4),
          Row(children: [
            const Icon(Icons.info_outline_rounded, size: 15, color: SnColors.textFaint),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('Quando o tempo acabar, a sessão fecha sozinha.', style: SnText.muted),
            ),
            SnBotao.primario('Abrir sessão de DDS',
                icone: Icons.play_arrow_rounded,
                carregando: enviando,
                onTap: enviando ? null : _abrirSessao),
          ]),
        ]),
      ),
      const SizedBox(height: SnSpace.x4),
      SnSecao(
        titulo: 'Como funciona',
        icone: Icons.route_outlined,
        corIcone: SnColors.textMuted,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _passoDds('1', Icons.campaign_outlined, 'Você abre', 'Escolhe o tema e o tempo para assinar.')),
          const SizedBox(width: SnSpace.x4),
          Expanded(
              child: _passoDds('2', Icons.camera_front_outlined, 'Técnico assina',
                  'Tira a selfie no app e, se tiver link, entra no Meet.')),
          const SizedBox(width: SnSpace.x4),
          Expanded(
              child: _passoDds('3', Icons.picture_as_pdf_outlined, 'Fica registrado',
                  'A lista de presença em PDF fica no histórico.')),
        ]),
      ),
    ]);
  }

  Widget _passoDds(String n, IconData icone, String titulo, String texto) {
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: SnColors.cyan.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: SnColors.cyan.withValues(alpha: 0.25)),
        ),
        child: Icon(icone, size: 16, color: SnColors.cyan),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$n. $titulo',
              style: const TextStyle(color: SnColors.text, fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Text(texto, style: SnText.muted.copyWith(fontSize: 12)),
        ]),
      ),
    ]);
  }

  // ── Sessão aberta: herói com o cronômetro + presença ao vivo ───────────
  Widget _deskSessaoAtiva(Map<String, dynamic> s) {
    final id = s['id'] as int?;
    final tema = (s['tema'] ?? '').toString();
    final local = (s['local_dds'] ?? 'BBNet Up Provedor').toString();
    final duracao = (s['duracao_minutos'] as num?)?.toInt() ?? 15;
    final total = (duracao * 60).clamp(1, 1 << 30);
    final frac = (_segundosRestantes / total).clamp(0.0, 1.0);
    final cor = _segundosRestantes > 120
        ? SnColors.brand
        : _segundosRestantes > 30
            ? SnColors.amber
            : SnColors.red;
    final link = (s['link_meet'] as String?)?.trim();
    final temLink = link != null && link.isNotEmpty;
    final presencas = _presencasSessaoId == id ? _presencas : const <Map<String, dynamic>>[];

    Widget meta(IconData i, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(i, size: 14, color: SnColors.textMuted),
          const SizedBox(width: 5),
          Text(t, style: SnText.muted),
        ]);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SnFadeSlideIn(
        child: Container(
          padding: const EdgeInsets.all(SnSpace.x6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(SnRadius.lg),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [cor.withValues(alpha: 0.10), SnColors.surface],
            ),
            border: Border.all(color: cor.withValues(alpha: 0.28)),
          ),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const SnPulseDot(cor: SnColors.brand),
                  const SizedBox(width: 8),
                  Text('AO VIVO', style: SnText.label.copyWith(color: SnColors.brand)),
                  const SizedBox(width: SnSpace.x3),
                  SnBadge('${presencas.length} ${presencas.length == 1 ? 'presença' : 'presenças'}',
                      cor: SnColors.cyan, icone: Icons.how_to_reg_rounded),
                ]),
                const SizedBox(height: SnSpace.x5),
                Text('TEMA', style: SnText.label.copyWith(color: SnColors.textFaint)),
                const SizedBox(height: 4),
                SelectableText(tema, style: SnText.display.copyWith(fontSize: 26)),
                const SizedBox(height: SnSpace.x3),
                Wrap(spacing: SnSpace.x5, runSpacing: 6, children: [
                  meta(Icons.place_outlined, local),
                  meta(Icons.timer_outlined, '$duracao min para assinar'),
                  if (temLink) meta(Icons.videocam_outlined, 'Com Google Meet'),
                ]),
                const SizedBox(height: SnSpace.x6),
                Wrap(spacing: SnSpace.x2, runSpacing: SnSpace.x2, children: [
                  if (temLink)
                    SnBotao('Entrar no Meet', icone: Icons.video_call_rounded, onTap: () => _abrirLinkMeet(link)),
                  SnBotao('Encerrar sessão',
                      icone: Icons.stop_circle_outlined, tipo: SnBotaoTipo.perigo, onTap: _encerrarSessao),
                ]),
              ]),
            ),
            const SizedBox(width: SnSpace.x8),
            SizedBox(
              width: 176,
              height: 176,
              child: Stack(alignment: Alignment.center, children: [
                const SizedBox.expand(
                  child: CircularProgressIndicator(value: 1, strokeWidth: 10, color: SnColors.surface3),
                ),
                SizedBox.expand(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: frac),
                    duration: const Duration(milliseconds: 900),
                    builder: (_, v, __) => CircularProgressIndicator(
                      value: v,
                      strokeWidth: 10,
                      strokeCap: StrokeCap.round,
                      color: cor,
                      backgroundColor: Colors.transparent,
                    ),
                  ),
                ),
                Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_timerStr, style: SnText.number.copyWith(fontSize: 36, color: cor)),
                  const SizedBox(height: 2),
                  Text('restantes', style: SnText.muted.copyWith(fontSize: 12)),
                ]),
              ]),
            ),
          ]),
        ),
      ),
      const SizedBox(height: SnSpace.x4),
      SnSecao(
        titulo: 'Presenças',
        subtitulo: 'Atualiza sozinho a cada 10 segundos',
        icone: Icons.how_to_reg_rounded,
        corIcone: SnColors.cyan,
        acoes: [SnIconButton(Icons.refresh_rounded, dica: 'Atualizar agora', onTap: _atualizarPresencas)],
        child: presencas.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: SnSpace.x6),
                child: Column(children: [
                  const Icon(Icons.hourglass_empty_rounded, color: SnColors.textFaint, size: 28),
                  const SizedBox(height: 10),
                  const Text('Ninguém assinou ainda', style: SnText.subtitle),
                  const SizedBox(height: 4),
                  Text('As assinaturas aparecem aqui assim que os técnicos confirmarem.',
                      style: SnText.muted, textAlign: TextAlign.center),
                ]),
              )
            : LayoutBuilder(builder: (context, c) {
                const gap = 10.0;
                final col = ((c.maxWidth + gap) / (250 + gap)).floor().clamp(1, 6);
                final w = (c.maxWidth - gap * (col - 1)) / col;
                return Wrap(spacing: gap, runSpacing: gap, children: [
                  for (final p in presencas) SizedBox(width: w, child: _deskPresenca(p, id ?? 0)),
                ]);
              }),
      ),
    ]);
  }

  Widget _deskPresenca(Map<String, dynamic> p, int sessaoId) {
    final nome = (p['nome'] ?? '').toString();
    final foto = _fotosPresenca['$sessaoId-${p['id']}'];
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: SnColors.surface2,
        borderRadius: BorderRadius.circular(SnRadius.md),
        border: Border.all(color: SnColors.border),
      ),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: foto != null
              ? Image.memory(foto, width: 44, height: 44, fit: BoxFit.cover, gaplessPlayback: true)
              : SnAvatar(nome: nome, cor: SnColors.cyan, tamanho: 44),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(nome,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: SnColors.text, fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text('Assinou às ${_horaDe(p['assinado_em'])}', style: SnText.muted.copyWith(fontSize: 11.5)),
          ]),
        ),
        const Icon(Icons.check_circle_rounded, color: SnColors.brand, size: 18),
      ]),
    );
  }

  // ── Lateral: responsável técnico (rodapé dos PDFs) ─────────────────────
  Widget _deskResponsavel() {
    final ass = _bytesAssinatura();
    final temAss = _config?['responsavel_assinatura'] != null;
    String v(String k) => (_config?[k] ?? '').toString();
    return SnSecao(
      titulo: 'Responsável técnico',
      subtitulo: 'Aparece no rodapé dos PDFs de DDS',
      icone: Icons.verified_user_outlined,
      corIcone: SnColors.blue,
      child: _loadingConfig
          ? const Column(children: [
              SnSkeleton(altura: 14),
              SizedBox(height: 12),
              SnSkeleton(altura: 14),
              SizedBox(height: 12),
              SnSkeleton(altura: 80),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SnInfoLinha(rotulo: 'Nome', valor: v('responsavel_nome')),
              SnInfoLinha(rotulo: 'Cargo', valor: v('responsavel_cargo')),
              SnInfoLinha(rotulo: 'Registro 1', valor: v('responsavel_registro1')),
              SnInfoLinha(rotulo: 'Registro 2', valor: v('responsavel_registro2')),
              const SizedBox(height: SnSpace.x3),
              Text('ASSINATURA', style: SnText.label.copyWith(color: SnColors.textFaint)),
              const SizedBox(height: 8),
              Container(
                height: 96,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: ass != null ? Colors.white : SnColors.surface2,
                  borderRadius: BorderRadius.circular(SnRadius.md),
                  border: Border.all(color: SnColors.borderStrong),
                ),
                child: ass != null
                    ? Image.memory(ass, fit: BoxFit.contain, gaplessPlayback: true)
                    : Center(
                        child: Text(temAss ? 'Assinatura salva' : 'Nenhuma assinatura enviada',
                            style: SnText.muted)),
              ),
              const SizedBox(height: SnSpace.x3),
              SnBotao(temAss ? 'Substituir assinatura' : 'Enviar assinatura (imagem)',
                  icone: Icons.upload_file_rounded, onTap: _uploadAssinaturaResponsavel),
            ]),
    );
  }

  Widget _buildConfigField(String label, String value) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF2A2A2A),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.white38, fontSize: 11)),
          const SizedBox(height: 2),
          Text(value.isNotEmpty ? value : '—',
              style: const TextStyle(color: Colors.white, fontSize: 14)),
        ],
      ),
    );
  }
}