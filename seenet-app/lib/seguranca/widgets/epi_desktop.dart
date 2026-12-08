// lib/seguranca/widgets/epi_desktop.dart
//
// 🖥️ Peças de EPI só do modo COMPUTADOR (web com janela larga). O celular
// continua com as telas de sempre — nada daqui é usado lá.
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../design/sn_desktop.dart';
import '../../design/sn_tokens.dart';
import '../controllers/seguranca_controller.dart';
import '../screens/confirmar_recebimento_screen.dart';
import 'botao_pdf.dart';

/// Lista de EPIs de uma requisição (vem como lista ou texto).
List<String> episDaRequisicao(Map<String, dynamic> req) {
  final epis = req['epis_solicitados'];
  if (epis is List) return epis.map((e) => e.toString()).toList();
  if (epis is String && epis.trim().isNotEmpty) return [epis];
  return const [];
}

String dataCurtaEpi(String? data) {
  if (data == null) return '—';
  try {
    final dt = DateTime.parse(data).toLocal();
    String d(int v) => v.toString().padLeft(2, '0');
    return '${d(dt.day)}/${d(dt.month)}/${dt.year}';
  } catch (_) {
    return '—';
  }
}

/// Mostra até [max] EPIs como etiquetas + "+N".
class EpiChips extends StatelessWidget {
  final List<String> epis;
  final int max;
  const EpiChips(this.epis, {super.key, this.max = 3});

  @override
  Widget build(BuildContext context) {
    if (epis.isEmpty) return const Text('—', style: TextStyle(color: SnColors.textFaint));
    final mostrar = epis.take(max).toList();
    return Wrap(spacing: 5, runSpacing: 4, children: [
      for (final e in mostrar)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: SnColors.surface3,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: SnColors.border),
          ),
          child: Text(e,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: SnColors.text, fontSize: 11.5)),
        ),
      if (epis.length > max)
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text('+${epis.length - max}', style: SnText.mono.copyWith(color: SnColors.textMuted, fontSize: 11.5)),
        ),
    ]);
  }
}

/// Tabela "Minhas requisições" (usada na página de EPI e na de histórico).
class MinhasRequisicoesTabelaDesk extends StatelessWidget {
  final int? limite;
  const MinhasRequisicoesTabelaDesk({super.key, this.limite});

  @override
  Widget build(BuildContext context) {
    final c = Get.find<SegurancaController>();
    return Obx(() {
      final todas = c.minhasRequisicoes.toList();
      final lista = limite == null ? todas : todas.take(limite!).toList();
      return SnTabela<Map<String, dynamic>>(
        itens: lista,
        carregando: c.isLoading.value && todas.isEmpty,
        alturaLinha: 58,
        corLateral: (r) => c.statusColor(r['status'] as String? ?? 'pendente'),
        rodape: limite != null && todas.length > limite!
            ? (n) => 'Mostrando as $n mais recentes de ${todas.length}'
            : (n) => '$n ${n == 1 ? 'requisição' : 'requisições'}',
        vazio: SnVazio(
          icone: Icons.assignment_outlined,
          titulo: 'Nenhuma requisição ainda',
          mensagem: 'Quando você pedir um EPI, ele aparece aqui com o andamento.',
          acao: SnBotao.primario('Nova requisição',
              icone: Icons.add_rounded, onTap: () => Get.toNamed('/seguranca/requisicao')),
        ),
        larguraAcoes: 190,
        acoes: (r) {
          final status = r['status'] as String? ?? 'pendente';
          if (status == 'concluida') {
            return BotaoPDF(requisicaoId: r['id'] as int, pdfBase64Cached: r['pdf_base64']);
          }
          if (status == 'aguardando_confirmacao') {
            return SnBotao.primario('Confirmar',
                icone: Icons.verified_rounded,
                cor: const Color(0xFF00BFFF),
                onTap: () => Get.to(() => ConfirmarRecebimentoScreen(
                      requisicaoId: r['id'] as int,
                      epis: episDaRequisicao(r),
                    )));
          }
          return const SizedBox.shrink();
        },
        colunas: [
          SnColuna(
            titulo: 'Requisição',
            largura: 130,
            ordenarPor: (r) => (r['id'] as num?) ?? 0,
            celula: (r) => SnCelula('#${r['id'].toString().padLeft(5, '0')}',
                mono: true, sub: dataCurtaEpi(r['data_criacao'] as String?)),
          ),
          SnColuna(
            titulo: 'Equipamentos',
            flex: 4,
            celula: (r) => EpiChips(episDaRequisicao(r)),
          ),
          SnColuna(
            titulo: 'Observação do gestor',
            flex: 3,
            celula: (r) {
              final obs = (r['observacao_gestor'] ?? '').toString().trim();
              return Text(obs.isEmpty ? '—' : obs,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: obs.isEmpty ? SnColors.textFaint : SnColors.textMuted, fontSize: 12.5, height: 1.3));
            },
          ),
          SnColuna(
            titulo: 'Status',
            largura: 170,
            ordenarPor: (r) => (r['status'] ?? '').toString(),
            celula: (r) {
              final st = r['status'] as String? ?? 'pendente';
              return SnBadge(c.statusLabel(st), cor: c.statusColor(st), ponto: true);
            },
          ),
        ],
      );
    });
  }
}

