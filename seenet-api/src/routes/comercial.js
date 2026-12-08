// src/routes/comercial.js — módulo Comercial (cargo `comercial` + administrador)
const express = require('express');
const router = express.Router();
const { db } = require('../config/database');
const authMiddleware = require('../middleware/auth');
const pontomais = require('../services/PontomaisService');
const { PontomaisService } = require('../services/PontomaisService');

/**
 * Quem vê o módulo Comercial: o próprio cargo `comercial` e o administrador
 * (o admin "herda" o comercial). O comercial NÃO herda nada de ninguém.
 */
function podeVerComercial(tipo) {
  return tipo === 'comercial' || tipo === 'administrador';
}

// Ordem dos cards: técnicos primeiro (é quem mais acumula hora extra em campo).
const ORDEM_CARGO = { tecnico: 0, gestor_seguranca: 1, gestor: 2, comercial: 3, administrador: 4 };

function statusDoSaldo(min) {
  if (min === null || min === undefined) return 'nao_vinculado';
  if (min > 0) return 'positivo';
  if (min < 0) return 'negativo';
  return 'neutro';
}

function mensagemErroVR(e) {
  const st = e.response?.status;
  if (st === 401) return 'O VR recusou o token (confira o PONTOMAIS_TOKEN no Railway).';
  if (st === 403) return 'A conta do VR não tem acesso à API — a extensão "API e Webhooks" precisa estar contratada.';
  if (st === 429) return 'O VR pediu para esperar (limite de consultas). Tente de novo em alguns minutos.';
  if (e.code === 'ECONNABORTED') return 'O VR demorou demais para responder.';
  return 'Não foi possível consultar o VR agora.';
}

router.use(authMiddleware);

/**
 * GET /api/comercial/banco-horas?inicio=AAAA-MM-DD&fim=AAAA-MM-DD&atualizar=1
 *
 * Sempre devolve a lista de pessoas do SeeNet (pra tela nunca ficar vazia);
 * o saldo só vem quando a integração com o VR está configurada e respondeu.
 * CPF NÃO sai daqui (LGPD) — só serve pra ligar as duas bases no servidor.
 */
router.get('/banco-horas', async (req, res) => {
  try {
    if (!podeVerComercial(req.user.tipo_usuario)) {
      return res.status(403).json({ success: false, error: 'Acesso restrito ao Comercial' });
    }
    const tenantId = req.tenantId;
    const dataOk = (v) => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v);
    const inicio = dataOk(req.query.inicio) ? req.query.inicio : undefined;
    const fim = dataOk(req.query.fim) ? req.query.fim : undefined;

    const usuarios = await db('usuarios')
      .where('tenant_id', tenantId)
      .where('ativo', true)
      .select('id', 'nome', 'tipo_usuario', 'cpf');

    const config = pontomais.configuradoPara(tenantId);
    let vr = null;
    let erroVR = null;
    if (config.ok) {
      try {
        vr = await pontomais.bancoDeHoras({ inicio, fim, forcar: req.query.atualizar === '1' });
      } catch (e) {
        erroVR = mensagemErroVR(e);
        console.warn(`⚠️ [VR] banco de horas falhou: ${e.response?.status || e.code || e.message}`);
      }
    }

    const pessoasVR = vr ? vr.pessoasVR : [];
    const usadas = new Set();
    const porCpf = new Map();
    const porNome = new Map();
    pessoasVR.forEach((p, i) => {
      if (p.cpf) porCpf.set(p.cpf, i);
      porNome.set(PontomaisService.normalizarNome(p.nome), i);
    });

    const pessoas = usuarios.map((u) => {
      const cpf = PontomaisService.soDigitos(u.cpf);
      let idx = cpf ? porCpf.get(cpf) : undefined;
      if (idx === undefined) idx = porNome.get(PontomaisService.normalizarNome(u.nome));
      if (idx !== undefined && usadas.has(idx)) idx = undefined; // 1 linha do VR → 1 pessoa
      const p = idx !== undefined ? pessoasVR[idx] : null;
      if (idx !== undefined) usadas.add(idx);
      return {
        usuario_id: u.id,
        nome: u.nome,
        cargo: u.tipo_usuario,
        origem: 'seenet',
        vinculado: !!p,
        tem_cpf: cpf.length === 11,
        saldo_min: p ? p.saldo_min : null,
        saldo_texto: p ? PontomaisService.formatar(p.saldo_min) : null,
        saldo_inicial_min: p ? p.saldo_inicial_min : null,
        variacao_min: p && p.saldo_min !== null && p.saldo_inicial_min !== null
          ? p.saldo_min - p.saldo_inicial_min : null,
        horas_extras_min: p ? p.horas_extras_min : null,
        faltas: p ? p.faltas : null,
        status: vr ? statusDoSaldo(p ? p.saldo_min : null) : 'sem_dados',
      };
    });

    // Quem está no VR mas não tem conta no SeeNet (ex.: escritório) também
    // aparece — marcado, pra o comercial enxergar a empresa inteira.
    pessoasVR.forEach((p, i) => {
      if (usadas.has(i)) return;
      pessoas.push({
        usuario_id: null,
        nome: p.nome,
        cargo: 'so_vr',
        origem: 'vr',
        vinculado: true,
        tem_cpf: !!p.cpf,
        saldo_min: p.saldo_min,
        saldo_texto: PontomaisService.formatar(p.saldo_min),
        saldo_inicial_min: p.saldo_inicial_min,
        variacao_min: p.saldo_min !== null && p.saldo_inicial_min !== null
          ? p.saldo_min - p.saldo_inicial_min : null,
        horas_extras_min: p.horas_extras_min,
        faltas: p.faltas,
        status: statusDoSaldo(p.saldo_min),
      });
    });

    pessoas.sort((a, b) => {
      const oa = a.origem === 'vr' ? 9 : (ORDEM_CARGO[a.cargo] ?? 5);
      const ob = b.origem === 'vr' ? 9 : (ORDEM_CARGO[b.cargo] ?? 5);
      if (oa !== ob) return oa - ob;
      return String(a.nome).localeCompare(String(b.nome), 'pt-BR');
    });

    const resumo = { positivo: 0, negativo: 0, neutro: 0, nao_vinculado: 0, sem_dados: 0, total: pessoas.length };
    let somaPos = 0;
    let somaNeg = 0;
    pessoas.forEach((p) => {
      resumo[p.status] = (resumo[p.status] || 0) + 1;
      if (p.saldo_min > 0) somaPos += p.saldo_min;
      if (p.saldo_min < 0) somaNeg += p.saldo_min;
    });
    resumo.saldo_positivo_texto = PontomaisService.formatar(somaPos);
    resumo.saldo_negativo_texto = PontomaisService.formatar(somaNeg);

    return res.json({
      success: true,
      configurado: config.ok,
      motivo: config.ok ? null : config.motivo,
      erro_vr: erroVR,
      periodo: vr ? vr.periodo : null,
      atualizado_em: vr ? vr.atualizado_em : null,
      cache: vr ? vr.cache : false,
      resumo,
      pessoas,
    });
  } catch (error) {
    console.error('❌ Erro no banco de horas:', error.message);
    return res.status(500).json({ success: false, error: 'Erro ao montar o banco de horas' });
  }
});

module.exports = router;
module.exports.podeVerComercial = podeVerComercial;
