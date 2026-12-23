import 'package:flutter/foundation.dart' show kIsWeb;

/// Modo painel: o SeeNet web aberto dentro do monitor externo, numa aba
/// própria (`https://.../?painel=operacoes`). Abre direto no Centro de
/// Operações, sem barra lateral nem barra de baixo.
///
/// Não é uma barreira de segurança: login e permissões são os mesmos do site.
class ModoPainel {
  ModoPainel._();

  static const rotaOperacoes = '/acompanhamento';

  static final bool ativo =
      kIsWeb && Uri.base.queryParameters['painel'] == 'operacoes';

  /// Tela que abre depois de entrar. O Centro de Operações é só para admin.
  static String rotaInicial({required bool admin, required String padrao}) =>
      ativo && admin ? rotaOperacoes : padrao;
}
