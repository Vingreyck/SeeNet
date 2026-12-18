// lib/seguranca/screens/registro_manual_epi_screen.dart — REDESIGN
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:signature/signature.dart';
import 'dart:convert';
import 'dart:typed_data';
import '../controllers/seguranca_controller.dart';
import '../services/seguranca_service.dart';
import 'package:seenet/services/auth_service.dart';
import '../../widgets/assinatura_expandida.dart';
import '../../design/sn_desktop.dart';

class RegistroManualEpiScreen extends StatefulWidget {
  final int? tecnicoIdFixo;
  final String? tecnicoNomeFixo;

  /// Abre já no modo "primeira ficha" (o técnico assina no app dele).
  final bool enviarParaAssinatura;

  const RegistroManualEpiScreen({
    super.key,
    this.tecnicoIdFixo,
    this.tecnicoNomeFixo,
    this.enviarParaAssinatura = false,
  });

  @override
  State<RegistroManualEpiScreen> createState() =>
      _RegistroManualEpiScreenState();
}

class _RegistroManualEpiScreenState
    extends State<RegistroManualEpiScreen> {
  String? fotoDocumentoBase64;
  bool ehFichario = false;
  final controller = Get.find<SegurancaController>();
  final service = Get.find<SegurancaService>();
  final authService = Get.find<AuthService>();

  List<Map<String, dynamic>> tecnicos = [];
  int? tecnicoSelecionadoId;
  String? tecnicoSelecionadoNome;
  bool isLoadingTecnicos = true;

  final Set<String> episSelecionados = {};
  String? fotoBase64;
  String? assinaturaBase64;
  DateTime dataEntrega = DateTime.now();
  DateTime? dataAdmissao; // só na primeira ficha (obrigatória)
  final obsController = TextEditingController();
  bool isSending = false;

  /// Primeira ficha: o gestor lança o que entregou e o TÉCNICO assina o
  /// recebimento no app dele (recebe notificação). Desligado = registro manual
  /// de sempre, com assinatura colhida aqui no aparelho do gestor.
  late bool _paraAssinar = widget.enviarParaAssinatura;

  final SignatureController _signatureController = SignatureController(
    penStrokeWidth: 2.5,
    penColor: Colors.black,
    exportBackgroundColor: Colors.white,
  );

  // ── FUNÇÕES INALTERADAS ──────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _carregarTecnicos();
    controller.carregarEpis();
    if (widget.tecnicoIdFixo != null) {
      tecnicoSelecionadoId = widget.tecnicoIdFixo;
      tecnicoSelecionadoNome = widget.tecnicoNomeFixo;
    }
  }

  @override
  void dispose() {
    _signatureController.dispose();
    obsController.dispose();
    super.dispose();
  }

  Future<void> _carregarTecnicos() async {
    try {
      final lista = await service.buscarTecnicos();
      setState(() {
        tecnicos = lista;
        isLoadingTecnicos = false;
      });
    } catch (_) {
      setState(() => isLoadingTecnicos = false);
    }
  }

  Future<void> _tirarFotoDocumento({bool camera = true}) async {
    final picker = ImagePicker();
    final image = await picker.pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      imageQuality: 70, maxWidth: 1200,
    );
    if (image != null) {
      final bytes = await image.readAsBytes();
      setState(() =>
      fotoDocumentoBase64 =
      'data:image/jpeg;base64,${base64Encode(bytes)}');
    }
  }

  Future<void> _tirarFoto({bool camera = true}) async {
    final picker = ImagePicker();
    final image = await picker.pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      imageQuality: 70, maxWidth: 800,
    );
    if (image != null) {
      final bytes = await image.readAsBytes();
      setState(() =>
      fotoBase64 = 'data:image/jpeg;base64,${base64Encode(bytes)}');
    }
  }

  Future<void> _enviar() async {
    if (tecnicoSelecionadoId == null) {
      _snack('Selecione o técnico', Colors.red);
      return;
    }
    if (episSelecionados.isEmpty) {
      _snack('Selecione ao menos um EPI', Colors.red);
      return;
    }
    if (_paraAssinar && dataAdmissao == null) {
      _snack('Informe a data de admissão do colaborador', Colors.red);
      return;
    }
    setState(() => isSending = true);
    try {
      String? sigBase64;
      // No modo primeira ficha quem assina é o técnico — nada colhido aqui vai.
      if (!_paraAssinar && _signatureController.isNotEmpty) {
        final Uint8List? sigBytes =
        await _signatureController.toPngBytes();
        if (sigBytes != null) {
          sigBase64 =
          'data:image/png;base64,${base64Encode(sigBytes)}';
        }
      }
      final result = await service.criarRegistroManual(
        tecnicoId: tecnicoSelecionadoId!,
        episSolicitados: episSelecionados.toList(),
        assinaturaBase64: sigBase64,
        fotoBase64: _paraAssinar ? null : fotoBase64,
        observacao: obsController.text.trim().isNotEmpty
            ? obsController.text.trim()
            : null,
        dataEntrega: dataEntrega,
        dataAdmissao: _paraAssinar ? dataAdmissao : null,
        fotoDocumentoBase64: _paraAssinar ? null : fotoDocumentoBase64,
        ehFichario: _paraAssinar ? false : ehFichario,
        enviarParaAssinatura: _paraAssinar,
      );
      if (result['success'] == true) {
        if (mounted) {
          await showDialog(
            context: context,
            builder: (_) => AlertDialog(
              backgroundColor: const Color(0xFF1A1A1A),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 68, height: 68,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF00FF88).withOpacity(0.1),
                      border: Border.all(
                          color: const Color(0xFF00FF88).withOpacity(0.4),
                          width: 2),
                    ),
                    child: const Icon(Icons.check_rounded,
                        color: Color(0xFF00FF88), size: 32),
                  ),
                  const SizedBox(height: 14),
                  Text(_paraAssinar ? 'Enviado pro técnico!' : 'Registro Salvo!',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text(
                    _paraAssinar
                        ? '$tecnicoSelecionadoNome vai receber uma notificação para '
                          'conferir os EPIs e assinar o recebimento no app.'
                        : 'O histórico de EPIs de $tecnicoSelecionadoNome foi atualizado.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white54, fontSize: 13),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(context);
                        Navigator.pop(context);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00FF88),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('Fechar',
                          style: TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
      } else {
        _snack(result['message'] ?? 'Erro ao salvar', Colors.red);
      }
    } finally {
      if (mounted) setState(() => isSending = false);
    }
  }

  void _snack(String msg, Color color) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg), backgroundColor: color));
  }

  // ── BUILD ────────────────────────────────────────────────────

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
                colors: [Color(0xFF1A2A1A), Color(0xFF111111)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_rounded,
                      color: Colors.white),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00FF88).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: const Color(0xFF00FF88).withOpacity(0.2)),
                  ),
                  child: const Icon(Icons.save_alt_rounded,
                      color: Color(0xFF00FF88), size: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_paraAssinar ? 'Lançar Primeira Ficha' : 'Registro Manual de EPI',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3)),
                      Text(
                          _paraAssinar
                              ? 'O técnico assina o recebimento no app dele'
                              : 'Entrega fora do fluxo padrão',
                          style: const TextStyle(
                              color: Colors.white38, fontSize: 11)),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ── Formulário ────────────────────────────────────────
          Expanded(
            child: SingleChildScrollView(
              // Folga extra embaixo = altura da barra do celular, pro botão de
              // salvar não encostar/ficar atrás da navegação ao rolar até o fim.
              padding: EdgeInsets.fromLTRB(
                  16, 16, 16, 16 + MediaQuery.of(context).viewPadding.bottom),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Info banner
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.blue.withOpacity(0.07),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: Colors.blue.withOpacity(0.2)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline_rounded,
                            color: Colors.blue, size: 16),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _paraAssinar
                                ? 'Escolha o técnico e os EPIs que você entregou. Ele recebe uma notificação e assina o recebimento (assinatura + foto) no app dele.'
                                : 'Use para registrar entregas anteriores ou fora do app. O registro será salvo como aprovado.',
                            style: const TextStyle(
                                color: Colors.blue, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // ── Quem assina ──────────────────────────────
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF00FF88).withOpacity(0.06),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: const Color(0xFF00FF88).withOpacity(0.25)),
                    ),
                    child: Row(
                      children: [
                        Switch(
                          value: _paraAssinar,
                          activeColor: const Color(0xFF00FF88),
                          onChanged: (v) => setState(() => _paraAssinar = v),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('O técnico assina no app dele',
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600)),
                              Text(
                                  'Primeira ficha de técnico novo — ele recebe a notificação pra assinar',
                                  style: TextStyle(
                                      color: Colors.white54, fontSize: 11)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // ── Técnico ──────────────────────────────────
                  _sectionLabel('Técnico'),
                  const SizedBox(height: 8),
                  isLoadingTecnicos
                      ? const Center(
                      child: CircularProgressIndicator(
                          color: Color(0xFF00FF88), strokeWidth: 2))
                      : IgnorePointer(
                    ignoring: widget.tecnicoIdFixo != null,
                    child: Opacity(
                      opacity:
                      widget.tecnicoIdFixo != null ? 0.6 : 1.0,
                      child: _buildDropdownTecnico(),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // ── Data de entrega ──────────────────────────
                  _sectionLabel('Data de Entrega'),
                  const SizedBox(height: 8),
                  _buildDatePicker(),
                  const SizedBox(height: 18),
                  if (_paraAssinar) ...[
                    _sectionLabel('Data de Admissão do Colaborador'),
                    const SizedBox(height: 8),
                    _buildDataAdmissao(),
                    const SizedBox(height: 18),
                  ],

                  // ── EPIs ─────────────────────────────────────
                  _sectionLabel('EPIs Entregues'),
                  const SizedBox(height: 8),
                  ...controller.epis.map((epi) => _buildEpiTile(epi)),
                  const SizedBox(height: 18),

                  // ── Observação ───────────────────────────────
                  _sectionLabel('Observação (opcional)'),
                  const SizedBox(height: 8),
                  TextField(
                    controller: obsController,
                    style: const TextStyle(color: Colors.white),
                    maxLines: 3,
                    decoration: InputDecoration(
                      hintText: 'Ex: Entregue na sede em 24/02/2026...',
                      hintStyle:
                      const TextStyle(color: Colors.white24),
                      filled: true,
                      fillColor: const Color(0xFF181818),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                            color: Color(0xFF00FF88), width: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Foto, assinatura e fichário são do gestor colhendo na hora.
                  // Na primeira ficha quem colhe é o próprio técnico, no app dele.
                  if (!_paraAssinar) ...[
                  // ── Foto ─────────────────────────────────────
                  _sectionLabel('Foto de Comprovação (opcional)'),
                  const SizedBox(height: 8),
                  _buildFotoSection(),
                  const SizedBox(height: 18),

                  // ── Assinatura ───────────────────────────────
                  _sectionLabel('Assinatura Digital (opcional)'),
                  const SizedBox(height: 8),
                  GestureDetector(
                    onTap: () async {
                      await abrirAssinaturaExpandida(
                        context,
                        _signatureController,
                        titulo: 'Assinatura Digital',
                      );
                      if (mounted) setState(() {});
                    },
                    child: AbsorbPointer(
                      child: Container(
                        height: 150,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(
                            children: [
                              Signature(
                                controller: _signatureController,
                                backgroundColor: Colors.white,
                              ),
                              if (_signatureController.isEmpty)
                                const Center(
                                  child: Text('Toque para assinar',
                                      style: TextStyle(
                                          color: Colors.black26,
                                          fontSize: 14)),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () {
                        _signatureController.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.refresh_rounded,
                          size: 13, color: Colors.white38),
                      label: const Text('Limpar',
                          style: TextStyle(
                              color: Colors.white38, fontSize: 12)),
                    ),
                  ),

                  // ── Tipo de registro ─────────────────────────
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.purple.withOpacity(0.07),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: Colors.purple.withOpacity(0.25)),
                    ),
                    child: Row(
                      children: [
                        Switch(
                          value: ehFichario,
                          activeColor: Colors.purple,
                          onChanged: (v) =>
                              setState(() => ehFichario = v),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Ficha antiga (Fichário)',
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600)),
                              Text(
                                  'Arquiva como registro histórico',
                                  style: TextStyle(
                                      color: Colors.white54,
                                      fontSize: 11)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Foto do documento (fichário)
                  if (ehFichario) ...[
                    const SizedBox(height: 16),
                    _sectionLabel('Foto do Documento Físico'),
                    const SizedBox(height: 8),
                    _buildFotoDocumentoSection(),
                  ],
                  ], // fim do bloco "só no registro manual"

                  const SizedBox(height: 24),

                  // ── Botão salvar ─────────────────────────────
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: isSending ? null : _enviar,
                      icon: isSending
                          ? const SizedBox(
                          width: 18, height: 18,
                          child: CircularProgressIndicator(
                              color: Colors.black, strokeWidth: 2.5))
                          : const Icon(Icons.save_alt_rounded,
                          color: Colors.black),
                      label: Text(
                        isSending
                            ? 'Salvando...'
                            : (_paraAssinar
                                ? 'Enviar para o técnico assinar'
                                : 'Salvar Registro Manual'),
                        style: const TextStyle(
                            color: Colors.black,
                            fontSize: 15,
                            fontWeight: FontWeight.bold),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00FF88),
                        disabledBackgroundColor:
                        const Color(0xFF00FF88).withOpacity(0.4),
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Widgets helpers ──────────────────────────────────────────

  Widget _sectionLabel(String label) => Text(label,
      style: const TextStyle(
          color: Colors.white70,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4));

  Widget _buildDropdownTecnico() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: tecnicoSelecionadoId != null
              ? const Color(0xFF00FF88).withOpacity(0.4)
              : Colors.white12,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: tecnicoSelecionadoId,
          hint: const Text('Selecione o técnico',
              style: TextStyle(color: Colors.white38)),
          dropdownColor: const Color(0xFF1A1A1A),
          style: const TextStyle(color: Colors.white, fontSize: 14),
          isExpanded: true,
          onChanged: (v) => setState(() {
            tecnicoSelecionadoId = v;
            tecnicoSelecionadoNome =
            tecnicos.firstWhere((t) => t['id'] == v)['nome'];
          }),
          items: tecnicos.map((t) => DropdownMenuItem<int>(
            value: t['id'] as int,
            child: Text(t['nome'] as String),
          )).toList(),
        ),
      ),
    );
  }

  Widget _buildDatePicker() {
    return GestureDetector(
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: dataEntrega,
          firstDate: DateTime(2020),
          lastDate: DateTime.now(),
          builder: (ctx, child) => Theme(
            data: ThemeData.dark().copyWith(
              colorScheme: const ColorScheme.dark(
                primary: Color(0xFF00FF88),
                onPrimary: Colors.black,
              ),
            ),
            child: child!,
          ),
        );
        if (picked != null) setState(() => dataEntrega = picked);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF181818),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(
          children: [
            const Icon(Icons.calendar_today_outlined,
                color: Color(0xFF00FF88), size: 18),
            const SizedBox(width: 12),
            Text(
              '${dataEntrega.day.toString().padLeft(2, '0')}/${dataEntrega.month.toString().padLeft(2, '0')}/${dataEntrega.year}',
              style: const TextStyle(color: Colors.white, fontSize: 15),
            ),
            const Spacer(),
            const Text('Alterar',
                style: TextStyle(
                    color: Color(0xFF00FF88), fontSize: 12)),
          ],
        ),
      ),
    );
  }

  /// Data em que o colaborador entrou na empresa — vai na ficha da PRIMEIRA entrega.
  Widget _buildDataAdmissao() {
    final d = dataAdmissao;
    return GestureDetector(
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: d ?? DateTime.now(),
          firstDate: DateTime(2000),
          lastDate: DateTime.now(),
          helpText: 'Data de admissão',
          builder: (ctx, child) => Theme(
            data: ThemeData.dark().copyWith(
              colorScheme: const ColorScheme.dark(
                primary: Color(0xFF00FF88),
                onPrimary: Colors.black,
              ),
            ),
            child: child!,
          ),
        );
        if (picked != null) setState(() => dataAdmissao = picked);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF181818),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: d == null ? Colors.orange.withOpacity(0.6) : Colors.white12),
        ),
        child: Row(children: [
          const Icon(Icons.badge_outlined, color: Color(0xFF00FF88), size: 18),
          const SizedBox(width: 12),
          Text(
            d == null
                ? 'Selecionar data de admissão'
                : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}',
            style: TextStyle(color: d == null ? Colors.white54 : Colors.white, fontSize: 15),
          ),
          const Spacer(),
          Text(d == null ? 'Obrigatório' : 'Alterar',
              style: TextStyle(color: d == null ? Colors.orange : const Color(0xFF00FF88), fontSize: 12)),
        ]),
      ),
    );
  }

  Widget _buildEpiTile(String epi) {
    final sel = episSelecionados.contains(epi);
    return GestureDetector(
      onTap: () => setState(() {
        sel ? episSelecionados.remove(epi) : episSelecionados.add(epi);
      }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: sel
              ? const Color(0xFF00FF88).withOpacity(0.07)
              : const Color(0xFF181818),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: sel
                ? const Color(0xFF00FF88)
                : Colors.white.withOpacity(0.07),
            width: sel ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 20, height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: sel
                    ? const Color(0xFF00FF88)
                    : Colors.transparent,
                border: Border.all(
                  color: sel
                      ? const Color(0xFF00FF88)
                      : Colors.white24,
                  width: 1.5,
                ),
              ),
              child: sel
                  ? const Icon(Icons.check, color: Colors.black, size: 12)
                  : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(epi,
                  style: TextStyle(
                      color: sel ? Colors.white : Colors.white60,
                      fontSize: 13)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFotoSection() {
    if (fotoBase64 != null) {
      final bytes = base64Decode(fotoBase64!.split(',').last);
      return Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(bytes,
                height: 150, width: double.infinity,
                fit: BoxFit.cover),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _tirarFoto,
            icon: const Icon(Icons.refresh_rounded, size: 15,
                color: Colors.white54),
            label: const Text('Trocar Foto',
                style: TextStyle(color: Colors.white54)),
            style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.white24),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10))),
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: _botaoMidia(
            Icons.camera_alt_outlined, 'Câmera',
                () => _tirarFoto(camera: true))),
        const SizedBox(width: 10),
        Expanded(child: _botaoMidia(
            Icons.photo_library_outlined, 'Galeria',
                () => _tirarFoto(camera: false))),
      ],
    );
  }

  Widget _buildFotoDocumentoSection() {
    if (fotoDocumentoBase64 != null) {
      final bytes = base64Decode(fotoDocumentoBase64!.split(',').last);
      return Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(bytes,
                height: 150, width: double.infinity,
                fit: BoxFit.cover),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _tirarFotoDocumento,
            icon: const Icon(Icons.refresh_rounded, size: 15,
                color: Colors.white54),
            label: const Text('Trocar Foto',
                style: TextStyle(color: Colors.white54)),
            style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.white24),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10))),
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: _botaoMidia(
            Icons.camera_alt_outlined, 'Câmera',
                () => _tirarFotoDocumento(camera: true))),
        const SizedBox(width: 10),
        Expanded(child: _botaoMidia(
            Icons.photo_library_outlined, 'Galeria',
                () => _tirarFotoDocumento(camera: false))),
      ],
    );
  }

  Widget _botaoMidia(IconData icon, String label, VoidCallback onTap) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 17, color: Colors.white54),
      label: Text(label,
          style: const TextStyle(color: Colors.white54, fontSize: 13)),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 12),
        side: const BorderSide(color: Colors.white24),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 🖥️ MODO COMPUTADOR — formulário em duas colunas: dados da entrega à
  // esquerda, comprovação (foto/assinatura) + botão de salvar à direita.
  // ═══════════════════════════════════════════════════════════════════════
  Widget _buildDesktop(BuildContext context) {
    const verde = Color(0xFF00FF88);
    return SnPage(
      eyebrow: 'SEGURANÇA DO TRABALHO · EPI',
      titulo: _paraAssinar ? 'Lançar primeira ficha' : 'Registro manual de EPI',
      subtitulo: _paraAssinar
          ? 'Escolha o técnico e o que você entregou. Ele recebe uma notificação e assina o recebimento no app dele.'
          : 'Para entregas antigas ou feitas fora do app. O registro é salvo como aprovado.',
      onVoltar: () => Navigator.of(context).pop(),
      acento: verde,
      rolar: true,
      larguraMax: 1240,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SnSecao(
              titulo: 'Como registrar',
              icone: Icons.alt_route_rounded,
              corIcone: verde,
              child: Row(children: [
                Expanded(
                  child: _opcaoModoDesk(
                    selecionado: !_paraAssinar,
                    icone: Icons.edit_note_rounded,
                    titulo: 'Registro manual',
                    texto: 'Você colhe foto e assinatura aqui.',
                    onTap: () => setState(() => _paraAssinar = false),
                  ),
                ),
                const SizedBox(width: SnSpace.x3),
                Expanded(
                  child: _opcaoModoDesk(
                    selecionado: _paraAssinar,
                    icone: Icons.phone_iphone_rounded,
                    titulo: 'O técnico assina no app',
                    texto: 'Primeira ficha de técnico novo.',
                    onTap: () => setState(() => _paraAssinar = true),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: SnSpace.x4),
            SnSecao(
              titulo: 'Entrega',
              icone: Icons.person_outline_rounded,
              corIcone: SnColors.blue,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  flex: 3,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Técnico', style: SnText.label),
                    const SizedBox(height: 8),
                    isLoadingTecnicos
                        ? const SnSkeleton(altura: 48, raio: 12)
                        : IgnorePointer(
                            ignoring: widget.tecnicoIdFixo != null,
                            child: Opacity(
                              opacity: widget.tecnicoIdFixo != null ? 0.6 : 1.0,
                              child: _buildDropdownTecnico(),
                            ),
                          ),
                  ]),
                ),
                const SizedBox(width: SnSpace.x4),
                Expanded(
                  flex: 2,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Data da entrega', style: SnText.label),
                    const SizedBox(height: 8),
                    _buildDatePicker(),
                    if (_paraAssinar) ...[
                      const SizedBox(height: SnSpace.x3),
                      const Text('Data de admissão', style: SnText.label),
                      const SizedBox(height: 8),
                      _buildDataAdmissao(),
                    ],
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: SnSpace.x4),
            Obx(() {
              final lista = controller.epis.toList();
              return SnSecao(
                titulo: 'EPIs entregues',
                subtitulo: episSelecionados.isEmpty
                    ? 'Toque nos equipamentos que foram entregues'
                    : '${episSelecionados.length} selecionado(s)',
                icone: Icons.health_and_safety_outlined,
                corIcone: verde,
                acoes: [
                  if (episSelecionados.isNotEmpty)
                    SnBotao.fantasma('Limpar', icone: Icons.close_rounded,
                        onTap: () => setState(() => episSelecionados.clear())),
                ],
                child: lista.isEmpty
                    ? const SnVazio(
                        icone: Icons.inventory_2_outlined,
                        titulo: 'Nenhum EPI cadastrado',
                        mensagem: 'Cadastre os equipamentos na aba Produtos da Gestão de Requisições.',
                      )
                    : LayoutBuilder(builder: (context, c) {
                        const gap = SnSpace.x3;
                        final colunas = c.maxWidth >= 640 ? 2 : 1;
                        final w = (c.maxWidth - gap * (colunas - 1)) / colunas;
                        return Wrap(spacing: gap, children: [
                          for (final epi in lista) SizedBox(width: w, child: _buildEpiTile(epi)),
                        ]);
                      }),
              );
            }),
            const SizedBox(height: SnSpace.x4),
            SnSecao(
              titulo: 'Observação',
              icone: Icons.notes_rounded,
              corIcone: SnColors.textMuted,
              child: SnCampo(
                rotulo: 'Observação (opcional)',
                controller: obsController,
                dica: 'Ex.: entregue na sede em 24/02/2026…',
                maxLinhas: 3,
              ),
            ),
          ]),
        ),
        const SizedBox(width: SnSpace.x5),
        SizedBox(
          width: 380,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_paraAssinar)
              const SnSecao(
                titulo: 'O que acontece depois',
                icone: Icons.timeline_rounded,
                corIcone: Color(0xFF00BFFF),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _PassoDesk(n: '1', texto: 'O técnico recebe uma notificação no celular.'),
                  _PassoDesk(n: '2', texto: 'Ele confere os EPIs, tira a foto e assina no app.'),
                  _PassoDesk(n: '3', texto: 'A ficha fica pronta em PDF no histórico dele.'),
                ]),
              )
            else ...[
              SnSecao(
                titulo: 'Foto de comprovação',
                subtitulo: 'Opcional',
                icone: Icons.photo_camera_outlined,
                corIcone: SnColors.blue,
                child: _buildFotoSection(),
              ),
              const SizedBox(height: SnSpace.x4),
              SnSecao(
                titulo: 'Assinatura do técnico',
                subtitulo: 'Opcional · clique para assinar',
                icone: Icons.draw_outlined,
                corIcone: const Color(0xFF00BFFF),
                acoes: [
                  if (_signatureController.isNotEmpty)
                    SnBotao.fantasma('Limpar', icone: Icons.refresh_rounded, onTap: () {
                      _signatureController.clear();
                      setState(() {});
                    }),
                ],
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () async {
                      await abrirAssinaturaExpandida(context, _signatureController, titulo: 'Assinatura Digital');
                      if (mounted) setState(() {});
                    },
                    child: AbsorbPointer(
                      child: Container(
                        height: 150,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(SnRadius.md),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(SnRadius.md),
                          child: Stack(children: [
                            Signature(controller: _signatureController, backgroundColor: Colors.white),
                            if (_signatureController.isEmpty)
                              const Center(
                                child: Text('Clique para assinar',
                                    style: TextStyle(color: Colors.black38, fontSize: 13)),
                              ),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: SnSpace.x4),
              SnSecao(
                titulo: 'Ficha antiga (fichário)',
                subtitulo: 'Arquiva como registro histórico',
                icone: Icons.folder_copy_outlined,
                corIcone: const Color(0xFFA855F7),
                acoes: [
                  Switch(
                    value: ehFichario,
                    activeColor: const Color(0xFFA855F7),
                    onChanged: (v) => setState(() => ehFichario = v),
                  ),
                ],
                padding: ehFichario ? const EdgeInsets.all(SnSpace.x5) : EdgeInsets.zero,
                child: ehFichario
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Foto do documento físico', style: SnText.label),
                        const SizedBox(height: 8),
                        _buildFotoDocumentoSection(),
                      ])
                    : const SizedBox(height: SnSpace.x3),
              ),
            ],
            const SizedBox(height: SnSpace.x5),
            SizedBox(
              height: 46,
              child: SnBotao.primario(
                isSending
                    ? 'Salvando…'
                    : (_paraAssinar ? 'Enviar para o técnico assinar' : 'Salvar registro'),
                icone: _paraAssinar ? Icons.send_rounded : Icons.save_alt_rounded,
                cor: verde,
                carregando: isSending,
                onTap: isSending ? null : _enviar,
              ),
            ),
            const SizedBox(height: SnSpace.x2),
            Text(
              episSelecionados.isEmpty
                  ? 'Escolha o técnico e pelo menos um EPI.'
                  : '${episSelecionados.length} EPI(s) para ${tecnicoSelecionadoNome ?? 'o técnico escolhido'}',
              textAlign: TextAlign.center,
              style: SnText.muted.copyWith(fontSize: 12),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _opcaoModoDesk({
    required bool selecionado,
    required IconData icone,
    required String titulo,
    required String texto,
    required VoidCallback onTap,
  }) {
    const verde = Color(0xFF00FF88);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: SnMotion.fast,
          padding: const EdgeInsets.all(SnSpace.x4),
          decoration: BoxDecoration(
            color: selecionado ? verde.withValues(alpha: 0.07) : SnColors.surface2,
            borderRadius: BorderRadius.circular(SnRadius.md),
            border: Border.all(color: selecionado ? verde.withValues(alpha: 0.6) : SnColors.border, width: selecionado ? 1.5 : 1),
          ),
          child: Row(children: [
            Icon(icone, size: 22, color: selecionado ? verde : SnColors.textMuted),
            const SizedBox(width: SnSpace.x3),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(titulo,
                    style: TextStyle(
                        color: selecionado ? SnColors.text : SnColors.textMuted,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(texto, style: SnText.muted.copyWith(fontSize: 12)),
              ]),
            ),
            Icon(selecionado ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                size: 18, color: selecionado ? verde : SnColors.textFaint),
          ]),
        ),
      ),
    );
  }
}

class _PassoDesk extends StatelessWidget {
  final String n;
  final String texto;
  const _PassoDesk({required this.n, required this.texto});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF00BFFF).withValues(alpha: 0.12),
            border: Border.all(color: const Color(0xFF00BFFF).withValues(alpha: 0.4)),
          ),
          child: Text(n, style: const TextStyle(color: Color(0xFF00BFFF), fontSize: 11, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(texto, style: SnText.body.copyWith(fontSize: 13))),
      ]),
    );
  }
}
