import 'package:flutter_test/flutter_test.dart';
import 'package:seenet/admin/logs_admin.view.dart';

void main() {
  group('ocultarCpf (LGPD na tela de Logs)', () {
    test('CPF puro no texto do login', () {
      expect(ocultarCpf('Login bem-sucedido: 12345678901'), 'Login bem-sucedido: •••.•••.•••-01');
    });
    test('CPF formatado', () {
      expect(ocultarCpf('cpf 123.456.789-09 ok'), 'cpf •••.•••.•••-09 ok');
    });
    test('número de OS longo (20 dígitos) fica intacto', () {
      expect(ocultarCpf('OS #20261113145941211789'), 'OS #20261113145941211789');
    });
    test('IP e IDs curtos ficam intactos', () {
      expect(ocultarCpf('IP 168.181.30.193 · id 4305774'), 'IP 168.181.30.193 · id 4305774');
    });
    test('texto sem número não muda', () {
      expect(ocultarCpf('Logout realizado'), 'Logout realizado');
    });
    test('mais de um CPF no mesmo texto', () {
      expect(ocultarCpf('12345678901 e 98765432100'), '•••.•••.•••-01 e •••.•••.•••-00');
    });
  });
}
