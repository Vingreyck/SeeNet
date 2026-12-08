const axios = require('axios');
const { db } = require('../config/database');
const IXCService = require('./IXCService');

/**
 * 🎯 Destino da OS + rota/tempo de chegada (ETA) para o ACOMPANHAMENTO do admin.
 *
 * O acompanhamento mostrava só ONDE o técnico está. Pra responder "quanto
 * falta pra ele chegar?" precisa do DESTINO, que o SeeNet não guardava. Fontes,
 * da mais confiável para a menos:
 *   1. `latitude_execucao/longitude_execucao` da OS — o ponto do "cheguei ao
 *      local". Só existe depois que o técnico chega (aí o destino é exato).
 *   2. Coordenada do LOGIN no IXC (`radusuarios.latitude/longitude`, o
 *      "Marcar coordenadas"). Desde 6/out a foto da fachada atualiza esse campo,
 *      então ele vai ficando cada vez mais preenchido e correto.
 *
 * TUDO aqui é best-effort: sem destino, sem rota ou com o OSRM fora do ar, a
 * tela continua funcionando exatamente como antes (só sem a linha/ETA). Nada
 * daqui lança erro pra quem chamou.
 *
 * Rota: OSRM (mesmo servidor público do snap-to-roads da trilha). `OSRM_URL`
 * troca o servidor e `OSRM_ATIVO=false` desliga — mesmas variáveis do
 * MapMatchingService, pra não ter dois interruptores pra mesma coisa.
 */
class DestinoOSService {
  constructor() {
    this.osrmUrl = (process.env.OSRM_URL || 'https://router.project-osrm.org').replace(/\/$/, '');
    this.osrmAtivo = process.env.OSRM_ATIVO !== 'false';

    // Coordenada do login muda raramente → cache longo. Login SEM coordenada
    // fica em cache mais curto (a fachada pode ser fotografada a qualquer hora).
    this.cacheLogin = new Map();
    this.ttlLoginOk = 6 * 60 * 60 * 1000;
    this.ttlLoginVazio = 30 * 60 * 1000;
    this.cacheLoginMax = 3000;

    // Rota: a posição do técnico muda a cada poucos segundos, mas a rota quase
    // não muda em 1 minuto. A chave arredonda a origem (~110m), então quem
    // está parado ou andando devagar reaproveita a mesma rota.
    this.cacheRota = new Map();
    this.ttlRota = 90 * 1000;
    this.cacheRotaMax = 500;

    // Integração IXC por tenant (evita 1 SELECT por OS da lista).
    this.cacheInteg = new Map();
    this.ttlInteg = 10 * 60 * 1000;

    // Velocidade média urbana pra ESTIMAR quando o OSRM não responde, e o fator
    // de "rua não é linha reta". Valores conservadores, e a resposta sempre
    // marca `estimado: true` nesse caso.
    this.kmhEstimativa = 30;
    this.fatorRua = 1.35;
  }

  static distanciaMetros(lat1, lon1, lat2, lon2) {
    const R = 6371000;
    const rad = (g) => (g * Math.PI) / 180;
    const dLat = rad(lat2 - lat1);
    const dLon = rad(lon2 - lon1);
    const a = Math.sin(dLat / 2) ** 2 +
      Math.cos(rad(lat1)) * Math.cos(rad(lat2)) * Math.sin(dLon / 2) ** 2;
    return 2 * R * Math.asin(Math.sqrt(a));
  }

  static coordValida(lat, lng) {
    const a = Number(lat);
    const b = Number(lng);
    return lat !== null && lat !== undefined && lng !== null && lng !== undefined &&
      lat !== '' && lng !== '' &&
      Number.isFinite(a) && Number.isFinite(b) &&
      Math.abs(a) <= 90 && Math.abs(b) <= 180 &&
      !(Math.abs(a) < 0.0001 && Math.abs(b) < 0.0001);
  }

  async _ixcDoTenant(tenantId) {
    const c = this.cacheInteg.get(tenantId);
    if (c && Date.now() - c.quando < this.ttlInteg) return c.valor;
    let ixc = null;
    try {
      const integ = await db('integracao_ixc').where('tenant_id', tenantId).where('ativo', true).first();
      if (integ) ixc = new IXCService(integ.url_api, integ.token_api);
    } catch (e) {
      console.warn(`⚠️ [DESTINO] integração IXC do tenant ${tenantId} indisponível: ${e.message}`);
    }
    this.cacheInteg.set(tenantId, { valor: ixc, quando: Date.now() });
    return ixc;
  }

