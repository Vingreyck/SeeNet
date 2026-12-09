const { db } = require('../config/database');
const IXCService = require('./IXCService');

/**
 * 🔄 Status AO VIVO no IXC das OS que aparecem no Centro de Operações.
 *
 * Por que existe (achado em 9/dez, olhando a tela com dados reais):
 *   O Centro de Operações mostrava como "em campo" OS PARADAS há semanas —
 *   Matheus (OS 7097, em execução desde 23/nov) e Célio (OS 7150, desde 26/nov),
 *   ambas sem nenhum GPS. O Sincronizador só reconfere uma OS em campo quando
 *   ela SOME da lista de abertas do técnico no IXC; enquanto ela continuar
 *   aberta lá (ou se o técnico não estiver no ciclo do sync), nada olha pra ela.
 *
 * O que faz:
 *   1. Consulta o status REAL de cada OS em campo no IXC (cache curto, prazo
 *      curto, nunca segura a tela).
 *   2. Corrige o SeeNet quando o IXC CONFIRMA que a OS saiu de campo — mesmas
 *      regras do Sincronizador (`ossTravadas`): F → concluída, C → cancelada,
 *      RAG → reagendada. Assim a tela se limpa em segundos, não em ciclos.
 *   3. Deslocamento ESQUECIDO: técnico iniciou o deslocamento, nunca chegou,
 *      e o IXC continua com a OS aberta/agendada (o IXC não tem "deslocamento"
 *      pela API — ver IXCService.deslocarParaOS). Passadas `horasParada` sem
 *      nenhum GPS, a OS volta pra "pendente", que é o que o IXC diz que ela é.
 *      ⚠️ Só deslocamento. OS "em execução" NUNCA é revertida aqui (o técnico
 *      pode ter trabalhado e só não finalizado) — ela aparece como PARADA na
 *      tela, pro admin resolver no IXC.
 *   4. Devolve o status do IXC pra tela mostrar ("No IXC: Agendada") e marcar
 *      divergências (OS que no IXC já é de outro técnico, etc.).
 *
 * Tudo best-effort: IXC fora do ar = a tela segue exatamente como antes.
 */
class StatusCampoIXCService {
  constructor() {
    this.cache = new Map(); // `${tenant}:${idExterno}` → { valor, quando }
    this.ttlOk = 60 * 1000;
    this.ttlNaoAchou = 3 * 60 * 1000;
    this.cacheMax = 2000;

    this.cacheInteg = new Map();
    this.ttlInteg = 10 * 60 * 1000;

    this.concorrencia = 6;
  }

  /** Horas sem GPS (e desde o início da etapa) pra considerar a OS parada. */
  static HORAS_PARADA = 12;

  static TEXTO_STATUS = {
    A: 'Aberta',
    AN: 'Em análise',
    EN: 'Encaminhada',
    AS: 'Assumida',
    AG: 'Agendada',
    DS: 'Em deslocamento',
    EA: 'Em andamento',
    E: 'Em execução',
    EX: 'Em execução',
    F: 'Finalizada',
    RAG: 'Aguardando reagendamento',
    C: 'Cancelada',
  };

  static textoStatus(codigo) {
    if (!codigo) return null;
    return StatusCampoIXCService.TEXTO_STATUS[codigo] || String(codigo);
  }

  /** Status do IXC que significam "OS aberta, mas ninguém está executando". */
  static ABERTA_SEM_EXECUCAO = new Set(['A', 'AN', 'EN', 'AS', 'AG']);

  static _ms(v) {
    if (v === null || v === undefined || v === '') return null;
    const t = new Date(v).getTime();
    return Number.isFinite(t) ? t : null;
  }

  /**
   * A OS está "parada"? Sem GPS recente E a etapa atual começou há muito tempo.
   * Função pura (testável). `agora` em ms.
   */
  static estaParada(os, agora = Date.now(), horas = StatusCampoIXCService.HORAS_PARADA) {
    const limite = horas * 60 * 60 * 1000;
    const inicio = os.status === 'em_deslocamento'
      ? StatusCampoIXCService._ms(os.data_inicio_deslocamento)
      : (StatusCampoIXCService._ms(os.data_inicio) ?? StatusCampoIXCService._ms(os.data_inicio_deslocamento));
    if (inicio === null) return false; // sem data de início não dá pra afirmar nada
    if (agora - inicio < limite) return false;
    const gps = StatusCampoIXCService._ms(os.atualizado_em);
    return gps === null || agora - gps >= limite;
  }

  /**
   * Decide se o SeeNet deve mudar o status local, dado o que o IXC diz.
   * Função pura (testável). Devolve null quando não há nada a fazer.
   * @returns {{novoStatus:string, motivo:string}|null}
   */
  static decidirCorrecao(os, info, agora = Date.now()) {
    if (!os || !info || !info.status) return null;
    if (os.status !== 'em_deslocamento' && os.status !== 'em_execucao') return null;

    if (info.status === 'F') return { novoStatus: 'concluida', motivo: 'finalizada no IXC' };
    if (info.status === 'C') return { novoStatus: 'cancelada', motivo: 'cancelada no IXC' };
    if (info.status === 'RAG') return { novoStatus: 'reagendada', motivo: 'marcada para reagendar no IXC' };

    if (os.status === 'em_deslocamento' &&
        StatusCampoIXCService.ABERTA_SEM_EXECUCAO.has(info.status) &&
        StatusCampoIXCService.estaParada(os, agora)) {
      return {
        novoStatus: 'pendente',
        motivo: `deslocamento esquecido (sem GPS há mais de ${StatusCampoIXCService.HORAS_PARADA} h; ` +
          `no IXC está "${StatusCampoIXCService.textoStatus(info.status)}")`,
      };
    }
    return null;
  }

