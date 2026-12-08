// lib/comercial/banco_horas_screen.dart
//
// 💼 Comercial → Banco de Horas.
// Um card por pessoa do SeeNet (técnicos primeiro) com o saldo do banco de
// horas que vem do VR/Pontomais. Filtro por situação, cada uma com a sua cor:
//   🟢 positivo (a empresa deve horas)   🔴 negativo (a pessoa deve horas)
//   ⚪ neutro (zerado)                    🟠 não vinculado (não achou no VR)
//
// Enquanto o VR não estiver configurado (falta contratar a API e pôr o
// PONTOMAIS_TOKEN no Railway), a tela mostra todo mundo com "aguardando VR"
// e um aviso explicando o que falta — nada quebra.
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../design/sn_desktop.dart';
import 'comercial_service.dart';

class _CorStatus {
  static const positivo = Color(0xFF22C55E);
  static const negativo = Color(0xFFEF4444);
  static const neutro = Color(0xFF9CA3AF);
  static const naoVinculado = Color(0xFFF59E0B);
  static const semDados = Color(0xFF64748B);

  static Color de(StatusSaldo s) {
    switch (s) {
      case StatusSaldo.positivo:
        return positivo;
      case StatusSaldo.negativo:
        return negativo;
      case StatusSaldo.neutro:
        return neutro;
      case StatusSaldo.naoVinculado:
        return naoVinculado;
      case StatusSaldo.semDados:
        return semDados;
    }
  }

  static String rotulo(StatusSaldo s) {
    switch (s) {
      case StatusSaldo.positivo:
        return 'Positivo';
      case StatusSaldo.negativo:
        return 'Negativo';
      case StatusSaldo.neutro:
        return 'Neutro';
      case StatusSaldo.naoVinculado:
        return 'Não vinculado';
      case StatusSaldo.semDados:
        return 'Aguardando VR';
    }
  }
}

const _meses = ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'];
String _dataCurta(DateTime d) => '${d.day} ${_meses[d.month - 1]}';

class BancoHorasScreen extends StatefulWidget {
  const BancoHorasScreen({super.key});

  @override
  State<BancoHorasScreen> createState() => _BancoHorasScreenState();
}

class _BancoHorasScreenState extends State<BancoHorasScreen> {
  final _service = ComercialService();
  final _busca = TextEditingController();