  async _coordenadaLogin(tenantId, idLogin) {
    if (!idLogin || String(idLogin) === '0') return null;
    const chave = `${tenantId}:${idLogin}`;
    const c = this.cacheLogin.get(chave);
    if (c) {
      const ttl = c.valor ? this.ttlLoginOk : this.ttlLoginVazio;
      if (Date.now() - c.quando < ttl) return c.valor;
    }
    const ixc = await this._ixcDoTenant(tenantId);
    if (!ixc) return null;
    const valor = await ixc.buscarCoordenadasLogin(idLogin);
    if (this.cacheLogin.size >= this.cacheLoginMax) {
      this.cacheLogin.delete(this.cacheLogin.keys().next().value);
    }
    this.cacheLogin.set(chave, { valor, quando: Date.now() });
    return valor;
  }

  /**
   * @param {number} tenantId
   * @param {{latitude_execucao?, longitude_execucao?, id_login?}} os
   * @returns {Promise<{latitude:number, longitude:number, fonte:'chegada'|'login'}|null>}
   */
  async resolverDestino(tenantId, os) {
    try {
      if (DestinoOSService.coordValida(os.latitude_execucao, os.longitude_execucao)) {
        return {
          latitude: Number(os.latitude_execucao),
          longitude: Number(os.longitude_execucao),
          fonte: 'chegada',
        };
      }
      const login = await this._coordenadaLogin(tenantId, os.id_login);
      if (login) return { ...login, fonte: 'login' };
    } catch (e) {
      console.warn(`⚠️ [DESTINO] OS ${os.id}: ${e.message}`);
    }
    return null;
  }

  /**
   * Resolve o destino de VÁRIAS OS sem segurar a tela: o que não ficar pronto
   * dentro de `orcamentoMs` volta sem destino AGORA, mas a consulta segue em
   * 2º plano e enche o cache — no próximo polling (15s) já aparece.
   * @returns {Promise<Map<any, object|null>>} id da OS → destino
   */
  async resolverVarios(tenantId, oss, orcamentoMs = 3000) {
    const resultado = new Map();
    const pendentes = oss.map((os) =>
      this.resolverDestino(tenantId, os)
        .then((d) => resultado.set(os.id, d))
        .catch(() => resultado.set(os.id, null))
    );
    await Promise.race([
      Promise.all(pendentes),
      new Promise((r) => setTimeout(r, orcamentoMs)),
    ]);
    return resultado;
  }

  /**
   * Rota pelas ruas da posição atual até o destino.
   * @returns {Promise<{distancia_m, duracao_s, pontos:Array<{latitude,longitude}>, estimado:boolean}>}
   */
  async rota(origem, destino) {
    const linhaReta = DestinoOSService.distanciaMetros(
      origem.latitude, origem.longitude, destino.latitude, destino.longitude);

    const estimativa = () => {
      const dist = linhaReta * this.fatorRua;
      return {
        distancia_m: Math.round(dist),
        duracao_s: Math.round(dist / (this.kmhEstimativa / 3.6)),
        pontos: [
          { latitude: origem.latitude, longitude: origem.longitude },
          { latitude: destino.latitude, longitude: destino.longitude },
        ],
        estimado: true,
      };
    };

    // Muito perto: não vale chamar o OSRM (ele "inventa" volta no quarteirão).
    if (linhaReta < 60 || !this.osrmAtivo) return estimativa();

    const chave = [
      Number(origem.latitude).toFixed(3), Number(origem.longitude).toFixed(3),
      Number(destino.latitude).toFixed(5), Number(destino.longitude).toFixed(5),
    ].join(',');
    const c = this.cacheRota.get(chave);
    if (c && Date.now() - c.quando < this.ttlRota) return c.valor;

    try {
      // ⚠️ OSRM usa lon,lat (GeoJSON), invertido do resto do app.
      const coords = `${Number(origem.longitude).toFixed(6)},${Number(origem.latitude).toFixed(6)};` +
        `${Number(destino.longitude).toFixed(6)},${Number(destino.latitude).toFixed(6)}`;
      const { data } = await axios.get(`${this.osrmUrl}/route/v1/driving/${coords}`, {
        params: { overview: 'simplified', geometries: 'geojson' },
        timeout: 6000,
        headers: { 'User-Agent': 'SeeNet/1.0 (acompanhamento de tecnico)' },
      });
      const r = data?.routes?.[0];
      const linha = r?.geometry?.coordinates;
      if (data?.code !== 'Ok' || !r || !Array.isArray(linha) || linha.length < 2) {
        return estimativa();
      }
      const valor = {
        distancia_m: Math.round(r.distance),
        duracao_s: Math.round(r.duration),
        pontos: linha.map(([lon, lat]) => ({ latitude: lat, longitude: lon })),
        estimado: false,
      };
      if (this.cacheRota.size >= this.cacheRotaMax) {
        this.cacheRota.delete(this.cacheRota.keys().next().value);
      }
      this.cacheRota.set(chave, { valor, quando: Date.now() });
      return valor;
    } catch (e) {
      console.warn(`⚠️ [ROTA] OSRM falhou (${e.response?.status || e.code || e.message}) — usando estimativa`);
      return estimativa();
    }
  }
}

module.exports = new DestinoOSService();
module.exports.DestinoOSService = DestinoOSService;