  async _ixcDoTenant(tenantId) {
    const c = this.cacheInteg.get(tenantId);
    if (c && Date.now() - c.quando < this.ttlInteg) return c.valor;
    let ixc = null;
    try {
      const integ = await db('integracao_ixc').where('tenant_id', tenantId).where('ativo', true).first();
      if (integ) ixc = new IXCService(integ.url_api, integ.token_api);
    } catch (e) {
      console.warn(`⚠️ [CAMPO] integração IXC do tenant ${tenantId} indisponível: ${e.message}`);
    }
    this.cacheInteg.set(tenantId, { valor: ixc, quando: Date.now() });
    return ixc;
  }

  /**
   * Consulta SILENCIOSA (o buscarDetalhesOS loga cada chamada; aqui roda a
   * cada 15s por admin com a tela aberta, o log viraria ruído).
   * @returns {Promise<{status, id_tecnico, data_agenda}|null>} null = não existe no IXC
   * @throws quando o IXC não respondeu direito (aí NÃO se conclui nada)
   */
  async _consultar(ixc, idExterno) {
    const params = new URLSearchParams({
      qtype: 'id', query: String(idExterno), oper: '=', page: '1', rp: '1',
    });
    const resp = await ixc.clientListar.post('/su_oss_chamado', params.toString());
    const data = resp?.data;
    // Recusa do IXC vem como HTML (string) ou {type:'error'} — nos dois casos
    // não dá pra afirmar que a OS "não existe".
    if (!data || typeof data !== 'object') throw new Error('resposta do IXC não é JSON');
    if (data.type === 'error') throw new Error(data.message || 'IXC recusou a consulta');
    const r = Array.isArray(data.registros) ? data.registros[0] : null;
    if (!r) return null;
    return {
      status: r.status || null,
      id_tecnico: r.id_tecnico != null ? String(r.id_tecnico) : null,
      data_agenda: r.data_agenda && !String(r.data_agenda).startsWith('0000') ? r.data_agenda : null,
    };
  }

  async _statusDe(tenantId, ixc, idExterno) {
    const chave = `${tenantId}:${idExterno}`;
    const c = this.cache.get(chave);
    if (c) {
      const ttl = c.valor ? this.ttlOk : this.ttlNaoAchou;
      if (Date.now() - c.quando < ttl) return c.valor;
    }
    const valor = await this._consultar(ixc, idExterno);
    if (this.cache.size >= this.cacheMax) this.cache.delete(this.cache.keys().next().value);
    this.cache.set(chave, { valor, quando: Date.now() });
    return valor;
  }

  /** Esquece o cache de uma OS (depois de corrigir, a próxima leitura é nova). */
  esquecer(tenantId, idExterno) {
    this.cache.delete(`${tenantId}:${idExterno}`);
  }

  /**
   * Status no IXC de VÁRIAS OS dentro de um prazo. O que não ficar pronto
   * volta sem info agora e entra no cache pro próximo polling (15s).
   * @returns {Promise<Map<any, {status,id_tecnico,data_agenda}|null>>} id local → info
   *          (só entra no Map quem respondeu; ausente = não sabemos)
   */
  async verificarVarios(tenantId, oss, orcamentoMs = 2500) {
    const resultado = new Map();
    const alvos = (oss || []).filter((o) => o && o.origem === 'IXC' && o.id_externo);
    if (!alvos.length) return resultado;

    const ixc = await this._ixcDoTenant(tenantId);
    if (!ixc) return resultado;

    let i = 0;
    const trabalhador = async () => {
      while (i < alvos.length) {
        const os = alvos[i++];
        try {
          resultado.set(os.id, await this._statusDe(tenantId, ixc, os.id_externo));
        } catch (_) {
          // IXC não respondeu essa: fica fora do Map (= "não sabemos").
        }
      }
    };
    const todos = Promise.all(
      Array.from({ length: Math.min(this.concorrencia, alvos.length) }, trabalhador));
    await Promise.race([todos, new Promise((r) => setTimeout(r, orcamentoMs))]);
    return resultado;
  }

  /**
   * Aplica as correções decididas por `decidirCorrecao`. A atualização só
   * acontece se o status local AINDA for o mesmo que foi lido (se o técnico
   * agiu no meio, ganha o técnico).
   * @returns {Promise<Set<any>>} ids locais que saíram de campo
   */
  async aplicarCorrecoes(tenantId, oss, infos, agora = Date.now()) {
    const corrigidas = new Set();
    for (const os of oss || []) {
      const info = infos.get(os.id);
      const dec = StatusCampoIXCService.decidirCorrecao(os, info, agora);
      if (!dec) continue;
      try {
        const upd = { status: dec.novoStatus, data_atualizacao: db.fn.now() };
        if (dec.novoStatus === 'concluida') upd.data_conclusao = db.fn.now();
        const n = await db('ordem_servico')
          .where('id', os.id)
          .where('tenant_id', tenantId)
          .where('status', os.status)
          .update(upd);
        if (n > 0) {
          corrigidas.add(os.id);
          this.esquecer(tenantId, os.id_externo);
          console.log(`🔄 [CAMPO] OS ${os.numero_os || os.id} (${os.tecnico_nome || 'técnico'}): ` +
            `${os.status} → ${dec.novoStatus} — ${dec.motivo}`);
        }
      } catch (e) {
        console.warn(`⚠️ [CAMPO] não consegui corrigir a OS ${os.id}: ${e.message}`);
      }
    }
    return corrigidas;
  }
}

module.exports = new StatusCampoIXCService();
module.exports.StatusCampoIXCService = StatusCampoIXCService;
