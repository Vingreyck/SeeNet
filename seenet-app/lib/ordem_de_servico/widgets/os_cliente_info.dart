// lib/ordem_de_servico/widgets/os_cliente_info.dart
// Bloco de dados do cliente reutilizado no OS card E na etapa de Localização do
// wizard — garante que os dois mostrem EXATAMENTE os mesmos dados. Inclui copiar
// (nome/login/senha) e o botão "Limpar MAC".
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/ordem_servico_model.dart';
import '../../services/ordem_servico_service.dart';

class OSClienteInfo extends StatefulWidget {
  final OrdemServico os;
  final bool mostrarNome;         // mostra a linha "Cliente" (wizard sim; card não, já tem no topo)
  final bool permitirLimparMac;   // mostra o botão "Limpar MAC" (precisa de idLogin)
  final bool permitirEditarEndereco; // técnico corrige o endereço em campo (só no wizard)
  /// Sinal da ONU com explicação do que o número significa (só no wizard — no
  /// card da lista fica só a linha curta, senão cada card cresce demais).
  final bool detalharSinal;

  const OSClienteInfo({
    super.key,
    required this.os,
    this.mostrarNome = false,
    this.permitirLimparMac = true,
    this.permitirEditarEndereco = false,
    this.detalharSinal = false,
  });

  @override
  State<OSClienteInfo> createState() => _OSClienteInfoState();
}

class _OSClienteInfoState extends State<OSClienteInfo> {
  static const _verde = Color(0xFF00FF88);
  bool _limpandoMac = false;
  bool _salvandoEndereco = false;

  // Correções feitas aqui na tela. O objeto OrdemServico é imutável, então em
  // vez de recarregar a OS inteira só pra mostrar o novo texto, guardamos o
  // valor corrigido e ele tem prioridade na exibição.
  final Map<String, String> _corrigidos = {};

  OrdemServico get os => widget.os;

  String? _campo(String chave, String? original) =>
      _corrigidos.containsKey(chave) ? _corrigidos[chave] : original;

