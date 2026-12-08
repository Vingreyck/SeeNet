// lib/comercial/comercial_service.dart
//
// 💼 Módulo Comercial — conversa com o backend (/api/comercial/...).
// O token do VR/Pontomais NUNCA passa pelo app: fica só no Railway
// (PONTOMAIS_TOKEN). O app só pede "me dá o banco de horas" ao nosso backend.
import 'dart:convert';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import '../services/app_info.dart';
import '../services/auth_service.dart';

/// Situação do saldo de uma pessoa (mesmos nomes que o backend devolve).
enum StatusSaldo { positivo, negativo, neutro, naoVinculado, semDados }

StatusSaldo statusSaldoDe(String? s) {
  switch (s) {
    case 'positivo':
      return StatusSaldo.positivo;
    case 'negativo':
      return StatusSaldo.negativo;
    case 'neutro':
      return StatusSaldo.neutro;
    case 'nao_vinculado':
      return StatusSaldo.naoVinculado;
    default:
      return StatusSaldo.semDados;
  }
}

int? _int(dynamic v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.round();
  return int.tryParse(v.toString());
}

/// "−12:30" / "+3:05" a partir de minutos (null → "—").
String formatarMinutos(int? min, {bool sinal = true}) {
  if (min == null) return '—';
  final neg = min < 0;
  final abs = min.abs();
  final h = abs ~/ 60;
  final m = (abs % 60).toString().padLeft(2, '0');
  final prefixo = neg ? '−' : (sinal && min > 0 ? '+' : '');
  return '$prefixo$h:$m';
}

class PessoaBancoHoras {
  final int? usuarioId;
  final String nome;
  final String cargo; // tecnico | administrador | gestor_seguranca | comercial | so_vr
  final String origem; // seenet | vr
  final bool vinculado;
  final bool temCpf;
  final int? saldoMin;
  final int? saldoInicialMin;
  final int? variacaoMin;
  final int? horasExtrasMin;
  final int? faltas;
  final StatusSaldo status;

  PessoaBancoHoras({
    required this.usuarioId,
    required this.nome,
    required this.cargo,
    required this.origem,
    required this.vinculado,
    required this.temCpf,
    required this.saldoMin,
    required this.saldoInicialMin,
    required this.variacaoMin,
    required this.horasExtrasMin,
    required this.faltas,
    required this.status,
  });

  factory PessoaBancoHoras.fromJson(Map<String, dynamic> j) => PessoaBancoHoras(
        usuarioId: _int(j['usuario_id']),
        nome: (j['nome'] ?? '').toString(),
        cargo: (j['cargo'] ?? '').toString(),
        origem: (j['origem'] ?? 'seenet').toString(),
        vinculado: j['vinculado'] == true,
        temCpf: j['tem_cpf'] == true,
        saldoMin: _int(j['saldo_min']),
        saldoInicialMin: _int(j['saldo_inicial_min']),
        variacaoMin: _int(j['variacao_min']),
        horasExtrasMin: _int(j['horas_extras_min']),
        faltas: _int(j['faltas']),
        status: statusSaldoDe(j['status']?.toString()),
      );
}

class ResultadoBancoHoras {
  final bool configurado;
  final String? motivo; // sem_token | outra_empresa
  final String? erroVr;
  final DateTime? inicio;
  final DateTime? fim;
  final DateTime? atualizadoEm;
  final bool cache;
  final Map<String, dynamic> resumo;
  final List<PessoaBancoHoras> pessoas;

  ResultadoBancoHoras({
    required this.configurado,
    required this.motivo,
    required this.erroVr,
    required this.inicio,
    required this.fim,
    required this.atualizadoEm,
    required this.cache,
    required this.resumo,
    required this.pessoas,
  });

  int contagem(String chave) => _int(resumo[chave]) ?? 0;
  String? texto(String chave) => resumo[chave]?.toString();

  /// Tem dado de saldo de verdade (VR configurado e respondeu)?
  bool get temSaldos => configurado && erroVr == null;
}

class ComercialService {
  final String baseUrl = 'https://seenet-production.up.railway.app/api';

  Map<String, String> get _headers {
    final auth = Get.find<AuthService>();
    return {
      'Authorization': 'Bearer ${auth.token}',
      'X-Tenant-Code': auth.tenantCode ?? '',
      'Content-Type': 'application/json',
      ...AppInfo.header,
    };
  }

  static String _data(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Banco de horas de todo mundo. [forcar] ignora o cache de 15 min do backend.
  /// Lança [Exception] com mensagem amigável em caso de erro.
  Future<ResultadoBancoHoras> bancoDeHoras({
    DateTime? inicio,
    DateTime? fim,
    bool forcar = false,
  }) async {
    final q = <String, String>{
      if (inicio != null) 'inicio': _data(inicio),
      if (fim != null) 'fim': _data(fim),
      if (forcar) 'atualizar': '1',
    };
    final uri = Uri.parse('$baseUrl/comercial/banco-horas').replace(queryParameters: q.isEmpty ? null : q);
    final r = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 45));

    if (r.statusCode == 403) throw Exception('Acesso restrito ao Comercial.');
    if (r.statusCode == 404) {
      throw Exception('O servidor ainda não tem o módulo Comercial (falta subir o backend).');
    }
    if (r.statusCode != 200) throw Exception('Erro ${r.statusCode} ao buscar o banco de horas.');

    final j = json.decode(r.body) as Map<String, dynamic>;
    final periodo = j['periodo'] as Map<String, dynamic>?;
    return ResultadoBancoHoras(
      configurado: j['configurado'] == true,
      motivo: j['motivo']?.toString(),
      erroVr: j['erro_vr']?.toString(),
      inicio: DateTime.tryParse(periodo?['inicio']?.toString() ?? ''),
      fim: DateTime.tryParse(periodo?['fim']?.toString() ?? ''),
      atualizadoEm: DateTime.tryParse(j['atualizado_em']?.toString() ?? '')?.toLocal(),
      cache: j['cache'] == true,
      resumo: (j['resumo'] as Map?)?.cast<String, dynamic>() ?? const {},
      pessoas: ((j['pessoas'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => PessoaBancoHoras.fromJson(m.cast<String, dynamic>()))
          .toList(),
    );
  }
}
