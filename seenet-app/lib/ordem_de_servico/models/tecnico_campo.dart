// lib/ordem_de_servico/models/tecnico_campo.dart
//
// 🧭 Modelo do Centro de Operações POR TÉCNICO (dez/2026).
//
// A API devolve uma linha por OS em campo. Até 9/dez a tela mostrava essas
// linhas cruas, e com dados reais isso dava três problemas:
//  • O mesmo técnico aparecia 2× (Célio tinha 2 OS abertas).
//  • OS esquecidas há SEMANAS contavam como "em campo" (Matheus: em execução
//    desde 23/nov, sem nenhum GPS — clicando, só aparecia a casa do cliente).
//  • Quem nunca mandou GPS sumia do mapa sem nenhum aviso.
//
// Aqui as linhas viram TÉCNICOS (como fazem Onfleet, ServiceTitan e
// ServiceNow: o painel do despachante é por pessoa, não por tarefa), com:
//  • uma OS "principal" (a que está sendo feita agora) + as outras abertas;
//  • OS PARADAS separadas (12h+ sem GPS e a etapa começou há 12h+);
//  • situação única por técnico e uma lista de ALERTAS do que precisa de ação.
//
// Dart puro (sem Flutter) → testável em test/tecnico_campo_test.dart.
import 'package:latlong2/latlong.dart';

