import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seenet/models/ordem_servico_model.dart';
import 'package:seenet/ordem_de_servico/widgets/os_cliente_info.dart';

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
  group('faixa "cliente bloqueado" (pedido da gerência)', () {
    test('caso do print: contrato ativo + bloqueio automático → mostra', () {
      final os = _os({
        'sn_contrato_status': 'A',
        'sn_acesso_status': 'CA',
        'sn_contrato_status_em': _ha(const Duration(minutes: 10)),
      });
      expect(AvisoClienteBloqueado.deveMostrar(os), isTrue);
    });

    test('cliente em dia → não mostra', () {
      final os = _os({
        'sn_contrato_status': 'A',
        'sn_acesso_status': 'A',
        'sn_contrato_status_em': _ha(const Duration(minutes: 10)),
      });
      expect(AvisoClienteBloqueado.deveMostrar(os), isFalse);
    });

    test('contrato negativado (mesmo sem código de acesso) → mostra', () {
      final os = _os({
        'sn_contrato_status': 'N',
        'sn_contrato_status_em': _ha(const Duration(minutes: 10)),
      });
      expect(AvisoClienteBloqueado.deveMostrar(os), isTrue);
    });

    test('financeiro em atraso ainda não é bloqueio → não mostra a faixa', () {
      final os = _os({
        'sn_contrato_status': 'A',
        'sn_acesso_status': 'FA',
        'sn_contrato_status_em': _ha(const Duration(minutes: 10)),
      });
      expect(AvisoClienteBloqueado.deveMostrar(os), isFalse);
    });

    test('informação velha (mais de 3 h) → não afirma o bloqueio', () {
      final os = _os({
        'sn_contrato_status': 'A',
        'sn_acesso_status': 'CA',
        'sn_contrato_status_em': _ha(const Duration(hours: 5)),
      });
      expect(AvisoClienteBloqueado.deveMostrar(os), isFalse);
    });

    test('OS sem dado de contrato (servidor antigo) → não mostra', () {
      expect(AvisoClienteBloqueado.deveMostrar(_os({})), isFalse);
    });

    testWidgets('desenha o texto com o motivo', (tester) async {
      final os = _os({
        'sn_contrato_status': 'A',
        'sn_acesso_status': 'CA',
        'sn_contrato_status_em': _ha(const Duration(minutes: 10)),
      });
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: AvisoClienteBloqueado(os: os))));
      expect(find.text('CLIENTE BLOQUEADO'), findsOneWidget);
      expect(find.textContaining('Bloqueio automático'), findsOneWidget);
    });
  });
}