/// Avisos da página de EPI (confirmação pendente, aguardando aprovação…).
List<Widget> avisosEpiDesk(SegurancaController c, List<Map<String, dynamic>> devolucoes) {
  final avisos = <Widget>[];
  final aguardando = c.requisicaoAguardando;
  if (aguardando != null) {
    avisos.add(SnAviso(
      icone: Icons.pending_actions_rounded,
      cor: const Color(0xFF00BFFF),
      titulo: 'Seus EPIs chegaram — falta confirmar o recebimento',
      mensagem: 'Enquanto não confirmar, novas requisições ficam bloqueadas.',
      acao: SnBotao.primario('Confirmar agora',
          icone: Icons.verified_rounded,
          cor: const Color(0xFF00BFFF),
          onTap: () => Get.to(() => ConfirmarRecebimentoScreen(
                requisicaoId: aguardando['id'] as int,
                epis: episDaRequisicao(aguardando),
              ))),
    ));
  } else if (c.requisicaoPendente != null) {
    avisos.add(const SnAviso(
      icone: Icons.hourglass_top_rounded,
      cor: SnColors.amber,
      titulo: 'Requisição enviada',
      mensagem: 'Aguardando a aprovação do gestor de segurança.',
    ));
  }
  final pend = devolucoes.where((d) => d['status'] == 'pendente').toList();
  if (pend.isNotEmpty) {
    avisos.add(SnAviso(
      icone: Icons.assignment_return_rounded,
      cor: const Color(0xFFFF8A3D),
      titulo: 'Devoluções aguardando aprovação',
      itens: pend.map((d) => (d['epi_nome'] ?? '').toString()).where((s) => s.isNotEmpty).toList(),
    ));
  }
  final dev = devolucoes.where((d) => d['status'] == 'recusada').toList();
  if (dev.isNotEmpty) {
    avisos.add(SnAviso(
      icone: Icons.warning_amber_rounded,
      cor: SnColors.red,
      titulo: 'EPIs pendentes de devolução',
      itens: dev.map((d) {
        final obs = (d['observacao_gestor'] ?? '').toString();
        return obs.isEmpty ? '${d['epi_nome']}' : '${d['epi_nome']} — $obs';
      }).toList(),
    ));
  }
  return avisos;
}

/// "Como funciona" — o caminho de uma requisição, em 4 passos.
class FluxoEpiDesk extends StatelessWidget {
  const FluxoEpiDesk({super.key});

  @override
  Widget build(BuildContext context) {
    const passos = [
      (Icons.add_circle_outline_rounded, 'Você solicita', 'Escolhe os EPIs, tamanhos e quantidades.', SnColors.amber),
      (Icons.fact_check_outlined, 'Gestor aprova', 'O gestor de segurança confere e libera.', SnColors.blue),
      (Icons.draw_outlined, 'Você confirma', 'Recebeu? Tira a foto e assina no app.', Color(0xFF00BFFF)),
      (Icons.verified_outlined, 'Gestor valida', 'Fica a ficha em PDF no seu histórico.', SnColors.brand),
    ];
    return Column(children: [
      for (int i = 0; i < passos.length; i++)
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Column(children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: passos[i].$4.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                  border: Border.all(color: passos[i].$4.withValues(alpha: 0.35)),
                ),
                child: Icon(passos[i].$1, size: 15, color: passos[i].$4),
              ),
              if (i < passos.length - 1)
                Expanded(
                  child: Container(
                    width: 1.5,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [passos[i].$4.withValues(alpha: 0.4), passos[i + 1].$4.withValues(alpha: 0.4)],
                      ),
                    ),
                  ),
                ),
            ]),
            const SizedBox(width: SnSpace.x3),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(passos[i].$2,
                      style: const TextStyle(color: SnColors.text, fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(passos[i].$3, style: SnText.muted.copyWith(fontSize: 12)),
                ]),
              ),
            ),
          ]),
        ),
    ]);
  }
}
