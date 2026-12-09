import 'package:flutter_test/flutter_test.dart';
import 'package:seenet/ordem_de_servico/models/tecnico_campo.dart';

void main() {
  final agora = DateTime.parse('2026-12-09T13:00:00Z').toLocal();
  String atras(Duration d) => agora.subtract(d).toUtc().toIso8601String();

  // Cenário REAL do Centro de Operações em 9/dez (dados anonimizados).
  List<Map<String, dynamic>> cenarioReal() => [
        {
          'id': 7679, 'numero_os': 'P1', 'status': 'em_execucao', 'tecnico_id': 90,
          'tecnico_nome': 'Patricio', 'latitude': -10.79, 'longitude': -37.1,
          'atualizado_em': atras(const Duration(seconds: 20)),
          'data_inicio_deslocamento': atras(const Duration(minutes: 30)),
          'data_inicio': atras(const Duration(minutes: 25)),
        },
        {
          'id': 7746, 'numero_os': 'C2', 'status': 'em_deslocamento', 'tecnico_id': 98,
          'tecnico_nome': 'CELIO ANTONIO', 'latitude': -10.9, 'longitude': -37.2,
          'atualizado_em': atras(const Duration(hours: 22)),
          'data_inicio_deslocamento': atras(const Duration(hours: 22)),
        },
        {
          'id': 7150, 'numero_os': 'C1', 'status': 'em_execucao', 'tecnico_id': 98,
          'tecnico_nome': 'CELIO ANTONIO', 'latitude': null, 'longitude': null,
          'atualizado_em': null,
          'data_inicio_deslocamento': atras(const Duration(days: 13)),
          'data_inicio': atras(const Duration(days: 13)),
          'ixc_status': 'EX', 'ixc_status_texto': 'Em execução',
        },
        {
          'id': 7743, 'numero_os': 'M1', 'status': 'em_execucao', 'tecnico_id': 80,
          'tecnico_nome': 'Marcos', 'latitude': -10.8, 'longitude': -37.3,
          'atualizado_em': atras(const Duration(seconds: 40)),
          'data_inicio': atras(const Duration(hours: 24)),
        },
        {
          'id': 7097, 'numero_os': 'MA', 'status': 'em_execucao', 'tecnico_id': 69,
          'tecnico_nome': 'Matheus Alemão', 'latitude': null, 'longitude': null,
          'atualizado_em': null,
          'data_inicio': atras(const Duration(days: 16)),
          'destino_latitude': -10.7, 'destino_longitude': -37.4,
        },
        {
          'id': 7802, 'numero_os': 'T1', 'status': 'em_deslocamento', 'tecnico_id': 40,
          'tecnico_nome': 'Tiago', 'latitude': -10.77, 'longitude': -37.0,
          'atualizado_em': atras(const Duration(seconds: 5)),
          'data_inicio_deslocamento': atras(const Duration(minutes: 3)),
          'velocidade': 12.0,
        },
      ];

  TecnicoCampo tec(List<TecnicoCampo> l, String nome) => l.firstWhere((t) => t.nome.startsWith(nome));

  group('agrupar por técnico', () {
    test('Célio aparece UMA vez, com as 2 OS', () {
      final l = agruparPorTecnico(cenarioReal(), agora);
      expect(l.where((t) => t.nome == 'CELIO ANTONIO').length, 1);
      expect(tec(l, 'CELIO').oss.length, 2);
      expect(l.length, 5); // 6 OS, 5 pessoas
    });

    test('Célio: as 2 OS estão paradas → situação "parado", fora do mapa', () {
      final c = tec(agruparPorTecnico(cenarioReal(), agora), 'CELIO');
      expect(c.paradas.length, 2);
      expect(c.situacao, SituacaoCampo.parado);
      expect(c.noMapa, isFalse);
      expect(c.alertas.where((a) => a.gravidade == GravidadeAlerta.alta).length, 2);
      expect(c.alertas.first.detalhe, contains('IXC'));
    });

    test('Matheus: execução de 16 dias sem GPS = parado (não "em campo")', () {
      final m = tec(agruparPorTecnico(cenarioReal(), agora), 'Matheus');
      expect(m.situacao, SituacaoCampo.parado);
      expect(m.noMapa, isFalse);
      expect(m.alertas.first.titulo, contains('16 dias'));
    });

    test('Marcos: GPS vivo há 24h em execução → no local + alerta de execução longa', () {
      final m = tec(agruparPorTecnico(cenarioReal(), agora), 'Marcos');
      expect(m.situacao, SituacaoCampo.noLocal);
      expect(m.noMapa, isTrue);
      expect(m.alertas.any((a) => a.titulo == 'Executando há 1 dia'), isTrue);
    });

    test('Tiago e Patricio: ao vivo, sem alerta', () {
      final l = agruparPorTecnico(cenarioReal(), agora);
      expect(tec(l, 'Tiago').situacao, SituacaoCampo.deslocando);
      expect(tec(l, 'Patricio').situacao, SituacaoCampo.noLocal);
      expect(tec(l, 'Tiago').alertas, isEmpty);
      expect(tec(l, 'Patricio').alertas, isEmpty);
    });
  });

  group('situação', () {
    Map<String, dynamic> linha({String status = 'em_deslocamento', Duration? gps, Duration inicio = const Duration(minutes: 10)}) => {
          'id': 1, 'numero_os': 'X', 'status': status, 'tecnico_id': 1, 'tecnico_nome': 'A',
          'latitude': gps == null ? null : -10.9, 'longitude': gps == null ? null : -37.0,
          'atualizado_em': gps == null ? null : atras(gps),
          'data_inicio_deslocamento': atras(inicio),
          'data_inicio': status == 'em_execucao' ? atras(inicio) : null,
        };
    SituacaoCampo sit(Map<String, dynamic> l) => agruparPorTecnico([l], agora).single.situacao;

    test('nunca mandou GPS = semGps (não some)', () => expect(sit(linha()), SituacaoCampo.semGps));
    test('deslocando 25s = ao vivo', () => expect(sit(linha(gps: const Duration(seconds: 25))), SituacaoCampo.deslocando));
    test('deslocando 60s = atrasado', () => expect(sit(linha(gps: const Duration(seconds: 60))), SituacaoCampo.atrasado));
    test('deslocando 5 min = sem sinal', () => expect(sit(linha(gps: const Duration(minutes: 5))), SituacaoCampo.semSinal));
    test('execução 80s = ao vivo (GPS econômico)',
        () => expect(sit(linha(status: 'em_execucao', gps: const Duration(seconds: 80))), SituacaoCampo.noLocal));
    test('execução 4 min = atrasado',
        () => expect(sit(linha(status: 'em_execucao', gps: const Duration(minutes: 4))), SituacaoCampo.atrasado));
    test('coordenada 0,0 = sem GPS', () {
      final l = linha(gps: const Duration(seconds: 5))..['latitude'] = 0..['longitude'] = 0;
      expect(sit(l), SituacaoCampo.semGps);
    });
    test('GPS chega pelo WebSocket → OS deixa de ser parada', () {
      final l = linha(status: 'em_execucao', inicio: const Duration(days: 2));
      expect(sit(l), SituacaoCampo.parado);
      l['latitude'] = -10.9;
      l['longitude'] = -37.0;
      l['atualizado_em'] = atras(const Duration(seconds: 3));
      expect(sit(l), SituacaoCampo.noLocal);
    });
    test('alerta "não está enviando" cita a versão do app', () {
      final l = linha()..['tecnico_versao_app'] = '1.6.14+85';
      expect(agruparPorTecnico([l], agora).single.alertas.first.detalhe, contains('1.6.14+85'));
    });
  });

  group('principal e posição', () {
    test('principal = OS com GPS mais novo; posição = ponto mais novo', () {
      final l = agruparPorTecnico([
        {'id': 1, 'numero_os': 'velha', 'status': 'em_execucao', 'tecnico_id': 7, 'tecnico_nome': 'B',
          'latitude': -10.0, 'longitude': -37.0, 'atualizado_em': atras(const Duration(minutes: 30)),
          'data_inicio': atras(const Duration(hours: 1))},
        {'id': 2, 'numero_os': 'nova', 'status': 'em_deslocamento', 'tecnico_id': 7, 'tecnico_nome': 'B',
          'latitude': -11.0, 'longitude': -38.0, 'atualizado_em': atras(const Duration(seconds: 5)),
          'data_inicio_deslocamento': atras(const Duration(minutes: 5))},
      ], agora).single;
      expect(l.principal.numero, 'nova');
      expect(l.posicao!.latitude, -11.0);
      expect(l.situacao, SituacaoCampo.deslocando);
      expect(l.alertas.any((a) => a.titulo.contains('2 OS abertas')), isTrue);
    });

    test('IXC: outro técnico, apagada e divergência viram alertas', () {
      final t = agruparPorTecnico([
        {'id': 1, 'numero_os': 'A', 'status': 'em_execucao', 'tecnico_id': 7, 'tecnico_nome': 'B',
          'latitude': -10.0, 'longitude': -37.0, 'atualizado_em': atras(const Duration(seconds: 5)),
          'data_inicio': atras(const Duration(minutes: 20)), 'ixc_status': 'AG', 'ixc_status_texto': 'Agendada'},
        {'id': 2, 'numero_os': 'B', 'status': 'em_deslocamento', 'tecnico_id': 7, 'tecnico_nome': 'B',
          'data_inicio_deslocamento': atras(const Duration(minutes: 5)), 'ixc_outro_tecnico': true},
        {'id': 3, 'numero_os': 'C', 'status': 'em_deslocamento', 'tecnico_id': 7, 'tecnico_nome': 'B',
          'data_inicio_deslocamento': atras(const Duration(minutes: 5)), 'ixc_nao_encontrada': true},
      ], agora).single;
      final titulos = t.alertas.map((a) => a.titulo).join(' | ');
      expect(titulos, contains('"Agendada"'));
      expect(titulos, contains('outro técnico'));
      expect(titulos, contains('não existe mais'));
    });

    test('backend antigo (sem campos novos) funciona', () {
      final t = agruparPorTecnico([
        {'id': 1, 'numero_os': 'A', 'status': 'em_deslocamento', 'tecnico_nome': 'Sem Id',
          'latitude': '-10.5', 'longitude': '-37.1', 'atualizado_em': atras(const Duration(seconds: 3)),
          'data_inicio_deslocamento': atras(const Duration(minutes: 3))},
      ], agora).single;
      expect(t.situacao, SituacaoCampo.deslocando);
      expect(t.telefone, isNull);
      expect(t.alertas, isEmpty);
    });
  });

  group('formatos', () {
    test('tempo', () {
      expect(formatarTempoCampo(const Duration(seconds: 5)), 'agora');
      expect(formatarTempoCampo(const Duration(seconds: 45)), '45s');
      expect(formatarTempoCampo(const Duration(minutes: 12)), '12 min');
      expect(formatarTempoCampo(const Duration(hours: 1, minutes: 5)), '1 h 05');
      expect(formatarTempoCampo(const Duration(hours: 3)), '3 h');
      expect(formatarTempoCampo(const Duration(days: 1, hours: 2)), '1 dia');
      expect(formatarTempoCampo(const Duration(days: 16)), '16 dias');
      expect(formatarTempoCampo(const Duration(seconds: -5)), 'agora');
    });
    test('WhatsApp', () {
      expect(linkWhatsAppCampo('(79) 99904-2045'), 'https://wa.me/5579999042045');
      expect(linkWhatsAppCampo('5579999042045'), 'https://wa.me/5579999042045');
      expect(linkWhatsAppCampo('7932112233'), 'https://wa.me/557932112233');
      expect(linkWhatsAppCampo('123'), isNull);
      expect(linkWhatsAppCampo(null), isNull);
    });
  });
}
