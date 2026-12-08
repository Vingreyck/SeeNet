// lib/ordem_de_servico/screens/executar_os_wizard_screen.dart — REDESIGN
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:path_provider/path_provider.dart';
import 'dart:io' if (dart.library.html) '../../utils/io_stub.dart';
import 'dart:typed_data';
import '../../services/connectivity_service.dart';
import '../../services/sync_manager.dart';
import '../../services/tracking_service.dart';
import '../../services/estoque_service.dart';
import 'dart:convert';
import '../../controllers/ordem_servico_controller.dart';
import '../../controllers/usuario_controller.dart';
import '../../services/ordem_servico_service.dart';
import '../../models/ordem_servico_model.dart';
import '../widgets/localizacao_widget.dart';
import '../widgets/qr_scanner_widget.dart';
import 'package:get_storage/get_storage.dart';
import '../widgets/anexos_widget.dart';
import '../widgets/historico_endereco_widget.dart';
import '../widgets/fachada_foto_widget.dart';
import '../widgets/os_cliente_info.dart';
import '../widgets/materiais_estoque_widget.dart';
import '../widgets/assinatura_widget.dart';
import '../widgets/campo_com_voz.dart';
import 'dart:async';
import 'apr_screen.dart';
import '../../design/sn_desktop.dart';

class ExecutarOSWizardScreen extends StatefulWidget {
  const ExecutarOSWizardScreen({super.key});

  @override
  State<ExecutarOSWizardScreen> createState() => _ExecutarOSWizardScreenState();
}