  ResultadoBancoHoras? _dados;
  String? _erro;
  bool _carregando = true;
  StatusSaldo? _filtro; // null = todos
  bool _soTecnicos = false;
  DateTime? _inicio;
  DateTime? _fim;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _busca.dispose();
    super.dispose();
  }

  Future<void> _carregar({bool forcar = false}) async {
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      final r = await _service.bancoDeHoras(inicio: _inicio, fim: _fim, forcar: forcar);
      if (!mounted) return;
      setState(() => _dados = r);
    } catch (e) {
      if (!mounted) return;
      setState(() => _erro = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  void _escolherPeriodo(String opcao) async {
    final hoje = DateTime.now();
    if (opcao == 'mes') {
      _inicio = null; // backend usa 1º do mês → hoje
      _fim = null;
    } else if (opcao == 'anterior') {
      final primeiro = DateTime(hoje.year, hoje.month - 1, 1);
      _inicio = primeiro;
      _fim = DateTime(hoje.year, hoje.month, 0);
    } else {
      final r = await showDateRangePicker(
        context: context,
        firstDate: DateTime(hoje.year - 2),
        lastDate: hoje,
        initialDateRange: _inicio != null && _fim != null
            ? DateTimeRange(start: _inicio!, end: _fim!)
            : DateTimeRange(start: DateTime(hoje.year, hoje.month, 1), end: hoje),
        locale: const Locale('pt', 'BR'),
        builder: (c, child) => Theme(
          data: ThemeData.dark().copyWith(
            colorScheme: const ColorScheme.dark(
              primary: SnColors.brand,
              onPrimary: Colors.black,
              surface: SnColors.surface2,
            ),
          ),
          child: child!,
        ),
      );
      if (r == null) return;
      _inicio = r.start;
      _fim = r.end;
    }
    _carregar();
  }

  List<PessoaBancoHoras> get _filtradas {
    final todas = _dados?.pessoas ?? const <PessoaBancoHoras>[];
    final q = _busca.text.trim().toLowerCase();
    return todas.where((p) {
      if (_filtro != null && p.status != _filtro) return false;
      if (_soTecnicos && p.cargo != 'tecnico') return false;
      if (q.isNotEmpty && !p.nome.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    if (SnDesktop.of(context)) return _buildDesktop(context);
    final largo = MediaQuery.sizeOf(context).width >= SnBreakpoints.tablet;
    return Scaffold(
      backgroundColor: SnColors.bg,
      body: SafeArea(
        child: RefreshIndicator(
          color: SnColors.brand,
          backgroundColor: SnColors.surface2,
          onRefresh: () => _carregar(forcar: true),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _cabecalho(largo)),
              if (_dados != null && !_dados!.temSaldos)
                SliverToBoxAdapter(child: _aviso(_dados!)),
              if (_erro != null) SliverToBoxAdapter(child: _caixaErro(_erro!)),
              if (_dados != null) SliverToBoxAdapter(child: _kpis(_dados!, largo)),
              if (_dados != null) SliverToBoxAdapter(child: _filtros(_dados!)),
              if (_carregando && _dados == null)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator(color: SnColors.brand)),
                )
              else if (_dados != null)
                _grade(largo),
              const SliverToBoxAdapter(child: SizedBox(height: 90)),
            ],
          ),
        ),
      ),
    );
  }

  // ── Cabeçalho ────────────────────────────────────────────────────────────
  Widget _cabecalho(bool largo) {
    final d = _dados;
    final periodo = (d?.inicio != null && d?.fim != null)
        ? '${_dataCurta(d!.inicio!)} – ${_dataCurta(d.fim!)}'
        : (_inicio != null && _fim != null ? '${_dataCurta(_inicio!)} – ${_dataCurta(_fim!)}' : 'Este mês');
    final mostrarTitulo = MediaQuery.sizeOf(context).width < SnBreakpoints.desktop;
    final podeVoltar = Navigator.of(context).canPop();

    return Padding(
      padding: EdgeInsets.fromLTRB(largo ? 24 : 16, 16, largo ? 24 : 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (mostrarTitulo)
            Row(children: [
              if (podeVoltar)
                IconButton(
                  onPressed: () => Get.back(),
                  icon: const Icon(Icons.arrow_back_rounded, color: SnColors.text),
                ),
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('COMERCIAL', style: SnText.label),
                  SizedBox(height: 2),
                  Text('Banco de Horas', style: SnText.title),
                ]),
              ),
            ]),
          if (mostrarTitulo) const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              PopupMenuButton<String>(
                tooltip: 'Período',
                color: SnColors.surface3,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12), side: const BorderSide(color: SnColors.border)),
                onSelected: _escolherPeriodo,
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'mes', child: Text('Este mês', style: TextStyle(color: SnColors.text))),
                  PopupMenuItem(
                      value: 'anterior', child: Text('Mês passado', style: TextStyle(color: SnColors.text))),
                  PopupMenuItem(
                      value: 'datas', child: Text('Escolher datas…', style: TextStyle(color: SnColors.text))),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: SnColors.surface2,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: SnColors.border),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.calendar_month_rounded, size: 16, color: SnColors.brand),
                    const SizedBox(width: 8),
                    Text(periodo, style: SnText.mono),
                    const SizedBox(width: 4),
                    const Icon(Icons.expand_more_rounded, size: 18, color: SnColors.textMuted),
                  ]),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: SnColors.surface2,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: SnColors.border),
                ),
                child: IconButton(
                  tooltip: 'Atualizar agora (ignora o cache)',
                  onPressed: _carregando ? null : () => _carregar(forcar: true),
                  icon: _carregando
                      ? const SizedBox(
                          width: 16, height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: SnColors.brand))
                      : const Icon(Icons.refresh_rounded, size: 19, color: SnColors.text),
                ),
              ),
              if (d?.atualizadoEm != null)
                Text(
                  'Atualizado às ${d!.atualizadoEm!.hour.toString().padLeft(2, '0')}:'
                  '${d.atualizadoEm!.minute.toString().padLeft(2, '0')}${d.cache ? ' (cache)' : ''}',
                  style: SnText.muted,
                ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Avisos ───────────────────────────────────────────────────────────────
  Widget _aviso(ResultadoBancoHoras d) {
    String titulo;
    String texto;
    if (!d.configurado && d.motivo == 'outra_empresa') {
      titulo = 'VR disponível só para a BBnet';
      texto = 'A integração com o VR está ligada a outra empresa.';
    } else if (!d.configurado) {
      titulo = 'Falta conectar o VR (Pontomais)';
      texto = 'Assim que a extensão "API e Webhooks" for contratada e o token for colocado no '
          'Railway (PONTOMAIS_TOKEN), os saldos aparecem aqui sozinhos — sem atualizar o app.';
    } else {
      titulo = 'O VR não respondeu';
      texto = d.erroVr ?? 'Tente de novo em alguns minutos.';
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: SnFadeSlideIn(
        child: SnPanel(
          corBorda: SnColors.amber.withValues(alpha: 0.45),
          cor: const Color(0xFF16130B),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.link_off_rounded, color: SnColors.amber, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(titulo, style: SnText.subtitle.copyWith(color: SnColors.amber)),
                const SizedBox(height: 4),
                Text(texto, style: SnText.muted),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _caixaErro(String msg) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: SnPanel(
          corBorda: SnColors.red.withValues(alpha: 0.5),
          child: Row(children: [
            const Icon(Icons.error_outline_rounded, color: SnColors.red),
            const SizedBox(width: 12),
            Expanded(child: Text(msg, style: SnText.body)),
            TextButton(onPressed: _carregar, child: const Text('Tentar de novo')),
          ]),
        ),
      );

  // ── KPIs (também filtram ao tocar) ───────────────────────────────────────
  Widget _kpis(ResultadoBancoHoras d, bool largo) {
    final tiles = _tilesKpi(d);

    return Padding(
      padding: EdgeInsets.fromLTRB(largo ? 24 : 16, 14, largo ? 24 : 16, 4),
      child: LayoutBuilder(builder: (context, c) {
        final colunas = c.maxWidth >= 760 ? 4 : 2;
        final largura = (c.maxWidth - 12 * (colunas - 1)) / colunas;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (int i = 0; i < tiles.length; i++)
              SizedBox(
                width: largura,
                child: SnFadeSlideIn(atraso: Duration(milliseconds: 60 * i), child: tiles[i]),
              ),
          ],
        );
      }),
    );
  }

  List<Widget> _tilesKpi(ResultadoBancoHoras d) {
    return <Widget>[
      SnStatTile(
        rotulo: 'Positivo',
        valor: d.contagem('positivo'),
        icone: Icons.trending_up_rounded,
        cor: _CorStatus.positivo,
        detalhe: d.temSaldos ? 'soma ${d.texto('saldo_positivo_texto') ?? '—'}' : 'pessoas',
        selecionado: _filtro == StatusSaldo.positivo,
        onTap: () => setState(() => _filtro = _filtro == StatusSaldo.positivo ? null : StatusSaldo.positivo),
      ),
      SnStatTile(
        rotulo: 'Negativo',
        valor: d.contagem('negativo'),
        icone: Icons.trending_down_rounded,
        cor: _CorStatus.negativo,
        detalhe: d.temSaldos ? 'soma ${d.texto('saldo_negativo_texto') ?? '—'}' : 'pessoas',
        selecionado: _filtro == StatusSaldo.negativo,
        onTap: () => setState(() => _filtro = _filtro == StatusSaldo.negativo ? null : StatusSaldo.negativo),
      ),
      SnStatTile(
        rotulo: 'Neutro',
        valor: d.contagem('neutro'),
        icone: Icons.horizontal_rule_rounded,
        cor: _CorStatus.neutro,
        detalhe: 'saldo zerado',
        selecionado: _filtro == StatusSaldo.neutro,
        onTap: () => setState(() => _filtro = _filtro == StatusSaldo.neutro ? null : StatusSaldo.neutro),
      ),
      SnStatTile(
        rotulo: d.temSaldos ? 'Não vinculados' : 'Aguardando VR',
        valor: d.temSaldos ? d.contagem('nao_vinculado') : d.contagem('sem_dados'),
        icone: d.temSaldos ? Icons.link_off_rounded : Icons.hourglass_top_rounded,
        cor: d.temSaldos ? _CorStatus.naoVinculado : _CorStatus.semDados,
        detalhe: d.temSaldos ? 'sem par no VR' : 'de ${d.contagem('total')} pessoas',
        selecionado: _filtro == (d.temSaldos ? StatusSaldo.naoVinculado : StatusSaldo.semDados),
        onTap: () {
          final alvo = d.temSaldos ? StatusSaldo.naoVinculado : StatusSaldo.semDados;
          setState(() => _filtro = _filtro == alvo ? null : alvo);
        },
      ),
    ];
  }

  // ── Filtros + busca ──────────────────────────────────────────────────────
  Widget _filtros(ResultadoBancoHoras d) {
    final opcoes = <(StatusSaldo?, String, Color, int)>[
      (null, 'Todos', SnColors.brand, d.contagem('total')),
      if (d.temSaldos) ...[
        (StatusSaldo.positivo, 'Positivo', _CorStatus.positivo, d.contagem('positivo')),
        (StatusSaldo.negativo, 'Negativo', _CorStatus.negativo, d.contagem('negativo')),
        (StatusSaldo.neutro, 'Neutro', _CorStatus.neutro, d.contagem('neutro')),
        (StatusSaldo.naoVinculado, 'Não vinculado', _CorStatus.naoVinculado, d.contagem('nao_vinculado')),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final o in opcoes)
            SnChip(
              rotulo: o.$2,
              contagem: o.$4,
              cor: o.$3,
              selecionado: _filtro == o.$1,
              onTap: () => setState(() => _filtro = o.$1),
            ),
          SnChip(
            rotulo: 'Só técnicos',
            icone: Icons.engineering_rounded,
            cor: SnColors.tecnico,
            selecionado: _soTecnicos,
            onTap: () => setState(() => _soTecnicos = !_soTecnicos),
          ),
          SizedBox(
            width: 240,
            height: 36,
            child: TextField(
              controller: _busca,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: SnColors.text, fontSize: 13),
              cursorColor: SnColors.brand,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Buscar pessoa…',
                hintStyle: const TextStyle(color: SnColors.textFaint, fontSize: 13),
                prefixIcon: const Icon(Icons.search_rounded, size: 18, color: SnColors.textMuted),
                filled: true,
                fillColor: SnColors.surface2,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(999),
                    borderSide: const BorderSide(color: SnColors.border)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(999),
                    borderSide: BorderSide(color: SnColors.brand.withValues(alpha: 0.6))),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Grade de cards ───────────────────────────────────────────────────────
  Widget _grade(bool largo) {
    final lista = _filtradas;
    if (lista.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(48),
          child: Center(child: Text('Ninguém nesse filtro.', style: SnText.muted)),
        ),
      );
    }
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(largo ? 24 : 16, 10, largo ? 24 : 16, 0),
      sliver: SliverLayoutBuilder(builder: (context, c) {
        final larg = c.crossAxisExtent;
        final colunas = (larg / 300).floor().clamp(1, 5);
        return SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: colunas,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            mainAxisExtent: 168,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) => SnFadeSlideIn(
              atraso: Duration(milliseconds: (i.clamp(0, 16)) * 30),
              child: _CardPessoa(pessoa: lista[i], onTap: () => _detalhe(lista[i])),
            ),
            childCount: lista.length,
          ),
        );
      }),
    );
  }

  void _detalhe(PessoaBancoHoras p) {
    final cor = _CorStatus.de(p.status);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
            decoration: BoxDecoration(
              color: SnColors.surface2,
              borderRadius: BorderRadius.circular(SnRadius.xl),
              border: Border.all(color: cor.withValues(alpha: 0.4)),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                _AvatarCargo(nome: p.nome, cargo: p.cargo, tamanho: 46),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.nome, style: SnText.subtitle),
                    Text(SnColors.cargoLabel(p.cargo),
                        style: TextStyle(color: SnColors.cargo(p.cargo), fontSize: 12.5)),
                  ]),
                ),
                _PilulaStatus(status: p.status),
              ]),
              const SizedBox(height: 18),
              Text('SALDO NO FIM DO PERÍODO', style: SnText.label),
              const SizedBox(height: 4),
              Text(formatarMinutos(p.saldoMin),
                  style: SnText.display.copyWith(color: cor, fontFeatures: const [FontFeature.tabularFigures()])),
              const SizedBox(height: 16),
              Wrap(spacing: 10, runSpacing: 10, children: [
                _Metrica('Saldo inicial', formatarMinutos(p.saldoInicialMin)),
                _Metrica('Variação no período', formatarMinutos(p.variacaoMin)),
                _Metrica('Horas extras', formatarMinutos(p.horasExtrasMin, sinal: false)),
                _Metrica('Faltas', p.faltas?.toString() ?? '—'),
              ]),
              const SizedBox(height: 16),
              if (p.status == StatusSaldo.naoVinculado)
                Text(
                  p.temCpf
                      ? 'Não achamos essa pessoa no VR pelo CPF nem pelo nome. Confira se o nome/CPF é o mesmo nos dois sistemas.'
                      : 'Sem CPF cadastrado no SeeNet e o nome não bateu com o VR. Cadastrar o CPF resolve.',
                  style: SnText.muted,
                ),
              if (p.origem == 'vr')
                const Text('Essa pessoa está no VR, mas não tem conta no SeeNet.', style: SnText.muted),
            ]),
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 🖥️ MODO COMPUTADOR — cabeçalho + indicadores que filtram + tabela com
  // painel de detalhe ao lado (no lugar da folha que sobe no celular).
  // ═══════════════════════════════════════════════════════════════════════
  String? _selChave;

  String _chave(PessoaBancoHoras p) => '${p.usuarioId ?? 'vr'}|${p.nome}';

  String _periodoTexto() {
    final d = _dados;
    if (d?.inicio != null && d?.fim != null) return '${_dataCurta(d!.inicio!)} – ${_dataCurta(d.fim!)}';
    if (_inicio != null && _fim != null) return '${_dataCurta(_inicio!)} – ${_dataCurta(_fim!)}';
    return 'Este mês';
  }

  Widget _buildDesktop(BuildContext context) {
    final d = _dados;
    final lista = _filtradas;
    PessoaBancoHoras? sel;
    for (final p in lista) {
      if (_chave(p) == _selChave) sel = p;
    }

    String? atualizado;
    if (d?.atualizadoEm != null) {
      final a = d!.atualizadoEm!;
      atualizado = 'Atualizado às ${a.hour.toString().padLeft(2, '0')}:${a.minute.toString().padLeft(2, '0')}'
          '${d.cache ? ' (cache)' : ''}';
    }

    final temFiltro = _filtro != null || _soTecnicos || _busca.text.trim().isNotEmpty;

    return SnPage(
      eyebrow: 'COMERCIAL',
      titulo: 'Banco de Horas',
      subtitulo: [
        'Saldo de horas de cada pessoa, direto do VR (Pontomais)',
        if (atualizado != null) atualizado,
      ].join(' · '),
      acento: SnColors.comercial,
      acoes: [
        _botaoPeriodoDesk(),
        SnBotao(
          'Atualizar',
          icone: Icons.refresh_rounded,
          carregando: _carregando,
          dica: 'Busca de novo no VR (ignora o cache)',
          onTap: _carregando ? null : () => _carregar(forcar: true),
        ),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (d != null && !d.temSaldos) ...[
          _avisoDesk(d),
          const SizedBox(height: SnSpace.x4),
        ],
        if (_erro != null) ...[
          SnAviso(
            icone: Icons.error_outline_rounded,
            cor: SnColors.red,
            titulo: 'Não foi possível carregar o banco de horas',
            mensagem: _erro,
            acao: SnBotao('Tentar de novo', icone: Icons.refresh_rounded, onTap: () => _carregar()),
          ),
          const SizedBox(height: SnSpace.x4),
        ],
        if (d != null) ...[
          SnKpiGrade(larguraMin: 220, itens: _tilesKpi(d)),
          const SizedBox(height: SnSpace.x5),
          Row(children: [
            Flexible(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SnSegmentos(
                  itens: [
                    SnSegmento('Todos', contagem: d.contagem('total')),
                    if (d.temSaldos) ...[
                      SnSegmento('Positivo', contagem: d.contagem('positivo'), cor: _CorStatus.positivo),
                      SnSegmento('Negativo', contagem: d.contagem('negativo'), cor: _CorStatus.negativo),
                      SnSegmento('Neutro', contagem: d.contagem('neutro'), cor: _CorStatus.neutro),
                      SnSegmento('Não vinculado',
                          contagem: d.contagem('nao_vinculado'), cor: _CorStatus.naoVinculado),
                    ],
                  ],
                  selecionado: _indiceSegmento(d),
                  onChanged: (i) => setState(() => _filtro = _statusDoSegmento(d, i)),
                ),
              ),
            ),
            const SizedBox(width: SnSpace.x3),
            _toggleTecnicosDesk(),
            const Spacer(),
            if (temFiltro) ...[
              SnBotao.fantasma('Limpar filtros',
                  icone: Icons.filter_alt_off_rounded,
                  onTap: () => setState(() {
                        _filtro = null;
                        _soTecnicos = false;
                        _busca.clear();
                      })),
              const SizedBox(width: SnSpace.x2),
            ],
            SnBusca(
              controller: _busca,
              dica: 'Buscar pessoa…',
              largura: 260,
              onChanged: (_) => setState(() {}),
            ),
          ]),
          const SizedBox(height: SnSpace.x4),
        ],
        Expanded(
          child: SnSplit(
            larguraDetalhe: 400,
            principal: SnTabela<PessoaBancoHoras>(
              itens: lista,
              carregando: _carregando && d == null,
              alturaLinha: 60,
              selecionado: (p) => _chave(p) == _selChave,
              onTap: (p) => setState(() => _selChave = _chave(p) == _selChave ? null : _chave(p)),
              corLateral: (p) => _CorStatus.de(p.status),
              rodape: (n) => '$n ${n == 1 ? 'pessoa' : 'pessoas'} · ${_periodoTexto()}',
              vazio: SnVazio(
                icone: Icons.schedule_rounded,
                titulo: d == null ? 'Carregando o banco de horas…' : 'Ninguém nesse filtro',
                mensagem: d == null ? null : 'Troque a situação ou limpe a busca pra ver todo mundo.',
                acao: temFiltro
                    ? SnBotao('Limpar filtros',
                        icone: Icons.filter_alt_off_rounded,
                        onTap: () => setState(() {
                              _filtro = null;
                              _soTecnicos = false;
                              _busca.clear();
                            }))
                    : null,
              ),
              colunas: [
                SnColuna(
                  titulo: 'Pessoa',
                  flex: 4,
                  ordenarPor: (p) => p.nome.toLowerCase(),
                  celula: (p) => SnCelula(
                    p.nome,
                    sub: p.origem == 'vr' ? 'Só no VR (sem conta no SeeNet)' : SnColors.cargoLabel(p.cargo),
                    lider: _AvatarCargo(nome: p.nome, cargo: p.cargo, tamanho: 32),
                  ),
                ),
                SnColuna(
                  titulo: 'Saldo',
                  largura: 130,
                  numerica: true,
                  ordenarPor: (p) => p.saldoMin ?? -999999,
                  celula: (p) => Text(
                    formatarMinutos(p.saldoMin),
                    style: SnText.number.copyWith(
                      fontSize: 15,
                      color: p.saldoMin == null ? SnColors.textFaint : _CorStatus.de(p.status),
                    ),
                  ),
                ),
                SnColuna(
                  titulo: 'No período',
                  opcional: true,
                  largura: 120,
                  numerica: true,
                  ordenarPor: (p) => p.variacaoMin ?? -999999,
                  celula: (p) => Text(formatarMinutos(p.variacaoMin),
                      style: SnText.mono.copyWith(color: SnColors.textMuted)),
                ),
                SnColuna(
                  titulo: 'Horas extras',
                  opcional: true,
                  largura: 120,
                  numerica: true,
                  ordenarPor: (p) => p.horasExtrasMin ?? -1,
                  celula: (p) => Text(formatarMinutos(p.horasExtrasMin, sinal: false),
                      style: SnText.mono.copyWith(color: SnColors.textMuted)),
                ),
                SnColuna(
                  titulo: 'Faltas',
                  opcional: true,
                  largura: 80,
                  numerica: true,
                  ordenarPor: (p) => p.faltas ?? -1,
                  celula: (p) => Text(p.faltas?.toString() ?? '—',
                      style: SnText.mono.copyWith(
                          color: (p.faltas ?? 0) > 0 ? SnColors.amber : SnColors.textMuted)),
                ),
                SnColuna(
                  titulo: 'Situação',
                  largura: 150,
                  ordenarPor: (p) => p.status.index,
                  celula: (p) => SnBadge(_CorStatus.rotulo(p.status), cor: _CorStatus.de(p.status), ponto: true),
                ),
              ],
            ),
            detalhe: sel == null ? null : _detalheDesk(sel),
          ),
        ),
      ]),
    );
  }

  int _indiceSegmento(ResultadoBancoHoras d) {
    if (_filtro == null || !d.temSaldos) return 0;
    switch (_filtro!) {
      case StatusSaldo.positivo:
        return 1;
      case StatusSaldo.negativo:
        return 2;
      case StatusSaldo.neutro:
        return 3;
      case StatusSaldo.naoVinculado:
        return 4;
      case StatusSaldo.semDados:
        return 0;
    }
  }

  StatusSaldo? _statusDoSegmento(ResultadoBancoHoras d, int i) {
    if (!d.temSaldos) return null;
    return const [null, StatusSaldo.positivo, StatusSaldo.negativo, StatusSaldo.neutro, StatusSaldo.naoVinculado][i];
  }

  Widget _toggleTecnicosDesk() {
    final on = _soTecnicos;
    return Tooltip(
      message: 'Mostrar só os técnicos',
      child: InkWell(
        borderRadius: BorderRadius.circular(SnRadius.md),
        onTap: () => setState(() => _soTecnicos = !_soTecnicos),
        child: AnimatedContainer(
          duration: SnMotion.fast,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: on ? SnColors.tecnico.withValues(alpha: 0.12) : SnColors.surface2,
            borderRadius: BorderRadius.circular(SnRadius.md),
            border: Border.all(color: on ? SnColors.tecnico.withValues(alpha: 0.5) : SnColors.border),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(on ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                size: 16, color: on ? SnColors.tecnico : SnColors.textMuted),
            const SizedBox(width: 8),
            Text('Só técnicos',
                style: TextStyle(
                    color: on ? SnColors.text : SnColors.textMuted, fontSize: 13, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }

  Widget _botaoPeriodoDesk() {
    return PopupMenuButton<String>(
      tooltip: 'Escolher o período',
      color: SnColors.surface3,
      offset: const Offset(0, 42),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SnRadius.md), side: const BorderSide(color: SnColors.border)),
      onSelected: _escolherPeriodo,
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'mes', child: Text('Este mês', style: TextStyle(color: SnColors.text))),
        PopupMenuItem(value: 'anterior', child: Text('Mês passado', style: TextStyle(color: SnColors.text))),
        PopupMenuItem(value: 'datas', child: Text('Escolher datas…', style: TextStyle(color: SnColors.text))),
      ],
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: SnColors.surface2,
          borderRadius: BorderRadius.circular(SnRadius.md),
          border: Border.all(color: SnColors.borderStrong),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.calendar_month_rounded, size: 16, color: SnColors.comercial),
          const SizedBox(width: 8),
          Text(_periodoTexto(), style: SnText.mono.copyWith(fontSize: 13)),
          const SizedBox(width: 4),
          const Icon(Icons.expand_more_rounded, size: 18, color: SnColors.textMuted),
        ]),
      ),
    );
  }

  Widget _avisoDesk(ResultadoBancoHoras d) {
    if (!d.configurado && d.motivo == 'outra_empresa') {
      return const SnAviso(
        icone: Icons.link_off_rounded,
        cor: SnColors.amber,
        titulo: 'VR disponível só para a BBnet',
        mensagem: 'A integração com o VR está ligada a outra empresa.',
      );
    }
    if (!d.configurado) {
      return const SnAviso(
        icone: Icons.link_off_rounded,
        cor: SnColors.amber,
        titulo: 'Falta conectar o VR (Pontomais)',
        mensagem: 'Assim que a extensão "API e Webhooks" for contratada e o token for colocado no Railway '
            '(PONTOMAIS_TOKEN), os saldos aparecem aqui sozinhos — sem atualizar o app.',
      );
    }
    return SnAviso(
      icone: Icons.cloud_off_rounded,
      cor: SnColors.amber,
      titulo: 'O VR não respondeu',
      mensagem: d.erroVr ?? 'Tente de novo em alguns minutos.',
      acao: SnBotao('Tentar de novo', icone: Icons.refresh_rounded, onTap: () => _carregar(forcar: true)),
    );
  }

  Widget _detalheDesk(PessoaBancoHoras p) {
    final cor = _CorStatus.de(p.status);
    final temSaldo = p.saldoMin != null;
    return SnPainelDetalhe(
      topo: Row(children: [
        _AvatarCargo(nome: p.nome, cargo: p.cargo, tamanho: 40),
        const SizedBox(width: SnSpace.x3),
        _PilulaStatus(status: p.status),
      ]),
      titulo: p.nome,
      subtitulo: p.origem == 'vr' ? 'Está no VR, sem conta no SeeNet' : SnColors.cargoLabel(p.cargo),
      onFechar: () => setState(() => _selChave = null),
      corpo: [
        const SizedBox(height: SnSpace.x2),
        Container(
          padding: const EdgeInsets.all(SnSpace.x4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(SnRadius.lg),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [cor.withValues(alpha: 0.14), SnColors.surface2],
            ),
            border: Border.all(color: cor.withValues(alpha: 0.35)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('SALDO NO FIM DO PERÍODO', style: SnText.label),
            const SizedBox(height: 6),
            Text(
              temSaldo ? formatarMinutos(p.saldoMin) : '—',
              style: SnText.display.copyWith(
                color: temSaldo ? cor : SnColors.textFaint,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              !temSaldo
                  ? (p.status == StatusSaldo.semDados ? 'Aguardando a conexão com o VR' : 'Sem par no VR')
                  : (p.saldoMin! > 0
                      ? 'A empresa deve horas a essa pessoa'
                      : p.saldoMin! < 0
                          ? 'Essa pessoa deve horas à empresa'
                          : 'Banco de horas zerado'),
              style: SnText.muted,
            ),
          ]),
        ),
        const SizedBox(height: SnSpace.x5),
        SnRotuloGrupo('Período · ${_periodoTexto()}'),
        SnInfoLinha(icone: Icons.flag_outlined, rotulo: 'Saldo inicial', valor: formatarMinutos(p.saldoInicialMin)),
        SnInfoLinha(icone: Icons.swap_vert_rounded, rotulo: 'Variação', valor: formatarMinutos(p.variacaoMin)),
        SnInfoLinha(
            icone: Icons.more_time_rounded,
            rotulo: 'Horas extras',
            valor: formatarMinutos(p.horasExtrasMin, sinal: false)),
        SnInfoLinha(
          icone: Icons.event_busy_rounded,
          rotulo: 'Faltas',
          valor: p.faltas?.toString() ?? '—',
          corValor: (p.faltas ?? 0) > 0 ? SnColors.amber : null,
        ),
        if (p.status == StatusSaldo.naoVinculado) ...[
          const SizedBox(height: SnSpace.x4),
          SnAviso(
            icone: Icons.link_off_rounded,
            cor: _CorStatus.naoVinculado,
            titulo: 'Não achamos essa pessoa no VR',
            mensagem: p.temCpf
                ? 'Procuramos pelo CPF e pelo nome. Confira se o nome e o CPF são iguais nos dois sistemas.'
                : 'Sem CPF cadastrado no SeeNet e o nome não bateu com o VR. Cadastrar o CPF resolve.',
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
class _CardPessoa extends StatelessWidget {
  final PessoaBancoHoras pessoa;
  final VoidCallback onTap;
  const _CardPessoa({required this.pessoa, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = pessoa;
    final cor = _CorStatus.de(p.status);
    final temSaldo = p.saldoMin != null;
    return SnTilt3D(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(SnRadius.lg),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [cor.withValues(alpha: 0.10), SnColors.surface2, SnColors.surface2],
            stops: const [0, 0.45, 1],
          ),
          border: Border.all(color: cor.withValues(alpha: 0.28)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            _AvatarCargo(nome: p.nome, cargo: p.cargo),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.nome,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: SnColors.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
                Text(SnColors.cargoLabel(p.cargo),
                    style: TextStyle(color: SnColors.cargo(p.cargo), fontSize: 11.5, fontWeight: FontWeight.w600)),
              ]),
            ),
          ]),
          const Spacer(),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  temSaldo ? formatarMinutos(p.saldoMin) : '—',
                  style: SnText.number.copyWith(fontSize: 28, color: temSaldo ? cor : SnColors.textFaint),
                ),
              ),
            ),
            _PilulaStatus(status: p.status),
          ]),
          const SizedBox(height: 6),
          Text(
            temSaldo
                ? 'no período ${formatarMinutos(p.variacaoMin)} · extras ${formatarMinutos(p.horasExtrasMin, sinal: false)}'
                : (p.status == StatusSaldo.semDados ? 'aguardando a conexão com o VR' : 'sem par no VR'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: SnText.muted.copyWith(fontSize: 11.5),
          ),
        ]),
      ),
    );
  }
}