  void _copiar(String rotulo, String valor) {
    Clipboard.setData(ClipboardData(text: valor));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('$rotulo copiado'),
      backgroundColor: _verde,
      duration: const Duration(seconds: 1),
    ));
  }

  Future<void> _limparMac() async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF232323),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Limpar MAC?',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: const Text(
          'Isso libera o MAC gravado no login do cliente. Ele vai precisar reconectar o equipamento. Deseja continuar?',
          style: TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.orange, foregroundColor: Colors.black),
            child: const Text('Limpar MAC'),
          ),
        ],
      ),
    );
    if (confirmar != true) return;

    setState(() => _limpandoMac = true);
    final res = await OrdemServicoService().limparMac(os.id);
    if (!mounted) return;
    setState(() => _limpandoMac = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(res['message']?.toString() ?? ''),
      backgroundColor: res['ok'] == true ? _verde : Colors.red,
    ));
  }

  // 🏠 Corrigir o endereço em campo. Salva no SeeNet E no cadastro do login no
  // IXC — então a próxima OS deste cliente já vem certa.
  Future<void> _editarEndereco() async {
    // Trava anti-duplo-clique: no teste de 31/jul a correção chegou DUAS vezes
    // no backend (2 mensagens de auditoria com 1s de diferença).
    if (_salvandoEndereco) return;

    final ctrls = <String, TextEditingController>{
      'endereco':    TextEditingController(text: _campo('endereco', os.clienteEndereco) ?? ''),
      'numero':      TextEditingController(text: _campo('numero', os.clienteNumero) ?? ''),
      'bairro':      TextEditingController(text: _campo('bairro', os.clienteBairro) ?? ''),
      'cep':         TextEditingController(text: _campo('cep', os.clienteCep) ?? ''),
      'complemento': TextEditingController(text: _campo('complemento', os.clienteComplemento) ?? ''),
      'referencia':  TextEditingController(text: _campo('referencia', os.clienteReferencia) ?? ''),
    };
    const rotulos = {
      'endereco': 'Endereço (rua)', 'numero': 'Número', 'bairro': 'Bairro',
      'cep': 'CEP', 'complemento': 'Complemento', 'referencia': 'Ponto de referência',
    };

    Widget campo(String chave) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextField(
            controller: ctrls[chave],
            style: const TextStyle(color: Colors.white, fontSize: 14),
            keyboardType: (chave == 'numero' || chave == 'cep')
                ? TextInputType.number : TextInputType.text,
            maxLines: chave == 'referencia' ? 2 : 1,
            decoration: InputDecoration(
              labelText: rotulos[chave],
              labelStyle: const TextStyle(color: Colors.white38, fontSize: 12),
              filled: true,
              fillColor: const Color(0xFF111111),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
          ),
        );

    final salvar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Corrigir endereço',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Corrija o que estiver errado. Isso também atualiza o cadastro do '
                'cliente no IXC, então as próximas OS já vêm certas.',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              const SizedBox(height: 14),
              ...ctrls.keys.map(campo),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            onPressed: () {
              // canPop evita que o 2º toque feche a TELA que está atrás.
              if (Navigator.canPop(ctx)) Navigator.pop(ctx, true);
            },
            style: ElevatedButton.styleFrom(
                backgroundColor: _verde, foregroundColor: Colors.black),
            child: const Text('Salvar', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (salvar != true) {
      for (final c in ctrls.values) { c.dispose(); }
      return;
    }

    // Manda só o que realmente mudou.
    final atuais = {
      'endereco':    _campo('endereco', os.clienteEndereco) ?? '',
      'numero':      _campo('numero', os.clienteNumero) ?? '',
      'bairro':      _campo('bairro', os.clienteBairro) ?? '',
      'cep':         _campo('cep', os.clienteCep) ?? '',
      'complemento': _campo('complemento', os.clienteComplemento) ?? '',
      'referencia':  _campo('referencia', os.clienteReferencia) ?? '',
    };
    final mudou = <String, String>{};
    ctrls.forEach((chave, ctrl) {
      final novo = ctrl.text.trim();
      if (novo != atuais[chave]) mudou[chave] = novo;
    });
    for (final c in ctrls.values) { c.dispose(); }

    if (mudou.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Nada foi alterado'), backgroundColor: Colors.white24));
      return;
    }

    setState(() => _salvandoEndereco = true);
    final res = await OrdemServicoService().atualizarEndereco(os.id, mudou);
    if (!mounted) return;
    setState(() => _salvandoEndereco = false);
    if (res['ok'] == true) setState(() => _corrigidos.addAll(mudou));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(res['message']?.toString() ?? ''),
      backgroundColor: res['ok'] == true ? _verde : Colors.red,
    ));
  }

  // Linha "Rótulo: valor" com botão de copiar opcional.
  Widget _linha(String rotulo, String? valor, {bool copiavel = false, IconData? icone}) {
    final v = (valor != null && valor.trim().isNotEmpty) ? valor.trim() : '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icone != null) ...[
            Icon(icone, color: Colors.white38, size: 14),
            const SizedBox(width: 6),
          ],
          SizedBox(
            width: icone != null ? 78 : 92,
            child: Text('$rotulo:',
                style: const TextStyle(color: Colors.white38, fontSize: 12)),
          ),
          Expanded(
            child: Text(v,
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ),
          if (copiavel && v.isNotEmpty)
            GestureDetector(
              onTap: () => _copiar(rotulo, v),
              child: const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(Icons.copy_rounded, color: Colors.white38, size: 15),
              ),
            ),
        ],
      ),
    );
  }

  // Status de conexão (Online/Offline) — FOTO de quando a OS foi sincronizada
  // com o IXC, não é ao vivo (pode estar desatualizado se a OS estiver aberta
  // há um tempo). Por isso o texto avisa "na sincronização".
  /// 🔒 Linha de situação do contrato/acesso: bolinha colorida + texto, no mesmo
  /// formato da linha "Conexão". Informação velha demais (o servidor renova a
  /// cada ~30 min) perde a cor e avisa — "bloqueado" de ontem não pode parecer
  /// o estado de agora, o cliente pode ter pago.
  Widget _linhaStatusContrato({
    required IconData icone,
    required String rotulo,
    required String texto,
    required NivelStatusContrato nivel,
  }) {
    final velho = os.statusContratoDesatualizado;
    final Color cor;
    if (velho) {
      cor = Colors.white54;
    } else {
      switch (nivel) {
        case NivelStatusContrato.ok:
          cor = _verde;
          break;
        case NivelStatusContrato.atencao:
          cor = Colors.orange.shade300;
          break;
        case NivelStatusContrato.ruim:
          cor = Colors.red.shade300;
          break;
        case NivelStatusContrato.desconhecido:
          cor = Colors.white70;
          break;
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icone, color: Colors.white38, size: 14),
          const SizedBox(width: 6),
          SizedBox(
            width: 78,
            child: Text('$rotulo:',
                style: const TextStyle(color: Colors.white38, fontSize: 12)),
          ),
          Container(
              width: 7, height: 7,
              margin: const EdgeInsets.only(top: 3, right: 5),
              decoration: BoxDecoration(color: cor, shape: BoxShape.circle)),
          Expanded(
            child: Text(
              velho ? '$texto (desatualizado)' : texto,
              style: TextStyle(color: cor, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _linhaStatusConexao() {
    final online = os.statusConexaoOnline!;
    final cor = online ? _verde : Colors.red.shade300;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.wifi_rounded, color: Colors.white38, size: 14),
          const SizedBox(width: 6),
          const SizedBox(
            width: 78,
            child: Text('Conexão:',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
          ),
          Container(width: 7, height: 7,
              margin: const EdgeInsets.only(top: 3, right: 5),
              decoration: BoxDecoration(color: cor, shape: BoxShape.circle)),
          Expanded(
            child: Text(
              online ? 'Online (na sincronização)' : 'Offline (na sincronização)',
              style: TextStyle(color: cor, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  // 📡 Sinal óptico da ONU. Classificação por regra fixa (ver OrdemServico),
  // não por IA — é aritmética e precisa dar sempre o mesmo resultado.
  //
  // A idade da medição fica SEMPRE visível: a fibra só é consultada na 1ª
  // sincronização da OS, então uma OS parada há dias carrega leitura velha.
  // Mostrar "-27,96 dBm" sem dizer "há 3 dias" faria o técnico tomar decisão
  // com base em dado vencido.
  Widget _linhaSinal() {
    final Color cor;
    final IconData icone;
    switch (os.nivelSinal) {
      case NivelSinal.bom:
        cor = _verde;
        icone = Icons.signal_cellular_alt_rounded;
      case NivelSinal.atencao:
        cor = const Color(0xFFFFB800);
        icone = Icons.signal_cellular_alt_2_bar_rounded;
      case NivelSinal.critico:
        cor = Colors.red.shade300;
        icone = Icons.signal_cellular_alt_1_bar_rounded;
      case NivelSinal.desconhecido:
        cor = Colors.white38;
        icone = Icons.signal_cellular_off_rounded;
    }

    final velho = os.sinalDesatualizado;
    // Medição vencida entra em cinza: o número continua à vista como
    // referência, mas sem a cor de diagnóstico, que sugeriria "é agora".
    final corValor = velho ? Colors.white54 : cor;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icone, color: Colors.white38, size: 14),
              const SizedBox(width: 6),
              const SizedBox(
                width: 78,
                child: Text('Sinal ONU:',
                    style: TextStyle(color: Colors.white38, fontSize: 12)),
              ),
              Container(
                width: 7, height: 7,
                margin: const EdgeInsets.only(top: 3, right: 5),
                decoration: BoxDecoration(color: corValor, shape: BoxShape.circle),
              ),
              Expanded(
                child: Text(
                  '${os.sinalFormatado} · ${os.sinalIdadeTexto}'
                  '${velho ? ' (antigo)' : ''}',
                  style: TextStyle(
                    color: corValor,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (widget.detalharSinal)
            Padding(
              padding: const EdgeInsets.only(left: 90, top: 2),
              child: Text(
                os.sinalExplicacao,
                style: TextStyle(color: corValor.withOpacity(0.75), fontSize: 11),
              ),
            ),
          if (widget.detalharSinal && (os.onuTemperatura != null || os.onuTipo != null))
            Padding(
              padding: const EdgeInsets.only(left: 90, top: 2),
              child: Text(
                [
                  if (os.onuTipo != null) os.onuTipo!,
                  if (os.onuTemperatura != null)
                    '${os.onuTemperatura!.toStringAsFixed(0)}°C',
                ].join(' · '),
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.mostrarNome)
          _linha('Cliente', os.clienteNome, copiavel: true, icone: Icons.person_outline),

        // Login + Senha (copiáveis)
        if (os.clienteLogin != null)
          _linha('Login', os.clienteLogin, copiavel: true, icone: Icons.wifi_rounded),
        if (os.senhaPppoe != null)
          _linha('Senha', os.senhaPppoe, copiavel: true, icone: Icons.key_rounded),
        if (os.plano != null)
          _linha('Plano', os.plano, icone: Icons.speed_rounded),
        // Logo abaixo do plano: o técnico vê se o cliente está bloqueado antes de
        // sair (cliente cortado por falta de pagamento muda o que se faz lá).
        if (os.contratoTexto.isNotEmpty)
          _linhaStatusContrato(
            icone: Icons.description_outlined,
            rotulo: 'Contrato',
            texto: os.contratoTexto,
            nivel: os.nivelContrato,
          ),
        if (os.acessoTexto.isNotEmpty)
          _linhaStatusContrato(
            icone: Icons.lock_outline_rounded,
            rotulo: 'Acesso',
            texto: os.acessoTexto,
            nivel: os.nivelAcesso,
          ),
        if (os.statusConexaoOnline != null) _linhaStatusConexao(),
        if (os.temSinal) _linhaSinal(),
        if (os.caixaFtth != null)
          _linha('CTO', os.caixaFtth, icone: Icons.hub_outlined),
        if (os.portaFtth != null)
          _linha('Porta', os.portaFtth, icone: Icons.settings_input_hdmi_rounded),

        const SizedBox(height: 8),

        // Painel de endereço (todos os campos; vazio mostra vazio)
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.03),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withOpacity(0.06)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.location_on_outlined, color: Colors.white70, size: 16),
                  const SizedBox(width: 6),
                  const Text('Endereço do cliente',
                      style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
                  const Spacer(),
                  // Corrigir em campo: o cliente às vezes informa uma referência
                  // ou número que não bate com o que está no cadastro.
                  if (widget.permitirEditarEndereco)
                    GestureDetector(
                      onTap: _editarEndereco,
                      child: const Row(
                        children: [
                          Icon(Icons.edit_outlined, color: _verde, size: 14),
                          SizedBox(width: 4),
                          Text('Corrigir',
                              style: TextStyle(color: _verde, fontSize: 12,
                                  fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              _linha('Endereço', _campo('endereco', os.clienteEndereco)),
              _linha('Número', _campo('numero', os.clienteNumero)),
              _linha('Bairro', _campo('bairro', os.clienteBairro)),
              _linha('Cidade', os.clienteCidade),
              _linha('CEP', _campo('cep', os.clienteCep)),
              _linha('Condomínio', os.clienteCondominio),
              _linha('Apartamento', os.clienteApartamento),
              _linha('Complemento', _campo('complemento', os.clienteComplemento)),
              _linha('Referência', _campo('referencia', os.clienteReferencia)),
            ],
          ),
        ),

        // Botão Limpar MAC
        if (widget.permitirLimparMac && os.idLogin != null) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _limpandoMac ? null : _limparMac,
              icon: _limpandoMac
                  ? const SizedBox(
                      width: 16, height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.orange))
                  : const Icon(Icons.wifi_off_rounded, size: 18),
              label: Text(_limpandoMac ? 'Limpando...' : 'Limpar MAC',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.orange,
                side: const BorderSide(color: Colors.orange),
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 🔒 Faixa vermelha de "cliente bloqueado" — pedido da gerência: o técnico tem
/// que ver ANTES de sair que o acesso do cliente está cortado (ex.: bloqueio
/// automático por falta de pagamento), senão vai até lá à toa.
/// Só aparece com informação RECENTE (até 3 h); com dado velho a linha
/// "Acesso" do bloco de dados continua lá, cinza e marcada "(desatualizado)".
class AvisoClienteBloqueado extends StatelessWidget {
  final OrdemServico os;
  final EdgeInsetsGeometry margem;
  const AvisoClienteBloqueado({super.key, required this.os, this.margem = EdgeInsets.zero});

  static bool deveMostrar(OrdemServico os) =>
      !os.statusContratoDesatualizado &&
      (os.acessoBloqueado || os.nivelContrato == NivelStatusContrato.ruim);

  @override
  Widget build(BuildContext context) {
    if (!deveMostrar(os)) return const SizedBox.shrink();
    const vermelho = Color(0xFFEF4444);
    final motivo = os.acessoBloqueado
        ? 'Acesso: ${os.acessoTexto}'
        : 'Contrato: ${os.contratoTexto}';
    return Padding(
      padding: margem,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: vermelho.withOpacity(0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: vermelho.withOpacity(0.55)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.lock_rounded, color: vermelho, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('CLIENTE BLOQUEADO',
                  style: TextStyle(
                      color: vermelho, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.4)),
              const SizedBox(height: 2),
              Text('$motivo — confirme com o financeiro antes de se deslocar.',
                  style: const TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.3)),
            ]),
          ),
        ]),
      ),
    );
  }
}

