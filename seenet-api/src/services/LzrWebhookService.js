// services/LzrWebhookService.js
//
// Avisa o LZR (sistema de pesquisa de satisfação) quando uma OS é finalizada,
// pra ele mandar a mensagem ao cliente perguntando como foi o atendimento.
//
// COMO FUNCIONA (outbox):
//   1) `registrar()` só GRAVA o aviso na tabela `lzr_eventos` (rápido, sem rede).
//      É chamado na finalização pelo app e quando o sincronizador percebe que a OS
//      foi fechada direto no IXC. Nunca lança erro: falha aqui não pode atrapalhar
//      a finalização do técnico nem derrubar o ciclo de sincronização.
//   2) Um worker (`iniciar()`) envia os pendentes por POST, com nova tentativa e
//      espera crescente se o LZR estiver fora do ar.
//
// CONFIGURAÇÃO (Railway) — sem LZR_WEBHOOK_URL tudo fica DESLIGADO:
//   LZR_WEBHOOK_URL     URL que recebe o POST (ex.: https://lzr.exemplo.com/webhooks/seenet)
//   LZR_WEBHOOK_SECRET  segredo compartilhado que assina cada chamada (obrigatório)
//   LZR_ASSUNTOS        ids de assunto do IXC, separados por vírgula (padrão: lista abaixo)
//
// PRIVACIDADE (LGPD): manda só o necessário — nome do cliente e o id dele no IXC.
// Telefone/endereço NÃO vão: o LZR já está ligado ao IXC e busca o contato lá.
// O conteúdo do aviso nunca é escrito nos logs.

const crypto = require('crypto');
const axios = require('axios');
const { db } = require('../config/database');

// Assuntos do IXC em que faz sentido perguntar ao cliente como foi o atendimento.
// Ficam de fora (de propósito): retiradas/teste (50, 46, 28), administrativos
// (168, 41, 150), serviços pequenos que gerariam pesquisa demais (11, 164, 166,
// 26, 143) e os assuntos antigos já inativos no IXC.
// Pra mudar sem novo deploy: variável LZR_ASSUNTOS no Railway (ids separados por vírgula).
const ASSUNTOS_PADRAO = [
  // instalação e mudança
  '2', '4', '7', '10', '31', '45', '60', '105', '151', '152', '167',
  // suporte e conexão
  '9', '14', '16', '17', '20', '32', '42', '44', '47', '49', '53', '74', '80',
  '116', '118', '163',
  // reclamação repetida (onde o feedback mais vale)
  '5', '117', '122', '132', '133',
];

const MAX_TENTATIVAS = 8;
const INTERVALO_WORKER_MS = 30 * 1000;
const TIMEOUT_ENVIO_MS = 8000;

class LzrWebhookService {
  static url() { return (process.env.LZR_WEBHOOK_URL || '').trim(); }
  static segredo() { return process.env.LZR_WEBHOOK_SECRET || ''; }

  /** Ligado só com URL **e** segredo (sem segredo o LZR não teria como validar quem mandou). */
  static ativo() { return !!(this.url() && this.segredo()); }

  static assuntos() {
    const env = (process.env.LZR_ASSUNTOS || '').split(',').map((s) => s.trim()).filter(Boolean);
    return new Set(env.length ? env : ASSUNTOS_PADRAO);
  }

  /**
   * Grava o aviso de "OS finalizada". `conn` pode ser o `db` ou uma transação.
   * Dentro de transação roda num savepoint, então um erro aqui (ex.: tabela
   * ainda não criada) NÃO derruba a transação do chamador.
   * Devolve true se registrou, false se ignorou/falhou. Nunca lança.
   */
  static async registrar(conn, { osId, tenantId, origem }) {
    try {
      if (!this.ativo()) return false;
      return await conn.transaction(async (sp) => {
        const os = await sp('ordem_servico as o')
          .leftJoin('usuarios as u', 'u.id', 'o.tecnico_id')
          .where('o.id', osId)
          .where('o.tenant_id', tenantId)
          .select(
            'o.id', 'o.numero_os', 'o.id_externo', 'o.cliente_id_externo', 'o.cliente_nome',
            'o.tipo_servico', 'o.tipo_os', 'o.data_conclusao', 'o.status',
            sp.raw("o.dados_ixc->>'id_assunto' as id_assunto"),
            'u.nome as tecnico_nome'
          )
          .first();

        if (!os || os.status !== 'concluida') return false;
        if (os.tipo_os === 'E') return false;                 // OS de estrutura: não tem cliente
        if (!os.cliente_nome) return false;                    // sem cliente, nada a perguntar
        if (!this.assuntos().has(String(os.id_assunto || ''))) return false;

        const concluidaEm = os.data_conclusao ? new Date(os.data_conclusao) : new Date();
        const chave = String(Math.floor(concluidaEm.getTime() / 1000));

        const payload = {
          evento: 'os.finalizada',
          os: {
            id_ixc: os.id_externo ? String(os.id_externo) : null,
            numero: os.numero_os || null,
            assunto_id: String(os.id_assunto),
            assunto_nome: os.tipo_servico || null,
            finalizada_em: concluidaEm.toISOString(),
            finalizada_por: origem === 'ixc' ? 'ixc' : 'app',
          },
          cliente: {
            id_ixc: os.cliente_id_externo ? String(os.cliente_id_externo) : null,
            nome: os.cliente_nome,
          },
          tecnico: { nome: os.tecnico_nome || null },
        };

        // Já registrado essa finalização? (checa antes: não depende do que o banco
        // devolve num INSERT ignorado; o índice único continua barrando corrida.)
        const jaExiste = await sp('lzr_eventos')
          .where({ tenant_id: tenantId, os_id: osId, chave }).first('id');
        if (jaExiste) return false;

        const r = await sp('lzr_eventos')
          .insert({
            tenant_id: tenantId, os_id: osId, chave, origem: origem === 'ixc' ? 'ixc' : 'app',
            payload: JSON.stringify(payload),
          })
          .onConflict(['tenant_id', 'os_id', 'chave']).ignore()
          .returning('id');
        return r.length > 0;
      });
    } catch (e) {
      console.warn(`⚠️ [LZR] não registrou aviso da OS ${osId}: ${e.message}`);
      return false;
    }
  }