class _AvatarCargo extends StatelessWidget {
  final String nome;
  final String cargo;
  final double tamanho;
  const _AvatarCargo({required this.nome, required this.cargo, this.tamanho = 36});

  @override
  Widget build(BuildContext context) {
    final cor = SnColors.cargo(cargo);
    return Container(
      width: tamanho,
      height: tamanho,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: cor.withValues(alpha: 0.14),
        border: Border.all(color: cor.withValues(alpha: 0.55), width: 1.4),
      ),
      alignment: Alignment.center,
      child: Text(snIniciais(nome),
          style: TextStyle(color: cor, fontWeight: FontWeight.w800, fontSize: tamanho * 0.36)),
    );
  }
}

class _PilulaStatus extends StatelessWidget {
  final StatusSaldo status;
  const _PilulaStatus({required this.status});

  @override
  Widget build(BuildContext context) {
    final cor = _CorStatus.de(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cor.withValues(alpha: 0.45)),
      ),
      child: Text(_CorStatus.rotulo(status),
          style: TextStyle(color: cor, fontSize: 10.5, fontWeight: FontWeight.w700)),
    );
  }
}

class _Metrica extends StatelessWidget {
  final String rotulo;
  final String valor;
  const _Metrica(this.rotulo, this.valor);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 120,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: SnColors.surface3,
        borderRadius: BorderRadius.circular(SnRadius.md),
        border: Border.all(color: SnColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(rotulo, style: SnText.muted.copyWith(fontSize: 11)),
        const SizedBox(height: 4),
        Text(valor, style: SnText.mono.copyWith(fontSize: 15)),
      ]),
    );
  }
}