class _ExecutarOSWizardScreenState extends State<ExecutarOSWizardScreen>
    with WidgetsBindingObserver {
  final OrdemServicoController controller = Get.find<OrdemServicoController>();
  final OrdemServicoService _osService = OrdemServicoService();
  late OrdemServico os;

  // Carregando o rascunho do SERVIDOR (outro técnico reagendou/encaminhou com
  // dados). Enquanto true, mostra spinner — as etapas só nascem depois que os
  // dados iniciais (fotos/itens/assinatura) estão prontos (o IndexedStack cria
  // os widgets filhos no 1º build, então precisam já ter o valor certo).
  bool _carregandoRascunho = false;

  /// 🤖 Análise da OS (provável causa / o que verificar / o que levar).
  /// Carrega em segundo plano: se não vier, o card some e o resto da tela segue
  /// normal — nunca segura o atendimento.
  Map<String, dynamic>? _briefing;
  bool _carregandoBriefing = false;

  int _etapaAtual = 0;
  final int _totalEtapas = 8;

  final TextEditingController onuModeloController = TextEditingController();
  final TextEditingController onuSerialController = TextEditingController();
  final TextEditingController onuMacController = TextEditingController();
  final TextEditingController onuStatusController = TextEditingController();
  final TextEditingController onuSinalController = TextEditingController();
  final TextEditingController relatoProblemaController = TextEditingController();
  final TextEditingController relatoSolucaoController = TextEditingController();
  final TextEditingController materiaisController = TextEditingController();
  List<ItemOS> itensEstoque = [];
  final TextEditingController observacoesController = TextEditingController();

  double? latitude;
  double? longitude;
  double? latitudeFinal;  // ✅ localização capturada NA FINALIZAÇÃO (prova de conclusão no local)
  double? longitudeFinal;
  bool _capturandoFinal = false; // capturando a localização de finalização (botão único)
  List<AnexoComDescricao> fotosAnexadas = [];
  Uint8List? assinaturaBytes;
  bool osIniciada = false;
  String statusAtual = 'pendente';
  /// Admins que vão acompanhar este atendimento.
  ///
  /// Virou LISTA: o técnico pode marcar mais de um, e todos recebem as
  /// notificações e enxergam a OS na tela de Acompanhamento. O primeiro da
  /// lista continua sendo o "principal" (é o que o backend grava na coluna
  /// antiga `admin_responsavel_id`).
  List<int> adminsSelecionadosIds = [];
  List<String> adminsSelecionadosNomes = [];

  /// Derivados da lista, pra não existir duas fontes de verdade que possam
  /// discordar. O resto da tela (snackbar, guarda do "já escolheu?") continua
  /// lendo por aqui, igual antes de virar lista.
  int? get adminSelecionadoId =>
      adminsSelecionadosIds.isEmpty ? null : adminsSelecionadosIds.first;
  String? get adminSelecionadoNome =>
      adminsSelecionadosNomes.isEmpty ? null : adminsSelecionadosNomes.first;

  /// "Fulano", "Fulano e Ciclano", "Fulano e mais 2" — pro aviso na tela.
  String get _adminsResumo {
    if (adminsSelecionadosNomes.isEmpty) return 'Ninguém';
    if (adminsSelecionadosNomes.length == 1) return adminsSelecionadosNomes.first;
    if (adminsSelecionadosNomes.length == 2) {
      return '${adminsSelecionadosNomes[0]} e ${adminsSelecionadosNomes[1]}';
    }
    return '${adminsSelecionadosNomes.first} e mais ${adminsSelecionadosNomes.length - 1}';
  }

  bool _isLoading = false;

  // ── 📦 Devolução (só OS de retirada) ────────────────────────────────────
  final EstoqueService _estoqueService = EstoqueService();
  List<ComodatoAtivo> _comodatos = [];
  List<Map<String, dynamic>> _lojas = [];
  bool _carregandoComodatos = false;
  String? _lojaDestinoId;
  String? _lojaDestinoNome;
  final Set<String> _devolvendo = {};   // movimentos em voo (trava o botão)
  /// "descrição|loja" do que JÁ foi devolvido nesta OS. Guardado no progresso
  /// porque a devolução é IRREVERSÍVEL no IXC: se o técnico fechar e reabrir,
  /// ele precisa ver o que já recolheu pra não achar que perdeu o trabalho.
  final Set<String> _devolvidos = {};

  // ── FUNÇÕES INALTERADAS ──────────────────────────────────────

  @override
  void initState() {
    super.initState();
    os = Get.arguments as OrdemServico;
    WidgetsBinding.instance.addObserver(this); // salva progresso ao minimizar/fechar
    // Restaura fotos/assinatura/materiais AGORA (antes do 1º build) — o IndexedStack
    // cria os widgets no primeiro build, então precisam já ter o valor inicial.
    _restaurarBinarios();

    // Sem progresso LOCAL desta OS? Pode existir um rascunho no SERVIDOR (outro
    // técnico reagendou/encaminhou → o local foi limpo). Só nesse caso gastamos um
    // GET (com spinner) — pra OS nova/continuando no mesmo aparelho, usa o local.
    final temProgressoLocal =
        GetStorage().read('wizard_progress_${os.id}') != null;
    if (!temProgressoLocal && os.tipoOs != 'E') {
      _carregandoRascunho = true;
    }

    _carregarBriefing();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final osAtualizada = controller.ordensServico
          .firstWhereOrNull((o) => o.id == os.id);
      if (osAtualizada != null) {
        setState(() {
          os = osAtualizada;
          // ✅ Sincroniza statusAtual com o status real do banco
          if (os.status == 'em_deslocamento' && statusAtual == 'pendente') {
            statusAtual = 'em_deslocamento';
          } else if (os.status == 'em_execucao') {
            statusAtual = 'em_execucao';
            osIniciada = true;
            _etapaAtual = 1;
          }
        });
      }

      // Carrega o rascunho do servidor ANTES de tudo (se aplicável), pra os
      // widgets filhos nascerem já com fotos/itens/assinatura corretos.
      if (_carregandoRascunho) {
        await _carregarRascunhoServidor();
      } else {
        _restaurarProgresso();
        // OS reaberta/reagendada que continua no MESMO aparelho: o progresso
        // local pode não ter os itens que já foram pro IXC na finalização
        // anterior — busca lá também (só preenche se a lista estiver vazia).
        await _carregarMateriaisDoIXC();
      }

      // Comodatos do contrato do cliente — só faz sentido em retirada, e só
      // DEPOIS do restore (senão sobrescreveria a loja já escolhida).
      // Fire-and-forget: se a rede falhar, o resto do atendimento segue.
      if (os.isRetirada) _carregarDevolucao();

      if (os.status == 'em_execucao' && _exigeApr) {
        // ✅ APR já concluída nesta OS → NÃO re-força ao reabrir; volta pro
        // passo do wizard onde parou. Mesma checagem da chegada ao local (as
        // duas usam `_aprJaPreenchida`) — quando cada caminho tinha a sua, um
        // deles ficou sem checar nada e a OS reaberta pedia APR de novo.
        final aprOk = await _aprJaPreenchida();
        if (!aprOk && mounted) {
          final resultado = await Navigator.push<bool>(
              context, MaterialPageRoute(builder: (_) => AprScreen(os: os)));
          if (resultado == true && mounted) {
            GetStorage().write(_aprMarcaKey, true);
            setState(() { _etapaAtual = 1; });
          }
        }
      }

      if (os.status == 'pendente' || os.status == 'reaberta') {
        await controller.carregarAdmins();
        if (mounted) await _selecionarAdmin();
      }
    });

    if (os.status == 'em_execucao') {
      osIniciada = true;
      _etapaAtual = 1;
    } else if (os.status == 'em_deslocamento') {
      osIniciada = false;
      _etapaAtual = 0;
      statusAtual = 'em_deslocamento';
    } else {
      osIniciada = false;
      _etapaAtual = 0;
      statusAtual = 'pendente';
    }

    if (os.latitude != null && os.longitude != null) {
      latitude = os.latitude;
      longitude = os.longitude;
    }
  }

  @override
  void dispose() {
    onuModeloController.dispose();
    onuSerialController.dispose();
    onuMacController.dispose();
    onuStatusController.dispose();
    onuSinalController.dispose();
    relatoProblemaController.dispose();
    relatoSolucaoController.dispose();
    materiaisController.dispose();
    observacoesController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // ✅ Salva o progresso quando o app vai pro fundo (minimizar/fechar/trocar de app)
  // — assim o técnico NÃO perde MAC/serial/relato se sair no meio da OS.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _salvarProgresso();
    }
    super.didChangeAppLifecycleState(state);
  }

  // APR obrigatória só para estes assuntos (MESMA regra do backend em finalizarExecucao).
  // Nos demais assuntos a OS segue normal, sem passar pela tela da APR.
  static const Set<String> _assuntosComApr = {'60', '4', '32'};

  // Admin escolhe, por técnico, se ele faz APR (Usuários → Editar). Quem não
  // faz nunca vê essa tela, mesmo em OS de assunto que normalmente exige.
  bool get _tecnicoFazApr =>
      Get.find<UsuarioController>().usuarioLogado.value?.fazApr ?? true;
  bool get _exigeApr => _assuntosComApr.contains(os.idAssunto) && _tecnicoFazApr;

  /// Marca local de "APR concluída". Leva o id do TÉCNICO na chave: num
  /// aparelho compartilhado, a marca de um não pode fazer o outro pular a APR
  /// dele (o servidor já é por técnico; a chave só por OS abriria essa brecha).
  String get _aprMarcaKey {
    final uid = Get.find<UsuarioController>().usuarioLogado.value?.id;
    return 'apr_concluido_${os.id}_$uid';
  }

  /// A APR desta OS JÁ foi preenchida POR ESTE TÉCNICO?
  ///
  /// Duas fontes, porque uma sozinha não cobre tudo:
  ///  • marca local — cobre APR concluída OFFLINE, que ainda não subiu;
  ///  • servidor (`/apr/status`) — cobre outro aparelho e a OS REABERTA: as
  ///    `respostas_apr` ficam salvas pra sempre, então quem já respondeu antes
  ///    de finalizar não responde de novo. O servidor filtra por técnico, então
  ///    numa OS ENCAMINHADA o técnico que recebeu faz a APR DELE.
  ///
  /// `verificarAPR` devolve true quando dá erro de rede — de propósito: sem
  /// sinal, é melhor não re-obrigar do que travar o atendimento.
  Future<bool> _aprJaPreenchida() async {
    final s = GetStorage();
    // Chave antiga (só por OS): honrada como fallback pra não pedir APR de novo
    // numa OS que já estava em andamento quando esta versão subiu.
    if (s.read(_aprMarcaKey) == true ||
        s.read('apr_concluido_${os.id}') == true) return true;
    return controller.verificarAPR(os.id);
  }

  String _getNomeEtapa(int etapa) {
    switch (etapa) {
      case 0: return 'Localização';
      case 1: return 'Fotos';
      // Numa retirada não se instala nada — a etapa 2 vira o recolhimento.
      case 2: return os.isRetirada ? 'Devolução' : 'Dados ONU';
      case 3: return 'Relatos';
      case 4: return 'Materiais';
      case 5: return 'Observações';
      case 6: return 'Assinatura';
      case 7: return 'Revisão';
      default: return '';
    }
  }

  /// Busca a análise da OS sem segurar a tela. Falha em silêncio de propósito:
  /// backend antigo (rota não existe), sem sinal de internet ou IA fora do ar
  /// resultam em card ausente, não em erro na cara do técnico.
  Future<void> _carregarBriefing() async {
    if (!mounted) return;
    setState(() => _carregandoBriefing = true);
    final b = await OrdemServicoService().buscarBriefing(os.id);
    if (!mounted) return;
    setState(() {
      _briefing = b;
      _carregandoBriefing = false;
    });
  }

  /// Card da análise. Duas partes, e a distinção importa:
  ///  • ALERTAS  → calculados por regra no servidor (sinal, offline, retorno).
  ///               São FATOS: aparecem mesmo se a IA estiver fora do ar.
  ///  • O resto  → texto escrito pela IA em cima desses fatos.
  /// Quando não há IA, o rodapé diz isso — o técnico precisa saber se está
  /// lendo uma sugestão ou só os dados crus.
  Widget _buildBriefing() {
    if (_carregandoBriefing) {
      return Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.blue.withOpacity(0.06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.blue.withOpacity(0.2)),
        ),
        child: Row(children: [
          const SizedBox(
            width: 14, height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF64B5F6)),
          ),
          const SizedBox(width: 10),
          Text('Analisando a OS...',
              style: TextStyle(color: Colors.blue.shade200, fontSize: 12)),
        ]),
      );
    }

    final b = _briefing;
    if (b == null) return const SizedBox.shrink();

    final alertas = (b['alertas'] as List?)?.whereType<String>().toList() ?? [];
    final verificar = (b['verificar'] as List?)?.whereType<String>().toList() ?? [];
    final levar = (b['levar'] as List?)?.whereType<String>().toList() ?? [];
    final causa = b['causa_provavel'] as String?;
    final atencao = b['atencao'] as String?;
    final comIa = b['com_ia'] == true;

    // Nada útil? Não ocupa espaço na tela.
    if (alertas.isEmpty && verificar.isEmpty && levar.isEmpty && causa == null) {
      return const SizedBox.shrink();
    }

    // A cor do card segue a GRAVIDADE do sinal — o técnico bate o olho e já
    // sabe se tem algo sério antes de ler.
    final nivel = (b['sinal'] as Map?)?['nivel'] as String?;
    final Color cor = switch (nivel) {
      'critico' => Colors.red.shade300,
      'atencao' => const Color(0xFFFFB800),
      _ => const Color(0xFF64B5F6),
    };

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cor.withOpacity(0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cor.withOpacity(0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.auto_awesome_rounded, color: cor, size: 18),
            const SizedBox(width: 8),
            Text('Análise da OS',
                style: TextStyle(color: cor, fontSize: 12, fontWeight: FontWeight.bold)),
          ]),

          if (alertas.isNotEmpty) ...[
            const SizedBox(height: 10),
            ...alertas.map((a) => Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('• ', style: TextStyle(color: cor, fontSize: 13)),
                    Expanded(
                      child: Text(a,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13, height: 1.35)),
                    ),
                  ]),
                )),
          ],

          _buildHistoricoSinal(b['historico_sinal'], cor),

          if (causa != null) ...[
            const SizedBox(height: 10),
            // "PROVÁVEL CAUSA" só faz sentido quando há defeito. Numa
            // instalação/transferência ou retirada não existe causa a apurar —
            // rotular assim daria a entender que algo está errado.
            _tituloBriefing(switch (b['natureza']) {
              'instalacao' => 'O QUE ESTE SERVIÇO ENVOLVE',
              'retirada' => 'O QUE RECOLHER',
              _ => 'PROVÁVEL CAUSA',
            }),
            const SizedBox(height: 3),
            Text(causa,
                style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.35)),
          ],

          if (verificar.isNotEmpty) ...[
            const SizedBox(height: 10),
            _tituloBriefing(b['natureza'] == 'diagnostico'
                ? 'VERIFIQUE NESTA ORDEM'
                : 'PASSO A PASSO'),
            const SizedBox(height: 3),
            ...verificar.asMap().entries.map((e) => Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${e.key + 1}. ',
                        style: TextStyle(
                            color: cor, fontSize: 13, fontWeight: FontWeight.bold)),
                    Expanded(
                      child: Text(e.value,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13, height: 1.35)),
                    ),
                  ]),
                )),
          ],

          if (levar.isNotEmpty) ...[
            const SizedBox(height: 10),
            _tituloBriefing('LEVE'),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: levar
                  .map((l) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: cor.withOpacity(0.14),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(l,
                            style: const TextStyle(color: Colors.white, fontSize: 12)),
                      ))
                  .toList(),
            ),
          ],

          if (atencao != null) ...[
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.priority_high_rounded, color: cor, size: 15),
              const SizedBox(width: 5),
              Expanded(
                child: Text(atencao,
                    style: TextStyle(
                        color: cor, fontSize: 12, fontWeight: FontWeight.w600, height: 1.3)),
              ),
            ]),
          ],

          if (!comIa) ...[
            const SizedBox(height: 8),
            Text('Sugestão automática indisponível — acima estão só os dados do sistema.',
                style: TextStyle(color: Colors.white38, fontSize: 11, height: 1.3)),
          ],
        ],
      ),
    );
  }

  /// 📈 Histórico do sinal da ONU nos últimos dias, vindo do IXC (~8 medições
  /// por dia). O texto do veredito já está nos alertas; aqui entra o desenho,
  /// porque ver a linha caindo comunica em 1 segundo o que a frase leva 3.
  Widget _buildHistoricoSinal(dynamic h, Color cor) {
    if (h is! Map) return const SizedBox.shrink();

    final serie = (h['serie'] as List?)
            ?.map((e) => (e is Map ? (e['v'] as num?)?.toDouble() : null))
            .whereType<double>()
            .toList() ??
        [];
    // Com menos de 3 pontos não há forma pra mostrar — o texto do alerta basta.
    if (serie.length < 3) return const SizedBox.shrink();

    final melhor = (h['melhor'] as num?)?.toDouble();
    final pior = (h['pior'] as num?)?.toDouble();
    final perda = (h['perda'] as num?)?.toDouble() ?? 0;
    final dias = h['dias'] ?? 0;
    final comportamento = h['comportamento'] as String?;

    // A cor do gráfico segue o COMPORTAMENTO, não o valor atual: um sinal ainda
    // dentro da faixa mas caindo rápido precisa chamar atenção.
    final corGrafico = switch (comportamento) {
      'degradando' => Colors.red.shade300,
      'instavel' => const Color(0xFFFFB800),
      'ruim_estavel' => const Color(0xFFFFB800),
      _ => const Color(0xFF00FF88),
    };

    String fmt(double? v) =>
        v == null ? '—' : '${v.toStringAsFixed(1).replaceAll('.', ',')}';

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _tituloBriefing('SINAL NOS ÚLTIMOS $dias ${dias == 1 ? 'DIA' : 'DIAS'}'),
          const SizedBox(height: 6),
          SizedBox(
            height: 42,
            width: double.infinity,
            child: CustomPaint(painter: _SparklineSinal(serie, corGrafico)),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  'melhor ${fmt(melhor)}  ·  pior ${fmt(pior)}'
                  '${perda > 0.5 ? '  ·  perdeu ${fmt(perda)} dB' : ''}'
                  '  ·  ${h['pontos']} medições',
                  style: const TextStyle(color: Colors.white38, fontSize: 11),
                ),
              ),
              // O gráfico mostra a TENDÊNCIA; quem quer conferir leitura por
              // leitura (como na tela do IXC) abre aqui.
              InkWell(
                onTap: _abrirHistoricoSinal,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.list_alt_rounded, color: corGrafico, size: 13),
                    const SizedBox(width: 3),
                    Text('ver leituras',
                        style: TextStyle(
                            color: corGrafico, fontSize: 11, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Abre a tabela completa de leituras do sinal (RX, TX, temperatura,
  /// voltagem, data), buscada sob demanda — não vem junto do briefing.
  Future<void> _abrirHistoricoSinal() async {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _HistoricoSinalSheet(osId: os.id),
    );
  }

  Widget _tituloBriefing(String texto) => Text(
        texto,
        style: const TextStyle(
            color: Colors.white38, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 0.5),
      );

  Widget _buildEtapaLocalizacao() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTituloEtapa(icone: Icons.location_on_rounded, titulo: 'Localização', descricao: 'Confirme ou capture a localização do atendimento'),
          const SizedBox(height: 20),
          // 🔒 Cliente bloqueado — antes de "Iniciar deslocamento".
          if (os.tipoOs != 'E')
            AvisoClienteBloqueado(os: os, margem: const EdgeInsets.only(bottom: 16)),
          // Mensagem do chamado (o que fazer) — vem direto da OS no IXC.
          // Primeira coisa que o técnico precisa ler ao abrir a OS.
          if (os.observacoes != null && os.observacoes!.trim().isNotEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.amber.withOpacity(0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.amber.withOpacity(0.3)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline_rounded, color: Colors.amber.shade400, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('O que fazer',
                            style: TextStyle(
                                color: Colors.amber.shade400,
                                fontSize: 12,
                                fontWeight: FontWeight.bold)),
                        const SizedBox(height: 4),
                        Text(
                          os.observacoes!.trim(),
                          style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          // 🤖 Análise da OS — logo abaixo do pedido do atendente, porque é a
          // leitura dele que o briefing complementa.
          _buildBriefing(),
          // Mesmos dados do OS card (login/senha copiáveis, plano, CTO, endereço
          // completo, Limpar MAC).
          _buildCard(
              child: OSClienteInfo(
                  os: os,
                  mostrarNome: true,
                  permitirEditarEndereco: true,
                  detalharSinal: true)),
          // Atalhos: WhatsApp + Ligar + abrir a localização no Google Maps.
          if (_temTelefone || _temEndereco) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                if (_temTelefone) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _abrirWhatsapp(os.clienteTelefone!),
                      icon: const Icon(Icons.chat_rounded, size: 18),
                      label: const Text('WhatsApp',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF25D366),
                        side: const BorderSide(color: Color(0xFF25D366)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _ligarCliente(os.clienteTelefone!),
                      icon: const Icon(Icons.phone_rounded, size: 18),
                      label: const Text('Ligar',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF00FF88),
                        side: const BorderSide(color: Color(0xFF00FF88)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ],
                if (_temTelefone && _temEndereco) const SizedBox(width: 8),
                if (_temEndereco)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _abrirMapa(os.clienteEndereco!),
                      icon: const Icon(Icons.map_rounded, size: 18),
                      label: const Text('Mapa',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF3B9EFF),
                        side: const BorderSide(color: Color(0xFF3B9EFF)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          HistoricoEnderecoWidget(osId: os.id),
          const SizedBox(height: 12),
          // Aqui é SÓ VISUALIZAR a foto da fachada (ajuda a achar a casa). Tirar a
          // foto fica no passo "Fotos", que só aparece depois de "Cheguei ao Local".
          FachadaFotoWidget(osId: os.id, podeCapturar: false),
          const SizedBox(height: 12),
          _buildCard(child: LocalizacaoWidget(
            onLocalizacaoCapturada: (lat, lng) {
              setState(() { latitude = lat; longitude = lng; });
            },
            latitudeInicial: latitude,
            longitudeInicial: longitude,
          )),
        ],
      ),
    );
  }

  Widget _buildEtapaAnexos() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTituloEtapa(icone: Icons.camera_alt_rounded, titulo: 'Fotos do Local', descricao: 'Tire fotos do roteador, ONU, local e equipamentos'),
          const SizedBox(height: 20),
          // Foto da FACHADA (frente da casa) — agora aqui, pois o técnico já chegou
          // ao local. Fica registrada pro próximo que pegar este cliente achar a casa.
          FachadaFotoWidget(osId: os.id, podeCapturar: true),
          const SizedBox(height: 12),
          _buildCard(child: AnexosWidget(
            anexosIniciais: fotosAnexadas,
            onAnexosAlterados: (anexos) {
              setState(() { fotosAnexadas = anexos; });
              _salvarProgresso();
            },
          )),
        ],
      ),
    );
  }

  Widget _buildEtapaDadosONU() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTituloEtapa(icone: Icons.router_rounded, titulo: 'Dados da ONU', descricao: 'Informações técnicas do equipamento (opcional)'),
          const SizedBox(height: 20),
          _buildCard(child: Column(
            children: [
              CampoComVoz(controller: onuModeloController, label: 'Modelo da ONU', hint: 'Ex: AN5506-04-F'),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: CampoComVoz(controller: onuSerialController, label: 'Serial da ONU', hint: 'Ex: HWTC12345678')),
                  const SizedBox(width: 10),
                  Tooltip(
                    message: 'Escanear QR code ou código de barras',
                    child: GestureDetector(
                      onTap: _abrirScanner,
                      child: Container(
                        height: 52, width: 52,
                        decoration: BoxDecoration(
                          color: const Color(0xFF00FF88).withOpacity(0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF00FF88).withOpacity(0.4)),
                        ),
                        child: const Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF00FF88), size: 24),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              CampoComVoz(controller: onuMacController, label: 'MAC da ONU', hint: 'Ex: 6E:9F:4A:...'),
              const SizedBox(height: 14),
              CampoComVoz(controller: onuStatusController, label: 'Status', hint: 'Ex: Online'),
              const SizedBox(height: 14),
              _buildTextField(controller: onuSinalController, label: 'Sinal Óptico (dBm)', hint: 'Ex: -24.5',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true)),
            ],
          )),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════
  // 📦 ETAPA DEVOLUÇÃO (só em OS de RETIRADA)
  //
  // Substitui "Dados da ONU" — numa retirada não se instala nada, se RECOLHE.
  // Puxa os comodatos ATIVOS do contrato do cliente (pelo login da OS), o
  // técnico escolhe a loja de destino e devolve.
  //
  // A baixa e a entrada no estoque são a MESMA chamada no IXC
  // (`baixar_comodato_23069`): o patrimônio sai do contrato do cliente
  // (situação 4 → 7) e entra no almoxarifado escolhido. Não há duas etapas.
  // ═══════════════════════════════════════════════════════════════════

  /// Recupera a loja escolhida e o que já foi devolvido.
  ///
  /// Progresso gravado por versão anterior do app não tem esses campos — daí
  /// os `?? `. Sem isso, reabrir uma OS de retirada perderia o registro do
  /// que já foi recolhido (e a devolução no IXC não tem como ser desfeita).
  void _restaurarDevolucao(Map dados) {
    _lojaDestinoId = dados['lojaDestinoId'] as String?;
    _lojaDestinoNome = dados['lojaDestinoNome'] as String?;
    final feitos = (dados['devolvidos'] as List?) ?? const [];
    _devolvidos
      ..clear()
      ..addAll(feitos.map((e) => e.toString()));
  }

  Future<void> _carregarDevolucao() async {
    if (!os.isRetirada) return;
    final idExterno = os.idExterno;
    if (idExterno == null || idExterno.isEmpty) {
      setState(() => _carregandoComodatos = false);
      return;
    }

    setState(() => _carregandoComodatos = true);

    // As duas em paralelo: a lista de lojas não depende dos comodatos.
    final resultados = await Future.wait([
      _estoqueService.buscarComodatoAtivoOS(idExterno),
      _estoqueService.buscarAlmoxarifados(),
    ]);

    if (!mounted) return;
    setState(() {
      _comodatos = resultados[0] as List<ComodatoAtivo>;
      _lojas = resultados[1] as List<Map<String, dynamic>>;
      _carregandoComodatos = false;
    });
  }

  Future<void> _devolverComodato(ComodatoAtivo c) async {
    if (_lojaDestinoId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Escolha primeiro a loja de destino'),
        backgroundColor: Colors.orange,
      ));
      return;
    }

    setState(() => _devolvendo.add(c.idMovimento));

    final res = await _estoqueService.devolverComodato(
      c.idMovimento,
      almoxarifadoId: _lojaDestinoId,
      almoxarifadoNome: _lojaDestinoNome,
    );

    if (!mounted) return;
    setState(() {
      _devolvendo.remove(c.idMovimento);
      if (res['success'] == true) {
        // Sai da lista de pendentes e entra na de devolvidos — o técnico
        // precisa ver o que JÁ recolheu (a OS pode ter vários equipamentos).
        _comodatos.removeWhere((x) => x.idMovimento == c.idMovimento);
        _devolvidos.add('${c.descricao}|$_lojaDestinoNome');
      }
    });
    _salvarProgresso();

    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(res['success'] == true
          ? '✅ ${c.descricao} devolvido para $_lojaDestinoNome'
          : '❌ ${res['message']}'),
      backgroundColor:
          res['success'] == true ? const Color(0xFF00FF88) : Colors.red,
    ));
  }

  Widget _buildEtapaDevolucao() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTituloEtapa(
            icone: Icons.assignment_return_rounded,
            titulo: 'Devolução',
            descricao: 'Equipamentos em comodato no contrato deste cliente',
          ),
          const SizedBox(height: 20),

          if (_carregandoComodatos)
            _buildCard(child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator(
                  color: Color(0xFF00FF88), strokeWidth: 2)),
            ))
          else ...[
            _buildSeletorLoja(),
            const SizedBox(height: 16),
            if (_comodatos.isEmpty && _devolvidos.isEmpty)
              _buildSemComodato()
            else ...[
              ..._comodatos.map(_buildCardComodato),
              if (_devolvidos.isNotEmpty) ...[
                const SizedBox(height: 8),
                ..._devolvidos.map(_buildCardDevolvido),
              ],
            ],
            const SizedBox(height: 12),
            Center(
              child: TextButton.icon(
                onPressed: _carregandoComodatos ? null : _carregarDevolucao,
                icon: const Icon(Icons.refresh_rounded,
                    size: 16, color: Colors.white38),
                label: const Text('Atualizar lista',
                    style: TextStyle(color: Colors.white38, fontSize: 12)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSeletorLoja() {
    return _buildCard(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.storefront_rounded, color: Color(0xFF00FF88), size: 18),
            SizedBox(width: 8),
            Text('Loja de destino',
                style: TextStyle(color: Colors.white, fontSize: 14,
                    fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 4),
        const Text('Para onde o equipamento recolhido vai',
            style: TextStyle(color: Colors.white38, fontSize: 11)),
        const SizedBox(height: 12),
        if (_lojas.isEmpty)
          const Text(
              '⚠️ Não consegui carregar as lojas. Confira a internet e toque '
              'em "Atualizar lista".',
              style: TextStyle(color: Colors.orange, fontSize: 12))
        else
          // DropdownMenu com filtro: são dezenas de almoxarifados; rolar a
          // lista inteira no celular é ruim (mesma escolha do dialog de EPI).
          DropdownMenu<String>(
            width: MediaQuery.of(context).size.width - 80,
            enableFilter: true,
            requestFocusOnTap: true,
            initialSelection: _lojaDestinoId,
            hintText: 'Toque e digite pra filtrar',
            textStyle: const TextStyle(color: Colors.white, fontSize: 13),
            menuStyle: const MenuStyle(
              backgroundColor: WidgetStatePropertyAll(Color(0xFF1F1F1F)),
            ),
            inputDecorationTheme: const InputDecorationTheme(
              filled: true,
              fillColor: Color(0xFF111111),
              hintStyle: TextStyle(color: Colors.white24, fontSize: 12),
              border: OutlineInputBorder(),
            ),
            onSelected: (v) {
              if (v == null) return;
              final loja = _lojas.firstWhere((l) => l['id'].toString() == v);
              setState(() {
                _lojaDestinoId = v;
                _lojaDestinoNome = (loja['descricao'] ?? '').toString();
              });
              _salvarProgresso();
            },
            dropdownMenuEntries: _lojas.map((l) => DropdownMenuEntry<String>(
              value: l['id'].toString(),
              label: '${l['id']} - ${l['descricao']}',
            )).toList(),
          ),
      ],
    ));
  }

  Widget _buildSemComodato() {
    return _buildCard(child: const Padding(
      padding: EdgeInsets.symmetric(vertical: 18),
      child: Column(
        children: [
          Icon(Icons.inbox_rounded, color: Colors.white24, size: 36),
          SizedBox(height: 10),
          Text('Nenhum comodato ativo neste contrato',
              style: TextStyle(color: Colors.white70, fontSize: 14,
                  fontWeight: FontWeight.w600)),
          SizedBox(height: 6),
          Text(
              'O cliente não tem equipamento da empresa registrado. Se ele '
              'entregar algo mesmo assim, anote nas Observações.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white38, fontSize: 11)),
        ],
      ),
    ));
  }

  Widget _buildCardComodato(ComodatoAtivo c) {
    final devolvendo = _devolvendo.contains(c.idMovimento);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1A),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.orange.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.router_rounded,
                    color: Colors.orange, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.descricao.isEmpty ? 'Equipamento' : c.descricao,
                        style: const TextStyle(color: Colors.white,
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    if (c.numeroSerie.isNotEmpty)
                      Text('Série: ${c.numeroSerie}',
                          style: const TextStyle(
                              color: Colors.white38, fontSize: 11)),
                    if (c.mac.isNotEmpty)
                      Text('MAC: ${c.mac}',
                          style: const TextStyle(
                              color: Colors.white38, fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: devolvendo ? null : () => _devolverComodato(c),
              icon: devolvendo
                  ? const SizedBox(width: 14, height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.black38))
                  : const Icon(Icons.assignment_return_rounded, size: 18),
              label: Text(devolvendo ? 'Devolvendo...' : 'Devolver'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00FF88),
                foregroundColor: Colors.black,
                disabledBackgroundColor: const Color(0xFF2A2A2A),
                disabledForegroundColor: Colors.white30,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCardDevolvido(String registro) {
    final partes = registro.split('|');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF00FF88).withOpacity(0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF00FF88).withOpacity(0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.check_circle_rounded,
              color: Color(0xFF00FF88), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(partes.first,
                    style: const TextStyle(color: Colors.white,
                        fontSize: 12, fontWeight: FontWeight.w600)),
                Text('Devolvido para ${partes.length > 1 ? partes[1] : "a loja"}',
                    style: const TextStyle(
                        color: Color(0xFF00FF88), fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _abrirScanner() async {
    final serial = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => QrScannerWidget(onSerialCapturado: (s) {})),
    );
    if (serial != null && serial.isNotEmpty && mounted) {
      setState(() => onuSerialController.text = serial);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('✅ Serial capturado: $serial'),
        backgroundColor: const Color(0xFF00FF88),
        duration: const Duration(seconds: 2),
      ));
    }
  }

  Widget _buildEtapaRelatos() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTituloEtapa(icone: Icons.description_rounded, titulo: 'Relatos', descricao: 'Descreva o problema e a solução aplicada'),
          const SizedBox(height: 20),
          _buildCard(child: Column(
            children: [
              CampoComVoz(controller: relatoProblemaController, label: 'Problema Identificado *', hint: 'Descreva o problema encontrado...', maxLines: 4, appendMode: true),
              const SizedBox(height: 14),
              CampoComVoz(controller: relatoSolucaoController, label: 'Solução Aplicada *', hint: 'Descreva a solução aplicada...', maxLines: 4, appendMode: true),
            ],
          )),
        ],
      ),
    );
  }

  Widget _buildEtapaMateriais() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTituloEtapa(icone: Icons.build_rounded, titulo: 'Materiais Utilizados', descricao: 'Selecione os materiais e equipamentos do estoque'),
          const SizedBox(height: 20),
          _buildCard(child: MateriaisEstoqueWidget(
            osIdExterno: os.idExterno ?? '',
            itensIniciais: itensEstoque,
            onItensAlterados: (itens) {
              setState(() {
                itensEstoque = itens;
                materiaisController.text = itens.map((i) =>
                '${i.produto.descricao} x${i.quantidade.toStringAsFixed(0)} (R\$${i.valorTotal.toStringAsFixed(2)})').join('\n');
              });
              _salvarProgresso();
            },
          )),
        ],
      ),
    );
  }

  Widget _buildEtapaObservacoes() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTituloEtapa(icone: Icons.notes_rounded, titulo: 'Observações', descricao: 'Informações adicionais sobre o atendimento'),
          const SizedBox(height: 20),
          _buildCard(child: CampoComVoz(
            controller: observacoesController,
            label: 'Observações',
            hint: 'Detalhes adicionais, dificuldades encontradas...',
            maxLines: 6,
            appendMode: true,
          )),
        ],
      ),
    );
  }

  Widget _buildEtapaAssinatura() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTituloEtapa(icone: Icons.draw_rounded, titulo: 'Assinatura do Cliente', descricao: 'Solicite a assinatura do cliente no campo abaixo'),
          const SizedBox(height: 20),
          _buildCard(child: AssinaturaWidget(
            assinaturaInicial: assinaturaBytes,
            onAssinaturaSalva: (assinatura) {
              setState(() { assinaturaBytes = assinatura; });
              _salvarProgresso();
            },
          )),
        ],
      ),
    );
  }

  Widget _buildEtapaRevisao() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTituloEtapa(icone: Icons.check_circle_rounded, titulo: 'Revisão Final', descricao: 'Confira todas as informações antes de finalizar'),
          const SizedBox(height: 20),
          _buildResumoCard(titulo: 'Localização', icone: Icons.location_on_rounded,
              conteudo: latitude != null ? 'Lat: ${latitude!.toStringAsFixed(6)}\nLng: ${longitude!.toStringAsFixed(6)}' : 'Não capturada', editarEtapa: 0),
          _buildResumoCard(titulo: 'Fotos', icone: Icons.camera_alt_rounded,
              conteudo: '${fotosAnexadas.length} foto(s) anexada(s)', editarEtapa: 1),
          if (os.isRetirada)
            _buildResumoCard(
                titulo: 'Devolução',
                icone: Icons.assignment_return_rounded,
                conteudo: _devolvidos.isEmpty
                    ? (_comodatos.isEmpty
                        ? 'Nenhum comodato neste contrato'
                        : '⚠️ ${_comodatos.length} equipamento(s) ainda NÃO devolvido(s)')
                    : '${_devolvidos.length} devolvido(s) para ${_lojaDestinoNome ?? "a loja"}'
                        '${_comodatos.isEmpty ? "" : " • ${_comodatos.length} pendente(s)"}',
                editarEtapa: 2)
          else if (onuModeloController.text.isNotEmpty)
            _buildResumoCard(titulo: 'Dados da ONU', icone: Icons.router_rounded,
                conteudo: 'Modelo: ${onuModeloController.text}', editarEtapa: 2),
          _buildResumoCard(titulo: 'Relatos', icone: Icons.description_rounded,
              conteudo: relatoProblemaController.text.length > 50
                  ? '${relatoProblemaController.text.substring(0, 50)}...'
                  : relatoProblemaController.text, editarEtapa: 3),
          _buildResumoCard(titulo: 'Materiais', icone: Icons.build_rounded,
              conteudo: itensEstoque.isNotEmpty
                  ? '${itensEstoque.length} item(ns) - R\$ ${itensEstoque.fold<double>(0, (s, i) => s + i.valorTotal).toStringAsFixed(2)}'
                  : 'Nenhum material adicionado', editarEtapa: 4),
          _buildResumoCard(titulo: 'Assinatura', icone: Icons.draw_rounded,
              conteudo: assinaturaBytes != null ? '✓ Confirmada' : '✗ Não assinada', editarEtapa: 6),
          const SizedBox(height: 20),
          // ✅ Localização de FINALIZAÇÃO: captura o GPS na hora de finalizar
          // (prova de que o técnico terminou no local do cliente). Auto-captura
          // ao abrir esta etapa se a permissão já estiver liberada.
          _buildTituloEtapa(icone: Icons.where_to_vote_rounded,
              titulo: 'Localização de finalização',
              descricao: 'Confirme onde você está terminando o atendimento'),
          const SizedBox(height: 12),
          _buildCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (latitudeFinal != null && longitudeFinal != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF00FF88).withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: const Color(0xFF00FF88).withOpacity(0.3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_rounded,
                            color: Color(0xFF00FF88), size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Localização capturada\n${latitudeFinal!.toStringAsFixed(6)}, ${longitudeFinal!.toStringAsFixed(6)}',
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Toque para capturar sua localização atual — obrigatório para finalizar.',
                      style: TextStyle(color: Colors.white54, fontSize: 13),
                    ),
                  ),
                ElevatedButton.icon(
                  onPressed:
                      _capturandoFinal ? null : _capturarLocalizacaoFinal,
                  icon: _capturandoFinal
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.black))
                      : Icon(
                          latitudeFinal != null
                              ? Icons.refresh_rounded
                              : Icons.my_location_rounded,
                          color: Colors.black,
                          size: 18),
                  label: Text(
                    latitudeFinal != null
                        ? 'Capturar novamente'
                        : 'Capturar localização',
                    style: const TextStyle(
                        color: Colors.black, fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00FF88),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Captura ÚNICA da localização de finalização (um toque, SEM auto-atualizar).
  // Obrigatória pra finalizar (prova de que o técnico terminou no local).
  Future<void> _capturarLocalizacaoFinal() async {
    setState(() => _capturandoFinal = true);
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          _mostrarErro('Permissão negada. Habilite nas configurações.');
        }
        await Geolocator.openAppSettings();
        return;
      }
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        if (mounted) _mostrarErro('Permissão de localização necessária.');
        return;
      }
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) _mostrarErro('GPS desativado. Ative o GPS.');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      if (mounted) {
        setState(() {
          latitudeFinal = pos.latitude;
          longitudeFinal = pos.longitude;
        });
      }
    } catch (_) {
      if (mounted) _mostrarErro('Não foi possível capturar a localização');
    } finally {
      if (mounted) setState(() => _capturandoFinal = false);
    }
  }

  // ✅ Salvar progresso do wizard no GetStorage
  void _salvarProgresso() {
    GetStorage().write('wizard_progress_${os.id}', {
      'etapa':         _etapaAtual,
      'statusAtual':   statusAtual,
      // `adminId`/`adminNome` continuam sendo gravados: é o que uma versão
      // ANTERIOR do app sabe ler, caso o técnico volte pra ela.
      'adminId':       adminSelecionadoId,
      'adminNome':     adminSelecionadoNome,
      'adminsIds':     adminsSelecionadosIds,
      'adminsNomes':   adminsSelecionadosNomes,
      'latitude':      latitude,   // ✅ persiste a localização capturada (não perde ao reabrir)
      'longitude':     longitude,
      'latitudeFinal':  latitudeFinal,
      'longitudeFinal': longitudeFinal,
      'onuModelo':     onuModeloController.text,
      'onuSerial':     onuSerialController.text,
      'onuMac':        onuMacController.text,
      'onuStatus':     onuStatusController.text,
      'onuSinal':      onuSinalController.text,
      'lojaDestinoId':   _lojaDestinoId,
      'lojaDestinoNome': _lojaDestinoNome,
      'devolvidos':      _devolvidos.toList(),
      'relatoProblema': relatoProblemaController.text,
      'relatoSolucao':  relatoSolucaoController.text,
      'materiais':     materiaisController.text,
      'observacoes':   observacoesController.text,
      // ✅ Binários/estruturados — pro técnico NÃO perder se fechar/matar o app.
      // Fotos: guarda o caminho (funciona no celular; no web o path é blob e morre
      // no reload). Assinatura: base64. Itens: JSON serializado.
      'fotos': fotosAnexadas
          .map((a) => {'path': a.foto.path, 'descricao': a.descricao, 'tipo': a.tipo})
          .toList(),
      'assinatura': assinaturaBytes != null ? base64Encode(assinaturaBytes!) : null,
      'itens': itensEstoque.map((i) => i.toJson()).toList(),
    });
  }

  // Restaura fotos/assinatura/itens do GetStorage (chamado no initState, síncrono).
  void _restaurarBinarios() {
    final dados = GetStorage().read<Map>('wizard_progress_${os.id}');
    if (dados == null) return;
    if (os.status != 'em_execucao' && os.status != 'em_deslocamento') return;

    // Fotos — só no mobile (no web o caminho vira inválido após reload).
    if (!kIsWeb && dados['fotos'] is List) {
      try {
        fotosAnexadas = (dados['fotos'] as List).map((f) {
          final m = Map<String, dynamic>.from(f);
          return AnexoComDescricao(
            foto: XFile(m['path'] as String),
            descricao: (m['descricao'] ?? '') as String,
            tipo: (m['tipo'] ?? 'foto') as String,
          );
        }).toList();
      } catch (_) {}
    }

    // Assinatura (base64 → bytes)
    if (dados['assinatura'] is String) {
      try { assinaturaBytes = base64Decode(dados['assinatura'] as String); } catch (_) {}
    }

    // Itens de estoque (JSON → ItemOS) + texto de materiais
    if (dados['itens'] is List) {
      try {
        itensEstoque = (dados['itens'] as List)
            .map((j) => ItemOS.fromJson(Map<String, dynamic>.from(j)))
            .toList();
        materiaisController.text = itensEstoque.map((i) =>
            '${i.produto.descricao} x${i.quantidade.toStringAsFixed(0)} (R\$${i.valorTotal.toStringAsFixed(2)})').join('\n');
      } catch (_) {}
    }
  }

  // ✅ Restaurar progresso salvo
  void _restaurarProgresso() {
    final dados = GetStorage().read<Map>('wizard_progress_${os.id}');
    if (dados == null) return;
    if (os.status != 'em_execucao' && os.status != 'em_deslocamento') return;

    setState(() {
      final etapa = dados['etapa'] as int? ?? 0;
      if (etapa > 0) _etapaAtual = etapa;

      onuModeloController.text     = dados['onuModelo']     ?? '';
      onuSerialController.text     = dados['onuSerial']     ?? '';
      onuMacController.text        = dados['onuMac']        ?? '';
      onuStatusController.text     = dados['onuStatus']     ?? '';
      onuSinalController.text      = dados['onuSinal']      ?? '';
      _restaurarDevolucao(dados);
      relatoProblemaController.text = dados['relatoProblema'] ?? '';
      relatoSolucaoController.text  = dados['relatoSolucao']  ?? '';
      materiaisController.text     = dados['materiais']     ?? '';
      observacoesController.text   = dados['observacoes']   ?? '';

      _restaurarAdmins(dados);
      // ✅ restaura a localização já capturada (mostra "Localização Capturada" ao voltar)
      if (dados['latitude'] != null) latitude = (dados['latitude'] as num).toDouble();
      if (dados['longitude'] != null) longitude = (dados['longitude'] as num).toDouble();
      if (dados['latitudeFinal'] != null) latitudeFinal = (dados['latitudeFinal'] as num).toDouble();
      if (dados['longitudeFinal'] != null) longitudeFinal = (dados['longitudeFinal'] as num).toDouble();
    });

    print('✅ Progresso do wizard restaurado — etapa ${_etapaAtual + 1}');
  }

  // ✅ Limpar progresso ao finalizar com sucesso
  void _limparProgresso() {
    GetStorage().remove('wizard_progress_${os.id}');
    // Backend já apaga o rascunho do servidor no finalizar; garante mesmo assim.
    _osService.limparRascunho(os.id);
  }

  // Limpa TODO o progresso LOCAL desta OS (usado ao reagendar/encaminhar: a OS
  // deixa este técnico; se voltar, o servidor é a fonte da verdade).
  void _limparProgressoLocalCompleto() {
    final s = GetStorage();
    s.remove('wizard_progress_${os.id}');
    s.remove('apr_rascunho_${os.id}');
    s.remove(_aprMarcaKey);
    s.remove('apr_concluido_${os.id}'); // chave antiga (versões anteriores)
  }

  // 💾 Salva TODO o estado do wizard no SERVIDOR (fotos em base64 pra funcionar
  // entre aparelhos diferentes). Usado ao reagendar/encaminhar → o próximo
  // técnico continua com tudo. Retorna true se salvou.
  Future<bool> _salvarRascunhoServidor() async {
    final fotosB64 = <Map<String, dynamic>>[];
    for (final a in fotosAnexadas) {
      try {
        final bytes = await a.foto.readAsBytes();
        fotosB64.add({
          'base64': base64Encode(bytes),
          'descricao': a.descricao,
          'tipo': a.tipo,
        });
      } catch (_) {}
    }
    final dados = <String, dynamic>{
      'etapa': _etapaAtual,
      'statusAtual': statusAtual,
      'adminId': adminSelecionadoId,
      'adminNome': adminSelecionadoNome,
      'adminsIds': adminsSelecionadosIds,
      'adminsNomes': adminsSelecionadosNomes,
      'latitude': latitude,
      'longitude': longitude,
      'latitudeFinal': latitudeFinal,
      'longitudeFinal': longitudeFinal,
      'onuModelo': onuModeloController.text,
      'onuSerial': onuSerialController.text,
      'onuMac': onuMacController.text,
      'onuStatus': onuStatusController.text,
      'onuSinal': onuSinalController.text,
      'lojaDestinoId': _lojaDestinoId,
      'lojaDestinoNome': _lojaDestinoNome,
      'devolvidos': _devolvidos.toList(),
      'relatoProblema': relatoProblemaController.text,
      'relatoSolucao': relatoSolucaoController.text,
      'materiais': materiaisController.text,
      'observacoes': observacoesController.text,
      'fotos': fotosB64,
      'assinatura': assinaturaBytes != null ? base64Encode(assinaturaBytes!) : null,
      'itens': itensEstoque.map((i) => i.toJson()).toList(),
      'aprRascunho': GetStorage().read('apr_rascunho_${os.id}'),
    };
    final ok = await _osService.salvarRascunho(os.id, dados);
    print('💾 [RASCUNHO] OS ${os.id} salvar → ${ok ? "OK" : "FALHOU"} '
        '(${fotosB64.length} fotos, ${itensEstoque.length} itens, '
        'assinatura=${assinaturaBytes != null})');
    return ok;
  }

  // 📥 Carrega o rascunho do servidor (outro técnico deixou dados) e aplica.
  // Se o servidor não tiver, cai no progresso LOCAL (mesmo aparelho/técnico).
  Future<void> _carregarRascunhoServidor() async {
    try {
      final dados = await _osService.buscarRascunho(os.id);
      print('📥 [RASCUNHO] OS ${os.id} → servidor '
          '${dados == null ? "VAZIO" : "OK (${dados.keys.length} chaves, "
              "${(dados['fotos'] as List?)?.length ?? 0} fotos, "
              "${(dados['itens'] as List?)?.length ?? 0} itens)"}');
      if (dados != null && mounted) {
        await _aplicarDadosRascunho(dados);
      } else {
        _restaurarProgresso(); // sem rascunho no servidor → usa o local
      }
    } catch (e) {
      print('❌ [RASCUNHO] erro ao carregar: $e');
      _restaurarProgresso();
    }
    await _carregarMateriaisDoIXC();
    if (mounted) setState(() => _carregandoRascunho = false);
  }

  /// OS que VOLTOU pro técnico (reaberta pela auditoria ou reagendada) já pode
  /// ter material lançado no IXC — inclusive de uma finalização anterior, quando
  /// o rascunho local já foi apagado. Traz essa lista pra ele CORRIGIR
  /// (ex.: auditoria viu 150m de drop, o técnico tinha lançado 50m).
  /// Só roda quando a lista está vazia: nunca sobrescreve o que ele já digitou.
  Future<void> _carregarMateriaisDoIXC() async {
    if (itensEstoque.isNotEmpty) return;
    if (!_osVoltouParaOTecnico) return;
    final idExterno = os.idExterno;
    if (idExterno == null || idExterno.isEmpty) return;

    final itens = await EstoqueService().carregarItensLancadosNoIXC(idExterno);
    if (itens.isEmpty || !mounted) return;

    setState(() {
      itensEstoque = itens;
      materiaisController.text = itensEstoque
          .map((i) => '${i.produto.descricao} x${i.quantidade}')
          .join(', ');
    });
    print('📦 ${itens.length} item(ns) carregado(s) do IXC p/ conferência/edição');
  }

  /// Reaberta (auditoria) ou reagendada = a OS está voltando, não é a 1ª visita.
  bool get _osVoltouParaOTecnico =>
      os.status == 'reaberta' || os.status == 'reagendada';

  // Aplica os dados do rascunho do servidor no estado. Fotos: no MOBILE são
  // gravadas em arquivo temporário (path válido → exibe E finaliza igual às fotos
  // do picker); no WEB viram XFile em memória (blob). NÃO aplica a 'etapa' — quem
  // assume começa pelo passo natural do status; o que importa é preservar os DADOS.
  Future<void> _aplicarDadosRascunho(Map dados) async {
    onuModeloController.text     = dados['onuModelo']     ?? '';
    onuSerialController.text     = dados['onuSerial']     ?? '';
    onuMacController.text        = dados['onuMac']        ?? '';
    onuStatusController.text     = dados['onuStatus']     ?? '';
    onuSinalController.text      = dados['onuSinal']      ?? '';
    _restaurarDevolucao(dados);
    relatoProblemaController.text = dados['relatoProblema'] ?? '';
    relatoSolucaoController.text  = dados['relatoSolucao']  ?? '';
    materiaisController.text     = dados['materiais']     ?? '';
    observacoesController.text   = dados['observacoes']   ?? '';

    _restaurarAdmins(dados);
    if (dados['latitude'] != null) latitude = (dados['latitude'] as num).toDouble();
    if (dados['longitude'] != null) longitude = (dados['longitude'] as num).toDouble();
    if (dados['latitudeFinal'] != null) latitudeFinal = (dados['latitudeFinal'] as num).toDouble();
    if (dados['longitudeFinal'] != null) longitudeFinal = (dados['longitudeFinal'] as num).toDouble();

    if (dados['fotos'] is List) {
      final novas = <AnexoComDescricao>[];
      // dynamic (não Directory?): no build WEB o `Directory` do import condicional
      // vira um stub diferente do Directory real que o path_provider devolve —
      // dynamic evita esse choque de tipo em tempo de compilação (o bloco só roda
      // de fato no !kIsWeb, então isso nunca é executado no web).
      dynamic tmpDir;
      if (!kIsWeb) {
        try { tmpDir = await getTemporaryDirectory(); } catch (_) {}
      }
      int i = 0;
      for (final f in (dados['fotos'] as List)) {
        try {
          final m = Map<String, dynamic>.from(f);
          final bytes = base64Decode(m['base64'] as String);
          XFile xf;
          if (kIsWeb || tmpDir == null) {
            xf = XFile.fromData(bytes, name: 'foto.jpg', mimeType: 'image/jpeg');
          } else {
            final p =
                '${tmpDir.path}/rascunho_${os.id}_${DateTime.now().microsecondsSinceEpoch}_$i.jpg';
            await File(p).writeAsBytes(bytes);
            xf = XFile(p);
          }
          novas.add(AnexoComDescricao(
            foto: xf,
            descricao: (m['descricao'] ?? '') as String,
            tipo: (m['tipo'] ?? 'foto') as String,
          ));
          i++;
        } catch (_) {}
      }
      fotosAnexadas = novas;
    }
    if (dados['assinatura'] is String) {
      try { assinaturaBytes = base64Decode(dados['assinatura'] as String); } catch (_) {}
    }
    if (dados['itens'] is List) {
      try {
        itensEstoque = (dados['itens'] as List)
            .map((j) => ItemOS.fromJson(Map<String, dynamic>.from(j)))
            .toList();
      } catch (_) {}
    }
    if (dados['aprRascunho'] != null) {
      try { GetStorage().write('apr_rascunho_${os.id}', dados['aprRascunho']); } catch (_) {}
    }
  }

  void _proximaEtapa() {
    if (_isLoading) return;
    if (!_validarEtapaAtual()) return;
    if (_etapaAtual == 0 && !osIniciada) { _iniciarOS(); return; }
    if (_etapaAtual == _totalEtapas - 1) { _finalizarOS(); return; }
    _sincronizarEmAndamentoSeNecessario(_etapaAtual);
    setState(() => _etapaAtual++);
    _salvarProgresso(); // ✅ Salva após cada avanço de etapa
  }

  /// Manda fotos/material pro IXC ao SAIR da etapa de Fotos (1) ou Materiais
  /// (4) — pedido do Vinícius, pra o gestor acompanhar em tempo real e não
  /// precisar reabrir a OS só pra corrigir. Fire-and-forget: não usa `await`
  /// de propósito, não trava a navegação nem mostra erro (sem sinal aqui, o
  /// próximo reagendar/finalizar tenta de novo — é reconciliação, não perde
  /// nem duplica nada).
  void _sincronizarEmAndamentoSeNecessario(int etapaQueEstaSaindo) {
    if (etapaQueEstaSaindo == 1 && fotosAnexadas.isNotEmpty) {
      _osService.sincronizarMateriaisEmAndamento(os.id, fotos: _payloadFotos());
    } else if (etapaQueEstaSaindo == 4 && itensEstoque.isNotEmpty) {
      _osService.sincronizarMateriaisEmAndamento(
        os.id,
        itensEstoque: _payloadItensEstoque(),
        onuMac: onuMacController.text.trim(),
      );
    }
  }

  bool _validarEtapaAtual() {
    switch (_etapaAtual) {
      case 0:
        if (latitude == null || longitude == null) { _mostrarErro('Capture a localização antes de prosseguir'); return false; }
        return true;
      case 3:
        if (relatoProblemaController.text.trim().isEmpty) { _mostrarErro('Descreva o problema identificado'); return false; }
        if (relatoSolucaoController.text.trim().isEmpty) { _mostrarErro('Descreva a solução aplicada'); return false; }
        return true;
      case 6:
        if (assinaturaBytes == null) { _mostrarErro('Solicite a assinatura do cliente'); return false; }
        return true;
      default: return true;
    }
  }

  void _mostrarErro(String mensagem) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(mensagem),
      backgroundColor: Colors.orange,
      duration: const Duration(seconds: 3),
    ));
  }

  Future<void> _iniciarOS() async {
    setState(() => _isLoading = true);
    try {
      if (statusAtual == 'pendente') {
        if (adminSelecionadoId == null) {
          final selecionou = await _selecionarAdmin();
          if (!selecionou) return;
        }
        final connectivity = Get.find<ConnectivityService>();
        bool sucesso;
        if (connectivity.offline) {
          final sync = Get.find<SyncManager>();
          await sync.enfileirarDeslocar(os.id, latitude!, longitude!,
              adminId: adminSelecionadoId, adminsIds: adminsSelecionadosIds);
          sucesso = true;
        } else {
          sucesso = await controller.deslocarParaOS(os.id, latitude!, longitude!,
              adminId: adminSelecionadoId, adminsIds: adminsSelecionadosIds);
        }
        if (sucesso) {
          // ✅ Atualiza os objeto local com dados frescos do controller
          final osAtualizada = controller.ordensServico
              .firstWhereOrNull((o) => o.id == os.id);
          setState(() {
            statusAtual = 'em_deslocamento';
            osIniciada = false;
            if (osAtualizada != null) os = osAtualizada;
          });
          final tracking = Get.find<TrackingService>();
          tracking.iniciar(os.id);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(adminsSelecionadosNomes.isEmpty
                  ? '🚗 Deslocamento iniciado!'
                  : '🚗 Deslocamento iniciado! $_adminsResumo '
                      '${adminsSelecionadosNomes.length > 1 ? "serão notificados" : "será notificado"}.'),
              backgroundColor: const Color(0xFF00FF88),
              duration: const Duration(seconds: 3),
            ));
          }
        } else {
          if (mounted) _mostrarErro('Erro ao iniciar deslocamento');
        }
        return;
      }
      if (statusAtual == 'em_deslocamento') {
        final connectivity = Get.find<ConnectivityService>();
        bool sucesso;
        if (connectivity.offline) {
          final sync = Get.find<SyncManager>();
          await sync.enfileirarChegar(os.id, latitude!, longitude!);
          sucesso = true;
        } else {
          sucesso = await controller.chegarAoLocal(os.id, latitude!, longitude!);
        }
        if (!sucesso) { if (mounted) _mostrarErro('Erro ao informar chegada'); return; }
        // ✅ Chegou ao local: NÃO para mais o tracking — muda pro modo ECONÔMICO.
        // O admin continua vendo o técnico no mapa durante toda a execução,
        // mas o GPS gasta uma fração da bateria (precisão média, envio ~60s).
        if (Get.isRegistered<TrackingService>()) {
          Get.find<TrackingService>().modoEconomico();
        }
        if (!mounted) return;
        // APR só é obrigatória para alguns assuntos (mesma regra do backend) e
        // só pra técnico marcado como "faz APR". Nos demais, a chegada ao local
        // vai DIRETO pra execução, sem abrir a APR.
        //
        // ⚠️ E se a APR JÁ foi preenchida nesta OS, também não pergunta de novo.
        // Era exatamente o furo da OS REABERTA: este caminho abria a AprScreen
        // SEM checar nada (o initState checava, mas ele só roda quando a OS já
        // está 'em_execucao' — a reaberta passa por reaberta → em_deslocamento →
        // chegada, então caía aqui). O técnico refazia a APR toda vez, e ainda
        // por cima em branco: ao concluir, o rascunho local é apagado e a
        // AprScreen não recarrega as respostas já salvas no servidor.
        final aprJaFeita = _exigeApr && await _aprJaPreenchida();
        if (!mounted) return;
        if (!_exigeApr || aprJaFeita) {
          setState(() { statusAtual = 'em_execucao'; osIniciada = true; _etapaAtual = 1; });
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(aprJaFeita
                ? '✅ Chegada confirmada! APR já preenchida nesta OS.'
                : '✅ Chegada confirmada! Preencha os dados do atendimento.'),
            backgroundColor: const Color(0xFF00FF88),
            duration: const Duration(seconds: 2),
          ));
          return;
        }
        final aprConcluido = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => AprScreen(os: os)));
        if (aprConcluido == true) {
          GetStorage().write(_aprMarcaKey, true); // ✅ não re-força ao reabrir
          setState(() { statusAtual = 'em_execucao'; osIniciada = true; _etapaAtual = 1; });
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('✅ APR concluído! Preencha os dados do atendimento.'),
            backgroundColor: Color(0xFF00FF88), duration: Duration(seconds: 2),
          ));
        } else {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('⚠️ O APR é obrigatório para continuar o atendimento.'),
            backgroundColor: Colors.orange, duration: Duration(seconds: 3),
          ));
        }
        return;
      }
      if (statusAtual == 'em_execucao') setState(() { osIniciada = true; _etapaAtual = 1; });
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Recupera os admins escolhidos a partir do progresso salvo.
  ///
  /// Progresso gravado por uma versão ANTERIOR do app só tem `adminId`/
  /// `adminNome` (um único admin) — daí o fallback. Sem ele, quem atualizasse
  /// o app no meio de uma OS perderia a escolha e o admin pararia de receber
  /// as notificações daquele atendimento.
  void _restaurarAdmins(Map dados) {
    final ids = (dados['adminsIds'] as List?)
        ?.map((e) => (e as num).toInt())
        .toList();

    if (ids != null && ids.isNotEmpty) {
      adminsSelecionadosIds = ids;
      adminsSelecionadosNomes = ((dados['adminsNomes'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList();
      return;
    }

    if (dados['adminId'] != null) {
      adminsSelecionadosIds = [(dados['adminId'] as num).toInt()];
      adminsSelecionadosNomes = [(dados['adminNome'] ?? '').toString()];
    }
  }

  /// Escolha de QUEM acompanha o atendimento — agora com múltipla seleção.
  ///
  /// Toca no card = marca/desmarca. Confirma no botão de baixo. Todos os
  /// marcados recebem notificação (deslocamento, chegada, reagendamento,
  /// finalização, SLA) e veem a OS na tela de Acompanhamento.
  Future<bool> _selecionarAdmin() async {
    await controller.carregarAdmins();
    final admins = controller.adminsDisponiveis;
    if (admins.isEmpty) return true;

    // Começa já marcando quem estiver escolhido (reabrir a OS não perde nada).
    final marcados = <int>{...adminsSelecionadosIds};

    final resultado = await showModalBottomSheet<List<Map<String, dynamic>>>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => Container(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.85),
          decoration: const BoxDecoration(
            color: Color(0xFF1A1A1A),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 36, height: 4,
                      decoration: BoxDecoration(color: Colors.white24,
                          borderRadius: BorderRadius.circular(2))),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.orange.withOpacity(0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.admin_panel_settings_rounded,
                        color: Colors.orange, size: 32),
                  ),
                  const SizedBox(height: 12),
                  const Text('Quem vai acompanhar?',
                      style: TextStyle(color: Colors.white, fontSize: 17,
                          fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  const Text(
                      'Marque um ou mais. Todos recebem as notificações e '
                      'podem te acompanhar no mapa.',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                      textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  ...admins.map((admin) {
                    final id = admin['id'] as int?;
                    final marcado = id != null && marcados.contains(id);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: marcado
                            ? Colors.orange.withOpacity(0.10)
                            : const Color(0xFF181818),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: marcado
                                ? Colors.orange.withOpacity(0.6)
                                : Colors.white12),
                      ),
                      child: InkWell(
                        onTap: id == null ? null : () => setSheetState(() {
                          if (!marcados.remove(id)) marcados.add(id);
                        }),
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Container(
                                width: 40, height: 40,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.orange.withOpacity(0.12),
                                  border: Border.all(
                                      color: Colors.orange.withOpacity(0.3)),
                                ),
                                child: const Icon(
                                    Icons.admin_panel_settings_rounded,
                                    color: Colors.orange, size: 20),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(admin['nome'] ?? '',
                                        style: const TextStyle(color: Colors.white,
                                            fontSize: 14, fontWeight: FontWeight.w600)),
                                    if (admin['email'] != null &&
                                        !admin['email'].toString().endsWith('@seenet.local'))
                                      Text(admin['email'],
                                          style: const TextStyle(
                                              color: Colors.white38, fontSize: 11)),
                                  ],
                                ),
                              ),
                              Icon(
                                marcado
                                    ? Icons.check_circle_rounded
                                    : Icons.circle_outlined,
                                color: marcado ? Colors.orange : Colors.white24,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: marcados.isEmpty
                          ? null
                          : () => Navigator.pop(
                                context,
                                // Devolve na ORDEM DA TELA, não na ordem de
                                // clique: assim o "principal" é previsível.
                                admins
                                    .where((a) => marcados.contains(a['id']))
                                    .toList(),
                              ),
                      icon: const Icon(Icons.check_rounded),
                      label: Text(marcados.isEmpty
                          ? 'Marque pelo menos um'
                          : 'Confirmar (${marcados.length})'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00FF88),
                        foregroundColor: Colors.black,
                        disabledBackgroundColor: const Color(0xFF2A2A2A),
                        disabledForegroundColor: Colors.white30,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context, null),
                    child: const Text('Pular (sem acompanhamento)',
                        style: TextStyle(color: Colors.white38, fontSize: 13)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (resultado != null && resultado.isNotEmpty) {
      setState(() {
        adminsSelecionadosIds =
            resultado.map((a) => a['id'] as int).toList();
        adminsSelecionadosNomes =
            resultado.map((a) => (a['nome'] ?? '').toString()).toList();
      });
    }
    return true;
  }

  // Tem telefone/endereço do cliente? (pros atalhos Ligar/Localização)
  bool get _temTelefone =>
      os.clienteTelefone != null && os.clienteTelefone!.trim().isNotEmpty;
  bool get _temEndereco =>
      os.clienteEndereco != null && os.clienteEndereco!.trim().isNotEmpty;

  // Abre o discador do celular com o número do cliente já preenchido
  // (funciona no Android e no iPhone, sem copiar/colar).
  Future<void> _ligarCliente(String telefone) async {
    final numero = telefone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (numero.isEmpty) {
      _mostrarErro('Telefone inválido');
      return;
    }
    final uri = Uri.parse('tel:$numero');
    try {
      final ok = await launchUrl(uri);
      if (!ok && mounted) _mostrarErro('Não foi possível abrir o discador');
    } catch (_) {
      if (mounted) _mostrarErro('Não foi possível abrir o discador');
    }
  }

  // Abre a conversa do WhatsApp com o número do cliente (wa.me). Adiciona o
  // código do Brasil (55) quando o número vem só com DDD + número.
  Future<void> _abrirWhatsapp(String telefone) async {
    var numero = telefone.replaceAll(RegExp(r'[^0-9]'), '');
    if (numero.isEmpty) {
      _mostrarErro('Telefone inválido');
      return;
    }
    if (!numero.startsWith('55') && numero.length <= 11) {
      numero = '55$numero';
    }
    final uri = Uri.parse('https://wa.me/$numero');
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) _mostrarErro('Não foi possível abrir o WhatsApp');
    } catch (_) {
      if (mounted) _mostrarErro('Não foi possível abrir o WhatsApp');
    }
  }

  // Abre o Google Maps buscando pelo endereço do cliente (iOS e Android).
  Future<void> _abrirMapa(String endereco) async {
    final query = Uri.encodeComponent(endereco);
    final uri =
        Uri.parse('https://www.google.com/maps/search/?api=1&query=$query');
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) _mostrarErro('Não foi possível abrir o mapa');
    } catch (_) {
      if (mounted) _mostrarErro('Não foi possível abrir o mapa');
    }
  }

  // Encaminhar: escolhe um técnico da empresa e passa a OS pra ele.
  // A OS some da minha lista e aparece pra ele.
  /// Material da OS no formato que o backend espera. Usado na finalização e
  /// também no reagendar/encaminhar — assim o que já foi gasto fica registrado
  /// no IXC mesmo que outro técnico termine a OS (o backend reconcilia, então
  /// mandar mais de uma vez não duplica).
  List<Map<String, dynamic>> _payloadItensEstoque() => itensEstoque.map((item) => {
        'id_produto':          item.produto.id,
        'descricao':           item.produto.descricao,
        'quantidade':          item.quantidade,
        'valor_unitario':      item.valorUnitario,
        'valor_total':         item.valorTotal,
        'id_patrimonio':       item.patrimonio?.id ?? '0',
        'numero_serie':        item.patrimonio?.serial ?? '',
        'numero_patrimonial':  item.patrimonio?.numeroPatrimonial ?? '',
        'mac':                 item.patrimonio?.mac ?? '',
        // almox ONDE o patrimônio está → o comodato tem que sair de lá (senão
        // o IXC diz "Patrimônio está indisponível").
        'id_almoxarifado':     item.patrimonio?.idAlmoxarifado ?? '',
        'tipo_produto':        item.isPatrimonio ? 'P' : 'O',
      }).toList();

  /// Fotos já tiradas, no mesmo formato usado na finalização — usado também
  /// no reagendar/encaminhar (o service converte pra base64 e o backend
  /// deduplica, então não duplica quando finalizar depois).
  List<Map<String, dynamic>> _payloadFotos() => fotosAnexadas.map((anexo) => {
        'tipo': anexo.tipo, 'descricao': anexo.descricao, 'path': anexo.foto.path,
      }).toList();

  Future<void> _encaminharOS() async {
    setState(() => _isLoading = true);
    List<Map<String, dynamic>> tecnicos;
    try {
      tecnicos = await controller.buscarTecnicos();
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
    if (!mounted) return;
    if (tecnicos.isEmpty) {
      _mostrarErro('Nenhum técnico disponível para encaminhar');
      return;
    }

    final escolhido = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF1A1A1A),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 18),
            const Text('Encaminhar para',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            const Text('A OS sai da sua lista e vai para o técnico escolhido.',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
            const SizedBox(height: 14),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: tecnicos.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final t = tecnicos[i];
                  final nome = (t['nome'] ?? 'Técnico').toString();
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.pop(ctx, t),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF111111),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white10),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 18,
                            backgroundColor:
                                const Color(0xFF3B9EFF).withOpacity(0.15),
                            child: Text(
                              nome.isNotEmpty ? nome[0].toUpperCase() : '?',
                              style: const TextStyle(
                                  color: Color(0xFF3B9EFF),
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(nome,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500)),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              color: Colors.white24),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );

    if (escolhido == null || escolhido['id'] == null) return;
    if (!mounted) return;
    final tecnicoId = escolhido['id'];
    final nomeTec = (escolhido['nome'] ?? 'técnico').toString();

    // Motivo obrigatório → vai pro campo "Mensagem" do encaminhamento no IXC.
    final motivoCtrl =
        TextEditingController(text: 'Encaminhada para $nomeTec');
    String? erroMotivo;
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setStateDialog) => AlertDialog(
          backgroundColor: const Color(0xFF1A1A1A),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('Encaminhar para $nomeTec?',
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Motivo *',
                  style: TextStyle(color: Colors.white70, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: motivoCtrl,
                style: const TextStyle(color: Colors.white),
                maxLines: 2,
                decoration: InputDecoration(
                  hintText: 'Descreva o motivo do encaminhamento',
                  hintStyle: const TextStyle(color: Colors.white38),
                  errorText: erroMotivo,
                  filled: true,
                  fillColor: const Color(0xFF111111),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar',
                  style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              onPressed: () {
                if (motivoCtrl.text.trim().isEmpty) {
                  setStateDialog(() => erroMotivo = 'Informe o motivo');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF3B9EFF)),
              child: const Text('Encaminhar',
                  style: TextStyle(
                      color: Colors.black, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );

    if (confirmar != true) return;

    setState(() => _isLoading = true);
    try {
      // 💾 Preserva TODO o progresso no servidor pro técnico que vai receber.
      final okRascunho = await _salvarRascunhoServidor();
      if (!okRascunho && mounted) {
        _mostrarErro('Aviso: não consegui salvar todo o progresso p/ o próximo técnico.');
      }
      // Para o rastreamento — não é mais a minha OS.
      if (Get.isRegistered<TrackingService>()) {
        Get.find<TrackingService>().parar();
      }
      final sucesso = await controller.encaminharOS(
        os.id,
        tecnicoId is int ? tecnicoId : int.parse(tecnicoId.toString()),
        motivo: motivoCtrl.text.trim(),
        itensEstoque: _payloadItensEstoque(),
        onuMac: onuMacController.text.trim(),
        fotos: _payloadFotos(),
      );
      if (sucesso) {
        _limparProgressoLocalCompleto(); // a OS deixa este técnico
        if (mounted) Get.back(); // volta pra lista de OS
      } else {
        if (mounted) _mostrarErro('Erro ao encaminhar');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // Reagendar: cliente não estava no local. Confirma (+ motivo opcional),
  // para o tracking, manda pro backend (IXC vira RAG) e volta pra lista.
  Future<void> _reagendarOS() async {
    final motivoCtrl =
        TextEditingController(text: 'Cliente não estava em casa');
    String? erroMotivo;
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setStateDialog) => AlertDialog(
          backgroundColor: const Color(0xFF1A1A1A),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Reagendar OS?',
              style:
                  TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'Use quando o cliente não estava no local. A OS volta para "Aguardando Agendamento" e você fica livre para a próxima.',
                  style: TextStyle(color: Colors.white70, fontSize: 13)),
              const SizedBox(height: 14),
              const Text('Motivo *',
                  style: TextStyle(color: Colors.white70, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: motivoCtrl,
                style: const TextStyle(color: Colors.white),
                maxLines: 2,
                decoration: InputDecoration(
                  hintText: 'Descreva o motivo do reagendamento',
                  hintStyle: const TextStyle(color: Colors.white38),
                  errorText: erroMotivo,
                  filled: true,
                  fillColor: const Color(0xFF111111),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar',
                  style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              onPressed: () {
                if (motivoCtrl.text.trim().isEmpty) {
                  setStateDialog(() => erroMotivo = 'Informe o motivo');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
              child: const Text('Reagendar',
                  style: TextStyle(
                      color: Colors.black, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );

    if (confirmar != true) return;

    setState(() => _isLoading = true);
    try {
      // 💾 Preserva TODO o progresso no servidor — quando esta OS for reagendada
      // e alguém pegar de novo, continua exatamente de onde parou.
      final okRascunho = await _salvarRascunhoServidor();
      if (!okRascunho && mounted) {
        _mostrarErro('Aviso: não consegui salvar todo o progresso da OS.');
      }
      // Para o rastreamento GPS — o técnico não está mais atendendo esta OS.
      if (Get.isRegistered<TrackingService>()) {
        Get.find<TrackingService>().parar();
      }
      final sucesso = await controller.reagendarOS(
        os.id,
        latitude ?? 0,
        longitude ?? 0,
        motivo: motivoCtrl.text.trim(),
        itensEstoque: _payloadItensEstoque(),
        onuMac: onuMacController.text.trim(),
        fotos: _payloadFotos(),
      );
      if (sucesso) {
        _limparProgressoLocalCompleto(); // a OS deixa este técnico
        if (mounted) Get.back(); // volta pra lista de OS
      } else {
        if (mounted) _mostrarErro('Erro ao reagendar');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // 📋 Checklist de fechamento da INSTALAÇÃO FTTH (só assunto 60).
  // Retorna o mapa preenchido ou null se o técnico cancelar (aí NÃO finaliza).
  Future<Map<String, dynamic>?> _coletarChecklistInstalacao() async {
    final atendidoCtrl = TextEditingController();
    bool acessoRemoto = true;
    bool senhaPadrao = true;
    bool ipv6 = true;
    bool clienteAssina = true;
    String? erroAtendido;

    return showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setStateDialog) {
          Widget simNao(String titulo, bool valor, ValueChanged<bool> onChange) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titulo,
                      style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      for (final opt in const [true, false])
                        Expanded(
                          child: GestureDetector(
                            onTap: () => onChange(opt),
                            child: Container(
                              margin: EdgeInsets.only(right: opt ? 8 : 0),
                              padding:
                                  const EdgeInsets.symmetric(vertical: 10),
                              decoration: BoxDecoration(
                                color: valor == opt
                                    ? (opt
                                        ? const Color(0xFF00FF88)
                                            .withOpacity(0.15)
                                        : Colors.red.withOpacity(0.15))
                                    : const Color(0xFF111111),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    color: valor == opt
                                        ? (opt
                                            ? const Color(0xFF00FF88)
                                            : Colors.red)
                                        : Colors.white12),
                              ),
                              child: Center(
                                child: Text(
                                  opt ? 'SIM' : 'NÃO',
                                  style: TextStyle(
                                    color: valor == opt
                                        ? (opt
                                            ? const Color(0xFF00FF88)
                                            : Colors.red)
                                        : Colors.white38,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          }

          return AlertDialog(
            backgroundColor: const Color(0xFF1A1A1A),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: const Text('Fechamento da instalação',
                style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('1 - Atendido por *',
                      style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: atendidoCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Nome de quem atendeu',
                      hintStyle: const TextStyle(color: Colors.white38),
                      errorText: erroAtendido,
                      filled: true,
                      fillColor: const Color(0xFF111111),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none),
                    ),
                  ),
                  const SizedBox(height: 16),
                  simNao('4 - Habilitou acesso remoto?', acessoRemoto,
                      (v) => setStateDialog(() => acessoRemoto = v)),
                  simNao('5 - Mudou senha padrão?', senhaPadrao,
                      (v) => setStateDialog(() => senhaPadrao = v)),
                  simNao('6 - Ativou IPv6?', ipv6,
                      (v) => setStateDialog(() => ipv6 = v)),
                  simNao('7 - Cliente assina?', clienteAssina,
                      (v) => setStateDialog(() => clienteAssina = v)),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, null),
                child: const Text('Cancelar',
                    style: TextStyle(color: Colors.white54)),
              ),
              ElevatedButton(
                onPressed: () {
                  if (atendidoCtrl.text.trim().isEmpty) {
                    setStateDialog(
                        () => erroAtendido = 'Informe quem atendeu');
                    return;
                  }
                  Navigator.pop(ctx, {
                    'atendido_por': atendidoCtrl.text.trim(),
                    'acesso_remoto': acessoRemoto,
                    'senha_padrao': senhaPadrao,
                    'ipv6': ipv6,
                    'cliente_assina': clienteAssina,
                  });
                },
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00FF88)),
                child: const Text('Confirmar',
                    style: TextStyle(
                        color: Colors.black, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  // 📋 Decisão de fechamento das OS de COBRANÇA (só assunto 90).
  // Retorna o id_proxima_tarefa escolhido, ou null se o técnico cancelar
  // (aí NÃO finaliza — igual ao checklist da instalação).
  static const List<Map<String, String>> _opcoesProximaTarefa = [
    {'id': '40', 'label': 'Negociar débitos com cliente'},
    {'id': '41', 'label': 'Recepcionar equipamentos'},
    {'id': '43', 'label': 'Cancelar contrato por inadimplência'},
  ];

  Future<String?> _coletarProximaTarefaCobranca() async {
    String? selecionado;
    bool tentouConfirmar = false;

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setStateDialog) => AlertDialog(
          backgroundColor: const Color(0xFF1A1A1A),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Decisão da OS de cobrança',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Próxima tarefa *',
                  style: TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              for (final opt in _opcoesProximaTarefa)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GestureDetector(
                    onTap: () => setStateDialog(() => selecionado = opt['id']),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: selecionado == opt['id']
                            ? const Color(0xFF00FF88).withOpacity(0.12)
                            : const Color(0xFF111111),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: selecionado == opt['id']
                                ? const Color(0xFF00FF88)
                                : Colors.white12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            selecionado == opt['id']
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            color: selecionado == opt['id']
                                ? const Color(0xFF00FF88)
                                : Colors.white38,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(opt['label']!,
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 13)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (tentouConfirmar && selecionado == null)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('Selecione uma opção',
                      style: TextStyle(color: Colors.red, fontSize: 11)),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('Cancelar',
                  style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              onPressed: () {
                if (selecionado == null) {
                  setStateDialog(() => tentouConfirmar = true);
                  return;
                }
                Navigator.pop(ctx, selecionado);
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF00FF88)),
              child: const Text('Confirmar',
                  style: TextStyle(
                      color: Colors.black, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _finalizarOS() async {
    // Localização de finalização é OBRIGATÓRIA (prova de conclusão no local do cliente).
    if (latitudeFinal == null || longitudeFinal == null) {
      _mostrarErro('Capture a localização de finalização antes de finalizar a OS.');
      return;
    }

    // 📋 Instalação FTTH (assunto 60): checklist de fechamento OBRIGATÓRIO antes
    // de finalizar de fato. Se cancelar, não finaliza.
    Map<String, dynamic>? checklistInstalacao;
    if (os.idAssunto == '60') {
      checklistInstalacao = await _coletarChecklistInstalacao();
      if (checklistInstalacao == null) return;
    }

    // 📋 OS de cobrança (assunto 90): escolha OBRIGATÓRIA da próxima tarefa
    // antes de finalizar. Se cancelar, não finaliza.
    String? idProximaTarefa;
    if (os.idAssunto == '90') {
      idProximaTarefa = await _coletarProximaTarefaCobranca();
      if (idProximaTarefa == null) return;
    }

    // Se o checklist de instalação ou a decisão de cobrança já foram
    // preenchidos, isso já É a confirmação → pula o diálogo genérico.
    if (checklistInstalacao == null && idProximaTarefa == null) {
      final confirmar = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: const Color(0xFF1A1A1A),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Finalizar OS?',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          content: const Text('Os dados serão enviados para o IXC. Confirma?',
              style: TextStyle(color: Colors.white70)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar', style: TextStyle(color: Colors.white54))),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00FF88),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Confirmar',
                  style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
      if (confirmar != true) return;
    }

    setState(() => _isLoading = true);

    // ✅ Mostrar dialog de progresso
    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _FinalizacaoProgressDialog(),
      );
    }

    try {
      final dados = {
        'latitude': latitude, 'longitude': longitude,
        'latitude_final': latitudeFinal, 'longitude_final': longitudeFinal,
        'onu_modelo':    onuModeloController.text.trim(),
        'onu_serial':    onuSerialController.text.trim(),
        'onu_status':    onuStatusController.text.trim(),
        'onu_mac':       onuMacController.text.trim(),
        'onu_sinal_optico': onuSinalController.text.trim().isNotEmpty
            ? double.tryParse(onuSinalController.text.trim()) : null,
        'relato_problema': relatoProblemaController.text.trim(),
        'relato_solucao':  relatoSolucaoController.text.trim(),
        'materiais_utilizados': materiaisController.text.trim(),
        'itens_estoque': _payloadItensEstoque(),
        'observacoes': observacoesController.text.trim(),
        'fotos': fotosAnexadas.map((anexo) => {
          'tipo': anexo.tipo, 'descricao': anexo.descricao, 'path': anexo.foto.path,
        }).toList(),
        'assinatura': base64Encode(assinaturaBytes!),
      };

      // 📋 Checklist da instalação FTTH (assunto 60) — vai pro IXC (mensagem +
      // arquivo) e diferencia o fechamento "modo completo".
      if (checklistInstalacao != null) {
        dados['checklist_instalacao'] = checklistInstalacao;
      }

      // 📋 Decisão da OS de cobrança (assunto 90) → id_proxima_tarefa no IXC.
      if (idProximaTarefa != null) {
        dados['id_proxima_tarefa'] = idProximaTarefa;
      }

      final connectivity = Get.find<ConnectivityService>();
      bool sucesso;
      String? motivoRecusa;

      if (connectivity.offline) {
        final sync = Get.find<SyncManager>();
        await sync.enfileirarFinalizarOS(os.id, dados);
        sucesso = true;
      } else {
        // Se ficou algo na fila offline (ex.: o "Cheguei ao local" feito sem
        // sinal), manda ANTES — senão a finalização passa na frente e o
        // servidor recusa porque, pra ele, a OS ainda está em deslocamento.
        try {
          await Get.find<SyncManager>().sincronizar();
        } catch (_) { /* best-effort: a autocorreção abaixo cobre */ }

        var r = await controller.finalizarExecucao(os.id, dados);

        // 🩹 Autocorreção da CHEGADA PERDIDA (caso Hilderlan, OS 7762, 8/dez):
        // com sinal fraco o "Cheguei ao local" foi pra fila offline e nunca
        // chegou ao servidor; o app seguiu as etapas e a finalização era
        // recusada 7x com "em_deslocamento". O técnico JÁ fez a chegada do
        // lado dele — então registramos agora, com o GPS daquela chegada
        // (ou o de finalização, se faltar), e tentamos finalizar de novo.
        //
        // Mesma coisa um passo antes: se até o "Iniciar deslocamento" se perdeu
        // (servidor vê 'pendente' — OS 7638 e 7671), refaz deslocamento +
        // chegada, que é exatamente o que os técnicos faziam na mão pra destravar.
        final statusServidor = r['status_atual'];
        if (r['sucesso'] != true &&
            (statusServidor == 'em_deslocamento' || statusServidor == 'pendente')) {
          final lat = latitude ?? latitudeFinal;
          final lng = longitude ?? longitudeFinal;
          if (lat != null && lng != null) {
            var podeChegar = statusServidor == 'em_deslocamento';
            if (statusServidor == 'pendente') {
              podeChegar = await controller.deslocarParaOS(os.id, lat, lng,
                  adminId: adminSelecionadoId, adminsIds: adminsSelecionadosIds);
            }
            if (podeChegar && await controller.chegarAoLocal(os.id, lat, lng)) {
              r = await controller.finalizarExecucao(os.id, dados);
            }
          }
        }

        sucesso = r['sucesso'] == true;
        motivoRecusa = r['mensagem'] as String?;
      }

      // ✅ Fechar dialog de progresso
      if (mounted) Navigator.of(context, rootNavigator: true).pop();

      // OS encerrada → para o rastreamento (o pino do técnico sai do mapa do admin).
      if (sucesso && Get.isRegistered<TrackingService>()) {
        Get.find<TrackingService>().parar();
      }

      if (sucesso && mounted) {
        _limparProgresso(); // ✅ Limpar progresso salvo
        final msg = connectivity.offline
            ? '📥 OS salva localmente — será enviada quando voltar o sinal'
            : '✓ OS finalizada com sucesso!';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(msg),
          backgroundColor: connectivity.offline ? Colors.orange : const Color(0xFF00FF88),
        ));
        Navigator.pop(context, true);
      } else if (mounted) {
        // Mostra o MOTIVO que o backend mandou (ex: "você ainda não registrou
        // a chegada"). O texto genérico de antes deixava o técnico sem saída —
        // ele acabava finalizando pelo IXC, e aí a OS não saía daqui.
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(motivoRecusa ?? 'Erro ao finalizar OS'),
          backgroundColor: Colors.red,
          duration: const Duration(seconds: 6), // tempo de ler e agir
        ));
      }
    } catch (e) {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro: $e'), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ── BUILD ────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Enquanto carrega o rascunho do servidor (outro técnico deixou dados),
    // mostra spinner — as etapas só nascem depois pra já virem com fotos/itens.
    if (_carregandoRascunho) {
      return const Scaffold(
        backgroundColor: Color(0xFF111111),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: Color(0xFF00FF88)),
              SizedBox(height: 16),
              Text('Carregando dados salvos da OS...',
                  style: TextStyle(color: Colors.white54)),
            ],
          ),
        ),
      );
    }
    if (SnDesktop.of(context)) return _buildDesktop(context);
    return Scaffold(
      backgroundColor: const Color(0xFF111111),
      body: Column(
        children: [
          _buildHeader(),
          // IndexedStack mantém TODAS as etapas vivas (não recria ao navegar) —
          // assim fotos, materiais/patrimônios e assinatura NÃO somem ao voltar
          // uma etapa nem ao avançar. Antes cada etapa era recriada vazia.
          Expanded(
            child: IndexedStack(
              sizing: StackFit.expand,
              index: _etapaAtual,
              children: [
                _buildEtapaLocalizacao(),
                _buildEtapaAnexos(),
                // Mesma POSIÇÃO, conteúdo diferente: retirada mostra a
                // Devolução no lugar dos Dados da ONU. Mantendo o índice, o
                // total de 8 etapas e todo o save/restore continuam valendo.
                os.isRetirada ? _buildEtapaDevolucao() : _buildEtapaDadosONU(),
                _buildEtapaRelatos(),
                _buildEtapaMateriais(),
                _buildEtapaObservacoes(),
                _buildEtapaAssinatura(),
                _buildEtapaRevisao(),
              ],
            ),
          ),
          _buildBotoesNavegacao(),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 🖥️ MODO COMPUTADOR — trilho de etapas à esquerda (clicável pra voltar),
  // etapa atual num quadro central e a navegação sempre visível embaixo.
  // As etapas são as MESMAS do celular (mesmos widgets e validações).
  // ═══════════════════════════════════════════════════════════════════════
  bool get _mostraReagendarDesk =>
      (_etapaAtual == 0 || _etapaAtual == _totalEtapas - 1) &&
      (statusAtual == 'em_deslocamento' || statusAtual == 'em_execucao');

  (String, Color) _statusDesk() {
    switch (statusAtual) {
      case 'em_deslocamento':
        return ('Em deslocamento', SnColors.blue);
      case 'em_execucao':
        return ('Em execução', const Color(0xFF22D3EE));
      case 'reaberta':
        return ('Reaberta', const Color(0xFFFF8A3D));
      case 'reagendada':
        return ('Reagendada', SnColors.amber);
      case 'concluida':
        return ('Concluída', SnColors.brand);
      default:
        return ('Pendente', SnColors.amber);
    }
  }

  IconData _iconeEtapaDesk(int i) {
    switch (i) {
      case 0:
        return Icons.place_outlined;
      case 1:
        return Icons.photo_camera_outlined;
      case 2:
        return os.isRetirada ? Icons.assignment_return_outlined : Icons.router_outlined;
      case 3:
        return Icons.chat_bubble_outline_rounded;
      case 4:
        return Icons.inventory_2_outlined;
      case 5:
        return Icons.notes_rounded;
      case 6:
        return Icons.draw_outlined;
      default:
        return Icons.fact_check_outlined;
    }
  }

  String _rotuloProximoDesk() {
    if (_etapaAtual == 0) {
      if (statusAtual == 'pendente') return 'Iniciar deslocamento';
      if (statusAtual == 'em_deslocamento') return 'Cheguei ao local';
      return 'Próximo';
    }
    return _etapaAtual == _totalEtapas - 1 ? 'Finalizar OS' : 'Próximo';
  }

  Widget _buildDesktop(BuildContext context) {
    final (statusTxt, statusCor) = _statusDesk();
    final endereco = [
      if ((os.clienteEndereco ?? '').trim().isNotEmpty)
        '${os.clienteEndereco}${(os.clienteNumero ?? '').trim().isNotEmpty ? ', ${os.clienteNumero}' : ''}',
      if ((os.clienteBairro ?? '').trim().isNotEmpty) os.clienteBairro!,
      if ((os.clienteCidade ?? '').trim().isNotEmpty) os.clienteCidade!,
    ].join(' · ');

    return SnPage(
      eyebrow: 'ORDEM DE SERVIÇO · #${os.numeroOs}',
      titulo: os.clienteNome,
      subtitulo: [os.tipoServico, if (endereco.isNotEmpty) endereco].join(' — '),
      onVoltar: () => Navigator.pop(context),
      textoVoltar: 'Ordens de Serviço',
      acento: os.corPrioridade,
      larguraMax: 1360,
      acoes: [
        SnBadge(statusTxt, cor: statusCor, ponto: true),
        if (_mostraReagendarDesk) ...[
          SnBotao('Reagendar',
              icone: Icons.event_busy_rounded,
              dica: 'Cliente ausente ou serviço pra outro dia',
              onTap: _isLoading ? null : _reagendarOS),
          SnBotao('Encaminhar',
              icone: Icons.forward_to_inbox_rounded,
              dica: 'Passar a OS para outro técnico',
              onTap: _isLoading ? null : _encaminharOS),
        ],
      ],
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: 264, child: _trilhoEtapasDesk()),
        const SizedBox(width: SnSpace.x5),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: SnColors.surface,
              borderRadius: BorderRadius.circular(SnRadius.lg),
              border: Border.all(color: SnColors.border),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(SnRadius.lg),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(SnSpace.x5, SnSpace.x4, SnSpace.x5, SnSpace.x4),
                  decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: SnColors.border))),
                  child: Row(children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: SnColors.brand.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(SnRadius.sm),
                      ),
                      child: Icon(_iconeEtapaDesk(_etapaAtual), size: 18, color: SnColors.brand),
                    ),
                    const SizedBox(width: SnSpace.x3),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('ETAPA ${_etapaAtual + 1} DE $_totalEtapas', style: SnText.label),
                        const SizedBox(height: 2),
                        Text(_getNomeEtapa(_etapaAtual), style: SnText.subtitle),
                      ]),
                    ),
                  ]),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 920),
                      child: IndexedStack(
                        sizing: StackFit.expand,
                        index: _etapaAtual,
                        children: [
                          _buildEtapaLocalizacao(),
                          _buildEtapaAnexos(),
                          os.isRetirada ? _buildEtapaDevolucao() : _buildEtapaDadosONU(),
                          _buildEtapaRelatos(),
                          _buildEtapaMateriais(),
                          _buildEtapaObservacoes(),
                          _buildEtapaAssinatura(),
                          _buildEtapaRevisao(),
                        ],
                      ),
                    ),
                  ),
                ),
                _navegacaoDesk(),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _trilhoEtapasDesk() {
    return Container(
      decoration: BoxDecoration(
        color: SnColors.surface,
        borderRadius: BorderRadius.circular(SnRadius.lg),
        border: Border.all(color: SnColors.border),
      ),
      padding: const EdgeInsets.fromLTRB(SnSpace.x4, SnSpace.x4, SnSpace.x4, SnSpace.x4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('PROGRESSO', style: SnText.label)),
          Text('${_etapaAtual + 1}/$_totalEtapas', style: SnText.mono.copyWith(fontSize: 12)),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: (_etapaAtual + 1) / _totalEtapas),
            duration: SnMotion.base,
            builder: (_, v, __) => LinearProgressIndicator(
              value: v,
              minHeight: 5,
              backgroundColor: SnColors.surface3,
              valueColor: const AlwaysStoppedAnimation(SnColors.brand),
            ),
          ),
        ),
        const SizedBox(height: SnSpace.x4),
        Expanded(
          child: ListView.builder(
            itemCount: _totalEtapas,
            itemBuilder: (context, i) {
              final feita = i < _etapaAtual;
              final atual = i == _etapaAtual;
              final podeVoltar = feita && !_isLoading;
              final cor = atual ? SnColors.brand : (feita ? SnColors.text : SnColors.textFaint);
              return Column(children: [
                MouseRegion(
                  cursor: podeVoltar ? SystemMouseCursors.click : SystemMouseCursors.basic,
                  child: GestureDetector(
                    onTap: podeVoltar ? () => setState(() => _etapaAtual = i) : null,
                    child: AnimatedContainer(
                      duration: SnMotion.fast,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      decoration: BoxDecoration(
                        color: atual ? SnColors.brand.withValues(alpha: 0.08) : Colors.transparent,
                        borderRadius: BorderRadius.circular(SnRadius.md),
                        border: Border.all(color: atual ? SnColors.brand.withValues(alpha: 0.35) : Colors.transparent),
                      ),
                      child: Row(children: [
                        AnimatedContainer(
                          duration: SnMotion.fast,
                          width: 26,
                          height: 26,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: feita ? SnColors.brand : (atual ? SnColors.brand.withValues(alpha: 0.14) : SnColors.surface2),
                            border: Border.all(
                                color: feita || atual ? SnColors.brand : SnColors.border, width: atual ? 1.5 : 1),
                          ),
                          child: feita
                              ? const Icon(Icons.check_rounded, size: 14, color: Colors.black)
                              : Icon(_iconeEtapaDesk(i), size: 13, color: atual ? SnColors.brand : SnColors.textFaint),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(_getNomeEtapa(i),
                              style: TextStyle(
                                  color: cor, fontSize: 13, fontWeight: atual ? FontWeight.w700 : FontWeight.w500)),
                        ),
                        if (podeVoltar)
                          const Icon(Icons.undo_rounded, size: 14, color: SnColors.textFaint),
                      ]),
                    ),
                  ),
                ),
                if (i < _totalEtapas - 1)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.only(left: 22),
                      width: 1.5,
                      height: 8,
                      color: feita ? SnColors.brand.withValues(alpha: 0.5) : SnColors.border,
                    ),
                  ),
              ]);
            },
          ),
        ),
        const Divider(height: SnSpace.x5, color: SnColors.border),
        Row(children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: os.corPrioridade, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Prioridade ${os.prioridade}',
                style: SnText.muted.copyWith(fontSize: 12)),
          ),
        ]),
        const SizedBox(height: 4),
        Text('Seu progresso fica salvo — pode fechar e voltar depois.',
            style: SnText.muted.copyWith(fontSize: 11.5)),
      ]),
    );
  }

  Widget _navegacaoDesk() {
    final destaque = _etapaAtual == 0 && statusAtual == 'em_deslocamento' ? Colors.orange : SnColors.brand;
    return Container(
      padding: const EdgeInsets.fromLTRB(SnSpace.x5, SnSpace.x3, SnSpace.x5, SnSpace.x3),
      decoration: const BoxDecoration(
        color: SnColors.surface2,
        border: Border(top: BorderSide(color: SnColors.border)),
      ),
      child: Row(children: [
        if (_etapaAtual > 0)
          SnBotao('Anterior',
              icone: Icons.arrow_back_rounded,
              onTap: _isLoading ? null : () => setState(() => _etapaAtual--)),
        const Spacer(),
        if (_etapaAtual < _totalEtapas - 1 && _etapaAtual > 0)
          Padding(
            padding: const EdgeInsets.only(right: SnSpace.x3),
            child: Text('Próxima: ${_getNomeEtapa(_etapaAtual + 1)}', style: SnText.muted.copyWith(fontSize: 12.5)),
          ),
        SizedBox(
          height: 40,
          child: SnBotao.primario(
            _rotuloProximoDesk(),
            icone: _etapaAtual == _totalEtapas - 1
                ? Icons.task_alt_rounded
                : (_etapaAtual == 0 && statusAtual == 'pendente'
                    ? Icons.directions_car_rounded
                    : (_etapaAtual == 0 && statusAtual == 'em_deslocamento'
                        ? Icons.place_rounded
                        : Icons.arrow_forward_rounded)),
            cor: destaque,
            carregando: _isLoading,
            onTap: _isLoading ? null : _proximaEtapa,
          ),
        ),
      ]),
    );
  }

  Widget _buildHeader() {
    final corPrioridade = os.corPrioridade;

    return Container(
      padding: EdgeInsets.only(
        top: MediaQuery.of(context).padding.top + 10,
        bottom: 16, left: 16, right: 16,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            corPrioridade,
            corPrioridade.withOpacity(0.7),
          ],
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () => Navigator.pop(context),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.arrow_back_rounded,
                      color: Colors.white, size: 20),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('OS #${os.numeroOs}',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold)),
                    Text(_getNomeEtapa(_etapaAtual),
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12)),
                  ],
                ),
              ),
              // Indicadores de etapa
              Row(
                children: List.generate(_totalEtapas, (i) {
                  final concluida = i < _etapaAtual;
                  final atual = i == _etapaAtual;
                  return Container(
                    width: atual ? 16 : 6,
                    height: 6,
                    margin: const EdgeInsets.only(left: 3),
                    decoration: BoxDecoration(
                      color: concluida || atual
                          ? Colors.white
                          : Colors.white38,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  );
                }),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Barra de progresso
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: LinearProgressIndicator(
                    value: (_etapaAtual + 1) / _totalEtapas,
                    minHeight: 6,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                        Color(0xFF00FF88)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text('${_etapaAtual + 1}/$_totalEtapas',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 12)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBotoesNavegacao() {
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(16, 14, 16, 14 + bottomPadding),
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        border: Border(
            top: BorderSide(color: Colors.white.withOpacity(0.06))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Botão "Reagendar" (cliente ausente): só na etapa 0 e com o técnico
          // em campo (deslocamento/execução). Fica ao lado do "Cheguei ao Local".
          if ((_etapaAtual == 0 || _etapaAtual == _totalEtapas - 1) &&
              (statusAtual == 'em_deslocamento' ||
                  statusAtual == 'em_execucao'))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isLoading ? null : _reagendarOS,
                      icon: const Icon(Icons.event_busy_rounded, size: 18),
                      label: const Text('Reagendar',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.bold)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.orange,
                        side: const BorderSide(color: Colors.orange),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isLoading ? null : _encaminharOS,
                      icon: const Icon(Icons.forward_to_inbox_rounded,
                          size: 18),
                      label: const Text('Encaminhar',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.bold)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF3B9EFF),
                        side: const BorderSide(color: Color(0xFF3B9EFF)),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Row(
        children: [
          if (_etapaAtual > 0) ...[
            Expanded(
              child: OutlinedButton(
                onPressed: () => setState(() => _etapaAtual--),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white54,
                  side: const BorderSide(color: Colors.white12),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.arrow_back_rounded, size: 16),
                    SizedBox(width: 6),
                    Text('Anterior',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: ElevatedButton(
              onPressed: _isLoading ? null : _proximaEtapa,
              style: ElevatedButton.styleFrom(
                backgroundColor: _isLoading
                    ? Colors.grey.shade700
                    : (_etapaAtual == 0 && statusAtual == 'em_deslocamento'
                    ? Colors.orange
                    : const Color(0xFF00FF88)),
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
              ),
              child: _isLoading
                  ? const SizedBox(
                  height: 20, width: 20,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.5, color: Colors.white))
                  : Text(
                _etapaAtual == 0
                    ? (statusAtual == 'pendente'
                    ? '🚗 Iniciar Deslocamento'
                    : statusAtual == 'em_deslocamento'
                    ? '📍 Cheguei ao Local'
                    : 'Próximo')
                    : (_etapaAtual == _totalEtapas - 1
                    ? 'Finalizar OS'
                    : 'Próximo'),
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
        ],
      ),
    );
  }

  // ── Widgets visuais ──────────────────────────────────────────

  Widget _buildTituloEtapa({
    required IconData icone,
    required String titulo,
    required String descricao,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF00FF88).withOpacity(0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: const Color(0xFF00FF88).withOpacity(0.2)),
          ),
          child: Icon(icone, color: const Color(0xFF00FF88), size: 22),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(titulo,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.3)),
              const SizedBox(height: 4),
              Text(descricao,
                  style: const TextStyle(
                      color: Colors.white38, fontSize: 12)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCard({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.07)),
      ),
      child: child,
    );
  }

  Widget _buildResumoCard({
    required String titulo,
    required IconData icone,
    required String conteudo,
    required int editarEtapa,
  }) {
    final ok = !conteudo.contains('✗') && !conteudo.contains('Não');
    final cor = ok ? const Color(0xFF00FF88) : Colors.orange;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cor.withOpacity(0.15)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: cor.withOpacity(0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icone, color: cor, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(titulo,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 13)),
                const SizedBox(height: 2),
                Text(conteudo,
                    style: const TextStyle(
                        color: Colors.white38, fontSize: 11),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _etapaAtual = editarEtapa),
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.06),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.edit_rounded,
                  color: Color(0xFF00FF88), size: 15),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    int maxLines = 1,
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: Colors.white54),
        hintStyle: const TextStyle(color: Colors.white24),
        filled: true,
        fillColor: const Color(0xFF111111),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.white.withOpacity(0.08))),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(
                color: Color(0xFF00FF88), width: 1.5)),
      ),
    );
  }

}