double? numCampo(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

DateTime? dataCampo(dynamic v) {
  if (v == null) return null;
  final d = DateTime.tryParse(v.toString());
  if (d == null || d.year < 2000) return null;
  return d.toLocal();
}

/// "agora", "40s", "12 min", "1 h 20", "3 dias".
String formatarTempoCampo(Duration d) {
  if (d.isNegative) d = Duration.zero;
  if (d.inSeconds < 20) return 'agora';
  if (d.inMinutes < 1) return '${d.inSeconds}s';
  if (d.inMinutes < 60) return '${d.inMinutes} min';
  if (d.inHours < 24) {
    final m = d.inMinutes % 60;
    return m == 0 ? '${d.inHours} h' : '${d.inHours} h ${m.toString().padLeft(2, '0')}';
  }
  final dias = d.inDays;
  return dias == 1 ? '1 dia' : '$dias dias';
}

/// Link do WhatsApp a partir do telefone cadastrado (só dígitos; DDI 55 se faltar).
String? linkWhatsAppCampo(String? telefone) {
  final dig = (telefone ?? '').replaceAll(RegExp(r'\D'), '');
  if (dig.length == 10 || dig.length == 11) return 'https://wa.me/55$dig';
  if ((dig.length == 12 || dig.length == 13) && dig.startsWith('55')) return 'https://wa.me/$dig';
  return null;
}

/// Situação de um TÉCNICO (não de uma OS).
enum SituacaoCampo {
  /// Indo pro cliente, GPS chegando.
  deslocando,

  /// No cliente, executando, GPS chegando.
  noLocal,

  /// GPS chegou há pouco, mas está atrasando.
  atrasado,

  /// Já mandou GPS, mas parou de mandar.
  semSinal,

  /// Está em campo e NUNCA mandou GPS nesta OS (GPS desligado, sem permissão,
  /// app antigo). Antes desta tela, esses técnicos simplesmente sumiam do mapa.
  semGps,

  /// Só tem OS paradas (esquecidas). Não está em campo de verdade.
  parado,
}

/// Gravidade de um alerta.
enum GravidadeAlerta { alta, media }

class AlertaCampo {
  final String titulo;
  final String detalhe;
  final GravidadeAlerta gravidade;
  final String? osId;

  const AlertaCampo(this.titulo, this.detalhe, {this.gravidade = GravidadeAlerta.media, this.osId});
}

/// Uma linha da API (uma OS em campo).
class OsCampo {
  final Map<String, dynamic> dados;
  OsCampo(this.dados);

  static const horasParada = 12;

  String get id => dados['id'].toString();
  String get numero => (dados['numero_os'] ?? '').toString();
  String get status => (dados['status'] ?? '').toString();
  bool get deslocando => status == 'em_deslocamento';
  bool get emExecucao => status == 'em_execucao';
  String get cliente => (dados['cliente_nome'] ?? '').toString();
  String get endereco => (dados['cliente_endereco'] ?? '').toString();
  String get assunto => (dados['assunto_ixc'] ?? '').toString();
  bool get souResponsavel => dados['sou_responsavel'] == true;

  LatLng? get posicao {
    final lat = numCampo(dados['latitude']);
    final lng = numCampo(dados['longitude']);
    if (lat == null || lng == null) return null;
    if (lat.abs() < 0.0001 && lng.abs() < 0.0001) return null;
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    return LatLng(lat, lng);
  }

  /// Quando chegou o último GPS desta OS (só vale se houver posição).
  DateTime? get gpsEm => posicao == null ? null : dataCampo(dados['atualizado_em']);

  double? get velocidade => numCampo(dados['velocidade']);
  double? get distanciaDestino => numCampo(dados['distancia_destino_m']);
  String? get destinoFonte => dados['destino_fonte']?.toString();

  LatLng? get destino {
    final lat = numCampo(dados['destino_latitude']);
    final lng = numCampo(dados['destino_longitude']);
    if (lat == null || lng == null) return null;
    return LatLng(lat, lng);
  }

  /// Início da etapa atual (deslocamento ou execução).
  DateTime? get inicioEtapa => deslocando
      ? dataCampo(dados['data_inicio_deslocamento'])
      : (dataCampo(dados['data_inicio']) ?? dataCampo(dados['data_inicio_deslocamento']));

  // Situação no IXC (backend novo; com o antigo vem tudo null/false).
  String? get ixcStatus => dados['ixc_status']?.toString();
  String? get ixcStatusTexto => dados['ixc_status_texto']?.toString();
  bool get ixcOutroTecnico => dados['ixc_outro_tecnico'] == true;
  bool get ixcNaoEncontrada => dados['ixc_nao_encontrada'] == true;

  /// O IXC tem a OS aberta, mas NÃO em execução (o técnico já chegou aqui).
  bool get ixcDivergente =>
      emExecucao && const {'A', 'AN', 'EN', 'AS', 'AG'}.contains(ixcStatus);

  Duration? idadeGps(DateTime agora) {
    final g = gpsEm;
    if (g == null) return null;
    final d = agora.difference(g);
    return d.isNegative ? Duration.zero : d;
  }

  /// 12h+ sem GPS E a etapa começou há 12h+. Mesma regra do servidor
  /// (StatusCampoIXCService.estaParada), calculada aqui pra reagir na hora
  /// quando o GPS volta pelo WebSocket.
  bool parada(DateTime agora) {
    final ini = inicioEtapa;
    if (ini == null) return false;
    const limite = Duration(hours: horasParada);
    if (agora.difference(ini) < limite) return false;
    final idade = idadeGps(agora);
    return idade == null || idade >= limite;
  }
}

class TecnicoCampo {
  final String id;
  final String nome;
  final String? telefone;
  final String? versaoApp;
  final List<OsCampo> oss;
  final DateTime agora;

  /// OS que de fato estão acontecendo (não paradas).
  late final List<OsCampo> ativas;

  /// OS esquecidas (12h+ sem GPS).
  late final List<OsCampo> paradas;

  /// A OS que o técnico está fazendo agora (ou a mais recente, se só tiver paradas).
  late final OsCampo principal;

  /// Posição mais recente entre TODAS as OS dele (o GPS é gravado por OS, mas a
  /// pessoa é uma só: o ponto mais novo é onde ela está).
  late final LatLng? posicao;
  late final DateTime? gpsEm;
  late final SituacaoCampo situacao;

  static const segVivoDeslocando = 30;
  static const segAtrasoDeslocando = 120;
  static const segVivoExecucao = 90; // em execução o GPS roda em modo econômico
  static const segAtrasoExecucao = 300;
  static const execucaoLonga = Duration(hours: 4);
  static const deslocamentoLongo = Duration(minutes: 90);

  TecnicoCampo({
    required this.id,
    required this.nome,
    required this.oss,
    required this.agora,
    this.telefone,
    this.versaoApp,
  }) {
    ativas = oss.where((o) => !o.parada(agora)).toList();
    paradas = oss.where((o) => o.parada(agora)).toList();

    DateTime? maisNovo;
    LatLng? pos;
    for (final o in oss) {
      final g = o.gpsEm;
      if (g != null && (maisNovo == null || g.isAfter(maisNovo))) {
        maisNovo = g;
        pos = o.posicao;
      }
    }
    gpsEm = maisNovo;
    posicao = pos;

    principal = _escolherPrincipal(ativas.isNotEmpty ? ativas : oss);
    situacao = _calcularSituacao();
  }

  static OsCampo _escolherPrincipal(List<OsCampo> lista) {
    final ordenada = [...lista]
      ..sort((a, b) {
        // 1º quem tem GPS mais novo; 2º a etapa que começou por último.
        final ga = a.gpsEm, gb = b.gpsEm;
        if (ga != null || gb != null) {
          if (ga == null) return 1;
          if (gb == null) return -1;
          final c = gb.compareTo(ga);
          if (c != 0) return c;
        }
        final ia = a.inicioEtapa, ib = b.inicioEtapa;
        if (ia == null && ib == null) return 0;
        if (ia == null) return 1;
        if (ib == null) return -1;
        return ib.compareTo(ia);
      });
    return ordenada.first;
  }

  SituacaoCampo _calcularSituacao() {
    if (ativas.isEmpty) return SituacaoCampo.parado;
    final g = gpsEm;
    if (posicao == null || g == null) return SituacaoCampo.semGps;
    final idade = agora.difference(g).inSeconds;
    final exec = principal.emExecucao;
    if (idade < (exec ? segVivoExecucao : segVivoDeslocando)) {
      return exec ? SituacaoCampo.noLocal : SituacaoCampo.deslocando;
    }
    if (idade < (exec ? segAtrasoExecucao : segAtrasoDeslocando)) return SituacaoCampo.atrasado;
    return SituacaoCampo.semSinal;
  }

  bool get soParadas => ativas.isEmpty;
  bool get souResponsavel => oss.any((o) => o.souResponsavel);
  bool get aoVivo => situacao == SituacaoCampo.deslocando || situacao == SituacaoCampo.noLocal;
  bool get noMapa => !soParadas && posicao != null;

  Duration? get idadeGps {
    final g = gpsEm;
    if (g == null) return null;
    final d = agora.difference(g);
    return d.isNegative ? Duration.zero : d;
  }

  /// Há quanto tempo está na etapa atual (deslocando / no local).
  Duration? get tempoNaEtapa {
    final ini = principal.inicioEtapa;
    if (ini == null) return null;
    final d = agora.difference(ini);
    return d.isNegative ? Duration.zero : d;
  }

  /// Tudo que pede ação do admin, do mais grave pro menos. Calculado uma vez
  /// (o objeto é refeito a cada atualização, então nunca fica velho).
  late final List<AlertaCampo> alertas = _calcularAlertas();

  List<AlertaCampo> _calcularAlertas() {
    final a = <AlertaCampo>[];
    for (final p in paradas) {
      final ini = p.inicioEtapa;
      final ha = ini != null ? formatarTempoCampo(agora.difference(ini)) : 'muito tempo';
      final noIxc = p.ixcStatusTexto != null ? ' No IXC: ${p.ixcStatusTexto}.' : '';
      a.add(AlertaCampo(
        'OS #${p.numero} parada há $ha',
        '${p.deslocando ? 'Deslocamento' : 'Execução'} sem GPS.$noIxc '
            'Finalize ou reagende no IXC — o SeeNet atualiza sozinho.',
        gravidade: GravidadeAlerta.alta,
        osId: p.id,
      ));
    }
    if (!soParadas) {
      if (situacao == SituacaoCampo.semGps) {
        a.add(AlertaCampo(
          'Não está enviando localização',
          'GPS desligado, sem permissão ou app desatualizado'
              '${versaoApp != null && versaoApp!.isNotEmpty ? ' (app $versaoApp)' : ' (app antigo)'}.',
          gravidade: GravidadeAlerta.alta,
          osId: principal.id,
        ));
      } else if (situacao == SituacaoCampo.semSinal) {
        a.add(AlertaCampo(
          'Sem sinal há ${formatarTempoCampo(idadeGps ?? Duration.zero)}',
          'Pode estar sem internet ou com o app fechado.',
          osId: principal.id,
        ));
      }
      final etapa = tempoNaEtapa;
      if (etapa != null && principal.emExecucao && etapa >= execucaoLonga) {
        a.add(AlertaCampo(
          'Executando há ${formatarTempoCampo(etapa)}',
          'OS #${principal.numero} — confira se ele esqueceu de finalizar.',
          osId: principal.id,
        ));
      }
      if (etapa != null && principal.deslocando && etapa >= deslocamentoLongo) {
        a.add(AlertaCampo(
          'Deslocando há ${formatarTempoCampo(etapa)}',
          'OS #${principal.numero} — ainda não marcou "cheguei ao local".',
          osId: principal.id,
        ));
      }
      if (ativas.length > 1) {
        a.add(AlertaCampo(
          '${ativas.length} OS abertas ao mesmo tempo',
          'Normalmente o técnico faz uma de cada vez.',
          osId: principal.id,
        ));
      }
    }
    for (final o in oss) {
      if (o.ixcNaoEncontrada) {
        a.add(AlertaCampo('OS #${o.numero} não existe mais no IXC',
            'Foi apagada lá. O SeeNet cancela sozinho se continuar assim.',
            osId: o.id));
      } else if (o.ixcOutroTecnico) {
        a.add(AlertaCampo('OS #${o.numero} é de outro técnico no IXC',
            'Foi encaminhada lá. A troca chega no próximo ciclo da sincronização.',
            osId: o.id));
      } else if (o.ixcDivergente && !o.parada(agora)) {
        a.add(AlertaCampo('No IXC a OS #${o.numero} está "${o.ixcStatusTexto}"',
            'Aqui ele já marcou que chegou ao local.',
            osId: o.id));
      }
    }
    // Ordem estável: graves primeiro, mantendo a ordem em que foram achados.
    return [
      ...a.where((x) => x.gravidade == GravidadeAlerta.alta),
      ...a.where((x) => x.gravidade != GravidadeAlerta.alta),
    ];
  }

  /// Texto de busca (técnico, clientes e números de todas as OS dele).
  String get textoBusca => [
        nome,
        for (final o in oss) ...[o.cliente, o.numero],
      ].join(' ').toLowerCase();
}

/// Junta as linhas da API (uma por OS) em técnicos.
List<TecnicoCampo> agruparPorTecnico(List<Map<String, dynamic>> linhas, DateTime agora) {
  final grupos = <String, List<Map<String, dynamic>>>{};
  for (final l in linhas) {
    final chave = (l['tecnico_id'] ?? 'nome:${l['tecnico_nome'] ?? ''}').toString();
    grupos.putIfAbsent(chave, () => []).add(l);
  }
  final out = <TecnicoCampo>[];
  grupos.forEach((id, ls) {
    String? primeiro(String k) {
      for (final l in ls) {
        final v = l[k]?.toString();
        if (v != null && v.trim().isNotEmpty) return v.trim();
      }
      return null;
    }

    out.add(TecnicoCampo(
      id: id,
      nome: primeiro('tecnico_nome') ?? 'Técnico',
      telefone: primeiro('tecnico_telefone'),
      versaoApp: primeiro('tecnico_versao_app'),
      oss: ls.map(OsCampo.new).toList(),
      agora: agora,
    ));
  });
  out.sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
  return out;
}
