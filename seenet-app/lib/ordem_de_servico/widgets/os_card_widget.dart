import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/ordem_servico_model.dart';
import 'os_cliente_info.dart';
import 'package:intl/intl.dart';

class OSCardWidget extends StatelessWidget {
  final OrdemServico os;
  final VoidCallback onTap;

  const OSCardWidget({
    super.key,
    required this.os,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF232323),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: os.corPrioridade.withOpacity(0.3),
            width: 2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // HEADER: Número da OS + Prioridade
            Row(
              children: [
                // O número da OS do IXC é comprido (ex. #20261105153729628048)
                // e empurrava o selo de prioridade pra fora do card em tela de
                // celular. Ele encolhe pra caber; o selo fica sempre inteiro.
                Expanded(
                  child: Row(
                    children: [
                      Icon(os.iconeStatus, color: os.corPrioridade, size: 20),
                      const SizedBox(width: 8),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'OS #${os.numeroOs}',
                            maxLines: 1,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: os.corPrioridade.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: os.corPrioridade, width: 1),
                  ),
                  child: Text(
                    os.prioridade.toUpperCase(),
                    style: TextStyle(
                      color: os.corPrioridade,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 12),

            // RETIRADA (assunto 90): o técnico vai BUSCAR equipamento, não
            // instalar. Mesmo padrão dos badges REABERTA/ESTRUTURA que já
            // existem aqui — só muda a cor (roxo, ver OrdemServico.corRetirada).
            if (os.isRetirada) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: OrdemServico.corRetirada.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: OrdemServico.corRetirada.withOpacity(0.5)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.keyboard_return_rounded,
                        color: OrdemServico.corRetirada, size: 13),
                    SizedBox(width: 5),
                    Text('RETIRADA',
                        style: TextStyle(
                            color: OrdemServico.corRetirada,
                            fontSize: 11,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ],

            // REABERTA (admin reabriu a OS direto no IXC)
            if (os.status == 'reaberta') ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.orange.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.orange.withOpacity(0.5)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_open_rounded, color: Colors.orange, size: 13),
                    SizedBox(width: 5),
                    Text('REABERTA',
                        style: TextStyle(
                            color: Colors.orange,
                            fontSize: 11,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ],

            // ASSUNTO + CLIENTE/ESTRUTURA
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      os.tipoOs == 'E' ? Icons.cell_tower : Icons.build_outlined,
                      color: Colors.white70,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        os.tipoServico.toUpperCase(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(
                      os.tipoOs == 'E' ? Icons.router : Icons.person_outline,
                      color: Colors.white54,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        os.tipoOs == 'E'
                            ? (os.nomeEstrutura ?? 'Estrutura #${os.idEstrutura}')
                            : os.clienteNome,
                        style: const TextStyle(color: Colors.white60, fontSize: 13),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // Copiar nome do cliente
                    if (os.tipoOs != 'E')
                      GestureDetector(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: os.clienteNome));
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                            content: Text('Cliente copiado'),
                            backgroundColor: Color(0xFF00FF88),
                            duration: Duration(seconds: 1),
                          ));
                        },
                        child: const Padding(
                          padding: EdgeInsets.only(left: 6),
                          child: Icon(Icons.copy_rounded, color: Colors.white38, size: 15),
                        ),
                      ),
                    if (os.tipoOs == 'E')
                      Container(
                        margin: const EdgeInsets.only(left: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.blueAccent.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.blueAccent.withOpacity(0.5)),
                        ),
                        child: const Text(
                          'ESTRUTURA',
                          style: TextStyle(
                            color: Colors.blueAccent,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),

            // 🔒 Cliente bloqueado: em destaque, pro técnico ver antes de sair.
            if (os.tipoOs != 'E')
              AvisoClienteBloqueado(os: os, margem: const EdgeInsets.only(top: 10)),

            // MENSAGEM DO CHAMADO (o que o atendente/IXC pediu pra fazer) — vem
            // direto da OS no IXC. Antes só aparecia dentro do IXC; o técnico
            // não tinha como ver "o que fazer" sem abrir o sistema deles.
            if (os.observacoes != null && os.observacoes!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.amber.withOpacity(0.3)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline_rounded, color: Colors.amber.shade400, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        os.observacoes!.trim(),
                        style: const TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.3),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // DADOS DO CLIENTE (login/senha copiáveis, plano, CTO, endereço
            // completo, Limpar MAC) — mesmo bloco usado na etapa de Localização.
            if (os.tipoOs != 'E') ...[
              const SizedBox(height: 8),
              OSClienteInfo(os: os),
            ],

            const SizedBox(height: 12),

            // BADGE TIPO + DATA
            Row(
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF00FF88).withOpacity(0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      os.tipoServico.toUpperCase(),
                      style: const TextStyle(
                        color: Color(0xFF00FF88),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  os.dataAbertura != null
                      ? DateFormat('dd/MM/yy HH:mm').format(os.dataAbertura!)
                      : 'Sem data',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ],
            ),

            // TIMER EM EXECUÇÃO
            if (os.status == 'em_execucao' && os.dataInicio != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.orange.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.orange.withOpacity(0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.timer, color: Colors.orange, size: 16),
                    const SizedBox(width: 8),
                    Text(
                      'Em execução há ${_calcularTempo(os.dataInicio!)}',
                      style: const TextStyle(color: Colors.orange, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],

            // DURAÇÃO CONCLUÍDA
            if (os.status == 'concluida' && os.dataInicio != null && os.dataFim != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF00FF88).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle, color: Color(0xFF00FF88), size: 16),
                    const SizedBox(width: 8),
                    Text(
                      'Concluída em ${_calcularDuracao(os.dataInicio!, os.dataFim!)}',
                      style: const TextStyle(color: Color(0xFF00FF88), fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _calcularTempo(DateTime inicio) {
    final duracao = DateTime.now().difference(inicio);
    if (duracao.inHours > 0) return '${duracao.inHours}h ${duracao.inMinutes % 60}min';
    return '${duracao.inMinutes}min';
  }

  String _calcularDuracao(DateTime inicio, DateTime fim) {
    final duracao = fim.difference(inicio);
    if (duracao.inHours > 0) return '${duracao.inHours}h ${duracao.inMinutes % 60}min';
    return '${duracao.inMinutes}min';
  }
}