class _FinalizacaoProgressDialog extends StatefulWidget {
  const _FinalizacaoProgressDialog();

  @override
  State<_FinalizacaoProgressDialog> createState() =>
      _FinalizacaoProgressDialogState();
}

class _FinalizacaoProgressDialogState
    extends State<_FinalizacaoProgressDialog> {
  int _stepAtual = 0;
  Timer? _timer;

  static const _steps = [
    (Icons.save_rounded,       '💾 Salvando dados...'),
    (Icons.picture_as_pdf,     '📄 Gerando PDF APR...'),
    (Icons.picture_as_pdf,     '📄 Gerando PDF OS...'),
    (Icons.cloud_upload_rounded,'🔗 Conectando ao IXC...'),
    (Icons.inventory_2_rounded, '📦 Enviando materiais...'),
    (Icons.check_rounded,       '✅ Finalizando OS...'),
    (Icons.photo_camera_rounded,'📸 Enviando fotos e PDFs...'),
  ];

  @override
  void initState() {
    super.initState();
    // Avança um passo a cada ~3.5s (total ~24s para 7 etapas)
    _timer = Timer.periodic(const Duration(milliseconds: 3500), (t) {
      if (!mounted) { t.cancel(); return; }
      if (_stepAtual < _steps.length - 1) {
        setState(() => _stepAtual++);
      } else {
        t.cancel();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1A1A1A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 52, height: 52,
              child: CircularProgressIndicator(
                  color: Color(0xFF00FF88), strokeWidth: 3),
            ),
            const SizedBox(height: 18),
            const Text('Finalizando OS',
                style: TextStyle(color: Colors.white, fontSize: 18,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            const Text('Aguarde, isso pode levar alguns segundos...',
                style: TextStyle(color: Colors.white38, fontSize: 12),
                textAlign: TextAlign.center),
            const SizedBox(height: 20),
            ...List.generate(_steps.length, (i) {
              final done    = i < _stepAtual;
              final current = i == _stepAtual;
              final cor = done
                  ? const Color(0xFF00FF88)
                  : current ? Colors.orange : Colors.white24;
              return Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Row(children: [
                  Icon(
                    done
                        ? Icons.check_circle_rounded
                        : current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off_rounded,
                    color: cor, size: 17,
                  ),
                  const SizedBox(width: 10),
                  Text(_steps[i].$2,
                      style: TextStyle(color: cor, fontSize: 13)),
                ]),
              );
            }),
          ],
        ),
      ),
    );
  }
}
/// Mini-gráfico do sinal da ONU ao longo dos dias.
///
/// Escala pelo PRÓPRIO intervalo da série (não por uma faixa fixa de dBm):
/// enlaces variam de -17 a -28 e uma escala fixa achataria a linha até parecer
/// reta. Aqui uma queda de 3 dB aparece como queda, que é o ponto.
class _SparklineSinal extends CustomPainter {
  final List<double> valores;
  final Color cor;

