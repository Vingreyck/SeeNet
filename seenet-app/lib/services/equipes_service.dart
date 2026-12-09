// lib/services/equipes_service.dart — equipes de técnicos (/api/equipes).
//
// Usado pelo filtro do Dashboard e do Centro de Operações, pela tela
// Administração → Equipes e pelo cartão "Minha equipe" do perfil.
// Tudo devolve null/mensagem em erro — nunca lança (as telas seguem
// funcionando sem equipes, mostrando todo mundo, como antes).
import 'dart:convert';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import '../controllers/usuario_controller.dart';
import 'app_info.dart';
import 'auth_service.dart';

class MembroEquipe {
  final String id;
  final String nome;
  final String tipo;
  const MembroEquipe({required this.id, required this.nome, required this.tipo});

  factory MembroEquipe.fromJson(Map<String, dynamic> j) => MembroEquipe(
        id: '${j['id']}',
        nome: (j['nome'] ?? '').toString(),
        tipo: (j['tipo_usuario'] ?? '').toString(),
      );
}

class Equipe {
  final int id;
  final String nome;
  final List<MembroEquipe> membros;
  const Equipe({required this.id, required this.nome, this.membros = const []});

  factory Equipe.fromJson(Map<String, dynamic> j) => Equipe(
        id: int.tryParse('${j['id']}') ?? 0,
        nome: (j['nome'] ?? '').toString(),
        membros: ((j['membros'] as List?) ?? const [])
            .whereType<Map>()
            .map((m) => MembroEquipe.fromJson(Map<String, dynamic>.from(m)))
            .toList(),
      );
}

class ListaEquipes {
  final List<Equipe> equipes;
  /// Equipes de quem está logado (pode ser mais de uma).
  final Set<int> minhasEquipeIds;
  final bool podeGerenciar;
  const ListaEquipes({this.equipes = const [], this.minhasEquipeIds = const {}, this.podeGerenciar = false});

  /// id do usuário → ids das equipes dele (uma pessoa pode estar em várias).
  Map<String, Set<int>> get equipesDoUsuario {
    final m = <String, Set<int>>{};
    for (final e in equipes) {
      for (final p in e.membros) {
        m.putIfAbsent(p.id, () => <int>{}).add(e.id);
      }
    }
    return m;
  }

  /// "Robson e Junior, David" (na ordem da lista).
  String nomesDe(Set<int> ids) => [
        for (final e in equipes)
          if (ids.contains(e.id)) e.nome,
      ].join(', ');

  Equipe? porId(int? id) {
    for (final e in equipes) {
      if (e.id == id) return e;
    }
    return null;
  }
}

class PessoaEquipe {
  final String id;
  final String nome;
  final String tipo;
  final Set<int> equipeIds;
  const PessoaEquipe({required this.id, required this.nome, required this.tipo, this.equipeIds = const {}});

  factory PessoaEquipe.fromJson(Map<String, dynamic> j) => PessoaEquipe(
        id: '${j['id']}',
        nome: (j['nome'] ?? '').toString(),
        tipo: (j['tipo_usuario'] ?? '').toString(),
        equipeIds: _lerIds(j['equipe_ids'], j['equipe_id']),
      );
}

/// Lista de ids (servidor novo) ou um id só (servidor antigo).
Set<int> _lerIds(dynamic lista, dynamic umSo) {
  if (lista is List) return lista.map((e) => int.tryParse('$e')).whereType<int>().toSet();
  final id = int.tryParse('${umSo ?? ''}');
  return id == null ? <int>{} : {id};
}

/// Quais equipes o admin quer ver. Vazio (e sem "sem equipe") = todo mundo.
class FiltroEquipes {
  final Set<int> equipes;
  final bool semEquipe;
  const FiltroEquipes({this.equipes = const {}, this.semEquipe = false});

  static const todos = FiltroEquipes();

  bool get ativo => equipes.isNotEmpty || semEquipe;

  /// Parâmetros pra mandar ao servidor (Dashboard).
  Map<String, String> get query => {
        if (equipes.isNotEmpty) 'equipes': (equipes.toList()..sort()).join(','),
        if (semEquipe) 'sem_equipe': '1',
      };

  /// A pessoa passa no filtro? Basta UMA das equipes dela estar marcada.
  /// [equipesDoUsuario] vem de [ListaEquipes].
  bool aceita(String usuarioId, Map<String, Set<int>> equipesDoUsuario) {
    if (!ativo) return true;
    final dela = equipesDoUsuario[usuarioId] ?? const <int>{};
    return dela.isEmpty ? semEquipe : dela.any(equipes.contains);
  }

  /// Equipes apagadas saem do filtro sozinhas.
  FiltroEquipes limpo(List<Equipe> existentes) {
    final ids = existentes.map((e) => e.id).toSet();
    return FiltroEquipes(equipes: equipes.where(ids.contains).toSet(), semEquipe: semEquipe);
  }

