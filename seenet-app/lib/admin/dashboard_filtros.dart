// lib/admin/dashboard_filtros.dart
//
// Filtros do Dashboard do admin: PERÍODO (hoje, semana, mês, mês passado ou
// datas livres) e ASSUNTO da OS. Fica separado da tela pra a conta das datas
// poder ser testada sozinha (test/dashboard_filtros_test.dart).
import 'package:flutter/material.dart';
import '../design/sn_effects.dart';
import '../design/sn_tokens.dart';

enum PeriodoDash { hoje, semana, mes, mesPassado, outro }

/// Período escolhido. Datas SEMPRE do calendário do aparelho (Brasil); o servidor
/// converte pra fuso do Brasil ao filtrar, então "hoje" é o dia de quem olha.
class FiltroPeriodo {
  final PeriodoDash tipo;
  final DateTime? deOutro;
  final DateTime? ateOutro;
  const FiltroPeriodo(this.tipo, {this.deOutro, this.ateOutro});

  static const padrao = FiltroPeriodo(PeriodoDash.mes);

  static DateTime _dia(DateTime d) => DateTime(d.year, d.month, d.day);

  /// (de, ate) — os dois dias INCLUSOS.
  (DateTime, DateTime) intervalo(DateTime agora) {
    final hoje = _dia(agora);
    switch (tipo) {
      case PeriodoDash.hoje:
        return (hoje, hoje);
      case PeriodoDash.semana:
        // semana = de segunda-feira até hoje
        return (hoje.subtract(Duration(days: hoje.weekday - 1)), hoje);
      case PeriodoDash.mes:
        return (DateTime(hoje.year, hoje.month, 1), DateTime(hoje.year, hoje.month + 1, 0));
      case PeriodoDash.mesPassado:
        return (DateTime(hoje.year, hoje.month - 1, 1), DateTime(hoje.year, hoje.month, 0));
      case PeriodoDash.outro:
        final a = _dia(deOutro ?? hoje);
        final b = _dia(ateOutro ?? hoje);
        return b.isBefore(a) ? (b, a) : (a, b);
    }
  }

  static String formatar(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _br(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  /// Parâmetros pro servidor.
  Map<String, String> query(DateTime agora) {
    final (a, b) = intervalo(agora);
    return {'de': formatar(a), 'ate': formatar(b)};
  }

  String rotulo(DateTime agora) {
    switch (tipo) {
      case PeriodoDash.hoje:
        return 'Hoje';
      case PeriodoDash.semana:
        return 'Esta semana';
      case PeriodoDash.mes:
        return 'Este mês';
      case PeriodoDash.mesPassado:
        return 'Mês passado';
      case PeriodoDash.outro:
        final (a, b) = intervalo(agora);
        return a == b ? _br(a) : '${_br(a)} a ${_br(b)}';
    }
  }
}

/// Um assunto da lista que o servidor devolve (os que tiveram OS concluída no período).
class AssuntoDash {
  final String id;
  final String nome;
  final int concluidas;
  const AssuntoDash(this.id, this.nome, this.concluidas);

  String get rotulo => nome.isEmpty ? 'Assunto $id' : nome;

  static List<AssuntoDash> ler(dynamic lista) {
    final saida = <AssuntoDash>[];
    for (final i in (lista as List? ?? const [])) {
      final m = i as Map;
      saida.add(AssuntoDash(
        '${m['assunto_id']}',
        '${m['nome'] ?? ''}'.trim(),
        int.tryParse('${m['concluidas'] ?? 0}') ?? 0,
      ));
    }
    return saida;
  }
}

/// Barra de filtros: períodos + botão de assuntos.
class BarraFiltrosDashboard extends StatelessWidget {
  final FiltroPeriodo periodo;
  final Set<String> assuntos;
  final ValueChanged<FiltroPeriodo> onPeriodo;
  final VoidCallback onAssuntos;
  final VoidCallback onLimparAssuntos;

  const BarraFiltrosDashboard({
    super.key,
    required this.periodo,
    required this.assuntos,
    required this.onPeriodo,
    required this.onAssuntos,
    required this.onLimparAssuntos,
  });

  Future<void> _escolherDatas(BuildContext context) async {
    final agora = DateTime.now();
    final (a, b) = periodo.tipo == PeriodoDash.outro
        ? periodo.intervalo(agora)
        : (DateTime(agora.year, agora.month, 1), DateTime(agora.year, agora.month, agora.day));
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(agora.year, agora.month, agora.day),
      initialDateRange: DateTimeRange(start: a, end: b.isAfter(agora) ? agora : b),
      helpText: 'Escolha o período',
      saveText: 'Aplicar',
      cancelText: 'Cancelar',
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: SnColors.brand,
            onPrimary: Colors.black,
            surface: SnColors.surface2,
          ),
        ),
        child: child ?? const SizedBox.shrink(),
      ),
    );
    if (r != null) {
      onPeriodo(FiltroPeriodo(PeriodoDash.outro, deOutro: r.start, ateOutro: r.end));
    }
  }

  @override
  Widget build(BuildContext context) {
    final agora = DateTime.now();
    Widget chip(String rotulo, PeriodoDash p, IconData icone) => SnChip(
          rotulo: rotulo,
          icone: icone,
          cor: SnColors.brand,
          selecionado: periodo.tipo == p,
          onTap: () => onPeriodo(FiltroPeriodo(p)),
        );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        chip('Hoje', PeriodoDash.hoje, Icons.today_rounded),
        chip('Esta semana', PeriodoDash.semana, Icons.view_week_rounded),
        chip('Este mês', PeriodoDash.mes, Icons.calendar_month_rounded),
        chip('Mês passado', PeriodoDash.mesPassado, Icons.history_rounded),
        SnChip(
          rotulo: periodo.tipo == PeriodoDash.outro ? periodo.rotulo(agora) : 'Escolher datas',
          icone: Icons.date_range_rounded,
          cor: SnColors.brand,
          selecionado: periodo.tipo == PeriodoDash.outro,
          onTap: () => _escolherDatas(context),
        ),
        Container(width: 1, height: 20, color: SnColors.border),
        SnChip(
          rotulo: assuntos.isEmpty
              ? 'Todos os assuntos'
              : assuntos.length == 1
                  ? '1 assunto'
                  : '${assuntos.length} assuntos',
          icone: Icons.sell_outlined,
          cor: SnColors.amber,
          selecionado: assuntos.isNotEmpty,
          onTap: onAssuntos,
        ),
        if (assuntos.isNotEmpty)
          TextButton(
            onPressed: onLimparAssuntos,
            child: const Text('Limpar assuntos', style: TextStyle(color: SnColors.textMuted, fontSize: 12)),
          ),
      ],
    );
  }
}