  /** Assina e envia UM aviso. Lança erro se o LZR não responder 2xx. */
  static async _enviar(ev) {
    // jsonb já vem como objeto do driver; aceita texto também (defensivo)
    const payload = typeof ev.payload === 'string' ? JSON.parse(ev.payload) : ev.payload;
    const corpo = JSON.stringify({ id_evento: String(ev.id), ...payload });
    const timestamp = String(Math.floor(Date.now() / 1000));
    const assinatura = crypto.createHmac('sha256', this.segredo())
      .update(`${timestamp}.${corpo}`).digest('hex');

    await axios.post(this.url(), corpo, {
      timeout: TIMEOUT_ENVIO_MS,
      headers: {
        'Content-Type': 'application/json',
        'X-SeeNet-Event': 'os.finalizada',
        'X-SeeNet-Event-Id': String(ev.id),
        'X-SeeNet-Timestamp': timestamp,
        'X-SeeNet-Signature': `sha256=${assinatura}`,
      },
      // 2xx = aceito. Qualquer outra coisa vira erro e entra na fila de nova tentativa.
      validateStatus: (s) => s >= 200 && s < 300,
    });
  }

  /** Envia os pendentes que já passaram da hora da próxima tentativa. */
  static async processar() {
    if (!this.ativo() || this._rodando) return { enviados: 0, falhas: 0 };
    this._rodando = true;
    let enviados = 0, falhas = 0;
    try {
      const pendentes = await db('lzr_eventos')
        .where('status', 'pendente')
        .where('proxima_tentativa', '<=', new Date())
        .orderBy('id').limit(20);

      for (const ev of pendentes) {
        try {
          await this._enviar(ev);
          await db('lzr_eventos').where('id', ev.id)
            .update({ status: 'enviado', enviado_em: new Date(), ultimo_erro: null });
          enviados++;
        } catch (e) {
          falhas++;
          const tentativas = ev.tentativas + 1;
          const motivo = (e.response ? `HTTP ${e.response.status}` : e.code || e.message || 'erro').toString().slice(0, 200);
          const desiste = tentativas >= MAX_TENTATIVAS;
          // espera crescente: 1, 2, 4, 8... min (teto de 1h)
          const esperaMin = Math.min(60, Math.pow(2, tentativas - 1));
          await db('lzr_eventos').where('id', ev.id).update({
            tentativas,
            status: desiste ? 'falhou' : 'pendente',
            ultimo_erro: motivo,
            proxima_tentativa: new Date(Date.now() + esperaMin * 60 * 1000),
          });
          console.warn(`⚠️ [LZR] aviso #${ev.id} (OS ${ev.os_id}) falhou: ${motivo} — ` +
            (desiste ? 'desistiu' : `tenta de novo em ${esperaMin}min`));
        }
      }
      if (enviados) console.log(`📣 [LZR] ${enviados} aviso(s) de OS finalizada enviado(s)`);
    } catch (e) {
      console.warn(`⚠️ [LZR] worker: ${e.message}`);
    } finally {
      this._rodando = false;
    }
    return { enviados, falhas };
  }

  /** Liga o worker. Sem configuração, não faz nada. */
  static iniciar() {
    if (!this.ativo()) {
      console.log('ℹ️ [LZR] desligado (defina LZR_WEBHOOK_URL e LZR_WEBHOOK_SECRET para ligar)');
      return;
    }
    if (!/^https:\/\//i.test(this.url())) {
      console.warn('⚠️ [LZR] a URL não é https — os dados dos clientes iriam sem criptografia');
    }
    console.log(`📣 [LZR] ligado — ${this.assuntos().size} assunto(s) monitorado(s)`);
    setInterval(() => this.processar(), INTERVALO_WORKER_MS).unref?.();
  }
}

module.exports = LzrWebhookService;
