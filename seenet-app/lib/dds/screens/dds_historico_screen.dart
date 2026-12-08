// lib/dds/screens/dds_historico_screen.dart
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import '../controllers/dds_controller.dart';
import '../services/dds_service.dart';
import '../../services/api_service.dart';
import '../../config/api_config.dart';
import '../../widgets/pdf_viewer_screen.dart';
import '../../design/sn_desktop.dart';

class DdsHistoricoScreen extends StatefulWidget {
  const DdsHistoricoScreen({super.key});

  @override
  State<DdsHistoricoScreen> createState() => _DdsHistoricoScreenState();
}

class _DdsHistoricoScreenState extends State<DdsHistoricoScreen> {
  final _ctrl = Get.find<DdsController>();
  final _service = Get.find<DdsService>();
  int _anoSelecionado = DateTime.now().year;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    await _ctrl.carregarHistorico(ano: _anoSelecionado);
  }

  // ── PDF histórico anual ────────────────────────────────────
  Future<void> _gerarPdfHistorico() async {
    try {
      final api = Get.find<ApiService>();
      Get.snackbar('Gerando...', 'Aguarde o PDF do histórico.',
          backgroundColor: const Color(0xFF2A2A2A),
          colorText: Colors.white,
          duration: const Duration(seconds: 10));
      final url = ApiConfig.getUrl('/api/dds/historico/pdf?ano=$_anoSelecionado');
      final response = await http.get(
        Uri.parse(url),
        headers: ApiConfig.getAuthHeaders(api.token!, api.tenantCode!),
      );
      if (response.statusCode == 200 && mounted) {
        await abrirVisualizadorPdf(context, response.bodyBytes,
            titulo: 'DDS Histórico $_anoSelecionado');
      }
    } catch (e) {
      Get.snackbar('Erro', 'Falha ao gerar PDF: $e',
          backgroundColor: Colors.red, colorText: Colors.white);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (SnDesktop.of(context)) return _buildDesktop(context);
    return Scaffold(
      backgroundColor: const Color(0xFF1A1A1A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2A2A2A),
        title: const Text('Histórico de DDS',
            style: TextStyle(color: Colors.white)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.picture_as_pdf, color: Color(0xFF00FF88)),
            tooltip: 'Gerar PDF do ano',
            onPressed: _gerarPdfHistorico,
          ),
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white54),
            onPressed: _carregar,
          ),
        ],
      ),
      body: Column(
        children: [
          _buildSeletorAno(),
          Expanded(child: _buildLista()),
        ],
      ),
    );
  }

  Widget _buildSeletorAno() {
    final anoAtual = DateTime.now().year;
    return Container(
      color: const Color(0xFF2A2A2A),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: List.generate(4, (i) {
            final ano = anoAtual - i;
            final sel = _anoSelecionado == ano;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                onTap: () {
                  setState(() => _anoSelecionado = ano);
                  _carregar();
                },
                child: Container(
                  padding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                  decoration: BoxDecoration(
                    color: sel
                        ? const Color(0xFF00FF88).withOpacity(0.15)
                        : const Color(0xFF1A1A1A),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color:
                      sel ? const Color(0xFF00FF88) : Colors.white12,
                    ),
                  ),
                  child: Text('$ano',
                      style: TextStyle(
                        color: sel
                            ? const Color(0xFF00FF88)
                            : Colors.white54,
                        fontWeight:
                        sel ? FontWeight.bold : FontWeight.normal,
                        fontSize: 14,
                      )),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _buildLista() {
    return Obx(() {
      if (_ctrl.isLoading.value) {
        return const Center(
            child:
            CircularProgressIndicator(color: Color(0xFF00FF88)));
      }

      if (_ctrl.historico.isEmpty) {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.event_busy, size: 60, color: Colors.white12),
              const SizedBox(height: 12),
              Text('Nenhum DDS em $_anoSelecionado',
                  style:
                  const TextStyle(color: Colors.white38, fontSize: 15)),
            ],
          ),
        );
      }

      return RefreshIndicator(
        onRefresh: _carregar,
        color: const Color(0xFF00FF88),
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: _ctrl.historico.length,
          // Chave pelo ID (não pelo índice): sem isso o Dismissible confunde
          // itens ao reordenar a lista (ex.: depois de um desfazer).
          itemBuilder: (_, i) => _buildDismissible(_ctrl.historico[i]),
        ),
      );
    });
  }

  // ── 🗑️ Arrastar pra excluir, com "Desfazer" (limpeza de DDS de teste) ──
  // Some da tela na hora (visual moderno), mas o DELETE de verdade no
  // servidor só dispara depois que a janela de desfazer passa — assim
  // "Desfazer" é instantâneo e nunca depende de tentar reconstruir o que
  // já foi apagado (fotos/assinaturas não voltam de um INSERT novo).
  static const _janelaDesfazer = Duration(seconds: 4);

  Widget _buildDismissible(Map<String, dynamic> sessao) {
    final id = sessao['id'] as int;
    return Dismissible(
      key: ValueKey(id),
      direction: DismissDirection.endToStart,
      background: Container(
        margin: const EdgeInsets.only(bottom: 12),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        decoration: BoxDecoration(
          color: Colors.red.withOpacity(0.85),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Icon(Icons.delete_outline, color: Colors.white, size: 26),
      ),
      confirmDismiss: (_) async => sessao['status'] != 'ativo',
      onDismissed: (_) => _excluirComUndo(sessao),
      child: _buildCard(sessao),
    );
  }

  void _excluirComUndo(Map<String, dynamic> sessao) {
    final id = sessao['id'] as int;
    final tema = sessao['tema'] as String? ?? 'DDS';
    final indice = _ctrl.historico.indexWhere((e) => e['id'] == id);
    if (indice == -1) return; // já não está mais na lista (duplo swipe etc.)

    _ctrl.historico.removeAt(indice);
    var desfeito = false;

    Get.snackbar(
      'DDS excluído',
      '"$tema" foi removido do histórico.',
      backgroundColor: const Color(0xFF2A2A2A),
      colorText: Colors.white,
      duration: _janelaDesfazer,
      margin: const EdgeInsets.all(12),
      mainButton: TextButton(
        onPressed: () {
          desfeito = true;
          _ctrl.historico.insert(indice.clamp(0, _ctrl.historico.length), sessao);
          Get.closeCurrentSnackbar();
        },
        child: const Text('DESFAZER',
            style: TextStyle(
                color: Color(0xFF00FF88), fontWeight: FontWeight.bold)),
      ),
    );

    Future.delayed(_janelaDesfazer, () async {
      if (desfeito) return;
      final result = await _service.excluirSessao(id);
      if (result['success'] != true && mounted) {
        // Falhou no servidor (rede caiu bem nessa hora, por ex.) — o item não
        // pode sumir da tela sem sumir de verdade do banco, então volta.
        final voltaIndice = indice.clamp(0, _ctrl.historico.length);
        _ctrl.historico.insert(voltaIndice, sessao);
        Get.snackbar('Erro', 'Não deu pra excluir "$tema" — tente de novo.',
            backgroundColor: Colors.red, colorText: Colors.white);
      }
    });
  }

  Widget _buildCard(Map<String, dynamic> s) {
    final tema = s['tema'] as String? ?? '';
    final duracao = s['duracao_minutos'] as int? ?? 0;
    final totalAssinaturas =
        int.tryParse('${s['total_assinaturas']}') ?? 0;
    final local = s['local_dds'] as String? ?? 'BBNet Up Provedor';

    return GestureDetector(
      onTap: () => _verParticipantes(s),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF242424),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: const Color(0xFF00FF88).withOpacity(0.12)),
        ),
        child: Row(
          children: [
            Container(
              width: 52,
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF00FF88).withOpacity(0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                children: [
                  Text(_diaStr(s['criado_em']),
                      style: const TextStyle(
                          color: Color(0xFF00FF88),
                          fontSize: 20,
                          fontWeight: FontWeight.bold)),
                  Text(_mesStr(s['criado_em']),
                      style: const TextStyle(
                          color: Colors.white38, fontSize: 10)),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tema,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.bold),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.location_on_outlined,
                          size: 12, color: Colors.white38),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(local,
                            style: const TextStyle(
                                color: Colors.white38, fontSize: 11),
                            overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.access_time,
                          size: 12, color: Colors.white38),
                      const SizedBox(width: 3),
                      Text('5 a $duracao min',
                          style: const TextStyle(
                              color: Colors.white38, fontSize: 11)),
                      const SizedBox(width: 12),
                      const Icon(Icons.people,
                          size: 12, color: Colors.white38),
                      const SizedBox(width: 3),
                      Text('$totalAssinaturas presença(s)',
                          style: const TextStyle(
                              color: Colors.white38, fontSize: 11)),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right,
                color: Colors.white24, size: 20),
          ],
        ),
      ),
    );
  }

  Future<void> _verParticipantes(Map<String, dynamic> sessao) async {
    final data =
    await _service.buscarParticipantes(sessao['id'] as int);
    if (data == null) return;

    final participantes =
        (data['participantes'] as List?)?.cast<Map<String, dynamic>>() ??
            [];

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _DetalhesDdsSheet(
        sessao:
        data['sessao'] as Map<String, dynamic>? ?? sessao,
        participantes: participantes,
        onGerarPdf: () => _gerarPdfSessao(sessao['id'] as int),
      ),
    );
  }

  Future<void> _gerarPdfSessao(int sessaoId) async {
    try {
      final api = Get.find<ApiService>();
      final url = ApiConfig.getUrl('/api/dds/sessao/$sessaoId/pdf');
      final response = await http.get(
        Uri.parse(url),
        headers: ApiConfig.getAuthHeaders(api.token!, api.tenantCode!),
      );
      if (response.statusCode == 200 && mounted) {
        await abrirVisualizadorPdf(context, response.bodyBytes,
            titulo: 'Lista de Presença DDS');
      }
    } catch (e) {
      Get.snackbar('Erro', 'Falha ao gerar PDF: $e',
          backgroundColor: Colors.red, colorText: Colors.white);
    }
  }

  String _diaStr(String? data) {
    if (data == null) return '--';
    try {
      return DateTime.parse(data).toLocal().day.toString();
    } catch (_) {
      return '--';
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 🖥️ MODO COMPUTADOR — tabela do ano + painel com a lista de presença
  // ═══════════════════════════════════════════════════════════════════════
  int? _selId;
  List<Map<String, dynamic>>? _partSel;
  bool _carregandoPart = false;
  final Map<String, Uint8List?> _fotosCache = {};
  String _buscaDds = '';

  Future<void> _selecionar(Map<String, dynamic> s) async {
    final id = s['id'] as int;
    if (_selId == id) {
      setState(() => _selId = null);
      return;
    }
    setState(() {
      _selId = id;
      _partSel = null;
      _carregandoPart = true;
    });
    final data = await _service.buscarParticipantes(id);
    if (!mounted || _selId != id) return;
    final lista = (data?['participantes'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    for (final p in lista) {
      final chave = '$id-${p['id']}';
      if (_fotosCache.containsKey(chave)) continue;
      final b64 = (p['foto_base64'] ?? p['assinatura_base64']) as String?;
      Uint8List? bytes;
      if (b64 != null && b64.isNotEmpty) {
        try {
          bytes = base64Decode(b64.replaceFirst(RegExp(r'^data:image/\w+;base64,'), ''));
        } catch (_) {}
      }
      _fotosCache[chave] = bytes;
    }
    setState(() {
      _partSel = lista;
      _carregandoPart = false;
    });
  }

  Future<void> _confirmarExcluirDesk(Map<String, dynamic> s) async {
    if (s['status'] == 'ativo') {
      Get.snackbar('Sessão aberta', 'Encerre o DDS antes de excluir.',
          backgroundColor: Colors.orange, colorText: Colors.white);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: SnColors.surface2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(SnRadius.lg)),
        title: const Text('Excluir este DDS?', style: TextStyle(color: SnColors.text)),
        content: Text('"${s['tema'] ?? 'DDS'}" e as assinaturas dele saem do histórico. '
            'Você ainda pode desfazer por alguns segundos.',
            style: SnText.muted),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar', style: TextStyle(color: SnColors.textMuted))),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Excluir', style: TextStyle(color: SnColors.red, fontWeight: FontWeight.w700))),
        ],
      ),
    );
    if (ok == true) {
      if (_selId == s['id']) setState(() => _selId = null);
      _excluirComUndo(s);
    }
  }

  String _dataLonga(dynamic data) {
    if (data == null) return '—';
    try {
      final d = DateTime.parse(data.toString()).toLocal();
      String z(int v) => v.toString().padLeft(2, '0');
      return '${z(d.day)}/${z(d.month)}/${d.year} às ${z(d.hour)}:${z(d.minute)}';
    } catch (_) {
      return '—';
    }
  }

  String _semAcentoDds(String s) {
    const a = 'áàâãäéèêëíìîïóòôõöúùûüçÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ';
    const b = 'aaaaaeeeeiiiiooooouuuucAAAAAEEEEIIIIOOOOOUUUUC';
    final buf = StringBuffer();
    for (final ch in s.split('')) {
      final i = a.indexOf(ch);
      buf.write(i >= 0 ? b[i] : ch);
    }
    return buf.toString().toLowerCase();
  }

  Widget _buildDesktop(BuildContext context) {
    final anoAtual = DateTime.now().year;
    final anos = List.generate(4, (i) => anoAtual - i);
    return Obx(() {
      final todos = _ctrl.historico.toList();
      final termo = _semAcentoDds(_buscaDds.trim());
      final lista = termo.isEmpty
          ? todos
          : todos.where((s) => _semAcentoDds('${s['tema'] ?? ''} ${s['local_dds'] ?? ''}').contains(termo)).toList();
      final presencas = todos.fold<int>(0, (t, s) => t + (int.tryParse('${s['total_assinaturas']}') ?? 0));
      final media = todos.isEmpty ? 0.0 : presencas / todos.length;
      Map<String, dynamic>? sel;
      for (final s in todos) {
        if (s['id'] == _selId) sel = s;
      }

      return SnPage(
        eyebrow: 'SEGURANÇA DO TRABALHO',
        titulo: 'Histórico de DDS',
        subtitulo: 'Todas as sessões de $_anoSelecionado, com a lista de presença de cada uma.',
        acento: SnColors.cyan,
        onVoltar: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
        acoes: [
          SnBotao('PDF do ano', icone: Icons.picture_as_pdf_outlined, onTap: _gerarPdfHistorico),
          SnBotao.primario('Atualizar', icone: Icons.refresh_rounded, onTap: _carregar),
        ],
        toolbar: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SnKpiGrade(itens: [
            SnStatTile(
                rotulo: 'DDS no ano', valor: todos.length, icone: Icons.campaign_rounded, cor: SnColors.cyan),
            SnStatTile(
                rotulo: 'Presenças', valor: presencas, icone: Icons.how_to_reg_rounded, cor: SnColors.brand),
            SnStatTile(
                rotulo: 'Média por DDS',
                valor: media,
                valorTexto: media.toStringAsFixed(1).replaceAll('.', ','),
                icone: Icons.groups_2_outlined,
                cor: SnColors.blue),
            SnStatTile(
                rotulo: 'Último DDS',
                valor: 0,
                valorTexto: todos.isEmpty ? '—' : '${_diaStr(todos.first['criado_em'])} ${_mesStr(todos.first['criado_em'])}',
                icone: Icons.event_available_outlined,
                cor: SnColors.amber),
          ]),
          const SizedBox(height: SnSpace.x5),
          Row(children: [
            SnSegmentos(
              itens: [for (final a in anos) SnSegmento('$a')],
              selecionado: anos.indexOf(_anoSelecionado).clamp(0, anos.length - 1),
              onChanged: (i) {
                setState(() {
                  _anoSelecionado = anos[i];
                  _selId = null;
                });
                _carregar();
              },
            ),
            const SizedBox(width: SnSpace.x3),
            SnBusca(dica: 'Buscar por tema ou local…', onChanged: (v) => setState(() => _buscaDds = v)),
          ]),
        ]),
        child: SnSplit(
          larguraDetalhe: 400,
          principal: SnTabela<Map<String, dynamic>>(
            itens: lista,
            carregando: _ctrl.isLoading.value && todos.isEmpty,
            alturaLinha: 60,
            onTap: _selecionar,
            selecionado: (s) => s['id'] == _selId,
            corLateral: (s) => s['status'] == 'ativo' ? SnColors.brand : null,
            rodape: (n) => '$n ${n == 1 ? 'sessão' : 'sessões'}',
            vazio: SnVazio(
              icone: Icons.event_busy_outlined,
              cor: SnColors.cyan,
              titulo: termo.isEmpty ? 'Nenhum DDS em $_anoSelecionado' : 'Nada encontrado',
              mensagem: termo.isEmpty
                  ? 'Quando você abrir uma sessão de DDS, ela aparece aqui com a lista de presença.'
                  : 'Tente outro tema ou limpe a busca.',
              acao: termo.isEmpty
                  ? SnBotao.primario('Abrir um DDS',
                      icone: Icons.campaign_rounded, onTap: () => Get.toNamed('/dds/gestor'))
                  : null,
            ),
            larguraAcoes: 96,
            acoes: (s) => Row(mainAxisSize: MainAxisSize.min, children: [
              SnIconButton(Icons.picture_as_pdf_outlined,
                  dica: 'Lista de presença (PDF)', onTap: () => _gerarPdfSessao(s['id'] as int)),
              const SizedBox(width: 4),
              SnIconButton(Icons.delete_outline_rounded,
                  dica: 'Excluir', cor: SnColors.red, onTap: () => _confirmarExcluirDesk(s)),
            ]),
            colunas: [
              SnColuna(
                titulo: 'Data',
                largura: 120,
                ordenarPor: (s) => (s['criado_em'] ?? '').toString(),
                celula: (s) => Row(children: [
                  Container(
                    width: 40,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      color: SnColors.cyan.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: SnColors.cyan.withValues(alpha: 0.18)),
                    ),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_diaStr(s['criado_em']),
                          style: SnText.mono.copyWith(color: SnColors.cyan, fontSize: 14, height: 1.1)),
                      Text(_mesStr(s['criado_em']),
                          style: const TextStyle(color: SnColors.textMuted, fontSize: 9, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ]),
              ),
              SnColuna(
                titulo: 'Tema',
                flex: 4,
                ordenarPor: (s) => (s['tema'] ?? '').toString().toLowerCase(),
                celula: (s) => SnCelula((s['tema'] ?? '—').toString(),
                    sub: s['status'] == 'ativo' ? 'Sessão aberta agora' : null),
              ),
              SnColuna(
                titulo: 'Local',
                opcional: true,
                flex: 2,
                celula: (s) => Text((s['local_dds'] ?? 'BBNet Up Provedor').toString(),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: SnText.muted),
              ),
              SnColuna(
                titulo: 'Tempo',
                opcional: true,
                largura: 90,
                numerica: true,
                celula: (s) => Text('${s['duracao_minutos'] ?? '—'} min', style: SnText.mono),
              ),
              SnColuna(
                titulo: 'Presenças',
                largura: 120,
                numerica: true,
                ordenarPor: (s) => int.tryParse('${s['total_assinaturas']}') ?? 0,
                celula: (s) => SnBadge('${int.tryParse('${s['total_assinaturas']}') ?? 0}',
                    cor: SnColors.brand, icone: Icons.how_to_reg_rounded),
              ),
            ],
          ),
          detalhe: sel == null ? null : _deskDetalhe(sel),
        ),
      );
    });
  }

  Widget _deskDetalhe(Map<String, dynamic> s) {
    final id = s['id'] as int;
    final part = _partSel ?? const <Map<String, dynamic>>[];
    return SnPainelDetalhe(
      key: ValueKey('dds-$id'),
      topo: Wrap(spacing: 6, runSpacing: 6, children: [
        if (s['status'] == 'ativo') const SnBadge('Aberta agora', cor: SnColors.brand, ponto: true),
        SnBadge('${s['duracao_minutos'] ?? '—'} min para assinar', cor: SnColors.cyan, icone: Icons.timer_outlined),
      ]),
      titulo: (s['tema'] ?? 'DDS').toString(),
      subtitulo: _dataLonga(s['criado_em']),
      onFechar: () => setState(() => _selId = null),
      corpo: [
        SnInfoLinha(icone: Icons.place_outlined, rotulo: 'Local', valor: (s['local_dds'] ?? 'BBNet Up Provedor').toString()),
        SnInfoLinha(
            icone: Icons.how_to_reg_outlined,
            rotulo: 'Presenças',
            valor: _carregandoPart ? '…' : '${part.length}'),
        SnRotuloGrupo('Lista de presença'),
        if (_carregandoPart)
          for (int i = 0; i < 4; i++)
            const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: SnSkeleton(altura: 44, raio: 10))
        else if (part.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: SnSpace.x4),
            child: Text('Ninguém assinou esta sessão.', style: SnText.muted),
          )
        else
          for (final p in part)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: _fotosCache['$id-${p['id']}'] != null
                      ? Image.memory(_fotosCache['$id-${p['id']}']!,
                          width: 40, height: 40, fit: BoxFit.cover, gaplessPlayback: true)
                      : SnAvatar(nome: (p['nome'] ?? '').toString(), cor: SnColors.cyan, tamanho: 40),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text((p['nome'] ?? '').toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: SnColors.text, fontSize: 13, fontWeight: FontWeight.w600)),
                ),
                Text(_horaCurta(p['assinado_em']), style: SnText.mono.copyWith(color: SnColors.textMuted)),
              ]),
            ),
      ],
      rodape: [
        Expanded(
          child: SnBotao.primario('Lista de presença (PDF)',
              icone: Icons.picture_as_pdf_rounded, onTap: () => _gerarPdfSessao(id)),
        ),
        SnIconButton(Icons.delete_outline_rounded,
            dica: 'Excluir DDS', cor: SnColors.red, onTap: () => _confirmarExcluirDesk(s)),
      ],
    );
  }

  String _horaCurta(dynamic data) {
    if (data == null) return '';
    try {
      final d = DateTime.parse(data.toString()).toLocal();
      return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return '';
    }
  }

  String _mesStr(String? data) {
    if (data == null) return '';
    const meses = [
      '',
      'JAN','FEV','MAR','ABR','MAI','JUN',
      'JUL','AGO','SET','OUT','NOV','DEZ'
    ];
    try {
      return meses[DateTime.parse(data).toLocal().month];
    } catch (_) {
      return '';
    }
  }
}

