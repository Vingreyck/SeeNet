// src/routes/equipes.js — equipes de técnicos (/api/equipes)
//
//   GET    /            lista as equipes (+ a minha)        → qualquer usuário logado
//   GET    /pessoas     quem pode entrar numa equipe         → admin
//   POST   /            cria  { nome, membros: [ids] }      → admin
//   PUT    /minha       escolhe as minhas { equipe_ids: [] } → qualquer usuário
//                       (o app antigo manda { equipe_id|null } = só aquela)
//
// Uma pessoa pode estar em MAIS DE UMA equipe (migração 20261209100000).
//   PUT    /:id         edita { nome?, membros? }           → admin
//   DELETE /:id         apaga (as pessoas só saem DESTA)   → admin
const express = require('express');
const router = express.Router();
const { db } = require('../config/database');
const authMiddleware = require('../middleware/auth');
const equipes = require('../services/EquipesService');

const ehAdmin = (req) => ['administrador', 'admin'].includes(req.user && req.user.tipo_usuario);

function nomeValido(v) {
  const nome = String(v || '').trim().replace(/\s+/g, ' ');
  return nome.length >= 2 && nome.length <= 60 ? nome : null;
}

function erroNomeRepetido(e) {
  return e && (e.code === '23505' || /uniq_equipe_nome|duplicate key/i.test(e.message || ''));
}

router.use(authMiddleware);

// Migração ainda não rodou → aviso claro (e não erro 500).
router.use(async (req, res, next) => {
  if (await equipes.disponivel()) return next();
  return res.status(503).json({
    success: false,
    error: 'Equipes ainda não estão disponíveis no servidor (falta rodar a migração).',
  });
});

router.get('/', async (req, res) => {
  try {
    const tenantId = req.tenantId;
    const lista = await equipes.listar(tenantId);
    const minhas = await equipes.equipesDe(tenantId, req.user.id);
    return res.json({
      success: true,
      data: {
        equipes: lista,
        minhas_equipe_ids: minhas,
        minha_equipe_id: minhas[0] ?? null, // compatibilidade com o app antigo
        pode_gerenciar: ehAdmin(req),
      },
    });
  } catch (e) {
    console.error('❌ [EQUIPES] listar:', e.message);
    return res.status(500).json({ success: false, error: 'Erro ao carregar as equipes' });
  }
});

router.get('/pessoas', async (req, res) => {
  if (!ehAdmin(req)) return res.status(403).json({ success: false, error: 'Apenas administradores' });
  try {
    return res.json({ success: true, data: await equipes.pessoas(req.tenantId) });
  } catch (e) {
    console.error('❌ [EQUIPES] pessoas:', e.message);
    return res.status(500).json({ success: false, error: 'Erro ao carregar as pessoas' });
  }
});

router.post('/', async (req, res) => {
  if (!ehAdmin(req)) return res.status(403).json({ success: false, error: 'Apenas administradores' });
  const nome = nomeValido(req.body && req.body.nome);
  if (!nome) return res.status(400).json({ success: false, error: 'Dê um nome de 2 a 60 letras para a equipe' });
  try {
    const tenantId = req.tenantId;
    const id = await db.transaction(async (trx) => {
      const [linha] = await trx('equipes')
        .insert({ tenant_id: tenantId, nome, criado_por: req.user.id })
        .returning('id');
      const equipeId = typeof linha === 'object' ? linha.id : linha;
      await equipes.definirMembros(trx, tenantId, equipeId, req.body.membros);
      return equipeId;
    });
    console.log(`👥 [EQUIPES] ${req.user.nome} criou a equipe "${nome}" (#${id})`);
    return res.status(201).json({ success: true, data: { id } });
  } catch (e) {
    if (erroNomeRepetido(e)) {
      return res.status(400).json({ success: false, error: 'Já existe uma equipe com esse nome' });
    }
    console.error('❌ [EQUIPES] criar:', e.message);
    return res.status(500).json({ success: false, error: 'Erro ao criar a equipe' });
  }
});

