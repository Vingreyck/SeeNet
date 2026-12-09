// Regras do filtro de equipes (Dashboard + Centro de Operações).
import 'package:flutter_test/flutter_test.dart';
import 'package:seenet/services/equipes_service.dart';

void main() {
  final lista = ListaEquipes(equipes: [
    Equipe.fromJson({
      'id': 3,
      'nome': 'Robson e Junior',
      'membros': [
        {'id': 10, 'nome': 'Robson Silva', 'tipo_usuario': 'tecnico'},
        {'id': 11, 'nome': 'Junior Santos', 'tipo_usuario': 'tecnico'},
      ],
    }),
    Equipe.fromJson({
      'id': '5', // o servidor pode mandar id como texto
      'nome': 'David',
      'membros': [
        {'id': '20', 'nome': 'David Lima', 'tipo_usuario': 'tecnico'},
      ],
    }),
    Equipe.fromJson({'id': 7, 'nome': 'Wendel', 'membros': null}),
  ]);
  final mapa = lista.equipesDoUsuario;

  group('ListaEquipes', () {
    test('mapa pessoa → equipe usa id como texto (igual ao TecnicoCampo.id)', () {
      expect(mapa, {'10': {3}, '11': {3}, '20': {5}});
    });
    test('equipe sem membros (null) não quebra', () {
      expect(lista.porId(7)!.membros, isEmpty);
    });
    test('porId de equipe que não existe = null', () {
      expect(lista.porId(99), isNull);
      expect(lista.porId(null), isNull);
    });
  });

  group('Pessoa em mais de uma equipe', () {
    final duas = ListaEquipes(equipes: [
      Equipe.fromJson({'id': 3, 'nome': 'Robson e Junior', 'membros': [{'id': 11, 'nome': 'Junior', 'tipo_usuario': 'tecnico'}]}),
      Equipe.fromJson({'id': 5, 'nome': 'David', 'membros': [{'id': 11, 'nome': 'Junior', 'tipo_usuario': 'tecnico'}]}),
    ]);
    final m2 = duas.equipesDoUsuario;
    test('mapa guarda as duas equipes', () => expect(m2['11'], {3, 5}));
    test('aparece se QUALQUER uma estiver marcada', () {
      expect(const FiltroEquipes(equipes: {3}).aceita('11', m2), isTrue);
      expect(const FiltroEquipes(equipes: {5}).aceita('11', m2), isTrue);
      expect(const FiltroEquipes(equipes: {9}).aceita('11', m2), isFalse);
    });
    test('"Sem equipe" não pega quem está em alguma', () {
      expect(const FiltroEquipes(semEquipe: true).aceita('11', m2), isFalse);
    });
    test('nomes das equipes dele', () => expect(duas.nomesDe({3, 5}), 'Robson e Junior, David'));
    test('servidor novo manda equipe_ids; antigo manda equipe_id', () {
      expect(PessoaEquipe.fromJson({'id': 1, 'nome': 'A', 'tipo_usuario': 'tecnico', 'equipe_ids': [3, '5']}).equipeIds, {3, 5});
      expect(PessoaEquipe.fromJson({'id': 1, 'nome': 'A', 'tipo_usuario': 'tecnico', 'equipe_id': 4}).equipeIds, {4});
    });
  });

  group('FiltroEquipes.aceita', () {
    test('sem filtro → todo mundo, até quem não está em equipe', () {
      expect(FiltroEquipes.todos.aceita('10', mapa), isTrue);
      expect(FiltroEquipes.todos.aceita('999', mapa), isTrue);
    });
    test('uma equipe → só os dela', () {
      const f = FiltroEquipes(equipes: {3});
      expect(f.aceita('10', mapa), isTrue);
      expect(f.aceita('11', mapa), isTrue);
      expect(f.aceita('20', mapa), isFalse);
      expect(f.aceita('999', mapa), isFalse);
    });
    test('duas equipes → as duas', () {
      const f = FiltroEquipes(equipes: {3, 5});
      expect(['10', '11', '20', '999'].where((id) => f.aceita(id, mapa)), ['10', '11', '20']);
    });
    test('"Sem equipe" → só quem não está em nenhuma', () {
      const f = FiltroEquipes(semEquipe: true);
      expect(f.aceita('999', mapa), isTrue);
      expect(f.aceita('10', mapa), isFalse);
    });
    test('equipe + "Sem equipe" juntas', () {
      const f = FiltroEquipes(equipes: {5}, semEquipe: true);
      expect(['10', '20', '999'].where((id) => f.aceita(id, mapa)), ['20', '999']);
    });
    test('equipe vazia marcada → ninguém (não vira "todos")', () {
      const f = FiltroEquipes(equipes: {7});
      expect(['10', '20', '999'].where((id) => f.aceita(id, mapa)), isEmpty);
    });
  });

  group('FiltroEquipes — servidor, rótulo e memória', () {
    test('parâmetros do Dashboard', () {
      expect(FiltroEquipes.todos.query, isEmpty);
      expect(const FiltroEquipes(equipes: {5, 3}).query, {'equipes': '3,5'});
      expect(const FiltroEquipes(equipes: {3}, semEquipe: true).query, {'equipes': '3', 'sem_equipe': '1'});
      expect(const FiltroEquipes(semEquipe: true).query, {'sem_equipe': '1'});
    });
    test('rótulo do botão', () {
      expect(FiltroEquipes.todos.rotulo(lista.equipes), 'Todas as equipes');
      expect(const FiltroEquipes(equipes: {3}).rotulo(lista.equipes), 'Robson e Junior');
      expect(const FiltroEquipes(equipes: {3, 5}).rotulo(lista.equipes), 'Robson e Junior + 1');
      expect(const FiltroEquipes(semEquipe: true).rotulo(lista.equipes), 'Sem equipe');
    });
    test('equipe apagada sai do filtro (e não sobra filtro "fantasma")', () {
      final f = const FiltroEquipes(equipes: {3, 42}).limpo(lista.equipes);
      expect(f.equipes, {3});
      final so42 = const FiltroEquipes(equipes: {42}).limpo(lista.equipes);
      expect(so42.ativo, isFalse); // volta a mostrar todo mundo
    });
    test('salvar e ler de volta (GetStorage guarda JSON)', () {
      const f = FiltroEquipes(equipes: {3, 5}, semEquipe: true);
      final volta = FiltroEquipes.fromJson(f.toJson());
      expect(volta.equipes, {3, 5});
      expect(volta.semEquipe, isTrue);
    });
    test('memória corrompida ou de outra versão → todos', () {
      expect(FiltroEquipes.fromJson(null).ativo, isFalse);
      expect(FiltroEquipes.fromJson('lixo').ativo, isFalse);
      expect(FiltroEquipes.fromJson({'equipes': ['x', 3, '5']}).equipes, {3, 5});
    });
  });

  test('PessoaEquipe lê equipe vazia como null', () {
    expect(PessoaEquipe.fromJson({'id': 1, 'nome': 'A', 'tipo_usuario': 'tecnico', 'equipe_id': null}).equipeIds,
        isEmpty);
    expect(PessoaEquipe.fromJson({'id': 1, 'nome': 'A', 'tipo_usuario': 'tecnico', 'equipe_id': 4}).equipeIds, {4});
  });
}