// ──────────────────────────────────────────────────────────────
// Sheet de detalhes de uma sessão
// ──────────────────────────────────────────────────────────────
class _DetalhesDdsSheet extends StatelessWidget {
  final Map<String, dynamic> sessao;
  final List<Map<String, dynamic>> participantes;
  final VoidCallback onGerarPdf;

  const _DetalhesDdsSheet({
    required this.sessao,
    required this.participantes,
    required this.onGerarPdf,
  });

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (_, scroll) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF1E1E1E),
          borderRadius:
          BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 12),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Icon(Icons.health_and_safety,
                      color: Color(0xFF00FF88), size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(sessao['tema'] ?? '',
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.bold),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                        Text('${participantes.length} participante(s)',
                            style: const TextStyle(
                                color: Colors.white38, fontSize: 12)),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.picture_as_pdf,
                        color: Color(0xFF00FF88)),
                    onPressed: onGerarPdf,
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Expanded(
              child: participantes.isEmpty
                  ? const Center(
                  child: Text('Nenhum participante registrado',
                      style:
                      TextStyle(color: Colors.white38)))
                  : ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.all(16),
                itemCount: participantes.length,
                itemBuilder: (_, i) =>
                    _buildParticipanteCard(participantes[i]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildParticipanteCard(Map<String, dynamic> p) {
    final imgBase64 = (p['foto_base64'] ?? p['assinatura_base64']) as String?;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF2A2A2A),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.06)),
      ),
      child: Row(
        children: [
          // Foto ou avatar genérico
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: imgBase64 != null
                ? Builder(builder: (_) {
              try {
                final clean = imgBase64.replaceFirst(
                    RegExp(r'^data:image/\w+;base64,'), '');
                return Image.memory(
                  base64Decode(clean),
                  width: 40, height: 40,
                  fit: BoxFit.cover,
                );
              } catch (_) {
                return _avatarGenerico();
              }
            })
                : _avatarGenerico(),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(p['nome'] ?? '',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  Widget _avatarGenerico() {
    return Container(
      width: 40, height: 40,
      color: const Color(0xFF00FF88),
      child: const Icon(Icons.person, color: Colors.black, size: 20),
    );
  }
}