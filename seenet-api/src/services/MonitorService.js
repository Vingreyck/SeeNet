// src/services/MonitorService.js
//
// Dados para o monitor EXTERNO da BBnet (GET /api/monitor/tecnicos).
// Mesma fonte do Centro de Operações: `ordem_servico` + `localizacao_tecnico`.
//
// Regras que este arquivo garante:
//  • SÓ LEITURA: as consultas rodam numa transação READ ONLY (o Postgres recusa
//    qualquer escrita) e nada aqui consulta o IXC.
//  • A resposta é montada campo a campo. Nunca copiar a linha do banco inteira:
//    é isso que impede dado de cliente de vazar para o monitor.
//  • O que não se sabe vai como null.
//
// Obs: o Centro de Operações também confere o status ao vivo no IXC e CORRIGE o
// banco (StatusCampoIXCService.aplicarCorrecoes). Isso fica de fora de propósito.
const { db } = require('../config/database');
const { StatusCampoIXCService } = require('./StatusCampoIXCService');

const TRES_HORAS_MS = 3 * 60 * 60 * 1000; // Brasil = UTC-3 (sem horário de verão)

// Idade máxima do GPS para aparecer no monitor. São os mesmos limites em que o
// app passa a mostrar "sem sinal" (TecnicoCampo.segAtraso...).
const IDADE_MAX_GPS_S = { em_deslocamento: 120, em_execucao: 300 };

const EXPEDIENTE_PADRAO = 'seg-sab 07:00-19:00';
const DIAS = ['dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sab'];

class MonitorService {
  constructor() {
    this.validadeCacheMs = 10 * 1000; // o monitor pede no máximo a cada 25s
    this.limiteConsultaMs = 7000;     // o monitor espera até 8s
    this.cache = null;                // { quando, promessa }
    this._expedienteAvisado = null;
  }

  static tenantId() {
    return parseInt(process.env.MONITOR_TENANT_ID, 10) || 5;
  }

  /** epoch (ms) → "2026-01-01T10:00:00-03:00". */
  static isoBrasil(ms) {
    if (ms === null || ms === undefined || !Number.isFinite(ms)) return null;
    return new Date(ms - TRES_HORAS_MS).toISOString().slice(0, 19) + '-03:00';
  }

  /** Meia-noite de hoje no Brasil, em epoch ms. */
  static inicioDoDiaBrasil(agora) {
    const br = new Date(agora - TRES_HORAS_MS);
    return Date.UTC(br.getUTCFullYear(), br.getUTCMonth(), br.getUTCDate()) + TRES_HORAS_MS;
  }

