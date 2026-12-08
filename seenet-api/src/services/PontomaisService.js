const axios = require('axios');

/**
 * 🕐 Cliente da API do VR Ponto (Pontomais) — módulo Comercial / Banco de Horas.
 *
 * Configuração (Railway):
 *   PONTOMAIS_TOKEN      → "Token da conta" (VR → Configurações → Integrações).
 *                          NUNCA colar no chat/commit. Sem ele o módulo responde
 *                          "não configurado" e a tela mostra os cards sem saldo.
 *   PONTOMAIS_TENANT_ID  → empresa do SeeNet dona desse token (padrão 5 = BBnet).
 *                          O SeeNet é multiempresa: sem esta trava, um comercial
 *                          de OUTRA empresa veria o banco de horas da BBnet.
 *   PONTOMAIS_URL        → opcional (padrão https://api.pontomais.com.br/external_api/v1)
 *
 * Só LEITURA. A API não tem rota para bater ponto (isso continua no app do VR).
 *
 * Rotas usadas (doc oficial, coleção Postman da Pontomais):
 *   GET  /employees?attributes=...      → id, nome, CPF, matrícula
 *   POST /reports/period_summaries      → saldo inicial/final do banco por pessoa
 */
class PontomaisService {
  constructor() {
    this.cache = new Map();
    this.ttlMs = 15 * 60 * 1000; // não martelar a API do VR
  }

  get token() { return (process.env.PONTOMAIS_TOKEN || '').trim(); }
  get tenantPermitido() { return String(process.env.PONTOMAIS_TENANT_ID || '5').trim(); }
  get baseUrl() {
    return (process.env.PONTOMAIS_URL || 'https://api.pontomais.com.br/external_api/v1').replace(/\/$/, '');
  }

  /** @returns {{ok:boolean, motivo?:string}} */
  configuradoPara(tenantId) {
    if (!this.token) return { ok: false, motivo: 'sem_token' };
    if (String(tenantId) !== this.tenantPermitido) return { ok: false, motivo: 'outra_empresa' };
    return { ok: true };
  }

  _http() {
    return axios.create({
      baseURL: this.baseUrl,
      timeout: 20000,
      headers: { 'access-token': this.token, 'Content-Type': 'application/json' },
    });
  }

  // ── Conversões ──────────────────────────────────────────────────────────

  /** "HH:MM" (pode ser negativo e passar de 99h) → minutos. Inválido → null. */
  static paraMinutos(valor) {
    if (valor === null || valor === undefined) return null;
    const s = String(valor).trim();
    const m = s.match(/^([+-])?\s*(\d+):(\d{2})$/);
    if (!m) return null;
    const total = Number(m[2]) * 60 + Number(m[3]);
    return m[1] === '-' ? -total : total;
  }

  /** minutos → "+12:30" / "-03:05" / "00:00" */
  static formatar(min) {
    if (min === null || min === undefined) return null;
    const sinal = min > 0 ? '+' : min < 0 ? '-' : '';
    const abs = Math.abs(min);
    return `${sinal}${String(Math.floor(abs / 60)).padStart(2, '0')}:${String(abs % 60).padStart(2, '0')}`;
  }

  static soDigitos(v) { return String(v || '').replace(/\D/g, ''); }

  static normalizarNome(v) {
    return String(v || '')
      .normalize('NFD').replace(/[̀-ͯ]/g, '')
      .toLowerCase().replace(/[^a-z ]/g, ' ').replace(/\s+/g, ' ').trim();
  }

  /** Data de hoje em Brasília (YYYY-MM-DD) — o servidor roda em UTC. */
  static hojeBR() {
    const d = new Date(Date.now() - 3 * 60 * 60 * 1000);
    return d.toISOString().slice(0, 10);
  }

  // ── Chamadas ────────────────────────────────────────────────────────────

