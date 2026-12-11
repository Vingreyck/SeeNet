// lib/widgets/pdf_web_acoes.dart — só compilado no WEB (ver pdf_web_acoes_stub.dart)
// Baixar / abrir PDF direto pelo navegador (Blob + link), sem depender do
// pacote `printing`, cujos botões de imprimir/compartilhar não respondiam no web.
// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';

String _nomeSeguro(String nome) {
  final limpo = nome.replaceAll(RegExp(r'[\/:*?"<>|]'), '_').trim();
  return limpo.isEmpty ? 'documento' : limpo;
}

/// Baixa o PDF (vai pra pasta Downloads).
bool baixarPdfWeb(Uint8List bytes, String nome) {
  try {
    final url = html.Url.createObjectUrlFromBlob(
        html.Blob([bytes], 'application/pdf'));
    final a = html.AnchorElement(href: url)
      ..download = '${_nomeSeguro(nome)}.pdf'
      ..style.display = 'none';
    html.document.body!.append(a);
    a.click();
    a.remove();
    Future.delayed(const Duration(seconds: 10), () => html.Url.revokeObjectUrl(url));
    return true;
  } catch (_) {
    return false;
  }
}

/// Abre o PDF numa aba nova (leitor do próprio navegador: ver, imprimir).
bool abrirPdfNovaAbaWeb(Uint8List bytes) {
  try {
    final url = html.Url.createObjectUrlFromBlob(
        html.Blob([bytes], 'application/pdf'));
    html.window.open(url, '_blank');
    Future.delayed(const Duration(minutes: 2), () => html.Url.revokeObjectUrl(url));
    return true;
  } catch (_) {
    return false;
  }
}
