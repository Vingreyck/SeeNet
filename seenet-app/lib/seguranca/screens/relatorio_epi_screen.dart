// lib/seguranca/screens/relatorio_epi_screen.dart — REDESIGN
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import '../../services/auth_service.dart';
import '../../widgets/pdf_viewer_screen.dart';
import '../../design/sn_desktop.dart';

class RelatorioEpiScreen extends StatefulWidget {
  const RelatorioEpiScreen({super.key});

  @override
  State<RelatorioEpiScreen> createState() => _RelatorioEpiScreenState();
}

class _RelatorioEpiScreenState extends State<RelatorioEpiScreen> {
  final String baseUrl = 'https://seenet-production.up.railway.app/api';
  List<Map<String, dynamic>> _tecnicos = [];
  bool _carregando = true;
  bool _gerando = false;
  int? _tecnicoSelecionado;
  String? _tecnicoNome;

  // ── FUNÇÕES INALTERADAS ──────────────────────────────────────

  Map<String, String> get _headers {
    final auth = Get.find<AuthService>();
    return {
      'Authorization': 'Bearer ${auth.token}',
      'X-Tenant-Code': auth.tenantCode ?? '',
    };
  }

  @override
  void initState() {
    super.initState();
    _carregarTecnicos();
  }

  Future<void> _carregarTecnicos() async {
    try {
      // ✅ /seguranca/tecnicos: o gestor_seguranca PODE acessar (isGestorOuAdmin).
      // ANTES usava /admin/users (SÓ admin) → o gestor tomava 403 e a tela travava.
      final response = await http.get(
        Uri.parse('$baseUrl/seguranca/tecnicos'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final body = json.decode(response.body);
        final root = (body is Map ? (body['data'] ?? body) : body);
        final lista = (root is Map ? (root['tecnicos'] ?? []) : []) as List;
        if (mounted) {
          setState(() {
            _tecnicos = List<Map<String, dynamic>>.from(
              lista.where((u) => u['tipo_usuario'] == 'tecnico'),
            );
            _carregando = false;
          });
        }
      } else {
        // ✅ 403/erro NÃO pode deixar a tela "carregando" pra sempre.
        if (mounted) setState(() => _carregando = false);
      }
    } catch (e) {
      if (mounted) setState(() => _carregando = false);
    }
  }

  Future<void> _gerarPDF() async {
    if (_tecnicoSelecionado == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Selecione um técnico primeiro'),
        backgroundColor: Colors.orange,
      ));
      return;
    }
    setState(() => _gerando = true);
    try {
      final auth = Get.find<AuthService>();
      final response = await http.get(
        Uri.parse(
            '$baseUrl/seguranca/relatorio-epi/$_tecnicoSelecionado'),
        headers: {
          'Authorization': 'Bearer ${auth.token}',
          'X-Tenant-Code': auth.tenantCode ?? '',
        },
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        if (mounted) {
          await abrirVisualizadorPdf(context, response.bodyBytes,
              titulo: 'Relatório de EPI — ${_tecnicoNome ?? 'Técnico'}');
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Erro ao gerar PDF: ${response.statusCode}'),
            backgroundColor: Colors.red,
          ));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erro: $e'),
          backgroundColor: Colors.red,
        ));
      }
    } finally {
      if (mounted) setState(() => _gerando = false);
    }
  }

  String _iniciais(String nome) {
    final p = nome.trim().split(' ').where((s) => s.isNotEmpty).toList();
    if (p.isEmpty) return '?';
    if (p.length == 1) return p[0][0].toUpperCase();
    return '${p[0][0]}${p[p.length - 1][0]}'.toUpperCase();
  }

  // ── BUILD ────────────────────────────────────────────────────

  // ═══════════════════════════════════════════════════════════════════════
  // 🖥️ MODO COMPUTADOR — escolhe o técnico na tabela, gera no painel
  // ═══════════════════════════════════════════════════════════════════════
  String _buscaRel = '';

  Widget _buildDesktop(BuildContext context) {
    final termo = _buscaRel.trim().toLowerCase();
    final lista = termo.isEmpty
        ? _tecnicos
        : _tecnicos
            .where((t) => '${t['nome'] ?? ''} ${t['email'] ?? ''}'.toLowerCase().contains(termo))
            .toList();
    Map<String, dynamic>? sel;
    for (final t in _tecnicos) {
      if (t['id'] == _tecnicoSelecionado) sel = t;
    }

    return SnPage(
      eyebrow: 'SEGURANÇA DO TRABALHO',
      titulo: 'Relatório de EPI',
      subtitulo: 'Gere em PDF o histórico de equipamentos entregues a um técnico.',
      acento: SnColors.brand,
      onVoltar: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
      acoes: [
        SnBotao('Atualizar lista', icone: Icons.refresh_rounded, onTap: () {
          setState(() => _carregando = true);
          _carregarTecnicos();
        }),
      ],
      toolbar: Row(children: [
        SnBusca(dica: 'Buscar técnico…', largura: 340, onChanged: (v) => setState(() => _buscaRel = v)),
        const SizedBox(width: SnSpace.x3),
        Text('${_tecnicos.length} ${_tecnicos.length == 1 ? 'técnico' : 'técnicos'}', style: SnText.muted),
      ]),
      child: SnSplit(
        larguraDetalhe: 400,
        principal: SnTabela<Map<String, dynamic>>(
          itens: lista,
          carregando: _carregando,
          alturaLinha: 60,
          onTap: (t) => setState(() {
            _tecnicoSelecionado = t['id'] as int?;
            _tecnicoNome = t['nome'] as String?;
          }),
          selecionado: (t) => t['id'] == _tecnicoSelecionado,
          rodape: (n) => '$n ${n == 1 ? 'técnico' : 'técnicos'}',
          vazio: SnVazio(
            icone: Icons.person_search_outlined,
            titulo: _tecnicos.isEmpty ? 'Nenhum técnico encontrado' : 'Ninguém com esse nome',
            mensagem: _tecnicos.isEmpty
                ? 'Se a lista deveria ter gente, toque em "Atualizar lista".'
                : 'Tente outro nome.',
          ),
          colunas: [
            SnColuna(
              titulo: 'Técnico',
              flex: 3,
              ordenarPor: (t) => (t['nome'] ?? '').toString().toLowerCase(),
              celula: (t) => SnCelula(
                (t['nome'] ?? '—').toString(),
                sub: (t['email'] ?? '').toString().isEmpty ? null : t['email'].toString(),
                lider: SnAvatar(nome: (t['nome'] ?? '?').toString(), cor: SnColors.tecnico, tamanho: 34),
              ),
            ),
            SnColuna(
              titulo: 'Código',
              largura: 110,
              numerica: true,
              celula: (t) => Text('#${t['id']}', style: SnText.mono.copyWith(color: SnColors.textMuted)),
            ),
          ],
        ),
        detalhe: sel == null
            ? null
            : SnPainelDetalhe(
                key: ValueKey('rel-${sel['id']}'),
                topo: const SnBadge('Relatório em PDF', cor: SnColors.brand, icone: Icons.picture_as_pdf_outlined),
                titulo: (sel['nome'] ?? '').toString(),
                subtitulo: (sel['email'] ?? '').toString().isEmpty ? null : sel['email'].toString(),
                onFechar: () => setState(() {
                  _tecnicoSelecionado = null;
                  _tecnicoNome = null;
                }),
                corpo: [
                  const SnRotuloGrupo('O que entra no relatório'),
                  for (final item in const [
                    (Icons.inventory_2_outlined, 'Os EPIs entregues e aprovados, com a data'),
                    (Icons.verified_outlined, 'CA e fornecedor de cada equipamento (do catálogo)'),
                    (Icons.draw_outlined, 'Assinaturas de recebimento, quando houver'),
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        Icon(item.$1, size: 16, color: SnColors.brand),
                        const SizedBox(width: 10),
                        Expanded(child: Text(item.$2, style: SnText.body)),
                      ]),
                    ),
                  const SizedBox(height: SnSpace.x4),
                  const SnAviso(
                    icone: Icons.schedule_rounded,
                    cor: SnColors.blue,
                    titulo: 'Pode levar alguns segundos',
                    mensagem: 'O PDF é montado na hora com tudo o que está no sistema.',
                  ),
                ],
                rodape: [
                  Expanded(
                    child: SnBotao.primario('Gerar relatório em PDF',
                        icone: Icons.picture_as_pdf_rounded, carregando: _gerando, onTap: _gerando ? null : _gerarPDF),
                  ),
                ],
              ),
      ),
    );
  }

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
                  onPressed: () => Navigator.pop(context),
                ),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00FF88).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: const Color(0xFF00FF88).withOpacity(0.2)),
                  ),
                  child: const Icon(Icons.picture_as_pdf_rounded,
                      color: Color(0xFF00FF88), size: 18),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Relatório de EPI',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3)),
                      Text('Ficha de Controle Individual',
                          style: TextStyle(
                              color: Colors.white38, fontSize: 11)),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: _carregando
                ? const Center(
                child: CircularProgressIndicator(
                    color: Color(0xFF00FF88), strokeWidth: 2.5))
                : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Info banner
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF181818),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: Colors.white.withOpacity(0.06)),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.description_outlined,
                            color: Color(0xFF00FF88), size: 20),
                        SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment:
                            CrossAxisAlignment.start,
                            children: [
                              Text('Ficha de Controle de EPI',
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight:
                                      FontWeight.w600)),
                              SizedBox(height: 3),
                              Text(
                                'Histórico completo com CA e fornecedor',
                                style: TextStyle(
                                    color: Colors.white38,
                                    fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  const Text('Selecione o Técnico',
                      style: TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.3)),
                  const SizedBox(height: 10),

                  // Lista de técnicos
                  if (_tecnicos.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF181818),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                          'Nenhum técnico encontrado',
                          style: TextStyle(
                              color: Colors.white54)),
                    )
                  else
                    ...List.generate(_tecnicos.length, (i) {
                      final tec = _tecnicos[i];
                      final id = tec['id'] as int;
                      final nome = tec['nome'] as String;
                      final sel = _tecnicoSelecionado == id;

                      return TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: Duration(
                            milliseconds: 200 + i * 40),
                        curve: Curves.easeOutCubic,
                        builder: (_, v, child) => Opacity(
                          opacity: v,
                          child: Transform.translate(
                            offset: Offset(0, 12 * (1 - v)),
                            child: child,
                          ),
                        ),
                        child: GestureDetector(
                          onTap: () => setState(() {
                            _tecnicoSelecionado = id;
                            _tecnicoNome = nome;
                          }),
                          child: AnimatedContainer(
                            duration:
                            const Duration(milliseconds: 180),
                            margin: const EdgeInsets.only(
                                bottom: 8),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: sel
                                  ? const Color(0xFF00FF88)
                                  .withOpacity(0.08)
                                  : const Color(0xFF181818),
                              borderRadius:
                              BorderRadius.circular(14),
                              border: Border.all(
                                color: sel
                                    ? const Color(0xFF00FF88)
                                    : Colors.white
                                    .withOpacity(0.07),
                                width: sel ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 40, height: 40,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: LinearGradient(
                                      colors: sel
                                          ? [
                                        const Color(
                                            0xFF00FF88)
                                            .withOpacity(0.3),
                                        const Color(
                                            0xFF00FF88)
                                            .withOpacity(0.1),
                                      ]
                                          : [
                                        Colors.white
                                            .withOpacity(0.08),
                                        Colors.white
                                            .withOpacity(0.04),
                                      ],
                                    ),
                                    border: Border.all(
                                      color: sel
                                          ? const Color(0xFF00FF88)
                                          .withOpacity(0.4)
                                          : Colors.white12,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      _iniciais(nome),
                                      style: TextStyle(
                                        color: sel
                                            ? const Color(
                                            0xFF00FF88)
                                            : Colors.white38,
                                        fontWeight:
                                        FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(nome,
                                      style: TextStyle(
                                        color: sel
                                            ? Colors.white
                                            : Colors.white60,
                                        fontSize: 14,
                                        fontWeight: sel
                                            ? FontWeight.w600
                                            : FontWeight.normal,
                                      )),
                                ),
                                if (sel)
                                  const Icon(
                                      Icons
                                          .check_circle_rounded,
                                      color: Color(0xFF00FF88),
                                      size: 20),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),

          // Botão fixo embaixo — sempre visível, sem precisar rolar a lista
          if (!_carregando)
            Container(
              padding: EdgeInsets.fromLTRB(
                  16, 12, 16, MediaQuery.of(context).padding.bottom + 12),
              decoration: BoxDecoration(
                color: const Color(0xFF111111),
                border: Border(
                    top: BorderSide(color: Colors.white.withOpacity(0.06))),
              ),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _gerando ||
                      _tecnicoSelecionado == null
                      ? null
                      : _gerarPDF,
                  icon: _gerando
                      ? const SizedBox(
                      width: 18, height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.black))
                      : const Icon(Icons.download_rounded,
                      color: Colors.black),
                  label: Text(
                    _gerando
                        ? 'Gerando PDF...'
                        : 'Gerar Relatório PDF',
                    style: const TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.bold,
                        fontSize: 15),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor:
                    _tecnicoSelecionado == null
                        ? Colors.white12
                        : const Color(0xFF00FF88),
                    padding: const EdgeInsets.symmetric(
                        vertical: 16),
                    shape: RoundedRectangleBorder(
                        borderRadius:
                        BorderRadius.circular(14)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}