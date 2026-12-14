import 'package:flutter_test/flutter_test.dart';
import 'package:seenet/admin/dashboard_filtros.dart';

void main() {
  // quarta-feira, 16/12/2026
  final agora = DateTime(2026, 12, 16, 15, 30);
  String q(FiltroPeriodo p) {
    final m = p.query(agora);
    return '${m['de']}..${m['ate']}';
  }

  test('hoje', () => expect(q(const FiltroPeriodo(PeriodoDash.hoje)), '2026-12-16..2026-12-16'));
  test('semana começa na segunda', () => expect(q(const FiltroPeriodo(PeriodoDash.semana)), '2026-12-14..2026-12-16'));
  test('semana numa segunda', () {
    final seg = DateTime(2026, 12, 14, 9);
    expect(const FiltroPeriodo(PeriodoDash.semana).query(seg)['de'], '2026-12-14');
  });
  test('semana num domingo volta pra segunda anterior', () {
    final dom = DateTime(2026, 12, 20, 9);
    expect(const FiltroPeriodo(PeriodoDash.semana).query(dom)['de'], '2026-12-14');
  });
  test('mês', () => expect(q(const FiltroPeriodo(PeriodoDash.mes)), '2026-12-01..2026-12-31'));
  test('mês passado', () => expect(q(const FiltroPeriodo(PeriodoDash.mesPassado)), '2026-11-01..2026-11-30'));
  test('mês passado em janeiro vira dezembro', () {
    final jan = DateTime(2027, 1, 10);
    final m = const FiltroPeriodo(PeriodoDash.mesPassado).query(jan);
    expect('${m['de']}..${m['ate']}', '2026-12-01..2026-12-31');
  });
  test('datas livres, e invertidas são arrumadas', () {
    final p = FiltroPeriodo(PeriodoDash.outro, deOutro: DateTime(2026, 12, 10), ateOutro: DateTime(2026, 12, 3));
    expect(q(p), '2026-12-03..2026-12-10');
    expect(p.rotulo(agora), '03/12/2026 a 10/12/2026');
  });
  test('um dia só mostra uma data', () {
    final p = FiltroPeriodo(PeriodoDash.outro, deOutro: DateTime(2026, 12, 5), ateOutro: DateTime(2026, 12, 5));
    expect(p.rotulo(agora), '05/12/2026');
  });
  test('leitura dos assuntos do servidor', () {
    final l = AssuntoDash.ler([
      {'assunto_id': '60', 'nome': 'INSTALAR FTTH', 'concluidas': '6'},
      {'assunto_id': 9, 'nome': null, 'concluidas': 2},
    ]);
    expect(l[0].id, '60');
    expect(l[0].concluidas, 6);
    expect(l[1].rotulo, 'Assunto 9');
    expect(AssuntoDash.ler(null), isEmpty);
  });
}