  /// "Todas as equipes" / "Robson e Junior" / "Robson e Junior + 1" / "Sem equipe".
  String rotulo(List<Equipe> existentes) {
    if (!ativo) return 'Todas as equipes';
    final nomes = [
      for (final e in existentes)
        if (equipes.contains(e.id)) e.nome,
      if (semEquipe) 'Sem equipe',
    ];
    if (nomes.isEmpty) return 'Todas as equipes';
    return nomes.length == 1 ? nomes.first : '${nomes.first} + ${nomes.length - 1}';
  }

  Map<String, dynamic> toJson() => {'equipes': equipes.toList(), 'sem': semEquipe};

  factory FiltroEquipes.fromJson(dynamic j) {
    if (j is! Map) return todos;
    return FiltroEquipes(
      equipes: ((j['equipes'] as List?) ?? const []).map((e) => int.tryParse('$e')).whereType<int>().toSet(),
      semEquipe: j['sem'] == true,
    );
  }
}

class EquipesService {
  EquipesService._();
  static const _base = 'https://seenet-production.up.railway.app/api/equipes';

  static Map<String, String> get _headers {
    final auth = Get.find<AuthService>();
    return {
      'Authorization': 'Bearer ${auth.token}',
      'X-Tenant-Code': auth.tenantCode ?? '',
      'Content-Type': 'application/json',
      ...AppInfo.header,
    };
  }

  static String? _erro(http.Response r, String padrao) {
    if (r.statusCode >= 200 && r.statusCode < 300) return null;
    try {
      final j = json.decode(r.body);
      if (j is Map && j['error'] != null) return j['error'].toString();
    } catch (_) {}
    return padrao;
  }

  /// null = servidor sem o recurso (ainda) ou sem conexão.
  static Future<ListaEquipes?> carregar() async {
    try {
      final r = await http.get(Uri.parse(_base), headers: _headers).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final d = json.decode(r.body)['data'] as Map;
      return ListaEquipes(
        equipes: ((d['equipes'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Equipe.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        minhasEquipeIds: _lerIds(d['minhas_equipe_ids'], d['minha_equipe_id']),
        podeGerenciar: d['pode_gerenciar'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<List<PessoaEquipe>?> pessoas() async {
    try {
      final r = await http.get(Uri.parse('$_base/pessoas'), headers: _headers).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      return ((json.decode(r.body)['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((p) => PessoaEquipe.fromJson(Map<String, dynamic>.from(p)))
          .toList();
    } catch (_) {
      return null;
    }
  }

  /// Devolve a mensagem de erro, ou null se deu certo.
  static Future<String?> criar(String nome, List<String> membros) => _enviar(
      () => http.post(Uri.parse(_base),
          headers: _headers, body: json.encode({'nome': nome, 'membros': membros.map(int.tryParse).toList()})),
      'Não deu pra criar a equipe');

  static Future<String?> editar(int id, {String? nome, List<String>? membros}) => _enviar(
      () => http.put(Uri.parse('$_base/$id'),
          headers: _headers,
          body: json.encode({
            if (nome != null) 'nome': nome,
            if (membros != null) 'membros': membros.map(int.tryParse).toList(),
          })),
      'Não deu pra salvar a equipe');

  static Future<String?> apagar(int id) =>
      _enviar(() => http.delete(Uri.parse('$_base/$id'), headers: _headers), 'Não deu pra apagar a equipe');

  /// Troca as equipes de quem está logado. `equipe_id` vai junto pra um
  /// servidor antigo (que só aceita uma) não apagar a escolha.
  static Future<String?> escolherMinhas(Set<int> ids) => _enviar(
      () => http.put(Uri.parse('$_base/minha'),
          headers: _headers,
          body: json.encode({
            'equipe_ids': (ids.toList()..sort()),
            'equipe_id': ids.isEmpty ? null : (ids.toList()..sort()).first,
          })),
      'Não deu pra salvar a sua equipe');

  static Future<String?> _enviar(Future<http.Response> Function() chamada, String padrao) async {
    try {
      final r = await chamada().timeout(const Duration(seconds: 20));
      return _erro(r, padrao);
    } catch (_) {
      return 'Sem conexão com o servidor';
    }
  }

  // ── Filtro escolhido (lembrado no aparelho, por usuário) ────────────────
  static String get _chave {
    String? id;
    try {
      id = Get.find<UsuarioController>().usuarioLogado.value?.id?.toString();
    } catch (_) {}
    return 'filtro_equipes_${id ?? 'x'}';
  }

  static FiltroEquipes lerFiltro() {
    try {
      return FiltroEquipes.fromJson(GetStorage().read(_chave));
    } catch (_) {
      return FiltroEquipes.todos;
    }
  }

  static void salvarFiltro(FiltroEquipes f) {
    try {
      GetStorage().write(_chave, f.toJson());
    } catch (_) {}
  }
}