// ⚠️ Antes de "/:id": senão "minha" seria lido como um id.
router.put('/minha', async (req, res) => {
  try {
    const body = req.body || {};
    let pedidas;
    if (Array.isArray(body.equipe_ids)) {
      pedidas = body.equipe_ids;
    } else {
      // App antigo: uma equipe só (ou null = nenhuma).
      const bruto = body.equipe_id;
      pedidas = bruto === null || bruto === undefined || bruto === '' ? [] : [bruto];
    }
    if (pedidas.some((v) => !Number.isInteger(parseInt(v, 10)) || parseInt(v, 10) <= 0)) {
      return res.status(404).json({ success: false, error: 'Equipe não encontrada' });
    }
    const salvas = await equipes.definirMinhas(req.tenantId, req.user.id, pedidas);
    if (salvas === null) return res.status(404).json({ success: false, error: 'Equipe não encontrada' });
    console.log(
      `👥 [EQUIPES] ${req.user.nome} escolheu ${salvas.length ? `as equipes ${salvas.map((i) => `#${i}`).join(', ')}` : 'ficar sem equipe'}`
    );
    return res.json({ success: true, data: { equipe_ids: salvas, equipe_id: salvas[0] ?? null } });
  } catch (e) {
    console.error('❌ [EQUIPES] minha:', e.message);
    return res.status(500).json({ success: false, error: 'Erro ao salvar a sua equipe' });
  }
});

router.put('/:id', async (req, res) => {
  if (!ehAdmin(req)) return res.status(403).json({ success: false, error: 'Apenas administradores' });
  const equipeId = parseInt(req.params.id, 10);
  if (!Number.isInteger(equipeId)) return res.status(400).json({ success: false, error: 'Equipe inválida' });
  try {
    const tenantId = req.tenantId;
    const atual = await db('equipes').where({ id: equipeId, tenant_id: tenantId }).first('id', 'nome');
    if (!atual) return res.status(404).json({ success: false, error: 'Equipe não encontrada' });

    const body = req.body || {};
    let nome = null;
    if (body.nome !== undefined) {
      nome = nomeValido(body.nome);
      if (!nome) return res.status(400).json({ success: false, error: 'Dê um nome de 2 a 60 letras para a equipe' });
    }
    await db.transaction(async (trx) => {
      const mudar = { atualizado_em: trx.fn.now() };
      if (nome) mudar.nome = nome;
      await trx('equipes').where({ id: equipeId, tenant_id: tenantId }).update(mudar);
      if (Array.isArray(body.membros)) await equipes.definirMembros(trx, tenantId, equipeId, body.membros);
    });
    console.log(`👥 [EQUIPES] ${req.user.nome} editou a equipe "${nome || atual.nome}" (#${equipeId})`);
    return res.json({ success: true });
  } catch (e) {
    if (erroNomeRepetido(e)) {
      return res.status(400).json({ success: false, error: 'Já existe uma equipe com esse nome' });
    }
    console.error('❌ [EQUIPES] editar:', e.message);
    return res.status(500).json({ success: false, error: 'Erro ao salvar a equipe' });
  }
});

router.delete('/:id', async (req, res) => {
  if (!ehAdmin(req)) return res.status(403).json({ success: false, error: 'Apenas administradores' });
  const equipeId = parseInt(req.params.id, 10);
  if (!Number.isInteger(equipeId)) return res.status(400).json({ success: false, error: 'Equipe inválida' });
  try {
    const tenantId = req.tenantId;
    const apagadas = await db.transaction(async (trx) => {
      await trx('equipe_membros').where({ tenant_id: tenantId, equipe_id: equipeId }).del();
      return trx('equipes').where({ id: equipeId, tenant_id: tenantId }).del();
    });
    if (!apagadas) return res.status(404).json({ success: false, error: 'Equipe não encontrada' });
    console.log(`👥 [EQUIPES] ${req.user.nome} apagou a equipe #${equipeId}`);
    return res.json({ success: true });
  } catch (e) {
    console.error('❌ [EQUIPES] apagar:', e.message);
    return res.status(500).json({ success: false, error: 'Erro ao apagar a equipe' });
  }
});

module.exports = router;