  /**
   * "seg-sex 07:00-18:00; sab 07:00-12:00" → [{ dias:Set, ini:min, fim:min }].
   * Devolve null se o texto não for entendido.
   */
  static lerExpediente(texto) {
    const faixas = [];
    // tira acentos: "sáb" vale o mesmo que "sab"
    const limpo = String(texto).toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '');
    for (const parte of limpo.split(';')) {
      if (!parte.trim()) continue;
      const m = /^\s*([a-z]{3})(?:\s*-\s*([a-z]{3}))?\s+(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})\s*$/.exec(parte);
      if (!m) return null;
      const d1 = DIAS.indexOf(m[1]);
      const d2 = m[2] ? DIAS.indexOf(m[2]) : d1;
      const ini = Number(m[3]) * 60 + Number(m[4]);
      const fim = Number(m[5]) * 60 + Number(m[6]);
      if (d1 < 0 || d2 < 0 || Number(m[4]) > 59 || Number(m[6]) > 59 || fim > 24 * 60 || ini >= fim) return null;
      const dias = new Set();
      for (let d = d1; ; d = (d + 1) % 7) {
        dias.add(d);
        if (d === d2) break;
      }
      faixas.push({ dias, ini, fim });
    }
    return faixas.length ? faixas : null;
  }

  dentroDoExpediente(agora) {
    const texto = process.env.MONITOR_EXPEDIENTE || EXPEDIENTE_PADRAO;
    const faixas = MonitorService.lerExpediente(texto);
    if (!faixas) {
      // Na dúvida, não mostra posição.
      if (this._expedienteAvisado !== texto) {
        console.warn(`⚠️ [MONITOR] MONITOR_EXPEDIENTE inválido ("${texto}") — posições ocultas`);
        this._expedienteAvisado = texto;
      }
      return false;
    }
    const br = new Date(agora - TRES_HORAS_MS);
    const dia = br.getUTCDay();
    const minuto = br.getUTCHours() * 60 + br.getUTCMinutes();
    return faixas.some((f) => f.dias.has(dia) && minuto >= f.ini && minuto < f.fim);
  }

  /**
   * As 3 consultas (todas leves, só no nosso banco), numa transação somente
   * leitura.
   */
  async carregarDados(tenantId, agora) {
    return db.transaction(async (trx) => {
      await trx.raw(`SET LOCAL statement_timeout = ${this.limiteConsultaMs - 1000}`);

      const tecnicos = await this._buscarTecnicos(trx, tenantId);
      const ids = tecnicos.map((t) => t.id);
      if (!ids.length) return { tecnicos, emCampo: [], contagens: [] };

      const emCampo = await this._buscarEmCampo(trx, tenantId, ids);
      const contagens = await this._buscarContagens(trx, tenantId, ids, agora);
      return { tecnicos, emCampo, contagens };
    }, { readOnly: true });
  }

  /** Técnicos ativos e com cadastro no IXC. */
  _buscarTecnicos(trx, tenantId) {
    return trx('usuarios as u')
      .join('mapeamento_tecnicos_ixc as m', function () {
        this.on('m.usuario_id', 'u.id').andOn('m.tenant_id', 'u.tenant_id');
      })
      .where('u.tenant_id', tenantId)
      .where('u.ativo', true)
      .where('u.tipo_usuario', 'tecnico')
      .where('m.ativo', true)
      .select('u.id', 'u.nome', 'm.tecnico_ixc_id');
  }

  /**
   * O.S. em deslocamento ou execução, com a última posição. As datas voltam como
   * "quantos segundos atrás" (NOW() - coluna), calculado no próprio banco: não
   * depende do fuso do servidor.
   */
  _buscarEmCampo(trx, tenantId, ids) {
    return trx('ordem_servico as os')
      .leftJoin('localizacao_tecnico as l', function () {
        this.on('l.tecnico_id', 'os.tecnico_id').andOn('l.ordem_servico_id', 'os.id');
      })
      .where('os.tenant_id', tenantId)
      .whereIn('os.tecnico_id', ids)
      .whereIn('os.status', ['em_deslocamento', 'em_execucao'])
      .select(
        'os.tecnico_id', 'os.status', 'os.origem', 'os.id_externo',
        'os.tipo_servico', 'os.cliente_bairro',
        trx.raw("os.dados_ixc->>'sn_cidade' as cidade"),
        trx.raw("os.dados_ixc->>'data_inicio' as ixc_data_inicio"),
        trx.raw('EXTRACT(EPOCH FROM (NOW() - os.data_inicio_deslocamento)) as seg_deslocamento'),
        trx.raw('EXTRACT(EPOCH FROM (NOW() - os.data_inicio)) as seg_inicio'),
        'l.latitude', 'l.longitude',
        trx.raw('EXTRACT(EPOCH FROM (NOW() - l.atualizado_em)) as seg_gps')
      );
  }

  /** Quantas O.S. cada técnico concluiu hoje e tem na fila. */
  _buscarContagens(trx, tenantId, ids, agora) {
    const inicioHoje = MonitorService.inicioDoDiaBrasil(agora) / 1000;
    return trx('ordem_servico')
      .where('tenant_id', tenantId)
      .whereIn('tecnico_id', ids)
      .where(function () {
        this.whereIn('status', ['pendente', 'reaberta'])
          .orWhere(function () {
            this.where('status', 'concluida')
              .whereRaw('data_conclusao >= to_timestamp(?)', [inicioHoje]);
          });
      })
      .select('tecnico_id', 'status')
      .count('* as total')
      .groupBy('tecnico_id', 'status');
  }

  static _inteiro(v) {
    const n = Number(v);
    return Number.isInteger(n) && n > 0 ? n : null;
  }

  static _texto(v) {
    const t = v === null || v === undefined ? '' : String(v).trim();
    return t ? t : null;
  }

  static _primeiroNome(nome) {
    const p = String(nome || '').trim().split(/\s+/)[0];
    if (!p) return null;
    return p.charAt(0).toLocaleUpperCase('pt-BR') + p.slice(1).toLocaleLowerCase('pt-BR');
  }

  /**
   * "segundos atrás" do banco → epoch ms (null continua null).
   * Poucos segundos "no futuro" são normais (linha gravada depois que a
   * transação começou). Mais de 1 min no futuro é hora errada: vira null, para
   * não passar por leitura recente.
   */
  static _quando(segundos, agora) {
    if (segundos === null || segundos === undefined || segundos === '') return null;
    const s = Number(segundos);
    if (!Number.isFinite(s) || s < -60) return null;
    return agora - Math.max(0, s) * 1000;
  }

  /** Data que veio do IXC ("2026-01-01 09:40:00", horário de Brasília). */
  static _dataIXC(texto) {
    const m = /^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):(\d{2})/.exec(String(texto || ''));
    if (!m || Number(m[1]) < 2000) return null;
    return Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6]) + TRES_HORAS_MS;
  }

  static _coordenada(lat, lng) {
    if (lat === null || lat === undefined || lng === null || lng === undefined) return null;
    const a = Number(lat);
    const b = Number(lng);
    if (!Number.isFinite(a) || !Number.isFinite(b)) return null;
    if (Math.abs(a) > 90 || Math.abs(b) > 180) return null;
    if (Math.abs(a) < 0.0001 && Math.abs(b) < 0.0001) return null;
    return { lat: a, lng: b };
  }

  /** Uma linha de O.S. em campo, com os horários já em epoch ms. */
  _lerOs(linha, agora) {
    const deslocando = linha.status === 'em_deslocamento';
    const inicioDeslocamento = MonitorService._quando(linha.seg_deslocamento, agora);
    let inicio;
    if (deslocando) {
      inicio = inicioDeslocamento;
    } else if (inicioDeslocamento !== null) {
      // Fluxo do app: `data_inicio` foi gravado pelo próprio banco na chegada.
      inicio = MonitorService._quando(linha.seg_inicio, agora) ?? inicioDeslocamento;
    } else {
      // Posta em execução direto no IXC: usa o horário do próprio IXC (o que a
      // sincronização grava em `data_inicio` fica 3h deslocado no servidor UTC).
      inicio = MonitorService._dataIXC(linha.ixc_data_inicio);
    }
    const coord = MonitorService._coordenada(linha.latitude, linha.longitude);
    const gpsEm = coord ? MonitorService._quando(linha.seg_gps, agora) : null;

    return { linha, deslocando, inicio, gps: gpsEm === null ? null : coord, gpsEm };
  }

  /** Mesma regra de "O.S. parada" do Centro de Operações (12h+ sem GPS). */
  static _parada(o, agora) {
    const inicio = o.inicio === null ? null : new Date(o.inicio);
    return StatusCampoIXCService.estaParada({
      status: o.linha.status,
      data_inicio: inicio,
      data_inicio_deslocamento: inicio,
      atualizado_em: o.gpsEm === null ? null : new Date(o.gpsEm),
    }, agora);
  }

  /** A O.S. que o técnico está fazendo agora, ou null. */
  _osEmAndamento(emCampo, tecnicoId, agora) {
    const ativas = emCampo
      .filter((l) => l.tecnico_id === tecnicoId)
      .map((l) => this._lerOs(l, agora))
      .filter((o) => !MonitorService._parada(o, agora)); // parada = esquecida

    // Principal: a de GPS mais novo; sem GPS, a que começou por último.
    ativas.sort((a, b) => (b.gpsEm ?? -1) - (a.gpsEm ?? -1) || (b.inicio ?? -1) - (a.inicio ?? -1));
    return ativas[0] || null;
  }

  /** Posição só com GPS recente (quem chama já conferiu o expediente). */
  static _posicao(atual, agora) {
    if (!atual || !atual.gps) return null;
    if (agora - atual.gpsEm > IDADE_MAX_GPS_S[atual.linha.status] * 1000) return null;
    return { lat: atual.gps.lat, lng: atual.gps.lng, lida_em: MonitorService.isoBrasil(atual.gpsEm) };
  }

  static _osAtual(atual) {
    if (!atual) return null;
    const { linha } = atual;
    // "Cidade - UF" → só a cidade
    const cidade = String(linha.cidade || '').replace(/\s+-\s+[A-Za-z]{2}$/, '');
    return {
      id_ixc: linha.origem === 'IXC' ? MonitorService._inteiro(linha.id_externo) : null,
      assunto: MonitorService._texto(linha.tipo_servico),
      situacao: atual.deslocando ? 'em deslocamento' : 'em execução',
      iniciada_em: MonitorService.isoBrasil(atual.inicio),
      cidade: MonitorService._texto(cidade),
      bairro: MonitorService._texto(linha.cliente_bairro),
    };
  }

  static _hoje(contagens, tecnicoId) {
    const contar = (...status) => contagens
      .filter((c) => c.tecnico_id === tecnicoId && status.includes(c.status))
      .reduce((soma, c) => soma + Number(c.total), 0);
    return { os_concluidas: contar('concluida'), os_na_fila: contar('pendente', 'reaberta') };
  }

  /** Função pura: dados do banco → resposta. */
  montarResposta({ tecnicos, emCampo, contagens }, agora) {
    const expediente = this.dentroDoExpediente(agora);

    const lista = tecnicos.map((t) => {
      const atual = this._osEmAndamento(emCampo, t.id, agora);
      return {
        id_ixc: MonitorService._inteiro(t.tecnico_ixc_id),
        primeiro_nome: MonitorService._primeiroNome(t.nome),
        veiculo: null, // o SeeNet não guarda se o técnico usa moto ou carro
        situacao: atual ? (atual.deslocando ? 'em deslocamento' : 'em atendimento') : null,
        posicao: expediente ? MonitorService._posicao(atual, agora) : null,
        os_atual: MonitorService._osAtual(atual),
        hoje: MonitorService._hoje(contagens, t.id),
      };
    });

    lista.sort((a, b) =>
      String(a.primeiro_nome).localeCompare(String(b.primeiro_nome), 'pt-BR') || (a.id_ixc ?? 0) - (b.id_ixc ?? 0));

    return { gerado_em: MonitorService.isoBrasil(agora), tecnicos: lista };
  }

  async _gerar(agora) {
    let alarme;
    const prazo = new Promise((_, recusar) => {
      alarme = setTimeout(() => recusar(new Error('consulta passou do prazo')), this.limiteConsultaMs);
    });
    try {
      const dados = await Promise.race([this.carregarDados(MonitorService.tenantId(), agora), prazo]);
      return this.montarResposta(dados, agora);
    } finally {
      clearTimeout(alarme);
    }
  }

  /** Resposta pronta, guardada por alguns segundos. */
  obter(agora = Date.now()) {
    if (this.cache && agora - this.cache.quando < this.validadeCacheMs) return this.cache.promessa;
    const promessa = this._gerar(agora);
    this.cache = { quando: agora, promessa };
    // Erro não fica guardado.
    promessa.catch(() => {
      if (this.cache && this.cache.promessa === promessa) this.cache = null;
    });
    return promessa;
  }
}

module.exports = new MonitorService();
module.exports.MonitorService = MonitorService;