  _SparklineSinal(this.valores, this.cor);

  @override
  void paint(Canvas canvas, Size size) {
    if (valores.length < 2) return;

    final menor = valores.reduce((a, b) => a < b ? a : b);
    final maior = valores.reduce((a, b) => a > b ? a : b);
    // Série praticamente reta: fixa uma faixa mínima de 1 dB, senão o ruído de
    // 0,05 dB viraria uma montanha-russa visual e assustaria à toa.
    final faixa = (maior - menor) < 1.0 ? 1.0 : (maior - menor);
    final base = (maior - menor) < 1.0 ? (maior + menor) / 2 - 0.5 : menor;

    final dx = size.width / (valores.length - 1);
    // dBm é negativo: quanto MAIOR o valor, melhor → topo do gráfico.
    double y(double v) => size.height - ((v - base) / faixa) * size.height;

    final caminho = Path();
    for (var i = 0; i < valores.length; i++) {
      final px = i * dx;
      final py = y(valores[i]).clamp(1.0, size.height - 1);
      i == 0 ? caminho.moveTo(px, py) : caminho.lineTo(px, py);
    }

    // Preenchimento suave embaixo da linha, só pra dar corpo ao gráfico.
    final area = Path.from(caminho)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(area, Paint()..color = cor.withOpacity(0.10));

    canvas.drawPath(
      caminho,
      Paint()
        ..color = cor
        ..strokeWidth = 1.8
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );

    // Bolinha no ponto mais recente (o valor de agora).
    canvas.drawCircle(
      Offset(size.width, y(valores.last).clamp(1.0, size.height - 1)),
      3,
      Paint()..color = cor,
    );
  }