  async listarColaboradores() {
    const http = this._http();
    const todos = [];
    for (let pagina = 1; pagina <= 20; pagina++) {
      const { data } = await http.get('/employees', {
        params: {
          active: true,
          attributes: 'id,first_name,last_name,cpf,registration_number,email',
          page: pagina,
          per_page: 100,
          sort_direction: 'asc',
          sort_property: 'first_name',
        },
      });
      const lote = Array.isArray(data?.employees) ? data.employees : [];
      todos.push(...lote);
      if (lote.length < 100) break;
    }
    return todos.map((e) => ({
      id: e.id,
      nome: (e.name || `${e.first_name || ''} ${e.last_name || ''}`).trim(),
      cpf: PontomaisService.soDigitos(e.cpf),
      matricula: e.registration_number ? String(e.registration_number) : null,
    }));
  }

  /**
   * Resumo do período por pessoa. A resposta vem AGRUPADA (por equipe) e
   * aninhada: data → [ [ {header, data:[linhas], footer} ] ]. Em vez de
   * depender da profundidade exata, varre tudo atrás das linhas de pessoa
   * (objetos com `employee_name`).
   */
  async resumoPeriodo(inicio, fim) {
    const { data } = await this._http().post('/reports/period_summaries', {
      report: {
        start_date: inicio,
        end_date: fim,
        group_by: 'team',
        row_filters: '',
        columns: 'registration_number,employee_name,extra_time,initial_time_balance,final_time_balance,missing_days',
        format: 'json',
      },
    });

    const linhas = [];
    const visitar = (no) => {
      if (Array.isArray(no)) { no.forEach(visitar); return; }
      if (!no || typeof no !== 'object') return;
      if (Object.prototype.hasOwnProperty.call(no, 'employee_name')) { linhas.push(no); return; }
      if (Array.isArray(no.data)) visitar(no.data);
    };
    visitar(data?.data);

    return linhas.map((l) => {
      const extras = Array.isArray(l.extra_time)
        ? l.extra_time.reduce((s, v) => s + (PontomaisService.paraMinutos(v) || 0), 0)
        : PontomaisService.paraMinutos(l.extra_time);
      return {
        nome: String(l.employee_name || '').trim(),
        matricula: l.registration_number ? String(l.registration_number) : null,
        saldo_inicial_min: PontomaisService.paraMinutos(l.initial_time_balance),
        saldo_min: PontomaisService.paraMinutos(l.final_time_balance),
        horas_extras_min: extras,
        faltas: Number.isFinite(Number(l.missing_days)) ? Number(l.missing_days) : null,
      };
    });
  }

  /**
   * Banco de horas consolidado, já casado com quem está no VR.
   * @returns {Promise<{pessoasVR:Array, periodo:{inicio,fim}, cache:boolean, atualizado_em:string}>}
   */
  async bancoDeHoras({ inicio, fim, forcar = false } = {}) {
    const hoje = PontomaisService.hojeBR();
    const fimP = fim || hoje;
    const inicioP = inicio || `${fimP.slice(0, 8)}01`; // 1º dia do mês
    const chave = `${inicioP}|${fimP}`;

    const c = this.cache.get(chave);
    if (!forcar && c && Date.now() - c.quando < this.ttlMs) {
      return { ...c.valor, cache: true };
    }

    const [colaboradores, resumo] = await Promise.all([
      this.listarColaboradores(),
      this.resumoPeriodo(inicioP, fimP),
    ]);

    // Liga linha do relatório → colaborador: pela matrícula; sem matrícula
    // (acontece — o exemplo oficial tem pessoa com registration_number null),
    // pelo nome normalizado.
    const porMatricula = new Map();
    const porNome = new Map();
    colaboradores.forEach((c2) => {
      if (c2.matricula) porMatricula.set(c2.matricula, c2);
      porNome.set(PontomaisService.normalizarNome(c2.nome), c2);
    });

    const pessoasVR = resumo.map((r) => {
      const col = (r.matricula && porMatricula.get(r.matricula)) ||
        porNome.get(PontomaisService.normalizarNome(r.nome)) || null;
      return { ...r, id_vr: col?.id ?? null, cpf: col?.cpf || '' };
    });

    const valor = {
      pessoasVR,
      periodo: { inicio: inicioP, fim: fimP },
      atualizado_em: new Date().toISOString(),
    };
    this.cache.set(chave, { valor, quando: Date.now() });
    if (this.cache.size > 30) this.cache.delete(this.cache.keys().next().value);
    return { ...valor, cache: false };
  }
}

module.exports = new PontomaisService();
module.exports.PontomaisService = PontomaisService;
