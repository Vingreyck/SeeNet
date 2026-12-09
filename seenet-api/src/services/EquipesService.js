// src/services/EquipesService.js — equipes de técnicos (filtro do Dashboard e
// do Centro de Operações). Ver a migração 20261209000000_create_equipes.js.
//
// Tudo aqui é À PROVA de migração não rodada: se as tabelas não existirem,
// o filtro simplesmente não filtra (comportamento de antes) e as rotas
// respondem um aviso claro em vez de erro 500.
const { db } = require('../config/database');

class EquipesService {
  constructor() {
    this._tabelasOk = false;
    this._checadoEm = 0;
  }

  /** As tabelas existem? (sim = guardado; não = confere de novo a cada 60 s) */
  async disponivel() {
    if (this._tabelasOk) return true;
    if (Date.now() - this._checadoEm < 60000) return false;
    this._checadoEm = Date.now();
    try {
      this._tabelasOk =
        (await db.schema.hasTable('equipes')) && (await db.schema.hasTable('equipe_membros'));
    } catch (_) {
      this._tabelasOk = false;
    }
    return this._tabelasOk;
  }

  /**
   * Lê o filtro da URL: `?equipes=3,5` e/ou `?sem_equipe=1`.
   * Devolve null quando não há filtro (= ver todo mundo).
   */
  static lerFiltro(query = {}) {
    const ids = String(query.equipes || '')
      .split(',')
      .map((s) => parseInt(s, 10))
      .filter((n) => Number.isInteger(n) && n > 0);
    const semEquipe = ['1', 'true', 'sim'].includes(String(query.sem_equipe || '').toLowerCase());
    if (ids.length === 0 && !semEquipe) return null;
    return { equipeIds: [...new Set(ids)], semEquipe };
  }

  /**
   * Ids de usuário que passam no filtro. null = não filtrar (sem filtro ou
   * tabelas inexistentes). Lista vazia = filtro escolhido sem ninguém dentro
   * (a tela mostra vazio, que é o certo).
   */
  async idsDoFiltro(tenantId, filtro) {
    if (!filtro) return null;
    if (!(await this.disponivel())) return null;

    const ids = new Set();
    if (filtro.equipeIds.length > 0) {
      const membros = await db('equipe_membros')
        .where('tenant_id', tenantId)
        .whereIn('equipe_id', filtro.equipeIds)
        .select('usuario_id');
      for (const m of membros) ids.add(Number(m.usuario_id));
    }
    if (filtro.semEquipe) {
      // Todo mundo do tenant MENOS quem está em alguma equipe.
      const comEquipe = new Set(
        (await db('equipe_membros').where('tenant_id', tenantId).select('usuario_id')).map((m) =>
          Number(m.usuario_id)
        )
      );
      const todos = await db('usuarios').where('tenant_id', tenantId).select('id');
      for (const u of todos) if (!comEquipe.has(Number(u.id))) ids.add(Number(u.id));
    }
    return [...ids];
  }

  /** Equipes do tenant com os membros (nome e cargo). */
  async listar(tenantId) {
    const equipes = await db('equipes').where('tenant_id', tenantId).select('id', 'nome').orderBy('nome');
    const membros = await db('equipe_membros as m')
      .join('usuarios as u', 'u.id', 'm.usuario_id')
      .where('m.tenant_id', tenantId)
      .select('m.equipe_id', 'u.id', 'u.nome', 'u.tipo_usuario', 'u.ativo')
      .orderBy('u.nome');
    const porEquipe = new Map();
    for (const m of membros) {
      if (m.ativo === false) continue; // desativado some da equipe (volta se reativar)
      if (!porEquipe.has(m.equipe_id)) porEquipe.set(m.equipe_id, []);
      porEquipe.get(m.equipe_id).push({ id: m.id, nome: m.nome, tipo_usuario: m.tipo_usuario });
    }
    return equipes.map((e) => ({ id: e.id, nome: e.nome, membros: porEquipe.get(e.id) || [] }));
  }

  /**
   * Coloca exatamente estes usuários na equipe. Quem estava em OUTRA equipe
   * muda pra esta (uma equipe por pessoa). Só aceita usuários do tenant.
   */
  async definirMembros(trx, tenantId, equipeId, usuarioIds) {
    const pedidos = [...new Set((usuarioIds || []).map((n) => parseInt(n, 10)).filter((n) => n > 0))];
    const validos = pedidos.length
      ? (await trx('usuarios').where('tenant_id', tenantId).whereIn('id', pedidos).select('id')).map((u) =>
          Number(u.id)
        )
      : [];

    await trx('equipe_membros').where({ tenant_id: tenantId, equipe_id: equipeId }).del();
    if (validos.length === 0) return [];
    // Tira de outras equipes antes (a unique é por pessoa).
    await trx('equipe_membros').where('tenant_id', tenantId).whereIn('usuario_id', validos).del();
    await trx('equipe_membros').insert(
      validos.map((id) => ({ tenant_id: tenantId, equipe_id: equipeId, usuario_id: id }))
    );
    return validos;
  }
}

module.exports = new EquipesService();
module.exports.EquipesService = EquipesService;
