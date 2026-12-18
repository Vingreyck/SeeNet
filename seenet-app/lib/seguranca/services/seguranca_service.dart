import 'dart:convert';
import '../../services/app_info.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:seenet/services/auth_service.dart';

class SegurancaService extends GetxService {
  final AuthService _authService = Get.find<AuthService>();

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer ${_authService.token}',
    'X-Tenant-Code': _authService.tenantCode ?? '',
    ...AppInfo.header,
  };

  String get _base => 'https://seenet-production.up.railway.app/api/seguranca';
  String get _baseEstoque => 'https://seenet-production.up.railway.app/api/estoque';

  // ── Helper HTTP (web-safe) ─────────────────────────────────────
  // O GetConnect QUEBRA POST/PUT no WEB (tenta setar 'content-length', o navegador
  // bloqueia e o corpo não vai → backend recebe vazio). O http funciona em TODAS as
  // plataformas (mobile inclusive). Devolve { 'status', 'body' (já parseado) }.
  Future<Map<String, dynamic>> _http(
      String metodo, String url, [Map<String, dynamic>? corpo]) async {
    final uri = Uri.parse(url);
    final String? corpoJson = corpo == null ? null : json.encode(corpo);
    final http.Response r;
    if (metodo == 'PUT') {
      r = await http.put(uri, headers: _headers, body: corpoJson);
    } else if (metodo == 'DELETE') {
      r = await http.delete(uri, headers: _headers);
    } else {
      r = await http.post(uri, headers: _headers, body: corpoJson);
    }
    return {
      'status': r.statusCode,
      'body': r.body.isNotEmpty ? json.decode(r.body) : null,
    };
  }

  // ── EPIs disponíveis ──────────────────────────────────────────
  Future<List<String>> buscarEpis() async {
    try {
      final response = await GetConnect().get('$_base/epis', headers: _headers);
      if (response.statusCode == 200) {
        final List epis = (response.body['data'] ?? response.body)['epis'] ?? [];
        return _ordenarPt(epis.cast<String>());
      }
      return _episPadrao();
    } catch (_) { return _episPadrao(); }
  }

  // Ordena ignorando acentos (Ó, Ã, Ç...), pra qualquer EPI novo entrar
  // sempre na posição certa, mesmo se vier fora de ordem do backend.
  List<String> _ordenarPt(List<String> lista) {
    String semAcento(String s) => s
        .toLowerCase()
        .replaceAll(RegExp('[áàâã]'), 'a')
        .replaceAll(RegExp('[éê]'), 'e')
        .replaceAll('í', 'i')
        .replaceAll(RegExp('[óôõ]'), 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ç', 'c');
    final copia = [...lista];
    copia.sort((a, b) => semAcento(a).compareTo(semAcento(b)));
    return copia;
  }

  List<String> _episPadrao() => _ordenarPt(const [
    'Avental', 'Balaclava', 'Bandeirola', 'Bota de Segurança',
    'Calça Operacional', 'Camisa Manga Longa (Jaleco)',
    'Capacete de Segurança (Classe B)', 'Carneira', 'Catraca Trava Escada',
    'Cinto de Segurança', 'Cone de Sinalização', 'Detector de Tensão',
    'Escada de Alumínio', 'Escada Extensível', 'Fita de Sinalização Zebrada',
    'Jugular', 'Luva de Segurança (Isolante)', 'Luva de Vaqueta', 'Luva Latex',
    'Óculos de Segurança', 'Protetor Solar', 'Talabarte de Posicionamento',
  ]);

  // ── Criar requisição ──────────────────────────────────────────
  Future<Map<String, dynamic>> criarRequisicao({required List<String> episSolicitados}) async {
    try {
      final r = await _http('POST', '$_base/requisicoes', {'epis_solicitados': episSolicitados});
      if (r['status'] == 201) {
        return {'success': true, 'message': r['body']?['message'] ?? 'Enviado'};
      }
      return {'success': false, 'message': r['body']?['error'] ?? 'Erro (${r['status']})'};
    } catch (e) { return {'success': false, 'message': 'Erro de conexão: $e'}; }
  }

  // ── Perfil de um técnico (visão gestor) ───────────────────────
  Future<Map<String, dynamic>?> buscarPerfilTecnico(int tecnicoId) async {
    try {
      final response = await GetConnect().get(
        '$_base/tecnicos/$tecnicoId/perfil',
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return response.body['data'] ?? response.body;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // ── Confirmar recebimento (técnico) ───────────────────────────
  Future<Map<String, dynamic>> confirmarRecebimento({
    required int id,
    required String assinaturaBase64,
    required String fotoBase64,
  }) async {
    final r = await _http('POST', '$_base/requisicoes/$id/confirmar-recebimento',
        {'assinatura_base64': assinaturaBase64, 'foto_base64': fotoBase64});
    if (r['status'] == 200) return {'success': true, 'message': r['body']?['message']};
    return {'success': false, 'message': r['body']?['error'] ?? 'Erro ao confirmar'};
  }

  // ── Minhas requisições ────────────────────────────────────────
  Future<List<Map<String, dynamic>>> buscarMinhasRequisicoes() async {
    try {
      final response = await GetConnect().get('$_base/requisicoes/minhas', headers: _headers);
      if (response.statusCode == 200) {
        final List lista = (response.body['data'] ?? response.body)['requisicoes'] ?? [];
        return lista.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) { return []; }
  }

  // ── Técnicos ──────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> buscarTecnicos() async {
    try {
      final response = await GetConnect().get('$_base/tecnicos', headers: _headers);
      if (response.statusCode == 200) {
        final List lista = (response.body['data'] ?? response.body)['tecnicos'] ?? [];
        return lista.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) { return []; }
  }

  // ── Registro manual ───────────────────────────────────────────
  Future<Map<String, dynamic>> criarRegistroManual({
    required int tecnicoId,
    required List<String> episSolicitados,
    String? assinaturaBase64,
    String? fotoBase64,
    String? observacao,
    DateTime? dataEntrega,
    // Primeira ficha: data em que o colaborador entrou na empresa.
    DateTime? dataAdmissao,
    String? fotoDocumentoBase64,
    bool ehFichario = false,
    // Primeira ficha: em vez de salvar como entregue, fica aguardando o
    // TÉCNICO assinar o recebimento no app dele (ele é notificado).
    bool enviarParaAssinatura = false,
  }) async {
    try {
      final body = {
        'tecnico_id': tecnicoId,
        'epis_solicitados': episSolicitados,
        if (enviarParaAssinatura) 'enviar_para_assinatura': true,
        if (assinaturaBase64 != null) 'assinatura_base64': assinaturaBase64,
        if (fotoBase64 != null) 'foto_base64': fotoBase64,
        if (observacao != null) 'observacao_gestor': observacao,
        'data_entrega': (dataEntrega ?? DateTime.now()).toIso8601String(),
        if (dataAdmissao != null)
          'data_admissao':
              '${dataAdmissao.year.toString().padLeft(4, '0')}-${dataAdmissao.month.toString().padLeft(2, '0')}-${dataAdmissao.day.toString().padLeft(2, '0')}',
        'eh_fichario': ehFichario,
        if (fotoDocumentoBase64 != null)
          'foto_documento_base64': fotoDocumentoBase64,
      };

      final r = await _http('POST', '$_base/requisicoes/manual', body);

      if (r['status'] == 201) {
        return {
          'success': true,
          'message': r['body']?['message']
        };
      }

      return {
        'success': false,
        'message': r['body']?['error'] ?? 'Erro ao criar registro'
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Erro de conexão: $e'
      };
    }
  }

  // ── PDF ───────────────────────────────────────────────────────
  Future<String?> buscarPdf(int id) async {
    try {
      final response = await GetConnect().get('$_base/requisicoes/$id/pdf', headers: _headers);
      if (response.statusCode == 200) {
        return (response.body['data'] ?? response.body)['pdf_base64'] as String?;
      }
      return null;
    } catch (_) { return null; }
  }

  // ── Pendentes (gestor) ────────────────────────────────────────
  Future<List<Map<String, dynamic>>> buscarPendentes() async {
    try {
      final response = await GetConnect().get('$_base/requisicoes/pendentes', headers: _headers);
      if (response.statusCode == 200) {
        final List lista = (response.body['data'] ?? response.body)['requisicoes'] ?? [];
        return lista.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) { return []; }
  }

  // ── Todas (gestor) ────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> buscarTodas({String? status}) async {
    try {
      final url = status != null ? '$_base/requisicoes?status=$status' : '$_base/requisicoes';
      final response = await GetConnect().get(url, headers: _headers);
      if (response.statusCode == 200) {
        final List lista = (response.body['data'] ?? response.body)['requisicoes'] ?? [];
        return lista.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) { return []; }
  }

  // ── Histórico (gestor) — requisições concluídas com foto/assinatura ──
  Future<List<Map<String, dynamic>>> buscarHistorico({int? tecnicoId}) async {
    try {
      final url = tecnicoId != null
          ? '$_base/requisicoes/historico?tecnico_id=$tecnicoId'
          : '$_base/requisicoes/historico';
      final response = await GetConnect().get(url, headers: _headers);
      if (response.statusCode == 200) {
        final List lista = (response.body['data'] ?? response.body)['requisicoes'] ?? [];
        return lista.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) { return []; }
  }

  // ── Detalhe ───────────────────────────────────────────────────
  Future<Map<String, dynamic>?> buscarDetalhe(int id) async {
    try {
      final response = await GetConnect().get('$_base/requisicoes/$id', headers: _headers);
      if (response.statusCode == 200) {
        return (response.body['data'] ?? response.body)['requisicao'];
      }
      return null;
    } catch (_) { return null; }
  }

  // ── Aprovar — aceita itens do estoque IXC ─────────────────────
  Future<Map<String, dynamic>> aprovar(
      int id, {
        String? observacao,
        String? dataEntrega,
        List<Map<String, dynamic>>? itensIxc,
        // itensIxc: [{'id_produto': '525', 'descricao': 'Luva', 'quantidade': 2}]
        String? idAlmoxarifado,
      }) async {
    final r = await _http('POST', '$_base/requisicoes/$id/aprovar', {
      'observacao': observacao ?? '',
      if (dataEntrega != null) 'data_entrega': dataEntrega,
      if (itensIxc != null && itensIxc.isNotEmpty) 'itens_ixc': itensIxc,
      if (idAlmoxarifado != null) 'id_almoxarifado': idAlmoxarifado,
    });
    if (r['status'] == 200) {
      return {
        'success': true,
        'message': r['body']?['message'],
        'id_requisicao_ixc': r['body']?['id_requisicao_ixc'],
        'itens_descontados': r['body']?['itens_descontados'],
      };
    }
    return {'success': false, 'message': r['body']?['error'] ?? 'Erro ao aprovar'};
  }

  // ── Recusar ───────────────────────────────────────────────────
  /// ✏️ Gestor ajusta os itens em vez de recusar o pedido inteiro.
  /// Só funciona enquanto a requisição está 'pendente' (o backend confere).
  Future<Map<String, dynamic>> editarItens(
    int id, {
    required List<String> epis,
    String? motivo,
  }) async {
    final r = await _http('PUT', '$_base/requisicoes/$id/itens', {
      'epis_solicitados': epis,
      if (motivo != null && motivo.trim().isNotEmpty) 'motivo': motivo.trim(),
    });
    return {
      'success': r['status'] == 200,
      'message': r['body']?['message'] ?? r['body']?['error'] ?? 'Erro ao editar o pedido',
    };
  }

  Future<Map<String, dynamic>> recusar(int id, {required String observacao}) async {
    try {
      // ✅ http (NÃO GetConnect): no WEB o GetConnect tenta setar 'content-length'
      // (o navegador bloqueia) e o CORPO não vai → o backend recebe vazio →
      // 400 "Motivo obrigatório". Com http o corpo vai certo.
      final response = await http.post(
        Uri.parse('$_base/requisicoes/$id/recusar'),
        headers: _headers,
        body: json.encode({'observacao': observacao}),
      );
      final body = response.body.isNotEmpty ? json.decode(response.body) : {};
      if (response.statusCode == 200) {
        return {'success': true, 'message': body['message']};
      }
      return {'success': false, 'message': body['error'] ?? 'Erro ao recusar'};
    } catch (e) {
      return {'success': false, 'message': 'Erro ao recusar: $e'};
    }
  }

  // ── Validar recebimento (gestor aceita/reprova a assinatura do técnico) ──
  Future<Map<String, dynamic>> validarRecebimento(int id,
      {required bool aprovar, String? observacao}) async {
    final r = await _http('POST', '$_base/requisicoes/$id/validar-recebimento', {
      'aprovar': aprovar,
      if (observacao != null) 'observacao': observacao,
    });
    if (r['status'] == 200) return {'success': true, 'message': r['body']?['message']};
    return {'success': false, 'message': r['body']?['error'] ?? 'Erro ao validar'};
  }

  // ── Estoque IXC (para o gestor selecionar itens ao aprovar) ──
  Future<List<Map<String, dynamic>>> buscarProdutosEstoqueDoTecnico(int tecnicoId) async {
    try {
      // Usa o endpoint de saldo que já filtra pelo almoxarifado do técnico logado
      final response = await GetConnect().get('$_baseEstoque/saldo', headers: _headers);
      if (response.statusCode == 200) {
        final List lista = (response.body['data'] ?? response.body)['data'] ?? [];
        return lista
            .where((item) => (item['saldo'] ?? 0) > 0)
            .map<Map<String, dynamic>>((item) => {
          'id_produto': item['id_produto']?.toString() ?? '',
          'descricao': item['descricao'] ?? '',
          'saldo': item['saldo'] ?? 0,
          'unidade': item['unidade'] ?? 'UND',
        })
            .toList();
      }
      return [];
    } catch (_) { return []; }
  }

  // ── Perfil ────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> buscarPerfil() async {
    try {
      final response = await GetConnect().get('$_base/perfil', headers: _headers);
      if (response.statusCode == 200) return response.body['data'] ?? response.body;
      return null;
    } catch (_) { return null; }
  }

  Future<bool> atualizarFotoPerfil(String fotoBase64) async {
    final r = await _http('PUT', '$_base/perfil/foto', {'foto_base64': fotoBase64});
    return r['status'] == 200;
  }

  // ── Almoxarifados de colaboradores (para aprovação) ───────────
  Future<List<Map<String, dynamic>>> buscarAlmoxarifadosColaboradores() async {
    try {
      final response = await GetConnect().get(
        '$_base/almoxarifados-colaboradores',
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final List lista = (response.body['data'] ?? response.body)['almoxarifados'] ?? [];
        return lista.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) { return []; }
  }

  // ── Mapeamento EPI → Produto IXC ─────────────────────────────
  Future<List<Map<String, dynamic>>> buscarMapeamentoEpi() async {
    try {
      final response = await GetConnect().get(
        '$_base/produtos-epi',
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final List lista = (response.body['data'] ?? response.body)['mapeamento'] ?? [];
        return lista.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) { return []; }
  }

  // ── Ficha de EPI completa (PDF formato BW Telecom) ────────────
  Future<String?> buscarFichaEpi(int tecnicoId) async {
    try {
      final response = await GetConnect().get(
        '$_base/tecnicos/$tecnicoId/ficha-epi',
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return (response.body['data'] ?? response.body)['pdf_base64'] as String?;
      }
      return null;
    } catch (_) { return null; }
  }
  // ── Upload assinatura de admissão ─────────────────────────────
  Future<Map<String, dynamic>> uploadAssinaturaAdmissao(int tecnicoId, String assinaturaBase64) async {
    final r = await _http('PUT', '$_base/tecnicos/$tecnicoId/assinatura-admissao',
        {'assinatura_base64': assinaturaBase64});
    if (r['status'] == 200) return {'success': true, 'message': r['body']?['message']};
    return {'success': false, 'message': r['body']?['error'] ?? 'Erro'};
  }

  // ── Devoluções ────────────────────────────────────────────────
  Future<Map<String, dynamic>> buscarEpisDuplicados() async {
    try {
      final response = await GetConnect().get(
        '$_base/epis-duplicados',
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final data = response.body['data'] ?? response.body;
        return Map<String, dynamic>.from(data['epis_ativos'] ?? {});
      }
      return {};
    } catch (_) { return {}; }
  }

  Future<Map<String, dynamic>> registrarDevolucao({
    required int requisicaoOriginalId,
    required String epiNome,
    required String assinaturaBase64,
  }) async {
    final r = await _http('POST', '$_base/devolucoes', {
      'requisicao_original_id': requisicaoOriginalId,
      'epi_nome': epiNome,
      'assinatura_base64': assinaturaBase64,
    });
    if (r['status'] == 201) return {'success': true, 'message': r['body']?['message']};
    return {'success': false, 'message': r['body']?['error'] ?? 'Erro'};
  }

  Future<List<Map<String, dynamic>>> buscarDevolucoesPendentes() async {
    try {
      final response = await GetConnect().get('$_base/devolucoes/pendentes', headers: _headers);
      if (response.statusCode == 200) {
        final data = response.body['data'] ?? response.body;
        return List<Map<String, dynamic>>.from(data['devolucoes'] ?? []);
      }
      return [];
    } catch (_) { return []; }
  }

  Future<Map<String, dynamic>> aprovarDevolucao(int id, String codigoSubst) async {
    final r = await _http('POST', '$_base/devolucoes/$id/aprovar', {'codigo_subst': codigoSubst});
    if (r['status'] == 200) return {'success': true, 'message': r['body']?['message']};
    return {'success': false, 'message': r['body']?['error'] ?? 'Erro'};
  }

  Future<Map<String, dynamic>> recusarDevolucao(int id, {String? observacao}) async {
    final r = await _http('POST', '$_base/devolucoes/$id/recusar', {'observacao': observacao ?? ''});
    if (r['status'] == 200) return {'success': true, 'message': r['body']?['message']};
    return {'success': false, 'message': r['body']?['error'] ?? 'Erro'};
  }

  Future<List<Map<String, dynamic>>> buscarDevedores() async {
    try {
      final response = await GetConnect().get('$_base/devolucoes/devedores', headers: _headers);
      if (response.statusCode == 200) {
        final data = response.body['data'] ?? response.body;
        return List<Map<String, dynamic>>.from(data['devedores'] ?? []);
      }
      return [];
    } catch (_) { return []; }
  }

  Future<List<Map<String, dynamic>>> buscarMinhasDevolucoes() async {
    try {
      final response = await GetConnect().get('$_base/devolucoes/minhas', headers: _headers);
      if (response.statusCode == 200) {
        final data = response.body['data'] ?? response.body;
        return List<Map<String, dynamic>>.from(data['devolucoes'] ?? []);
      }
      return [];
    } catch (_) { return []; }
  }

  // ── Produtos EPI (cadastro CA/Fornecedor) ─────────────────────
  Future<List<Map<String, dynamic>>> buscarProdutosEpiCadastro() async {
    try {
      final response = await GetConnect().get(
        '$_base/produtos-epi-cadastro',
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final List lista = (response.body['data'] ?? response.body)['produtos'] ?? [];
        return lista.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) { return []; }
  }

  /// Atualiza o cadastro do EPI. Só manda o que foi passado — campo omitido
  /// fica como está no banco. [tamanhos] vazio limpa os tamanhos (vira EPI
  /// sem numeração).
  Future<Map<String, dynamic>> atualizarProdutoEpi(
    int id, {
    String? nome,
    String? idProdutoIxc,
    String? descricaoIxc,
    String? ca,
    String? fornecedor,
    List<String>? tamanhos,
  }) async {
    final r = await _http('PUT', '$_base/produtos-epi-cadastro/$id', {
      if (nome != null) 'nome': nome,
      if (idProdutoIxc != null) 'id_produto_ixc': idProdutoIxc,
      if (descricaoIxc != null) 'descricao_ixc': descricaoIxc,
      if (ca != null) 'ca': ca,
      if (fornecedor != null) 'fornecedor': fornecedor,
      if (tamanhos != null) 'tamanhos': tamanhos,
    });
    if (r['status'] == 200) return {'success': true, 'message': r['body']?['message']};
    return {'success': false, 'message': r['body']?['error'] ?? 'Erro ao atualizar'};
  }

  /// 📏 Tamanhos cadastrados por EPI (nome → ['P','M','G'] ou ['39','40'...]).
  ///
  /// Usa `/produtos-epi` (liberado pra qualquer usuário logado), e não
  /// `/produtos-epi-cadastro` (só gestor/admin), porque quem precisa disso é o
  /// TÉCNICO na hora de pedir o EPI.
  Future<Map<String, List<String>>> buscarTamanhosPorEpi() async {
    try {
      // ⚠️ Lê de `/epis`, NÃO de `/produtos-epi`. Duas razões:
      //   1. `/produtos-epi` é restrita a gestor/admin → o TÉCNICO tomava 403
      //      e ficava sempre sem os tamanhos cadastrados.
      //   2. Aquela rota devolve `{mapeamento: [{epi, tamanhos}]}`, e o código
      //      aqui procurava `{produtos: [{nome, ...}]}` — chave errada nos DOIS
      //      níveis, então a lista vinha vazia MESMO para o admin. Era por isso
      //      que tamanho novo (ex: bota 45) nunca aparecia: caía calado no mapa
      //      fixo do app.
      final response = await GetConnect().get('$_base/epis', headers: _headers);
      if (response.statusCode != 200) return {};
      final corpo = response.body['data'] ?? response.body;
      final bruto = corpo['tamanhos'];
      if (bruto is! Map) return {}; // backend antigo: não manda esse campo

      final mapa = <String, List<String>>{};
      bruto.forEach((nome, valor) {
        final tamanhos = parseTamanhos(valor);
        if (tamanhos.isNotEmpty) mapa[nome.toString()] = tamanhos;
      });
      return mapa;
    } catch (_) {
      return {};
    }
  }

  /// A coluna `tamanhos` foi criada direto no banco (não há migration), então
  /// pode voltar como LISTA (colunas json/jsonb) ou como STRING JSON (colunas
  /// text) dependendo do tipo. Aceita os dois — e devolve vazio pro resto.
  // ── ✏️ Itens do pedido: texto ⇄ partes ────────────────────────────────
  //
  // `epis_solicitados` é uma lista de STRINGS já montadas pelo app do técnico
  // (`seguranca_controller.enviarRequisicao`), no formato:
  //
  //     "<nome>"  +  " (Tam. <tamanho>)" se tiver  +  " x<qtd>" se > 1
  //
  // Pro gestor poder editar, precisa desmontar e montar de volta EXATAMENTE
  // no mesmo formato — o PDF da ficha, o histórico e o mapeamento pro IXC
  // leem esse texto. Um espaço a mais aqui quebra tudo lá na frente, calado.

  /// Quantidade no fim do texto: " x3". Exige o `x` colado no número e no FIM,
  /// pra não confundir com nome que tenha "x" no meio ("Luva x2 Camadas").
  static final RegExp _reQtd = RegExp(r'\s+x(\d+)$');

  /// Tamanho: " (Tam. 45)".
  ///
  /// ⚠️ O "Tam. " é OBRIGATÓRIO no padrão de propósito. Sem ele, um EPI real
  /// do cadastro — "Camisa Manga Longa (Jaleco)" — teria o "(Jaleco)" lido
  /// como se fosse o tamanho, e o nome viraria "Camisa Manga Longa".
  static final RegExp _reTam = RegExp(r'\s+\(Tam\.\s*(.+?)\)$');

  /// Desmonta "Bota de Segurança (Tam. 45) x2" em nome/tamanho/quantidade.
  static ItemEpi parseItemEpi(String texto) {
    var resto = texto.trim();
    var qtd = 1;
    String? tam;

    final mQtd = _reQtd.firstMatch(resto);
    if (mQtd != null) {
      qtd = int.tryParse(mQtd.group(1)!) ?? 1;
      resto = resto.substring(0, mQtd.start);
    }

    final mTam = _reTam.firstMatch(resto);
    if (mTam != null) {
      tam = mTam.group(1)!.trim();
      resto = resto.substring(0, mTam.start);
    }

    return ItemEpi(nome: resto.trim(), tamanho: tam, quantidade: qtd < 1 ? 1 : qtd);
  }

  /// Monta de volta. Tem que bater byte a byte com o que o app do técnico gera.
  static String montarItemEpi(ItemEpi item) {
    var texto = item.nome.trim();
    if (item.tamanho != null && item.tamanho!.trim().isNotEmpty) {
      texto += ' (Tam. ${item.tamanho!.trim()})';
    }
    if (item.quantidade > 1) texto += ' x${item.quantidade}';
    return texto;
  }

  static List<String> parseTamanhos(dynamic bruto) {
    if (bruto == null) return [];
    if (bruto is List) {
      return bruto.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
    }
    if (bruto is String) {
      final texto = bruto.trim();
      if (texto.isEmpty) return [];
      try {
        final decodificado = json.decode(texto);
        if (decodificado is List) {
          return decodificado.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
        }
      } catch (_) {
        // Não era JSON — trata como lista separada por vírgula ("P, M, G").
        return texto.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      }
    }
    return [];
  }

  Future<Map<String, dynamic>> criarProdutoEpi({
    required String nome,
    String? idProdutoIxc,
    String? descricaoIxc,
    String? ca,
    String? fornecedor,
    List<String>? tamanhos,
  }) async {
    final r = await _http('POST', '$_base/produtos-epi-cadastro', {
      'nome': nome,
      if (idProdutoIxc != null) 'id_produto_ixc': idProdutoIxc,
      if (descricaoIxc != null) 'descricao_ixc': descricaoIxc,
      'ca': ca ?? 'N/A',
      'fornecedor': fornecedor ?? '',
      if (tamanhos != null && tamanhos.isNotEmpty) 'tamanhos': tamanhos,
    });
    if (r['status'] == 201) return {'success': true, 'message': r['body']?['message']};
    return {'success': false, 'message': r['body']?['error'] ?? 'Erro ao cadastrar'};
  }

  Future<Map<String, dynamic>> removerProdutoEpi(int id) async {
    final r = await _http('DELETE', '$_base/produtos-epi-cadastro/$id');
    if (r['status'] == 200) return {'success': true};
    return {'success': false};
  }

}
/// Um item do pedido de EPI, desmontado do texto que fica em
/// `epis_solicitados` (ver `SegurancaService.parseItemEpi`).
///
/// Imutável de propósito: a edição do gestor cria itens novos em vez de
/// alterar os existentes, então não dá pra mexer na lista sem querer.
class ItemEpi {
  final String nome;
  final String? tamanho;
  final int quantidade;

  const ItemEpi({required this.nome, this.tamanho, this.quantidade = 1});

  ItemEpi copyWith({String? tamanho, int? quantidade, bool limparTamanho = false}) =>
      ItemEpi(
        nome: nome,
        tamanho: limparTamanho ? null : (tamanho ?? this.tamanho),
        quantidade: quantidade ?? this.quantidade,
      );

  @override
  String toString() => SegurancaService.montarItemEpi(this);
}