  @override
  bool shouldRepaint(_SparklineSinal old) =>
      old.valores != valores || old.cor != cor;
}

/// Tabela completa do histórico de sinal da ONU — espelha a tela do IXC
/// (RX, TX, temperatura, voltagem, data), com o resumo e o gráfico no topo.
///
/// Busca sob demanda: são ~84 linhas, não vale carregar em toda abertura de OS.
class _HistoricoSinalSheet extends StatefulWidget {
  final String osId;
  const _HistoricoSinalSheet({required this.osId});

  @override
  State<_HistoricoSinalSheet> createState() => _HistoricoSinalSheetState();
}

class _HistoricoSinalSheetState extends State<_HistoricoSinalSheet> {
  bool _carregando = true;
  List<dynamic> _leituras = [];
  Map<String, dynamic>? _resumo;
  List<dynamic> _sessoes = [];
  Map<String, dynamic>? _resumoConexao;
  String? _onu;
  String? _login;
  String? _motivo;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    final d = await OrdemServicoService().buscarHistoricoSinal(widget.osId);
    if (!mounted) return;
    setState(() {
      _carregando = false;
      _leituras = (d?['leituras'] as List?) ?? [];
      _resumo = d?['resumo'] is Map ? Map<String, dynamic>.from(d!['resumo']) : null;
      _sessoes = (d?['sessoes'] as List?) ?? [];
      _resumoConexao =
          d?['resumo_conexao'] is Map ? Map<String, dynamic>.from(d!['resumo_conexao']) : null;
      _onu = d?['onu'] as String?;
      _login = d?['login'] as String?;
      _motivo = d?['motivo'] as String?;
    });
  }

  /// "19/08 15:04" — dia e hora bastam; o ano só polui numa lista de 10 dias.
  String _data(dynamic v) {
    final s = v?.toString() ?? '';
    if (s.length < 16) return s;
    return '${s.substring(8, 10)}/${s.substring(5, 7)} ${s.substring(11, 16)}';
  }

  String _n(dynamic v, {int casas = 2}) {
    if (v == null) return '—';
    final d = v is num ? v.toDouble() : double.tryParse(v.toString());
    return d == null ? '—' : d.toStringAsFixed(casas).replaceAll('.', ',');
  }

  /// 🔌 Quedas de conexão no período (RADIUS).
  ///
  /// Mostra só as quedas que INTERESSAM: sessão curta ou perda de link. O
  /// provedor reautentica o PPPoE periodicamente e essas sessões encerradas
  /// não são queda — listá-las faria todo cliente parecer problemático.
  Widget _blocoQuedas() {
    final c = _resumoConexao;
    if (c == null) return const SizedBox.shrink();

    final Color cor = switch (c['comportamento']) {
      'flapping' => Colors.red.shade300,
      'quedas_link' => Colors.red.shade300,
      'quedas_pontuais' => const Color(0xFFFFB800),
      _ => const Color(0xFF00FF88),
    };
    final online = c['online'] == true;

    // Só as anormais — mesma régua da análise no servidor.
    final quedas = _sessoes.where((s) {
      final m = s as Map;
      final causa = (m['causa'] ?? '').toString();
      final dur = (m['duracao'] as num?)?.toInt() ?? 0;
      return causa.isNotEmpty &&
          (RegExp('lost-?carrier', caseSensitive: false).hasMatch(causa) ||
              (dur > 0 && dur < 1800));
    }).take(6).toList();

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cor.withOpacity(0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cor.withOpacity(0.3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 8, height: 8,
            decoration: BoxDecoration(
                color: online ? const Color(0xFF00FF88) : Colors.red.shade300,
                shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(online ? 'Online agora' : 'OFFLINE agora',
              style: TextStyle(
                  color: online ? const Color(0xFF00FF88) : Colors.red.shade300,
                  fontSize: 12,
                  fontWeight: FontWeight.bold)),
          const Spacer(),
          Text('${c['quedas']} queda(s) em 10 dias',
              style: TextStyle(color: cor, fontSize: 11, fontWeight: FontWeight.w600)),
        ]),
        if (quedas.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('ÚLTIMAS QUEDAS',
              style: TextStyle(
                  color: Colors.white38,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5)),
          const SizedBox(height: 3),
          ...quedas.map((s) {
            final m = s as Map;
            final dur = (m['duracao'] as num?)?.toInt() ?? 0;
            final min = (dur / 60).round();
            return Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(children: [
                SizedBox(
                  width: 96,
                  child: Text(_dataRadius(m['fim'] ?? m['inicio']),
                      style: const TextStyle(color: Colors.white70, fontSize: 11)),
                ),
                Expanded(
                  child: Text('${m['causa']}',
                      style: TextStyle(color: cor, fontSize: 11)),
                ),
                Text(min < 60 ? 'durou ${min}min' : 'durou ${(min / 60).round()}h',
                    style: const TextStyle(color: Colors.white38, fontSize: 11)),
              ]),
            );
          }),
        ] else ...[
          const SizedBox(height: 4),
          const Text('Sem quedas anormais — as sessões encerradas são reautenticação de rotina.',
              style: TextStyle(color: Colors.white38, fontSize: 11)),
        ],
      ]),
    );
  }

  /// "19/08 10:27" a partir de "19/08/2026 10:27:43" (formato do radacct).
  String _dataRadius(dynamic v) {
    final s = v?.toString() ?? '';
    final m = RegExp(r'^(\d{2})/(\d{2})/\d{4} (\d{2}):(\d{2})').firstMatch(s);
    return m == null ? s : '${m[1]}/${m[2]} ${m[3]}:${m[4]}';
  }

  Widget _colTitulo(String t) => Expanded(
        child: Text(t,
            textAlign: TextAlign.right,
            style: const TextStyle(
                color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold)),
      );

  @override
  Widget build(BuildContext context) {
    final r = _resumo;
    // Cor pelo comportamento, igual ao card do briefing — o técnico já associou.
    final cor = switch (r?['comportamento']) {
      'degradando' => Colors.red.shade300,
      'instavel' => const Color(0xFFFFB800),
      'ruim_estavel' => const Color(0xFFFFB800),
      _ => const Color(0xFF00FF88),
    };

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.85,
      child: Column(
        children: [
          Container(
            width: 38,
            height: 4,
            margin: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
                color: Colors.white24, borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              Icon(Icons.show_chart_rounded, color: cor, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Histórico técnico',
                    style: TextStyle(
                        color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white54, size: 20),
                onPressed: () => Navigator.pop(context),
              ),
            ]),
          ),
          if (_login != null || _onu != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  [if (_login != null) _login!, if (_onu != null) _onu!].join('  ·  '),
                  style: const TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ),
            ),
          if (_carregando)
            const Expanded(
              child: Center(
                  child: CircularProgressIndicator(
                      color: Color(0xFF00FF88), strokeWidth: 2)),
            )
          else if (_leituras.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _motivo != null
                        ? 'Sem histórico: $_motivo'
                        : 'Nenhuma medição de sinal para este cliente nos últimos 10 dias.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white38, fontSize: 13),
                  ),
                ),
              ),
            )
          else ...[
            if (r != null)
              Container(
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cor.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cor.withOpacity(0.3)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(
                    height: 46,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _SparklineSinal(
                        (r['serie'] as List?)
                                ?.map((e) =>
                                    (e is Map ? (e['v'] as num?)?.toDouble() : null))
                                .whereType<double>()
                                .toList() ??
                            [],
                        cor,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'atual ${_n(r['atual'])}  ·  melhor ${_n(r['melhor'])}  ·  '
                    'pior ${_n(r['pior'])}  ·  perda ${_n(r['perda'])} dB',
                    style:
                        TextStyle(color: cor, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  if (r['temperatura_max'] != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'temperatura máxima ${_n(r['temperatura_max'], casas: 0)}°C'
                        '${(r['temperatura_max'] as num) >= 60 ? '  ⚠️ alta' : ''}',
                        style: const TextStyle(color: Colors.white38, fontSize: 11),
                      ),
                    ),
                ]),
              ),
            _blocoQuedas(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: Colors.white.withOpacity(0.04),
              child: Row(children: [
                const SizedBox(
                  width: 84,
                  child: Text('Data',
                      style: TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          fontWeight: FontWeight.bold)),
                ),
                _colTitulo('RX'),
                _colTitulo('TX'),
                _colTitulo('Temp'),
                _colTitulo('Volt'),
              ]),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: _leituras.length,
                itemBuilder: (_, i) {
                  final p = _leituras[i] as Map;
                  final temp = (p['temperatura'] as num?)?.toDouble();
                  // Temperatura alta é o dado que mais passa despercebido — já
                  // achou uma ONU superaquecendo em produção, com sinal bom.
                  final quente = temp != null && temp >= 60;
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                    decoration: BoxDecoration(
                      border: Border(
                          bottom: BorderSide(color: Colors.white.withOpacity(0.05))),
                      color:
                          i.isEven ? Colors.transparent : Colors.white.withOpacity(0.02),
                    ),
                    child: Row(children: [
                      SizedBox(
                        width: 84,
                        child: Text(_data(p['data']),
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 12)),
                      ),
                      Expanded(
                        child: Text(_n(p['rx']),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                                color: cor,
                                fontSize: 12,
                                fontWeight: FontWeight.w600)),
                      ),
                      Expanded(
                        child: Text(_n(p['tx']),
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 12)),
                      ),
                      Expanded(
                        child: Text(_n(temp, casas: 0),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                                color: quente
                                    ? Colors.orange.shade300
                                    : Colors.white54,
                                fontSize: 12,
                                fontWeight:
                                    quente ? FontWeight.bold : FontWeight.normal)),
                      ),
                      Expanded(
                        child: Text(_n(p['voltagem']),
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                                color: Colors.white38, fontSize: 12)),
                      ),
                    ]),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Text('${_leituras.length} medições · mais recente primeiro',
                  style: const TextStyle(color: Colors.white24, fontSize: 11)),
            ),
          ],
        ],
      ),
    );
  }
}