/// Janela de escolha de assuntos (marcar vários, com busca). Devolve o conjunto
/// novo, ou null se cancelou.
Future<Set<String>?> escolherAssuntos(
  BuildContext context, {
  required List<AssuntoDash> opcoes,
  required Set<String> marcados,
}) {
  // Assunto já marcado que não teve OS neste período continua na lista (senão
  // sumiria da escolha sem o usuário desmarcar).
  final todos = [...opcoes];
  for (final id in marcados) {
    if (!todos.any((a) => a.id == id)) todos.add(AssuntoDash(id, '', 0));
  }
  return showDialog<Set<String>>(
    context: context,
    builder: (_) => _JanelaAssuntos(opcoes: todos, marcados: marcados),
  );
}

class _JanelaAssuntos extends StatefulWidget {
  final List<AssuntoDash> opcoes;
  final Set<String> marcados;
  const _JanelaAssuntos({required this.opcoes, required this.marcados});

  @override
  State<_JanelaAssuntos> createState() => _JanelaAssuntosState();
}

class _JanelaAssuntosState extends State<_JanelaAssuntos> {
  late final Set<String> _sel = {...widget.marcados};
  String _busca = '';

  static String _sem(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[áàâãä]'), 'a')
      .replaceAll(RegExp('[éèêë]'), 'e')
      .replaceAll(RegExp('[íìîï]'), 'i')
      .replaceAll(RegExp('[óòôõö]'), 'o')
      .replaceAll(RegExp('[úùûü]'), 'u')
      .replaceAll('ç', 'c');

  @override
  Widget build(BuildContext context) {
    final q = _sem(_busca.trim());
    final lista = widget.opcoes
        .where((a) => q.isEmpty || _sem(a.rotulo).contains(q) || a.id.contains(q))
        .toList();
    return AlertDialog(
      backgroundColor: SnColors.surface2,
      title: const Text('Filtrar por assunto', style: TextStyle(color: Colors.white, fontSize: 17)),
      content: SizedBox(
        width: 460,
        height: 460,
        child: Column(children: [
          TextField(
            onChanged: (v) => setState(() => _busca = v),
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Buscar assunto…',
              hintStyle: const TextStyle(color: SnColors.textMuted),
              prefixIcon: const Icon(Icons.search_rounded, color: SnColors.textMuted),
              isDense: true,
              filled: true,
              fillColor: SnColors.surface3,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 8),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text('Mostra os assuntos que tiveram OS concluída no período escolhido.',
                style: TextStyle(color: SnColors.textMuted, fontSize: 11.5)),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: lista.isEmpty
                ? const Center(
                    child: Text('Nenhum assunto encontrado',
                        style: TextStyle(color: SnColors.textMuted)))
                : ListView.builder(
                    itemCount: lista.length,
                    itemBuilder: (_, i) {
                      final a = lista[i];
                      final marcado = _sel.contains(a.id);
                      return CheckboxListTile(
                        dense: true,
                        value: marcado,
                        activeColor: SnColors.amber,
                        checkColor: Colors.black,
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        title: Text(a.rotulo,
                            style: const TextStyle(color: Colors.white, fontSize: 13.5)),
                        subtitle: Text(
                            'ID ${a.id} · ${a.concluidas} ${a.concluidas == 1 ? 'OS' : 'OS'} no período',
                            style: const TextStyle(color: SnColors.textMuted, fontSize: 11.5)),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            _sel.add(a.id);
                          } else {
                            _sel.remove(a.id);
                          }
                        }),
                      );
                    },
                  ),
          ),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(_sel.clear),
          child: const Text('Limpar', style: TextStyle(color: SnColors.textMuted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar', style: TextStyle(color: SnColors.textMuted)),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(_sel),
          style: ElevatedButton.styleFrom(backgroundColor: SnColors.amber, foregroundColor: Colors.black),
          child: Text(_sel.isEmpty ? 'Aplicar (todos)' : 'Aplicar (${_sel.length})'),
        ),
      ],
    );
  }
}
