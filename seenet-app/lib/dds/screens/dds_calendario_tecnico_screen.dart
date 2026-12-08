// lib/dds/screens/dds_calendario_tecnico_screen.dart
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../services/dds_service.dart';
import '../../design/sn_desktop.dart';

class DdsCalendarioTecnicoScreen extends StatefulWidget {
  final int tecnicoId;
  final String tecnicoNome;

  const DdsCalendarioTecnicoScreen({
    super.key,
    required this.tecnicoId,
    required this.tecnicoNome,
  });

  @override
  State<DdsCalendarioTecnicoScreen> createState() =>
      _DdsCalendarioTecnicoScreenState();
}

class _DdsCalendarioTecnicoScreenState
    extends State<DdsCalendarioTecnicoScreen> {
  final _service = Get.find<DdsService>();

  Map<String, dynamic> _calendario = {};
  bool _isLoading = true;
  int _anoSelecionado = DateTime.now().year;
  int _mesSelecionado = DateTime.now().month;

  // Dia selecionado
  String? _diaSelecionado;
  List<Map<String, dynamic>> _ddsNoDia = [];

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() => _isLoading = true);
    final data = await _service.buscarCalendarioTecnico(
        widget.tecnicoId, ano: _anoSelecionado);
    setState(() { _calendario = data; _isLoading = false; });
  }

  // Dias assinados no mês selecionado
  Set<int> get _diasAssinadosNoMes {
    final dias = <int>{};
    for (final entry in _calendario.entries) {
      try {
        final parts = entry.key.split('-');
        final ano = int.parse(parts[0]);
        final mes = int.parse(parts[1]);
        final dia = int.parse(parts[2]);
        if (ano == _anoSelecionado && mes == _mesSelecionado) {
          dias.add(dia);
        }
      } catch (_) {}
    }
    return dias;
  }

  void _selecionarDia(int dia) {
    final key = '$_anoSelecionado-'
        '${_mesSelecionado.toString().padLeft(2,'0')}-'
        '${dia.toString().padLeft(2,'0')}';
    final lista = (_calendario[key] as List?)
        ?.cast<Map<String, dynamic>>() ?? [];
    setState(() { _diaSelecionado = key; _ddsNoDia = lista; });
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 🖥️ MODO COMPUTADOR — o ano inteiro de uma vez (12 mini calendários)
  // ═══════════════════════════════════════════════════════════════════════
  static const _mesesNome = [
    '', 'Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho',
    'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro'
  ];

  Set<int> _diasDoMes(int mes) {
    final dias = <int>{};
    for (final k in _calendario.keys) {
      final p = k.split('-');
      if (p.length < 3) continue;
      if (int.tryParse(p[0]) == _anoSelecionado && int.tryParse(p[1]) == mes) {
        final d = int.tryParse(p[2]);
        if (d != null) dias.add(d);
      }
    }
    return dias;
  }

  Widget _buildDesktop(BuildContext context) {
    final anoAtual = DateTime.now().year;
    final anos = List.generate(4, (i) => anoAtual - i);
    final chavesAno = _calendario.keys.where((k) => k.startsWith('$_anoSelecionado-')).toList()..sort();
    final totalDds = chavesAno.fold<int>(0, (t, k) => t + ((_calendario[k] as List?)?.length ?? 0));
    final mesesComPresenca = {for (final k in chavesAno) k.split('-')[1]}.length;
    String ultimo = '—';
    if (chavesAno.isNotEmpty) {
      final p = chavesAno.last.split('-');
      ultimo = '${p[2]}/${p[1]}';
    }

    return SnPage(
      eyebrow: 'PRESENÇA NO DDS',
      titulo: widget.tecnicoNome,
      subtitulo: 'Dias em que assinou o Diálogo de Segurança em $_anoSelecionado.',
      acento: SnColors.cyan,
      onVoltar: Navigator.of(context).canPop() ? () => Navigator.of(context).pop() : null,
      acoes: [SnBotao.primario('Atualizar', icone: Icons.refresh_rounded, onTap: _carregar)],
      rolar: true,
      toolbar: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SnKpiGrade(itens: [
          SnStatTile(rotulo: 'DDS assinados', valor: totalDds, icone: Icons.how_to_reg_rounded, cor: SnColors.brand),
          SnStatTile(rotulo: 'Meses com presença', valor: mesesComPresenca, icone: Icons.calendar_month_rounded, cor: SnColors.cyan),
          SnStatTile(rotulo: 'Último DDS', valor: 0, valorTexto: ultimo, icone: Icons.event_available_rounded, cor: SnColors.amber),
        ]),
        const SizedBox(height: SnSpace.x5),
        Align(
          alignment: Alignment.centerLeft,
          child: SnSegmentos(
            itens: [for (final a in anos) SnSegmento('$a')],
            selecionado: anos.indexOf(_anoSelecionado).clamp(0, anos.length - 1),
            onChanged: (i) {
              setState(() {
                _anoSelecionado = anos[i];
                _diaSelecionado = null;
                _ddsNoDia = [];
              });
              _carregar();
            },
          ),
        ),
      ]),
      child: _isLoading
          ? const Padding(padding: EdgeInsets.all(SnSpace.x10), child: Center(child: SnSkeleton(altura: 280)))
          : LayoutBuilder(builder: (context, c) {
              final grade = _gradeAno(c.maxWidth - 380 - SnSpace.x5);
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: grade),
                const SizedBox(width: SnSpace.x5),
                SizedBox(width: 380, child: _detalheDiaDesk()),
              ]);
            }),
    );
  }

  Widget _gradeAno(double largura) {
    const gap = SnSpace.x3;
    final col = largura > 760 ? 4 : 3;
    final w = (largura - gap * (col - 1)) / col;
    return Wrap(spacing: gap, runSpacing: gap, children: [
      for (int m = 1; m <= 12; m++) SizedBox(width: w, child: _miniMes(m)),
    ]);
  }

  Widget _miniMes(int mes) {
    final assinados = _diasDoMes(mes);
    final primeiro = DateTime(_anoSelecionado, mes, 1);
    final diasNoMes = DateTime(_anoSelecionado, mes + 1, 0).day;
    final offset = primeiro.weekday % 7; // domingo = 0
    final hoje = DateTime.now();
    return Container(
      padding: const EdgeInsets.all(SnSpace.x3),
      decoration: BoxDecoration(
        color: SnColors.surface,
        borderRadius: BorderRadius.circular(SnRadius.md),
        border: Border.all(color: assinados.isNotEmpty ? SnColors.brand.withValues(alpha: 0.22) : SnColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(_mesesNome[mes], style: const TextStyle(color: SnColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (assinados.isNotEmpty) SnBadge('${assinados.length}', cor: SnColors.brand),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          for (final d in const ['D', 'S', 'T', 'Q', 'Q', 'S', 'S'])
            Expanded(child: Center(child: Text(d, style: SnText.label.copyWith(fontSize: 9, color: SnColors.textFaint)))),
        ]),
        const SizedBox(height: 4),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 3,
          crossAxisSpacing: 3,
          children: [
            for (int i = 0; i < offset; i++) const SizedBox.shrink(),
            for (int d = 1; d <= diasNoMes; d++) _diaMini(mes, d, assinados.contains(d), hoje),
          ],
        ),
      ]),
    );
  }

  Widget _diaMini(int mes, int dia, bool assinou, DateTime hoje) {
    final chave = '$_anoSelecionado-${mes.toString().padLeft(2, '0')}-${dia.toString().padLeft(2, '0')}';
    final sel = _diaSelecionado == chave;
    final ehHoje = hoje.year == _anoSelecionado && hoje.month == mes && hoje.day == dia;
    final conteudo = AnimatedContainer(
      duration: SnMotion.fast,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: assinou ? SnColors.brand.withValues(alpha: sel ? 0.9 : 0.22) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        border: ehHoje ? Border.all(color: SnColors.cyan.withValues(alpha: 0.7)) : null,
      ),
      child: Text('$dia',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: assinou ? FontWeight.w800 : FontWeight.w500,
            color: assinou ? (sel ? Colors.black : SnColors.brand) : SnColors.textFaint,
            fontFeatures: const [FontFeature.tabularFigures()],
          )),
    );
    if (!assinou) return conteudo;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () {
          _mesSelecionado = mes;
          _selecionarDia(dia);
        },
        child: Tooltip(message: 'Ver o DDS deste dia', child: conteudo),
      ),
    );
  }

  Widget _detalheDiaDesk() {
    if (_diaSelecionado == null || _ddsNoDia.isEmpty) {
      return SnSecao(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: SnSpace.x8),
          child: Column(children: [
            const Icon(Icons.touch_app_outlined, color: SnColors.textFaint, size: 30),
            const SizedBox(height: 10),
            const Text('Escolha um dia marcado', style: SnText.subtitle),
            const SizedBox(height: 4),
            Text('Os dias em verde são os DDS que ele assinou.',
                style: SnText.muted, textAlign: TextAlign.center),
          ]),
        ),
      );
    }
    final p = _diaSelecionado!.split('-');
    return SnSecao(
      titulo: '${p[2]}/${p[1]}/${p[0]}',
      subtitulo: '${_ddsNoDia.length} ${_ddsNoDia.length == 1 ? 'DDS assinado' : 'DDS assinados'}',
      icone: Icons.event_available_rounded,
      corIcone: SnColors.brand,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final dds in _ddsNoDia) ...[
          Container(
            padding: const EdgeInsets.all(SnSpace.x3),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: SnColors.surface2,
              borderRadius: BorderRadius.circular(SnRadius.md),
              border: Border.all(color: SnColors.border),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((dds['tema'] ?? '').toString(),
                  style: const TextStyle(color: SnColors.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(spacing: 12, runSpacing: 4, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.place_outlined, size: 13, color: SnColors.textMuted),
                  const SizedBox(width: 4),
                  Text((dds['local_dds'] ?? 'BBNet Up Provedor').toString(), style: SnText.muted),
                ]),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.timer_outlined, size: 13, color: SnColors.textMuted),
                  const SizedBox(width: 4),
                  Text('${dds['duracao_minutos'] ?? '—'} min', style: SnText.muted),
                ]),
              ]),
            ]),
          ),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (SnDesktop.of(context)) return _buildDesktop(context);
    return Scaffold(
      backgroundColor: const Color(0xFF1A1A1A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2A2A2A),
        title: Text('DDS — ${widget.tecnicoNome}',
            style: const TextStyle(color: Colors.white, fontSize: 15)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white54),
            onPressed: _carregar,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF00FF88)))
          : SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSeletorAno(),
            const SizedBox(height: 16),
            _buildSeletorMes(),
            const SizedBox(height: 16),
            _buildCalendario(),
            if (_diaSelecionado != null && _ddsNoDia.isNotEmpty) ...[
              const SizedBox(height: 20),
              _buildDetalhesDia(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSeletorAno() {
    final anoAtual = DateTime.now().year;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: List.generate(3, (i) {
          final ano = anoAtual - i;
          final sel = _anoSelecionado == ano;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              onTap: () { setState(() { _anoSelecionado = ano; _diaSelecionado = null; }); _carregar(); },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: sel ? const Color(0xFF00FF88).withOpacity(0.15) : const Color(0xFF2A2A2A),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: sel ? const Color(0xFF00FF88) : Colors.white12),
                ),
                child: Text('$ano', style: TextStyle(
                  color: sel ? const Color(0xFF00FF88) : Colors.white54,
                  fontWeight: sel ? FontWeight.bold : FontWeight.normal,
                )),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildSeletorMes() {
    const meses = ['','Jan','Fev','Mar','Abr','Mai','Jun','Jul','Ago','Set','Out','Nov','Dez'];
    return SizedBox(
      height: 36,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: 12,
        itemBuilder: (_, i) {
          final mes = i + 1;
          final sel = _mesSelecionado == mes;
          // Contar assinaturas neste mês
          final count = _calendario.keys.where((k) {
            try {
              final p = k.split('-');
              return int.parse(p[0]) == _anoSelecionado && int.parse(p[1]) == mes;
            } catch (_) { return false; }
          }).length;

          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              onTap: () => setState(() { _mesSelecionado = mes; _diaSelecionado = null; }),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(
                  color: sel ? const Color(0xFF00FF88).withOpacity(0.15) : const Color(0xFF2A2A2A),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: sel ? const Color(0xFF00FF88) : Colors.white12),
                ),
                child: Row(
                  children: [
                    Text(meses[mes], style: TextStyle(
                      color: sel ? const Color(0xFF00FF88) : Colors.white54,
                      fontSize: 12, fontWeight: sel ? FontWeight.bold : FontWeight.normal,
                    )),
                    if (count > 0) ...[
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0xFF00FF88).withOpacity(0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text('$count',
                            style: const TextStyle(color: Color(0xFF00FF88), fontSize: 9)),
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

  Widget _buildCalendario() {
    const diasSemana = ['Dom', 'Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb'];
    final primeiroDia = DateTime(_anoSelecionado, _mesSelecionado, 1);
    final ultimoDia = DateTime(_anoSelecionado, _mesSelecionado + 1, 0);
    final diasAssinados = _diasAssinadosNoMes;
    final offsetInicio = primeiroDia.weekday % 7; // domingo = 0

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF242424),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.06)),
      ),
      child: Column(
        children: [
          // Cabeçalho dos dias da semana
          Row(
            children: diasSemana.map((d) => Expanded(
              child: Center(
                child: Text(d,
                    style: const TextStyle(color: Colors.white38, fontSize: 11,
                        fontWeight: FontWeight.bold)),
              ),
            )).toList(),
          ),
          const SizedBox(height: 8),

          // Grid de dias
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: 1.1,
            ),
            itemCount: offsetInicio + ultimoDia.day,
            itemBuilder: (_, i) {
              if (i < offsetInicio) return const SizedBox.shrink();

              final dia = i - offsetInicio + 1;
              final assinou = diasAssinados.contains(dia);
              final key = '$_anoSelecionado-'
                  '${_mesSelecionado.toString().padLeft(2,'0')}-'
                  '${dia.toString().padLeft(2,'0')}';
              final isSelecionado = _diaSelecionado == key;
              final hoje = DateTime.now();
              final isHoje = dia == hoje.day &&
                  _mesSelecionado == hoje.month &&
                  _anoSelecionado == hoje.year;

              return GestureDetector(
                onTap: assinou ? () => _selecionarDia(dia) : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: isSelecionado
                        ? const Color(0xFF00FF88)
                        : assinou
                        ? const Color(0xFF00FF88).withOpacity(0.2)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    border: isHoje && !assinou
                        ? Border.all(color: Colors.white24)
                        : null,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('$dia',
                          style: TextStyle(
                            color: isSelecionado
                                ? Colors.black
                                : assinou
                                ? const Color(0xFF00FF88)
                                : Colors.white38,
                            fontSize: 13,
                            fontWeight: assinou || isHoje
                                ? FontWeight.bold : FontWeight.normal,
                          )),
                      if (assinou)
                        Container(
                          width: 5, height: 5,
                          margin: const EdgeInsets.only(top: 1),
                          decoration: BoxDecoration(
                            color: isSelecionado ? Colors.black54 : const Color(0xFF00FF88),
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
          // Legenda
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Container(width: 12, height: 12,
                  decoration: BoxDecoration(
                    color: const Color(0xFF00FF88).withOpacity(0.2),
                    borderRadius: BorderRadius.circular(3),
                  )),
              const SizedBox(width: 4),
              const Text('DDS assinado', style: TextStyle(color: Colors.white38, fontSize: 10)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDetalhesDia() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'DDS em ${_diaSelecionado!.split('-').reversed.join('/')}',
          style: const TextStyle(color: Colors.white, fontSize: 15,
              fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        ..._ddsNoDia.map((dds) => _buildCardDdsDia(dds)),
      ],
    );
  }

  Widget _buildCardDdsDia(Map<String, dynamic> dds) {
    final sig = dds['assinatura_base64'] as String?;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF242424),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF00FF88).withOpacity(0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(dds['tema'] ?? '',
              style: const TextStyle(color: Colors.white, fontSize: 14,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Row(
            children: [
              const Icon(Icons.location_on_outlined, size: 13, color: Colors.white38),
              const SizedBox(width: 3),
              Text(dds['local_dds'] ?? 'BBNet Up Provedor',
                  style: const TextStyle(color: Colors.white38, fontSize: 11)),
              const SizedBox(width: 12),
              const Icon(Icons.access_time, size: 13, color: Colors.white38),
              const SizedBox(width: 3),
              Text('${dds['duracao_minutos']} min',
                  style: const TextStyle(color: Colors.white38, fontSize: 11)),
            ],
          ),
          if (sig != null) ...[
            const SizedBox(height: 10),
            const Text('Assinatura:', style: TextStyle(color: Colors.white38, fontSize: 11)),
            const SizedBox(height: 6),
            Container(
              height: 60,
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Builder(builder: (_) {
                  try {
                    final clean = sig.replaceFirst(RegExp(r'^data:image/\w+;base64,'), '');
                    return Image.memory(base64Decode(clean), fit: BoxFit.contain);
                  } catch (_) {
                    return const Center(child: Icon(Icons.draw, color: Colors.black38));
                  }
                }),
              ),
            ),
          ],
        ],
      ),
    );
  }
}