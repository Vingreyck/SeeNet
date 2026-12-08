// lib/design/sn_tokens.dart
//
// 🎨 Design tokens do SeeNet — a "fonte única" de cor, espaçamento, raio,
// movimento e tipografia das telas NOVAS (shell de computador, Centro de
// Operações, Comercial). As telas antigas continuam com as cores delas; isto
// aqui não muda nada que já existia.
//
// Decisões (estudo de design, dez/2026):
//  • Dark-first, com superfícies em CAMADAS (fundo → painel → cartão) em vez de
//    sombras pesadas: no escuro, profundidade = superfície mais clara + borda.
//  • Verde da marca (#00FF88) só como ACENTO (estado ativo, foco, "ao vivo").
//    Usado em tudo, ele perde o significado.
//  • Números sempre com algarismos tabulares (não "pulam" ao atualizar).
//  • Movimento curto e com propósito: entrada 200-400ms ease-out, hover 120-180ms.
import 'package:flutter/material.dart';

class SnColors {
  SnColors._();

  // Superfícies (do fundo pra frente)
  static const bg = Color(0xFF07090C);
  static const surface = Color(0xFF0D1015);
  static const surface2 = Color(0xFF12161D);
  static const surface3 = Color(0xFF181D26);
  static const border = Color(0x12FFFFFF); // ~7%
  static const borderStrong = Color(0x1FFFFFFF); // ~12%

  // Texto
  static const text = Color(0xFFE8EDF2);
  static const textMuted = Color(0xFF8A94A3);
  static const textFaint = Color(0xFF4B5563);

  // Marca e acentos
  static const brand = Color(0xFF00FF88);
  static const brandDeep = Color(0xFF00C46A);
  static const blue = Color(0xFF3B9EFF);
  static const cyan = Color(0xFF22D3EE);
  static const amber = Color(0xFFF5A524);
  static const red = Color(0xFFF04452);
  static const purple = Color(0xFFA78BFA);

  // Cor por cargo (mesma convenção do resto do app + comercial)
  static const admin = Color(0xFFFF9800);
  static const gestorSeg = Color(0xFF2196F3);
  static const tecnico = Color(0xFF00FF88);
  static const comercial = Color(0xFFA855F7);

  static Color cargo(String tipo) {
    switch (tipo) {
      case 'administrador':
      case 'admin':
        return admin;
      case 'gestor_seguranca':
        return gestorSeg;
      case 'gestor':
        return const Color(0xFF9C27B0);
      case 'comercial':
        return comercial;
      case 'tecnico':
        return tecnico;
      default:
        return textMuted;
    }
  }

  static String cargoLabel(String tipo) {
    switch (tipo) {
      case 'administrador':
      case 'admin':
        return 'Administrador';
      case 'gestor_seguranca':
        return 'Gestor de Segurança';
      case 'gestor':
        return 'Gestor';
      case 'comercial':
        return 'Comercial';
      case 'tecnico':
        return 'Técnico';
      case 'so_vr':
        return 'Só no VR';
      default:
        return tipo;
    }
  }
}

class SnRadius {
  SnRadius._();
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 22.0;
}

class SnMotion {
  SnMotion._();
  static const instant = Duration(milliseconds: 100);
  static const fast = Duration(milliseconds: 160);
  static const base = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 380);
  static const lazy = Duration(milliseconds: 600);
  static const enter = Curves.easeOutCubic;
  static const exit = Curves.easeInCubic;
  static const spring = Curves.easeOutBack;
}

class SnBreakpoints {
  SnBreakpoints._();
  /// A partir daqui o app vira "sistema de computador" (sidebar fixa).
  static const desktop = 1100.0;
  /// Layouts de 2 painéis (lista + mapa) a partir daqui.
  static const split = 960.0;
  static const tablet = 720.0;

  static bool isDesktop(BuildContext c) => MediaQuery.sizeOf(c).width >= desktop;
}

class SnText {
  SnText._();
  static const _tab = [FontFeature.tabularFigures()];

  static const display = TextStyle(
      color: SnColors.text, fontSize: 30, fontWeight: FontWeight.w800,
      letterSpacing: -0.8, height: 1.1);
  static const title = TextStyle(
      color: SnColors.text, fontSize: 20, fontWeight: FontWeight.w700,
      letterSpacing: -0.4);
  static const subtitle = TextStyle(
      color: SnColors.text, fontSize: 15, fontWeight: FontWeight.w600,
      letterSpacing: -0.2);
  static const body = TextStyle(color: SnColors.text, fontSize: 13.5, height: 1.4);
  static const muted = TextStyle(color: SnColors.textMuted, fontSize: 12.5, height: 1.35);
  static const label = TextStyle(
      color: SnColors.textMuted, fontSize: 10.5, fontWeight: FontWeight.w700,
      letterSpacing: 1.1);
  static const number = TextStyle(
      color: SnColors.text, fontSize: 24, fontWeight: FontWeight.w800,
      letterSpacing: -0.6, fontFeatures: _tab);
  static const mono = TextStyle(
      color: SnColors.text, fontSize: 12.5, fontWeight: FontWeight.w600,
      fontFeatures: _tab);
}

/// Iniciais (1-2 letras) a partir de um nome.
String snIniciais(String nome) {
  final p = nome.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (p.isEmpty) return '?';
  if (p.length == 1) return p[0][0].toUpperCase();
  return '${p.first[0]}${p.last[0]}'.toUpperCase();
}

/// Primeiro nome com só a 1ª letra maiúscula ("JOSÉ CARLOS" → "José").
String snPrimeiroNome(String nome) {
  final p = nome.trim().split(RegExp(r'\s+'));
  if (p.isEmpty || p.first.isEmpty) return nome;
  final s = p.first.toLowerCase();
  return s[0].toUpperCase() + s.substring(1);
}
