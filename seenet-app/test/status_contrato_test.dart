import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:seenet/models/ordem_servico_model.dart';

/// Monta uma OS mínima com o `dados_ixc` que o servidor grava.
OrdemServico _os(Map<String, dynamic> dadosIxc) {
  final agora = DateTime.now().toIso8601String();
  return OrdemServico.fromJson({
    'id': 1,
    'numero_os': '123',
    'origem': 'IXC',
    'empresa_id': 5,
    'tecnico_id': 43,
    'cliente_nome': 'Juliane',
    'tipo_servico': 'Sem funcionar',
    'prioridade': 'media',
    'status': 'pendente',
    'created_at': agora,
    'updated_at': agora,
    'dados_ixc': jsonEncode(dadosIxc),
  });
}

String _ha(Duration d) => DateTime.now().subtract(d).toUtc().toIso8601String();

void main() {
  group('traduz os códigos do IXC', () {
    test('o caso do print: contrato ATIVO com acesso em BLOQUEIO AUTOMÁTICO', () {
      final os = _os({
        'sn_contrato_status': 'A',
        'sn_acesso_status': 'CA',
        'sn_contrato_status_em': _ha(const Duration(minutes: 5)),
      });
      expect(os.contratoTexto, 'Ativo');
      expect(os.acessoTexto, 'Bloqueio automático');
      expect(os.nivelContrato, NivelStatusContrato.ok);
      expect(os.nivelAcesso, NivelStatusContrato.ruim);
      expect(os.acessoBloqueado, isTrue);
      expect(os.statusContratoDesatualizado, isFalse);
    });

    test('todos os códigos de acesso', () {
      final casos = {
        'A': ['Ativo', NivelStatusContrato.ok],
        'CM': ['Bloqueio manual', NivelStatusContrato.ruim],
        'CA': ['Bloqueio automático', NivelStatusContrato.ruim],
        'FA': ['Financeiro em atraso', NivelStatusContrato.atencao],
        'AA': ['Aguardando assinatura', NivelStatusContrato.atencao],
        'D': ['Desativado', NivelStatusContrato.ruim],
      };
      casos.forEach((cod, esperado) {
        final os = _os({'sn_acesso_status': cod});
        expect(os.acessoTexto, esperado[0], reason: cod);
        expect(os.nivelAcesso, esperado[1], reason: cod);
      });
    });

    test('todos os códigos de contrato', () {
      final casos = {
        'A': ['Ativo', NivelStatusContrato.ok],
        'P': ['Pré-contrato', NivelStatusContrato.atencao],
        'I': ['Inativo', NivelStatusContrato.ruim],
        'N': ['Negativado', NivelStatusContrato.ruim],
        'D': ['Desistiu', NivelStatusContrato.ruim],
      };
      casos.forEach((cod, esperado) {
        final os = _os({'sn_contrato_status': cod});
        expect(os.contratoTexto, esperado[0], reason: cod);
        expect(os.nivelContrato, esperado[1], reason: cod);
      });
    });

    test('só bloqueio/desativado conta como "bloqueado"', () {
      expect(_os({'sn_acesso_status': 'A'}).acessoBloqueado, isFalse);
      expect(_os({'sn_acesso_status': 'FA'}).acessoBloqueado, isFalse);
      expect(_os({'sn_acesso_status': 'CM'}).acessoBloqueado, isTrue);
      expect(_os({'sn_acesso_status': 'D'}).acessoBloqueado, isTrue);
    });

    test('código que o app não conhece aparece cru, sem cor de alerta', () {
      final os = _os({'sn_acesso_status': 'XX'});
      expect(os.acessoTexto, 'XX');
      expect(os.nivelAcesso, NivelStatusContrato.desconhecido);
      expect(os.acessoBloqueado, isFalse);
    });
  });

  group('dado antigo ou ausente', () {
    test('OS antiga (sem nada) → nenhuma linha aparece e nada quebra', () {
      final os = _os({'sn_plano': 'FIBRA 300'});
      expect(os.temStatusContrato, isFalse);
      expect(os.contratoTexto, '');
      expect(os.acessoTexto, '');
    });

    test('strings vazias que o servidor grava quando o IXC falhou', () {
      final os = _os({
        'sn_contrato_status': '',
        'sn_acesso_status': '',
        'sn_contrato_status_em': '',
      });
      expect(os.temStatusContrato, isFalse);
      expect(os.statusContratoEm, isNull);
    });

    test('mais de 3 h sem renovar → "desatualizado" (cliente pode ter pago)', () {
      final os = _os({
        'sn_acesso_status': 'CA',
        'sn_contrato_status_em': _ha(const Duration(hours: 5)),
      });
      expect(os.statusContratoDesatualizado, isTrue);
    });

    test('2 h ainda vale; 3 h já não', () {
      expect(
        _os({'sn_acesso_status': 'CA', 'sn_contrato_status_em': _ha(const Duration(hours: 2))})
            .statusContratoDesatualizado,
        isFalse,
      );
      expect(
        _os({'sn_acesso_status': 'CA', 'sn_contrato_status_em': _ha(const Duration(hours: 3, minutes: 1))})
            .statusContratoDesatualizado,
        isTrue,
      );
    });

    test('status sem data → trata como desatualizado (não afirma)', () {
      final os = _os({'sn_acesso_status': 'CA'});
      expect(os.statusContratoDesatualizado, isTrue);
    });

    test('data zerada do IXC ("0000-00-00") não vira ano -1', () {
      final os = _os({
        'sn_acesso_status': 'CA',
        'sn_contrato_status_em': '0000-00-00T00:00:00',
      });
      expect(os.statusContratoEm, isNull);
      expect(os.statusContratoDesatualizado, isTrue);
    });

    test('dados_ixc como objeto (jsonb) também funciona', () {
      final agora = DateTime.now().toIso8601String();
      final os = OrdemServico.fromJson({
        'id': 1, 'numero_os': '1', 'origem': 'IXC', 'empresa_id': 5,
        'tecnico_id': 43, 'cliente_nome': 'X', 'tipo_servico': 'Y',
        'prioridade': 'media', 'status': 'pendente',
        'created_at': agora, 'updated_at': agora,
        'dados_ixc': {'sn_acesso_status': 'CM'},
      });
      expect(os.acessoTexto, 'Bloqueio manual');
    });
  });
}
