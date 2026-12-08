const axios = require('axios');

class IXCService {
  /**
   * Situações de patrimônio que o técnico NÃO pode lançar numa OS.
   *
   * Regra NEGATIVA de propósito: qualquer situação que o IXC/estoquista use
   * aparece pro técnico por padrão, em vez de sumir em silêncio. O filtro
   * antigo era POSITIVO (`situacao = 1`) e escondeu 10 ONTs novas do almox 86
   * (bug de 29/jul) — e escondia também uma situação `5` que nem sabíamos existir.
   *
   * Códigos confirmados ao vivo (30/jul):
   *   1 = Em estoque            (usável)
   *   4 = Em comodato com o cliente  ← ÚNICO bloqueado: já está na casa de alguém
   *   5 = (2 itens no almox 86, uso raro — deixado visível)
   *   7 = "Disponível Técnico"  (usável — é onde o equipamento cai depois de
   *       devolvido; PROVADO no histórico: patrim 13780/19219/13689 foram
   *       devolvidos e depois emprestados de novo, passando por aqui)
   */
  static SITUACOES_PATRIMONIO_BLOQUEADAS = new Set(['4']);

  constructor(urlApi, tokenApi) {
    this.baseUrl = urlApi;
    this.token = tokenApi;

    // Cliente para requisições de LISTAGEM (POST com header ixcsoft: listar)
    //
    // ⏱️ 20s, NÃO 60s. Na queda do IXC de 17/set (502/530 do Cloudflare) cada
    // chamada morta segurava 60 SEGUNDOS; com 38 técnicos no ciclo isso vira
    // dezenas de minutos de transação aberta, o mutex trava todos os ciclos
    // seguintes e o pool do banco estoura — foi assim que o app inteiro caiu
    // ("Timeout acquiring a connection"). Listagem que passa de 20s está morta
    // de qualquer jeito, e o ciclo seguinte (2min) tenta de novo.
    this.clientListar = axios.create({
      baseURL: this.baseUrl,
      headers: {
        'Authorization': `Basic ${Buffer.from(this.token).toString('base64')}`,
        'Content-Type': 'application/x-www-form-urlencoded',
        'ixcsoft': 'listar'
      },
      timeout: 20000,
    });

    // Cliente para requisições de ALTERAÇÃO (PUT com JSON)
    //
    // ⚠️ Este CONTINUA em 60s de propósito. Baixar o timeout de escrita é
    // perigoso: a gente desistiria no meio enquanto o IXC ainda processa, e aí
    // não dá pra saber se a OS foi fechada/o comodato baixado ou não. Leitura
    // pode desistir cedo (o ciclo repete); escrita, não.
    this.clientAlterar = axios.create({
      baseURL: this.baseUrl,
      headers: {
        'Authorization': `Basic ${Buffer.from(this.token).toString('base64')}`,
        'Content-Type': 'application/json'
      },
      timeout: 60000,
    });
  }

  /**
   * Formatar data para o padrão IXC (YYYY-MM-DD HH:MM:SS)
   */
  formatarDataIXC(data = new Date()) {
    // ⚠️ O IXC espera horário do BRASIL (UTC-3, sem horário de verão desde 2019).
    // O servidor (Railway) roda em UTC → sem converter, a hora ia 3h adiantada e o
    // IXC recusava ("A data/hora ultrapassou o limite de -03:00 horas"). Conversão
    // MANUAL (subtrai 3h e lê em UTC): não depende do fuso do servidor nem de dados
    // de fuso (ICU) — sempre devolve horário de Brasília.
    const br = new Date(data.getTime() - 3 * 60 * 60 * 1000);
    const ano = br.getUTCFullYear();
    const mes = String(br.getUTCMonth() + 1).padStart(2, '0');
    const dia = String(br.getUTCDate()).padStart(2, '0');
    const hora = String(br.getUTCHours()).padStart(2, '0');
    const minuto = String(br.getUTCMinutes()).padStart(2, '0');
    const segundo = String(br.getUTCSeconds()).padStart(2, '0');
    return `${ano}-${mes}-${dia} ${hora}:${minuto}:${segundo}`;
  }

  /**
   * Buscar OSs (chamados) do IXC
   */
  async buscarOSs(filtros = {}) {
    try {
      const params = new URLSearchParams({
        qtype: 'id_tecnico',
        query: filtros.tecnicoId?.toString() || '',
        oper: '=',
        page: '1',
        rp: '200',
        sortname: 'su_oss_chamado.id',
        sortorder: 'asc',
        grid_param: JSON.stringify([
          { TB: 'su_oss_chamado.status', OP: '!=', P: 'F' },
          { TB: 'su_oss_chamado.status', OP: '!=', P: 'C' }
        ])
      });

      const response = await this.clientListar.post('/su_oss_chamado', params.toString());

      if (response.data?.type === 'error') {
        console.error('❌ Erro retornado pelo IXC:', response.data.message);
        return [];
      }

      const registros = response.data?.registros || [];

      const registrosFiltrados = registros.filter(os =>
        os.status === 'A' || os.status === 'AG' ||
        os.status === 'EA' || os.status === 'EX' ||
        os.status === 'EN' // encaminhada → precisa aparecer pro técnico destino
      );

      // Só loga quando HÁ OSs — com 33 técnicos a cada 2min, logar os zeros
      // afogava o Railway (e ainda saía duplicado com o log do Sincronizador).
      if (registrosFiltrados.length > 0) {
        console.log(`✅ ${registrosFiltrados.length}/${registros.length} OSs ativas (técnico: ${filtros.tecnicoId})`);
      }
      return registrosFiltrados;

    } catch (error) {
      console.error('❌ Erro ao buscar OSs do IXC:', error.message);
      return [];
    }
  }

  /**
   * ✅ Buscar dados de FIBRA do cliente por LOGIN (Caixa FTTH / Porta FTTH / sinal)
   * POST /radpop_radio_cliente_fibra (listar). Loga a resposta crua p/ descobrir
   * os nomes REAIS dos campos (a UI mostra "Caixa FTTH"/"Porta FTTH", a API usa
   * outros nomes). Retorna o 1º registro ou null.
   */
  async buscarClienteFibra(login, idLogin = null) {
    try {
      // ⚠️ ARMADILHA: o qtype `radpop_radio_cliente_fibra.login` NÃO EXISTE nessa
      // tabela — o IXC responde uma PÁGINA DE ERRO em HTML, não um JSON vazio.
      // Como o acesso era por `?.`, o erro virava `null` em silêncio e a fibra
      // (caixa/porta/sinal) nunca chegava ao card. Ficou assim por semanas.
      // Campos consultáveis de verdade: `id_login` (numérico) e `nome` (a string
      // do login). Preferimos o id_login: é exato e imune a renome de login.
      const usarId = idLogin !== null && idLogin !== undefined &&
                     idLogin !== '' && String(idLogin) !== '0';
      if (!usarId && !login) return null;

      const params = new URLSearchParams({
        qtype: usarId
          ? 'radpop_radio_cliente_fibra.id_login'
          : 'radpop_radio_cliente_fibra.nome',
        query: (usarId ? idLogin : login).toString(),
        oper: '=',
        page: '1',
        rp: '1',
        sortname: 'radpop_radio_cliente_fibra.id',
        sortorder: 'desc'
      });
      const response = await this.clientListar.post('/radpop_radio_cliente_fibra', params.toString());

      // Distinção CONFERIDA ao vivo, e é o que separa "não achou" de "quebrou":
      //   sem resultado (normal) → OBJETO {"page":"1","total":"0"} (sem registros)
      //   qtype inválido (bug)   → STRING com HTML de erro
      // Só o segundo caso merece log; avisar no primeiro encheria o ciclo de sync
      // de ruído (boa parte dos clientes não tem registro de fibra).
      if (typeof response.data !== 'object' || response.data === null) {
        console.warn(`⚠️ [FIBRA] o IXC recusou a consulta de ` +
          `${usarId ? `id_login ${idLogin}` : `login ${login}`} ` +
          `(resposta não é JSON) — qtype inválido ou recurso sem permissão.`);
        return null;
      }

      return response.data.registros?.[0] || null;
    } catch (e) {
      console.error(`❌ Erro ao buscar fibra do login ${login}:`, e.message);
      return null;
    }
  }

  /**
   * 🔌 Nome da CAIXA FTTH (a "CTO" do card) a partir do id.
   *
   * O registro de fibra do cliente só traz `id_caixa_ftth` (um número, tipo
   * 5839) — e número não serve pra nada em campo: o técnico procura a caixa
   * pela plaquinha ("PN-05-04"). O nome mora em OUTRO recurso, do InMap:
   * **`rad_caixa_ftth`** (Elementos > Caixas de atendimento > Caixas).
   *
   * ⚠️ O nome do recurso já custou tempo: em 19/ago tentei `radpop_caixa_ftth`,
   * `caixa_ftth`, `radpop_fibra_caixa` e `radpop_radio_caixa_ftth`, todos
   * responderam "Recurso não está disponível", e ficou anotado que faltava
   * LIBERAR permissão no token. Era chute de nome — o certo está na coleção
   * oficial do Postman e é `rad_caixa_ftth`.
   *
   * Devolve `{ id, nome }` ou null (null = segue mostrando o id, como antes).
   */
  async buscarCaixaFtth(idCaixa) {
    try {
      if (!idCaixa || String(idCaixa) === '0') return null;

      const params = new URLSearchParams({
        qtype: 'rad_caixa_ftth.id',
        query: String(idCaixa),
        oper: '=',
        page: '1',
        rp: '1',
        sortname: 'rad_caixa_ftth.id',
        sortorder: 'desc'
      });
      const response = await this.clientListar.post('/rad_caixa_ftth', params.toString());

      // Mesma distinção do buscarClienteFibra, pela mesma razão: consulta
      // recusada volta como STRING de HTML, não como JSON vazio. Sem checar o
      // formato, um `?.` transforma "o recurso está bloqueado" em "essa caixa
      // não tem nome" — que é exatamente o erro silencioso de 19/ago.
      if (typeof response.data !== 'object' || response.data === null) {
        console.warn(`⚠️ [CAIXA] o IXC recusou a consulta da caixa ${idCaixa} ` +
          `(resposta não é JSON) — recurso rad_caixa_ftth sem permissão no token.`);
        return null;
      }
      // O IXC também recusa em JSON ({"type":"error","message":"Seu IP não está
      // liberado..."}). Sem isto, "recusado" e "não achei" ficam iguais.
      if (response.data.type === 'error') {
        console.warn(`⚠️ [CAIXA] o IXC recusou a caixa ${idCaixa}: ${response.data.message}`);
        return null;
      }

      const reg = response.data.registros?.[0];
      if (!reg) return null;

      const nome = ['caixa', 'nome', 'descricao', 'identificacao', 'codigo', 'titulo']
        .map((c) => (reg[c] === undefined || reg[c] === null ? '' : String(reg[c]).trim()))
        .find((v) => v !== '');

      if (!nome) {
        // Achou a caixa mas nenhum campo conhecido tem o nome: mostra as chaves
        // pra corrigir a lista acima sem ter que adivinhar de novo.
        console.warn(`⚠️ [CAIXA] caixa ${idCaixa} veio sem campo de nome. ` +
          `Campos disponíveis: ${Object.keys(reg).join(', ')}`);
        return null;
      }

      return { id: String(reg.id || idCaixa), nome };
    } catch (e) {
      console.error(`❌ Erro ao buscar a caixa FTTH ${idCaixa}:`, e.message);
      return null;
    }
  }

  /**
   * 📈 Histórico de sinal da ONU dos últimos N dias.
   *
   * O IXC guarda tudo em `radpop_radio_cliente_fibra_historico` (21 milhões de
   * linhas), ligado pelo **`id_cliente_fibra`**, que é o `id` do registro
   * devolvido por `buscarClienteFibra`. Ele coleta a cada ~3h (≈8 leituras/dia),
   * então 10 dias ≈ 80 pontos — e o filtro de data traz só o recorte pedido,
   * numa única chamada (testado: 84 registros p/ 10 dias).
   *
   * Devolve do MAIS RECENTE pro mais antigo, já sem as leituras zeradas
   * (0.00 = ONU sem resposta no momento da coleta, não é medição).
   */
  async buscarHistoricoSinal(idClienteFibra, dias = 10) {
    try {
      if (!idClienteFibra) return [];
      const T = 'radpop_radio_cliente_fibra_historico';
      const desde = new Date(Date.now() - dias * 864e5)
        .toISOString().slice(0, 10) + ' 00:00:00';

      const params = new URLSearchParams({
        qtype: `${T}.id_cliente_fibra`,
        query: idClienteFibra.toString(),
        oper: '=',
        page: '1',
        // teto de segurança: se a coleta ficar mais densa, corta em vez de
        // trazer milhares de linhas por OS.
        rp: String(Math.min(dias * 24, 300)),
        sortname: `${T}.data_sinal`,
        sortorder: 'desc',
        grid_param: JSON.stringify([{ TB: `${T}.data_sinal`, OP: '>=', P: desde }]),
      });

      const response = await this.clientListar.post(`/${T}`, params.toString());
      if (typeof response.data !== 'object' || response.data === null) {
        console.warn(`⚠️ [SINAL-HIST] o IXC recusou a consulta (fibra ${idClienteFibra})`);
        return [];
      }

      return (response.data.registros || [])
        .map(r => ({
          rx: parseFloat(r.sinal_rx),
          tx: parseFloat(r.sinal_tx),
          temperatura: parseFloat(r.temperatura),
          voltagem: parseFloat(r.voltagem),
          data: r.data_sinal,
        }))
        // rx 0.00 = a ONU não respondeu naquela coleta. Manter viraria uma
        // queda falsa de 20 dB no gráfico e estragaria toda a análise.
        .filter(p => !Number.isNaN(p.rx) && p.rx !== 0);
    } catch (e) {
      console.error(`❌ Erro no histórico de sinal (fibra ${idClienteFibra}):`, e.message);
      return [];
    }
  }

  /**
   * 🔌 Sessões de conexão (PPPoE) do login — quando conectou, quando caiu e
   * POR QUÊ. Vem do RADIUS (`radacct`, 28 milhões de linhas).
   *
   * O campo que interessa é **`acctterminatecause`**:
   *   Lost-Carrier   → o link caiu de verdade (fibra/energia/ONU)
   *   User-Request   → encerrada "normalmente" — inclui a reautenticação
   *                    programada do provedor, que NÃO é queda
   *   Admin-Reset    → alguém derrubou pelo painel
   *   NAS-Reboot     → equipamento do provedor reiniciou
   *
   * Não uso filtro de data no IXC de propósito: a data volta em DD/MM/YYYY e
   * o filtro é frágil com esse formato. Como vem ordenado da mais recente pra
   * mais antiga, pegar as N últimas e cortar por data no JS é mais seguro —
   * e 200 sessões cobrem 10 dias com folga até pra quem cai muito.
   */
  async buscarSessoesConexao(login, dias = 10, limite = 200) {
    try {
      if (!login) return [];
      const params = new URLSearchParams({
        qtype: 'radacct.username',
        query: login.toString(),
        oper: '=',
        page: '1',
        rp: String(limite),
        sortname: 'radacct.radacctid',
        sortorder: 'desc',
      });

      const response = await this.clientListar.post('/radacct', params.toString());
      if (typeof response.data !== 'object' || response.data === null) {
        console.warn(`⚠️ [CONEXAO] o IXC recusou a consulta de sessões (${login})`);
        return [];
      }

      const corte = Date.now() - dias * 864e5;
      const sessoes = [];

      for (const r of (response.data.registros || [])) {
        const inicio = this._dataRadius(r.acctstarttime);
        if (inicio === null) continue;
        if (inicio < corte) break; // ordenado desc → daqui pra frente é tudo mais velho
        sessoes.push({
          inicio: r.acctstarttime,
          fim: r.acctstoptime || null,
          duracao: parseInt(r.acctsessiontime, 10) || 0,   // segundos
          causa: r.acctterminatecause || null,             // null = sessão ATIVA
          ip: r.framedipaddress || null,
          mac: r.callingstationid || null,
        });
      }
      return sessoes;
    } catch (e) {
      console.error(`❌ Erro nas sessões de conexão (${login}):`, e.message);
      return [];
    }
  }

  /** Converte "19/08/2026 10:35:48" (formato do radacct) em epoch, ou null. */
  _dataRadius(s) {
    if (!s) return null;
    const m = String(s).match(/^(\d{2})\/(\d{2})\/(\d{4})[ T](\d{2}):(\d{2}):(\d{2})/);
    if (!m) return null;
    const [, dia, mes, ano, h, min, seg] = m.map(Number);
    // Horário de Brasília, como todo o resto do IXC (ver formatarDataIXC).
    return Date.UTC(ano, mes - 1, dia, h + 3, min, seg);
  }

  /**
   * ✅ Resolver o LOGIN (string) a partir do id_login da OS.
   * O su_oss_chamado só traz `id_login` (numérico); o card e a busca de fibra
   * precisam da string do login (ex: "copadomundo2026"). Consulta radusuarios.id.
   */
  async buscarLoginPorId(idLogin) {
    try {
      if (!idLogin || idLogin === '0') return null;
      const params = new URLSearchParams({
        qtype: 'radusuarios.id',
        query: idLogin.toString(),
        oper: '=',
        page: '1',
        rp: '1'
      });
      const response = await this.clientListar.post('/radusuarios', params.toString());
      return response.data?.registros?.[0]?.login || null;
    } catch (e) {
      console.error(`❌ Erro ao buscar login id ${idLogin}:`, e.message);
      return null;
    }
  }

  /**
   * ✅ Dados do LOGIN (radusuarios) a partir do id_login da OS: além da string
   * do login, traz a SENHA PPPoE, o id_contrato (usado p/ achar o plano) e o
   * ENDEREÇO PRÓPRIO do login (o mesmo contrato pode ter mais de um login,
   * cada um numa casa/endereço diferente — no IXC isso fica na aba "Endereço"
   * do Login). Campos de endereço vazios = login não tem endereço próprio →
   * quem chama deve cair pro endereço do cliente/contrato (fallback).
   * Também traz o STATUS DE CONEXÃO (`online` = 'S'/'N', igual mostrado no
   * IXC) — de graça, é o mesmo registro já buscado, sem chamada extra.
   * ⚠️ É uma FOTO de quando a OS foi sincronizada (o sync só busca isso na
   * 1ª vez, ver `sn_enriquecido` no SincronizadorIXC) — não é ao vivo.
   * Retorna { login, senha, id_contrato, endereco, numero, bairro, cep,
   * referencia, complemento, apartamento, cidade, online, ultimaConexao } ou null.
   */
  async buscarDadosLogin(idLogin) {
    try {
      if (!idLogin || idLogin === '0') return null;
      const params = new URLSearchParams({
        qtype: 'radusuarios.id',
        query: idLogin.toString(),
        oper: '=',
        page: '1',
        rp: '1'
      });
      const response = await this.clientListar.post('/radusuarios', params.toString());
      const reg = response.data?.registros?.[0];
      if (!reg) return null;
      return {
        login: reg.login || null,
        senha: reg.senha || null,
        id_contrato: reg.id_contrato || null,
        // 🚩 "Padrão cliente" marcado no IXC = o endereço VÁLIDO é o do CLIENTE;
        // os campos de endereço DESTE login ficam preenchidos com lixo antigo e
        // o IXC os IGNORA. Quem consome precisa respeitar esta flag (ver o
        // bloco de endereço no SincronizadorIXC).
        enderecoPadraoCliente: reg.endereco_padrao_cliente === 'S',

        // ⚠️ A flag tem TRÊS valores, não dois (descoberto 25/set na OS 296638):
        //   'S' = usa o endereço do CLIENTE
        //   'C' = usa o endereço do CONTRATO   ← este faltava
        //   'N' = o login tem endereço próprio
        // Tratar 'C' como "tem endereço próprio" mandava o técnico pro endereço
        // errado: o login do trailer (`ttrailerr`) tem os campos VAZIOS, então
        // caía no endereço residencial do cliente em vez do local do serviço.
        // Guardado CRU porque o booleano acima perde essa distinção.
        enderecoPadrao: reg.endereco_padrao_cliente || '',
        endereco: reg.endereco || null,
        numero: reg.numero || null,
        bairro: reg.bairro || null,
        cep: reg.cep || null,
        referencia: reg.referencia || null,
        complemento: reg.complemento || null,
        apartamento: reg.apartamento || null,
        cidade: reg.cidade || null,
        online: reg.online === 'S',
        ultimaConexao: reg.online === 'S' ? reg.ultima_conexao_inicial : reg.ultima_conexao_final,
      };
    } catch (e) {
      console.error(`❌ Erro ao buscar dados do login id ${idLogin}:`, e.message);
      return null;
    }
  }

  /**
   * 📍 Coordenada do LOGIN (campo "Marcar coordenadas" do radusuarios) — é o
   * DESTINO do técnico no acompanhamento (pino da casa do cliente + tempo de
   * chegada). Só LEITURA. Devolve null se o login não tem coordenada marcada
   * (o IXC guarda "" ou "0" nesse caso) ou se a consulta falhar.
   */
  async buscarCoordenadasLogin(idLogin) {
    try {
      if (!idLogin || idLogin === '0') return null;
      const params = new URLSearchParams({
        qtype: 'radusuarios.id', query: idLogin.toString(), oper: '=', page: '1', rp: '1'
      });
      const response = await this.clientListar.post('/radusuarios', params.toString());
      // Recusa do IXC (IP não liberado, recurso bloqueado) vem como string/HTML
      // ou {type:'error'} — não pode virar "sem coordenada" em silêncio.
      if (!response.data || typeof response.data !== 'object' || response.data.type === 'error') {
        console.warn(`⚠️ [DESTINO] IXC recusou a consulta do login ${idLogin}`);
        return null;
      }
      const reg = response.data.registros?.[0];
      if (!reg) return null;
      const lat = Number(String(reg.latitude ?? '').replace(',', '.'));
      const lng = Number(String(reg.longitude ?? '').replace(',', '.'));
      const valida = Number.isFinite(lat) && Number.isFinite(lng) &&
        Math.abs(lat) <= 90 && Math.abs(lng) <= 180 &&
        !(Math.abs(lat) < 0.0001 && Math.abs(lng) < 0.0001);
      return valida ? { latitude: lat, longitude: lng } : null;
    } catch (e) {
      console.warn(`⚠️ [DESTINO] erro ao buscar coordenada do login ${idLogin}: ${e.message}`);
      return null;
    }
  }

  /**
   * 🏠 Corrige o endereço do LOGIN (radusuarios) — é de onde sai o endereço da
   * instalação (o técnico em campo vê que a referência/número está errado).
   *
   * O PUT do IXC SUBSTITUI o registro, então o padrão obrigatório é: buscar o
   * registro inteiro, trocar só os campos corrigidos e devolver tudo. Mandar um
   * payload parcial APAGARIA os campos omitidos.
   *
   * ⚠️ Escreve no CADASTRO do cliente — testar num login de teste antes de usar
   * valendo (ver nota no CLAUDE.md).
   *
   * @param {string|number} idLogin
   * @param {object} campos  ex.: { numero, referencia, complemento, bairro, endereco, cep }
   */
  async atualizarEnderecoLogin(idLogin, campos) {
    if (!idLogin || idLogin === '0') throw new Error('Login inválido');

    const params = new URLSearchParams({
      qtype: 'radusuarios.id', query: idLogin.toString(), oper: '=', page: '1', rp: '1'
    });
    const resp = await this.clientListar.post('/radusuarios', params.toString());
    const registro = resp.data?.registros?.[0];
    if (!registro) throw new Error(`Login ${idLogin} não encontrado no IXC`);

    const payload = { ...registro };
    const alterados = [];
    for (const [chave, valor] of Object.entries(campos)) {
      if (valor === undefined || valor === null) continue;
      const novo = String(valor);
      if (String(registro[chave] ?? '') === novo) continue; // não mudou
      payload[chave] = novo;
      alterados.push(`${chave}: "${registro[chave] ?? ''}" → "${novo}"`);
    }
    if (alterados.length === 0) {
      console.log(`   ℹ️ endereço do login ${idLogin} já estava igual — nada a fazer`);
      return { semMudanca: true };
    }

    console.log(`🏠 Corrigindo endereço do login ${idLogin}: ${alterados.join(' | ')}`);
    const r = await this.clientAlterar.put(`/radusuarios/${idLogin}`, payload);
    if (r.data?.type === 'error') {
      throw new Error(r.data.message || 'Erro ao atualizar endereço do login');
    }
    return r.data;
  }

  /**
   * Quantos logins (radusuarios) este cliente tem?
   * Usado pra decidir se dá pra propagar a correção de endereço do login para o
   * CADASTRO do cliente: com 1 login só, login e cadastro são o mesmo endereço.
   * Com 2+ (contrato com casas diferentes — caso real da mãe + filha), corrigir
   * o cadastro pelo endereço de UMA das casas estaria errado.
   * Em caso de falha devolve -1 (o chamador então NÃO mexe no cliente).
   */
  async contarLoginsDoCliente(idCliente) {
    try {
      const params = new URLSearchParams({
        qtype: 'radusuarios.id_cliente', query: idCliente.toString(), oper: '=',
        page: '1', rp: '50', sortname: 'radusuarios.id', sortorder: 'asc'
      });
      const r = await this.clientListar.post('/radusuarios', params.toString());
      return (r.data?.registros || []).length;
    } catch (e) {
      console.warn(`⚠️ Não consegui contar os logins do cliente ${idCliente}:`, e.message);
      return -1;
    }
  }

  /**
   * 🏠 Corrige o endereço no CADASTRO DO CLIENTE (é o que aparece no contrato).
   * Mesmo padrão do login: busca o registro inteiro, troca só o que mudou e
   * devolve tudo (payload parcial apagaria os campos omitidos).
   * ⚠️ Só deve ser chamado quando o cliente tem UM único login — ver
   * [contarLoginsDoCliente].
   */
  async atualizarEnderecoCliente(idCliente, campos) {
    if (!idCliente || idCliente === '0') throw new Error('Cliente inválido');

    const params = new URLSearchParams({
      qtype: 'cliente.id', query: idCliente.toString(), oper: '=', page: '1', rp: '1'
    });
    const resp = await this.clientListar.post('/cliente', params.toString());
    const registro = resp.data?.registros?.[0];
    if (!registro) throw new Error(`Cliente ${idCliente} não encontrado no IXC`);

    const payload = { ...registro };
    const alterados = [];
    for (const [chave, valor] of Object.entries(campos)) {
      if (valor === undefined || valor === null) continue;
      const novo = String(valor);
      if (String(registro[chave] ?? '') === novo) continue;
      payload[chave] = novo;
      alterados.push(`${chave}: "${registro[chave] ?? ''}" → "${novo}"`);
    }
    if (alterados.length === 0) {
      console.log(`   ℹ️ endereço do cliente ${idCliente} já estava igual — nada a fazer`);
      return { semMudanca: true };
    }

    console.log(`🏠 Corrigindo endereço do CLIENTE ${idCliente}: ${alterados.join(' | ')}`);
    const r = await this.clientAlterar.put(`/cliente/${idCliente}`, payload);
    if (r.data?.type === 'error') {
      throw new Error(r.data.message || 'Erro ao atualizar endereço do cliente');
    }
    return r.data;
  }

  /**
   * 🏠 Corrige o endereço na PRÓPRIA OS (su_oss_chamado). Mesmo padrão do
   * `atualizarStatusOS`: preserva os campos obrigatórios e muda só o endereço.
   * Best-effort — o que vale pro app é o cadastro do login.
   */
  async atualizarEnderecoOS(osId, campos) {
    const os = await this.buscarDetalhesOS(osId);
    if (!os) throw new Error(`OS ${osId} não encontrada no IXC`);

    const payload = { ...os };
    const alterados = [];
    for (const [chave, valor] of Object.entries(campos)) {
      if (valor === undefined || valor === null) continue;
      const novo = String(valor);
      if (String(os[chave] ?? '') === novo) continue;
      payload[chave] = novo;
      alterados.push(`${chave}="${novo}"`);
    }
    if (alterados.length === 0) return { semMudanca: true };

    console.log(`🏠 Corrigindo endereço da OS ${osId}: ${alterados.join(' | ')}`);
    const r = await this.clientAlterar.put(`/su_oss_chamado/${osId}`, payload);
    if (r.data?.type === 'error') {
      throw new Error(r.data.message || 'Erro ao atualizar endereço da OS');
    }
    return r.data;
  }

  /**
   * ✅ Nome da cidade (+ UF) a partir do id da cidade (o cliente traz cidade como
   * ID numérico). Retorna { nome, uf } — uf convertido do código IBGE p/ sigla.
   */
  async buscarCidade(cidadeId) {
    try {
      if (!cidadeId || cidadeId === '0') return null;
      const params = new URLSearchParams({
        qtype: 'id',
        query: cidadeId.toString(),
        oper: '=',
        page: '1',
        rp: '1'
      });
      const response = await this.clientListar.post('/cidade', params.toString());
      const reg = response.data?.registros?.[0];
      if (!reg) return null;
      // Código IBGE do estado → sigla (o campo `uf` vem como número, ex: 28=SE).
      const ufMap = {
        '11': 'RO', '12': 'AC', '13': 'AM', '14': 'RR', '15': 'PA', '16': 'AP',
        '17': 'TO', '21': 'MA', '22': 'PI', '23': 'CE', '24': 'RN', '25': 'PB',
        '26': 'PE', '27': 'AL', '28': 'SE', '29': 'BA', '31': 'MG', '32': 'ES',
        '33': 'RJ', '35': 'SP', '41': 'PR', '42': 'SC', '43': 'RS', '50': 'MS',
        '51': 'MT', '52': 'GO', '53': 'DF'
      };
      const ufSigla = ufMap[reg.uf?.toString()] || (reg.uf?.toString() || '');
      return { nome: reg.nome || '', uf: ufSigla };
    } catch (e) {
      console.error(`❌ Erro ao buscar cidade ${cidadeId}:`, e.message);
      return null;
    }
  }

  /**
   * ✅ Nome do PLANO a partir do id_contrato do login. No IXC o nome legível do
   * plano fica no campo `contrato` do cliente_contrato (ex: "FIBRA COMBO 300MB
   * - 69,90 - BBNET"). Retorna a string ou null.
   */
  async buscarPlanoContrato(idContrato) {
    const dados = await this.buscarDadosContrato(idContrato);
    return dados?.plano || null;
  }

  /**
   * Contrato COMPLETO: plano + endereço próprio.
   *
   * O contrato pode ter endereço próprio (`endereco_padrao_cliente = 'N'`), que
   * é o LOCAL DO SERVIÇO — diferente do endereço residencial do cliente. Caso
   * real (OS 296638): cliente mora na "RUA F, 42, SAN LORENZO" e o contrato é
   * de um trailer na "Rua Robustiano Menezes, Tabocas". O técnico tem que ir
   * ao trailer.
   *
   * Mesma consulta que o plano já fazia — sem chamada extra ao IXC.
   */
  async buscarDadosContrato(idContrato) {
    try {
      if (!idContrato || idContrato === '0') return null;
      const params = new URLSearchParams({
        qtype: 'id',
        query: idContrato.toString(),
        oper: '=',
        page: '1',
        rp: '1'
      });
      const response = await this.clientListar.post('/cliente_contrato', params.toString());

      // Guarda de formato: qtype recusado devolve HTML (string), não objeto —
      // e aí o `?.` transformaria a falha em null silencioso (lição de 19/ago).
      if (typeof response.data !== 'object' || response.data === null) {
        console.warn(`⚠️ [CONTRATO ${idContrato}] resposta do IXC não é objeto — consulta recusada?`);
        return null;
      }

      const reg = response.data.registros?.[0];
      if (!reg) return null;

      return {
        plano: reg.contrato || null,
        // Situação do contrato e do ACESSO (o que o técnico vê no IXC como
        // "Status contrato" / "Status acesso"). Códigos (doc oficial IXC):
        //   status          → P pré-contrato · A ativo · I inativo · N negativado · D desistiu
        //   status_internet → A ativo · D desativado · CM bloqueio manual ·
        //                     CA bloqueio automático · FA financeiro em atraso ·
        //                     AA aguardando assinatura
        // ⚠️ Muda TODO DIA (o cliente paga e desbloqueia) — quem guarda isso
        // precisa de validade curta; ver SincronizadorIXC._statusContratoAtual.
        statusContrato: reg.status || null,
        statusAcesso: reg.status_internet || null,
        // 'N' = o contrato tem endereço PRÓPRIO; 'S' = usa o do cliente
        temEnderecoProprio: reg.endereco_padrao_cliente === 'N' && !!reg.endereco,
        endereco: reg.endereco || null,
        numero: reg.numero || null,
        bairro: reg.bairro || null,
        cep: reg.cep || null,
        cidade: reg.cidade || null,
        complemento: reg.complemento || null,
        referencia: reg.referencia || null,
      };
    } catch (e) {
      console.error(`❌ Erro ao buscar contrato ${idContrato}:`, e.message);
      return null;
    }
  }

  /**
   * Buscar detalhes de uma OS específica (para pegar campos obrigatórios)
   */
  async buscarDetalhesOS(osId) {
    try {
      const params = new URLSearchParams({
        qtype: 'id',
        query: osId.toString(),
        oper: '=',
        page: '1',
        rp: '1'
      });

      const response = await this.clientListar.post('/su_oss_chamado', params.toString());

      const os = response.data.registros?.[0] || null;

      if (!os) {
        console.error(`❌ OS ${osId} não encontrada no IXC`);
        return null;
      }

      console.log(`📋 OS ${osId} encontrada - Status: ${os.status}, Filial: ${os.id_filial}, Assunto: ${os.id_assunto}`);

      return os;
    } catch (error) {
      console.error(`❌ Erro ao buscar OS ${osId}:`, error.message);
      throw error;
    }
  }

  /**
   * Buscar dados do cliente
   */
  async buscarCliente(clienteId) {
    try {
      const params = new URLSearchParams({
        qtype: 'id',
        query: clienteId.toString(),
        oper: '=',
        page: '1',
        rp: '1'
      });

      const response = await this.clientListar.post('/cliente', params.toString());

      return response.data.registros?.[0] || response.data;
    } catch (error) {
      console.error(`❌ Erro ao buscar cliente ${clienteId}:`, error.message);
      return null;
    }
  }

  /**
   * Listar técnicos do IXC
   */
  async listarTecnicos() {
    try {
      const params = new URLSearchParams({
        qtype: 'id',
        query: '',
        oper: '!=',
        page: '1',
        rp: '100'
      });

      const response = await this.clientListar.post('/colaborador', params.toString());

      console.log(`✅ ${response.data.total || 0} técnicos encontrados`);

      return response.data.registros || [];
    } catch (error) {
      console.error('❌ Erro ao buscar técnicos:', error.message);
      throw error;
    }
  }

  /**
   * Listar almoxarifados do IXC (para o admin escolher a LOJA da cidade).
   * GET/POST /almoxarifado (listar)
   */
  async listarAlmoxarifados() {
    try {
      const params = new URLSearchParams({
        qtype: 'almoxarifado.id',
        query: '0',
        oper: '>',
        page: '1',
        rp: '1000',
        sortname: 'almoxarifado.descricao',
        sortorder: 'asc'
      });

      const response = await this.clientListar.post('/almoxarifado', params.toString());

      console.log(`✅ ${response.data.total || 0} almoxarifados encontrados`);

      return response.data.registros || [];
    } catch (error) {
      console.error('❌ Erro ao listar almoxarifados:', error.message);
      throw error;
    }
  }

  /**
   * ✅ NOVO: Método genérico para atualizar status da OS
   * PUT /su_oss_chamado/:id
   */
  async atualizarStatusOS(osId, dados) {
    try {
      console.log(`🔄 Atualizando OS ${osId} para status "${dados.status}"...`);

      // Buscar dados completos da OS primeiro (campos obrigatórios)
      const osDetalhes = await this.buscarDetalhesOS(osId);

      if (!osDetalhes) {
        throw new Error(`OS ${osId} não encontrada no IXC`);
      }

      // Preparar payload com TODOS os campos obrigatórios
      const payload = {
        // Campos obrigatórios da OS (preservar valores)
        tipo: osDetalhes.tipo || 'C',
        id_cliente: osDetalhes.id_cliente || '',
        id_filial: osDetalhes.id_filial || '',
        id_assunto: osDetalhes.id_assunto || '',

        // Status e técnico (o que queremos atualizar)
        status: dados.status,
        id_tecnico: dados.id_tecnico || osDetalhes.id_tecnico || '',

        // Data/hora do evento
        data_hora_execucao: dados.data_hora_execucao || this.formatarDataIXC(new Date()),

        // GPS (se disponível)
        latitude: dados.latitude || '',
        longitude: dados.longitude || '',
        gps_time: (dados.latitude && dados.longitude)
          ? this.formatarDataIXC(new Date())
          : '',

        // Mensagem (opcional)
        mensagem: dados.mensagem || '',

        // id_evento - testando VAZIO primeiro
        id_evento: dados.id_evento || '',

        // Outros campos que podem ser obrigatórios
        prioridade: osDetalhes.prioridade || 'N',
        origem_endereco: osDetalhes.origem_endereco || 'C',
        setor: osDetalhes.setor || osDetalhes.id_setor || ''
      };

      console.log('📤 PUT /su_oss_chamado/' + osId + ' - Status: ' + dados.status);
      console.log('📦 Payload enviado:', JSON.stringify(payload, null, 2));

      // Fazer PUT no endpoint correto
      const response = await this.clientAlterar.put(`/su_oss_chamado/${osId}`, payload);

      // ✅ LOG DETALHADO DA RESPOSTA
      console.log('📥 Resposta completa do IXC:');
      console.log('   Status HTTP:', response.status);
      console.log('   Headers:', JSON.stringify(response.headers, null, 2));
      console.log('   Body:', JSON.stringify(response.data, null, 2));

      // Verificar resposta
      if (response.data?.type === 'error') {
        console.error(`❌ Erro IXC:`, response.data.message);
        throw new Error(response.data.message || 'Erro ao atualizar OS no IXC');
      }

      // Verificar se tem mensagem de sucesso
      if (response.data?.type === 'success') {
        console.log(`✅ OS ${osId} atualizada com sucesso - Status: ${dados.status}`);
      } else {
        console.log(`⚠️ OS ${osId} - Resposta sem confirmação explícita`);
      }

      return response.data;

    } catch (error) {
      console.error(`❌ Erro ao atualizar OS ${osId}:`, error.message);
      if (error.response) {
        console.error('   Response status:', error.response.status);
        console.error('   Response data:', JSON.stringify(error.response.data, null, 2));
      }
      throw error;
    }
  }

/**
 * ✅ Finalizar OS no IXC usando endpoint correto
 * POST /su_oss_chamado_fechar
 */
async finalizarOS(osId, dados) {
  try {
    console.log(`🏁 Finalizando OS ${osId} no IXC...`);

    // Validações
    if (!dados.id_tecnico_ixc) {
      throw new Error('ID do técnico no IXC é obrigatório');
    }

    // Preparar datas
    const agora = new Date();
    const dataInicio = dados.data_inicio
      ? new Date(dados.data_inicio)
      : new Date(agora.getTime() - 60 * 60 * 1000); // 1 hora atrás

    const dataFinal = dados.data_final
      ? new Date(dados.data_final)
      : agora;

    // Montar payload para endpoint /fechar
    const payload = {
      id_chamado: osId.toString(),
      id_tecnico: dados.id_tecnico_ixc.toString(),
      data_inicio: this.formatarDataIXC(dataInicio),
      data_final: this.formatarDataIXC(dataFinal),
      mensagem: dados.mensagem_resposta || 'Finalizado via SeeNet',
      status: 'F',
      setor: '7',  // ✅ AUDITORIAS
      latitude: dados.latitude || '',
      longitude: dados.longitude || '',
      gps_time: (dados.latitude && dados.longitude)
        ? this.formatarDataIXC(agora)
        : ''
    };

    // 📋 Fechamento "modo completo" (instalação FTTH): diagnóstico/viabilidade,
    // resposta padrão, próxima tarefa (auditoria) e comissão. Só entram quando o
    // controller os envia (evita alterar o fechamento das demais OS).
    if (dados.id_su_diagnostico) payload.id_su_diagnostico = dados.id_su_diagnostico.toString();
    if (dados.id_resposta)       payload.id_resposta       = dados.id_resposta.toString();
    if (dados.id_proxima_tarefa) payload.id_proxima_tarefa = dados.id_proxima_tarefa.toString();
    if (dados.gera_comissao)     payload.gera_comissao     = dados.gera_comissao.toString();

    console.log(`📤 POST /su_oss_chamado_fechar - OS ${osId}`);

    // Fazer POST no endpoint correto
    const response = await this.clientAlterar.post('/su_oss_chamado_fechar', payload);

    // Verificar resposta
    if (response.data?.type === 'error') {
      console.error(`❌ Erro IXC:`, response.data.message);
      throw new Error(response.data.message || 'Erro ao finalizar OS no IXC');
    }

    if (response.data?.type === 'success') {
      console.log(`✅ OS ${osId} finalizada no IXC (status: F)`);
    }

    return response.data;
  } catch (error) {
    console.error(`❌ Erro ao finalizar OS ${osId}:`, error.message);
    throw error;
  }
}

/**
 * ✅ Marcar OS para reagendamento (status RAG = Aguardando Agendamento)
 * POST /su_oss_chamado_reagendamento
 *
 * É o "Necessário reagendar" do IXC (Ações → Necessário reagendar → só Motivo,
 * Setor pré-setado, Salvar). NÃO pede data nem GPS. Usado quando o técnico vai
 * ao local e o CLIENTE NÃO ESTÁ — a OS sai de execução e vai pra fila de
 * "Aguardando Agendamento". Mantém o setor atual (id_setor é obrigatório).
 */
async reagendarOS(osId, dados) {
  try {
    console.log(`📅 Marcando OS ${osId} para reagendamento no IXC (status RAG)...`);

    // Busca a OS pra manter o setor atual (id_setor é obrigatório no IXC)
    const osDetalhes = await this.buscarDetalhesOS(osId);
    if (!osDetalhes) {
      throw new Error(`OS ${osId} não encontrada no IXC`);
    }

    const payload = {
      id_chamado: osId.toString(),
      id_resposta: dados.id_resposta || '',
      mensagem: dados.mensagem || 'Cliente não estava no local (via SeeNet)',
      status: 'RAG',
      data: '',
      id_evento: '',
      id_compromisso: '',
      latitude: '',
      longitude: '',
      gps_time: '',
      id_setor: (osDetalhes.setor || osDetalhes.id_setor || '').toString(),
      // Colaborador responsável = o próprio técnico da OS (mantém quem era o
      // dono), igual ao "Necessário reagendar" manual do IXC. dados.id_tecnico
      // (passado pelo controller) vence; senão, o técnico atual da OS no IXC.
      id_tecnico: (dados.id_tecnico || dados.id_tecnico_ixc || osDetalhes.id_tecnico || '').toString()
    };

    console.log(`📤 POST /su_oss_chamado_reagendamento - OS ${osId} (colaborador ${payload.id_tecnico || '—'})`);

    const response = await this.clientAlterar.post('/su_oss_chamado_reagendamento', payload);

    if (response.data?.type === 'error') {
      console.error(`❌ Erro IXC:`, response.data.message);
      throw new Error(response.data.message || 'Erro ao reagendar OS no IXC');
    }

    if (response.data?.type === 'success') {
      console.log(`✅ OS ${osId} marcada para reagendamento no IXC (status: RAG)`);
    }

    return response.data;
  } catch (error) {
    console.error(`❌ Erro ao reagendar OS ${osId}:`, error.message);
    throw error;
  }
}

/**
 * ✅ Encaminhar OS para outro técnico (status EN = Encaminhada)
 * POST /su_oss_chamado_alterar_setor
 *
 * É o "Encaminhar" do IXC (Ações → Encaminhar). NÃO altera o setor (mantém o
 * atual); só troca o "Colaborador responsável" (id_tecnico) e registra a
 * mensagem/motivo. Preserva setor e assunto atuais (busca a OS antes).
 */
async encaminharOS(osId, dados) {
  try {
    console.log(`📨 Encaminhando OS ${osId} no IXC (status EN)...`);

    if (!dados.id_tecnico_ixc) {
      throw new Error('ID do técnico de destino no IXC é obrigatório');
    }

    // Busca a OS pra preservar setor e assunto atuais
    const osDetalhes = await this.buscarDetalhesOS(osId);
    if (!osDetalhes) {
      throw new Error(`OS ${osId} não encontrada no IXC`);
    }

    const agora = new Date();
    const temGps = dados.latitude && dados.longitude;

    const payload = {
      id_chamado: osId.toString(),
      id_setor: (osDetalhes.setor || osDetalhes.id_setor || '').toString(),
      id_tecnico: dados.id_tecnico_ixc.toString(),
      id_assunto: (osDetalhes.id_assunto || '').toString(),
      mensagem: dados.mensagem || 'Encaminhado via SeeNet',
      status: 'EN',
      data: '',
      id_evento: '',
      latitude: temGps ? dados.latitude.toString() : '',
      longitude: temGps ? dados.longitude.toString() : '',
      gps_time: temGps ? this.formatarDataIXC(agora) : ''
    };

    console.log(`📤 POST /su_oss_chamado_alterar_setor - OS ${osId}`);

    const response = await this.clientAlterar.post('/su_oss_chamado_alterar_setor', payload);

    if (response.data?.type === 'error') {
      console.error(`❌ Erro IXC:`, response.data.message);
      throw new Error(response.data.message || 'Erro ao encaminhar OS no IXC');
    }

    if (response.data?.type === 'success') {
      console.log(`✅ OS ${osId} encaminhada no IXC (status: EN)`);
    }

    return response.data;
  } catch (error) {
    console.error(`❌ Erro ao encaminhar OS ${osId}:`, error.message);
    throw error;
  }
}

/**
 * ✅ Adicionar mensagem/interação em uma OS
 * POST /su_oss_chamado_mensagem
 *
 * IMPORTANTE: Este endpoint NÃO muda o status, apenas adiciona uma mensagem
 * ao histórico da OS. Útil para registrar eventos que a API não suporta.
 */
async adicionarMensagemOS(osId, dados) {
  try {
    console.log(`💬 Adicionando mensagem na OS ${osId}...`);

    const payload = {
      id_chamado: osId.toString(),
      mensagem: dados.mensagem || 'Atualização via API',
      id_tecnico: dados.id_tecnico || '',
      id_evento: dados.id_evento || '2', // 2 = Alteração
      status: 'A',
      // GPS (opcional)
      latitude: dados.latitude?.toString() || '',
      longitude: dados.longitude?.toString() || '',
      gps_time: (dados.latitude && dados.longitude)
        ? this.formatarDataIXC(new Date())
        : ''
    };

    console.log('📤 POST /su_oss_chamado_mensagem (apenas mensagem)');

    const response = await this.clientAlterar.post('/su_oss_chamado_mensagem', payload);

    if (response.data?.type === 'error') {
      throw new Error(response.data.message || 'Erro ao adicionar mensagem');
    }

    console.log(`✅ Mensagem adicionada na OS ${osId}`);
    return response.data;

  } catch (error) {
    console.error(`❌ Erro ao adicionar mensagem na OS ${osId}:`, error.message);
    throw error;
  }
}

/**
 * ⚠️ DESCONTINUADO: Iniciar deslocamento para OS (status DS)
 *
 * LIMITAÇÃO DA API IXC:
 * O status "DS" (Deslocamento) só pode ser alterado pelo aplicativo "Inmap Service".
 * A API REST pública NÃO tem endpoint para mudar para este status.
 *
 * SOLUÇÃO ADOTADA:
 * Usamos adicionarMensagemOS() para registrar o deslocamento como mensagem/interação.
 * O status continua "Aberta" no IXC, mas fica registrado no histórico.
 */
async deslocarParaOS(osId, dados) {
  try {
    console.log(`🚗 Registrando deslocamento para OS ${osId}...`);

    // ⚠️ Não é possível mudar status para DS via API
    // Registramos como mensagem no histórico
    return await this.adicionarMensagemOS(osId, {
      mensagem: dados.mensagem || 'Técnico a caminho do local',
      id_tecnico: dados.id_tecnico_ixc?.toString() || '',
      latitude: dados.latitude || '',
      longitude: dados.longitude || '',
      id_evento: '2' // Alteração
    });

  } catch (error) {
    console.error(`❌ Erro ao registrar deslocamento para OS ${osId}:`, error.message);
    throw error;
  }
}

/**
 * Iniciar execução da OS (status EX - técnico chegou ao local)
 * POST /su_oss_chamado_executar
 */
async executarOS(osId, dados) {
  try {
    console.log(`🔧 Iniciando execução da OS ${osId}...`);

    const dataInicio = dados.data_inicio
      ? new Date(dados.data_inicio)
      : new Date();

    const payload = {
      id_chamado: osId.toString(),
      mensagem: dados.mensagem || 'Iniciando execução do serviço',
      status: 'EX', // Execução
      id_tecnico: dados.id_tecnico_ixc?.toString() || '',
      data_inicio: this.formatarDataIXC(dataInicio),
      latitude: dados.latitude || '',
      longitude: dados.longitude || '',
      gps_time: (dados.latitude && dados.longitude)
        ? this.formatarDataIXC(new Date())
        : '',

      // Campos vazios obrigatórios
      id_tarefa_atual: '',
      eh_tarefa_decisao: '',
      sequencia_atual: '',
      proxima_sequencia_forcada: '',
      finaliza_processo_aux: '',
      gera_comissao_aux: '',
      id_processo: '',
      data_final: '',
      id_resposta: '',
      id_equipe: '',
      gera_comissao: '',
      data: '',
      id_evento: '',
      id_su_diagnostico: '',
      justificativa_sla_atrasado: '',
      id_evento_status: '',
      id_proxima_tarefa: ''
    };

    const response = await this.clientAlterar.post('/su_oss_chamado_executar', payload);

    if (response.data?.type === 'error') {
      throw new Error(response.data.message || 'Erro ao executar OS');
    }

    console.log(`✅ OS ${osId} em execução (status: EX)`);
    return response.data;
  } catch (error) {
    console.error(`❌ Erro ao executar OS ${osId}:`, error.message);
    throw error;
  }
}

/**
 * Upload de foto para a OS
 * POST /su_oss_chamado_arquivos
 */
async uploadFotoOS(osId, clienteId, fotoData) {
  try {
    console.log(`📸 Enviando arquivo para OS ${osId}...`);

    const FormData = require('form-data');
    const form = new FormData();

    form.append('descricao', fotoData.descricao || 'Foto do atendimento');
    form.append('id_oss_chamado', osId.toString());
    form.append('classificacao_arquivo', 'P');

    // Se for buffer (PDF), usa buffer. Se for base64, converte.
    if (fotoData.buffer) {
      const ext = fotoData.ext || 'pdf';
      form.append('local_arquivo', fotoData.buffer, {
        filename: fotoData.nome || `arquivo_${Date.now()}.${ext}`,
        contentType: ext === 'pdf' ? 'application/pdf' : 'image/jpeg'
      });
    } else if (fotoData.base64) {
      const buffer = Buffer.from(fotoData.base64, 'base64');
      const ext = fotoData.ext || 'jpg';
      form.append('local_arquivo', buffer, {
        filename: fotoData.nome || `arquivo_${Date.now()}.${ext}`,
        contentType: ext === 'pdf' ? 'application/pdf' : 'image/jpeg'
      });
    }

    const authBase64 = Buffer.from(this.token).toString('base64');
    const response = await axios.post(
      `${this.baseUrl}/su_oss_chamado_arquivos`,
      form,
      {
        headers: {
          'Authorization': `Basic ${authBase64}`,
          ...form.getHeaders()
        },
        timeout: 60000
      }
    );

    if (response.data?.type === 'error') {
      throw new Error(response.data.message || 'Erro ao enviar arquivo');
    }

    console.log(`✅ Arquivo enviado para OS ${osId} - ID: ${response.data?.id}`);
    return response.data;

  } catch (error) {
    console.error(`❌ Erro ao enviar arquivo para OS ${osId}:`, error.message);
    throw error;
  }
}

/**
   * ✅ Listar arquivos de uma OS
   * GET /su_oss_chamado_arquivos
   */
  async listarArquivosOS(osId) {
    try {
      console.log(`📂 Listando arquivos da OS ${osId}...`);

      const payload = {
        qtype: 'su_oss_chamado_arquivos.id_oss_chamado',
        query: osId.toString(),
        oper: '=',
        page: '1',
        rp: '1000',
        sortname: 'su_oss_chamado_arquivos.id',
        sortorder: 'desc'
      };

      const response = await this.clientListar.post(
        '/su_oss_chamado_arquivos',
        JSON.stringify(payload)
      );

      if (response.data?.type === 'error') {
        throw new Error(response.data.message || 'Erro ao listar arquivos');
      }

      const arquivos = response.data?.registros || [];
      console.log(`✅ ${arquivos.length} arquivo(s) encontrado(s) na OS ${osId}`);

      return arquivos;
    } catch (error) {
      console.error(`❌ Erro ao listar arquivos da OS ${osId}:`, error.message);
      throw error;
    }
  }

  /**
   * ✅ Baixar/Visualizar arquivo específico
   * GET /visualizar_arquivo_os
   *
   * IMPORTANTE: Retorna o arquivo em BINÁRIO (não base64)
   */
  async baixarArquivo(arquivoId) {
    try {
      console.log(`📥 Baixando arquivo ID ${arquivoId}...`);

      const payload = {
        id: arquivoId.toString()
      };

      // IMPORTANTE: responseType 'arraybuffer' para receber binário
      const response = await this.clientListar.post(
        '/visualizar_arquivo_os',
        JSON.stringify(payload),
        {
          responseType: 'arraybuffer'
        }
      );

      console.log(`✅ Arquivo ${arquivoId} baixado (${response.data.byteLength} bytes)`);

      return Buffer.from(response.data);
    } catch (error) {
      console.error(`❌ Erro ao baixar arquivo ${arquivoId}:`, error.message);
      throw error;
    }
  }

  /**
   * ✅ Buscar e baixar relatório de uma OS
   * Combina listarArquivosOS + baixarArquivo
   */
  async buscarRelatorioPDF(osId) {
    try {
      console.log(`📄 Buscando relatório da OS ${osId}...`);

      // 1️⃣ Listar todos arquivos da OS
      const arquivos = await this.listarArquivosOS(osId);

      if (arquivos.length === 0) {
        throw new Error('Nenhum arquivo encontrado para esta OS');
      }

      // 2️⃣ Procurar o relatório
      const relatorio = arquivos.find(arquivo => {
        const desc = (arquivo.descricao || '').toLowerCase();
        const nome = (arquivo.nome_arquivo || '').toLowerCase();

        return desc.includes('relatorio') ||
               desc.includes('relatório') ||
               nome.includes('relatorio') ||
               nome.includes('relatório');
      });

      if (!relatorio) {
        console.log('⚠️ Relatório não encontrado. Arquivos disponíveis:');
        arquivos.forEach(a => console.log(`   - ID: ${a.id}, Desc: ${a.descricao}, Nome: ${a.nome_arquivo}`));
        throw new Error('Relatório não encontrado nos arquivos da OS');
      }

      console.log(`📄 Relatório encontrado: ${relatorio.descricao || relatorio.nome_arquivo} (ID: ${relatorio.id})`);

      // 3️⃣ Baixar o relatório
      const pdfBuffer = await this.baixarArquivo(relatorio.id);

      return {
        buffer: pdfBuffer,
        nome: relatorio.nome_arquivo || `relatorio_os_${osId}.pdf`,
        descricao: relatorio.descricao || 'Relatório de Atendimento'
      };
    } catch (error) {
      console.error(`❌ Erro ao buscar relatório da OS ${osId}:`, error.message);
      throw error;
    }
  }

  /**
   * Testar conexão com IXC
   */
  async testarConexao() {
    try {
      const params = new URLSearchParams({
        qtype: 'id',
        query: '',
        oper: '!=',
        page: '1',
        rp: '1'
      });

      await this.clientListar.post('/su_oss_chamado', params.toString());

      console.log('✅ Conexão com IXC OK');
      return true;
    } catch (error) {
      console.error('❌ Falha na conexão com IXC:', error.message);
      return false;
    }
  }
/**
   * Baixa o PDF padrão da OS do IXC
   * @param {number} osIdIxc - ID da OS no IXC
   * @returns {Promise<Buffer>} Buffer do PDF
   */
  async baixarPdfOS(osIdIxc) {
    try {
      console.log(`📥 Baixando PDF da OS ${osIdIxc} do IXC...`);

      const endpoint = `/get_relatorio_chamado`;

      // Usa o cliente real da classe (this.clientListar já envia o header ixcsoft:listar).
      // Antes referenciava this.apiClient/this.criarPayload, que não existem nesta classe.
      const response = await this.clientListar.post(
        endpoint,
        JSON.stringify({
          id: osIdIxc,
          tipo_relatorio: 'pdf'
        }),
        {
          responseType: 'arraybuffer'
        }
      );

      if (!response.data || response.data.length === 0) {
        throw new Error('IXC não retornou PDF');
      }

      console.log(`✅ PDF do IXC baixado (${response.data.length} bytes)`);
      return Buffer.from(response.data);

    } catch (error) {
      console.error(`❌ Erro ao baixar PDF do IXC:`, error.message);

      // Retornar null em vez de erro para não quebrar o fluxo
      console.log('⚠️ PDF do IXC não disponível, continuando sem ele');
      return null;
    }
  }

  async listarProdutos(filtros = {}) {
    try {
      const { busca = '', page = 1, rp = 30 } = filtros;

      const body = {
        qtype: busca ? 'produtos.descricao' : 'produtos.id',
        query: busca || '1',
        oper: busca ? 'like' : '>=',
        page: page.toString(),
        rp: rp.toString(),
        sortname: 'produtos.descricao',
        sortorder: 'asc'
      };

      if (!busca) {
        body.grid_param = JSON.stringify([
          { TB: 'produtos.ativo', OP: '=', P: 'S' },
          { TB: 'produtos.controla_estoque', OP: '=', P: 'S' }
        ]);
      } else {
        body.grid_param = JSON.stringify([
          { TB: 'produtos.ativo', OP: '=', P: 'S' }
        ]);
      }

    const response = await this.clientAlterar.post('/produtos', body, {
      headers: { 'ixcsoft': 'listar' }
    });
    return response.data;
    } catch (error) {
      console.error('❌ Erro ao listar produtos IXC:', error.message);
      throw error;
    }
  }

  async buscarProdutoPorId(produtoId) {
    try {
      const body = {
        qtype: 'produtos.id',
        query: produtoId.toString(),
        oper: '=',
        page: '1',
        rp: '1'
      };

      const response = await this.clientAlterar.post('/produtos', body, {
        headers: { 'ixcsoft': 'listar' }
      });
      return response.data.registros?.[0] || null;
    } catch (error) {
      console.error(`❌ Erro ao buscar produto ${produtoId}:`, error.message);
      throw error;
    }
  }

  async listarPatrimonios(filtros = {}) {
    try {
      const { busca = '', tipo = 'todos', almoxarifadoId, page = 1, rp = 500, idFilial } = filtros;

      let qtype = 'patrimonio.id';
      let oper = '>=';
      let query = '1';

      if (busca) {
        switch (tipo) {
          case 'serial':
            qtype = 'patrimonio.serial'; oper = 'like'; query = busca; break;
          case 'mac':
            qtype = 'patrimonio.id_mac'; oper = 'like'; query = busca; break;
          case 'patrimonial':
            qtype = 'patrimonio.id'; oper = '='; query = busca; break;
          default:
            qtype = 'patrimonio.serial'; oper = 'like'; query = busca; break;
        }
      }

      const body = { qtype, query, oper, page: page.toString(), rp: rp.toString(), sortname: 'patrimonio.id', sortorder: 'desc' };

      const gridParams = [];
      if (almoxarifadoId) {
        gridParams.push({ TB: 'patrimonio.id_almoxarifado', OP: '=', P: almoxarifadoId.toString() });
      }
      // Só patrimônios da filial da OS (o comodato só sai da mesma filial da OS).
      if (idFilial) {
        gridParams.push({ TB: 'patrimonio.id_filial', OP: '=', P: idFilial.toString() });
      }
      // Situação: filtro NEGATIVO (ver SITUACOES_PATRIMONIO_BLOQUEADAS). Era
      // `situacao = '1'` e escondia do técnico as ONTs "Disponível Técnico"
      // (caso real 29/jul: patrimônio 19547, MAC 87554, no CAMPO DO BRITO).
      // O `!=` é aplicado no IXC de propósito: sem ele os ~390 equipamentos em
      // comodato do almoxarifado ocupam o limite de `rp` e ESCONDEM os usáveis
      // (medido: sem o filtro vinham 32 de 103 em estoque; com ele, todos).
      for (const situacao of IXCService.SITUACOES_PATRIMONIO_BLOQUEADAS) {
        gridParams.push({ TB: 'patrimonio.situacao', OP: '!=', P: situacao });
      }
      if (gridParams.length > 0) body.grid_param = JSON.stringify(gridParams);

      const response = await this.clientAlterar.post('/patrimonio', body, {
        headers: { 'ixcsoft': 'listar' }
      });

      const data = response.data || {};
      const todos = data.registros || [];

      // Log das situações que vieram → é assim que descobrimos o código de cada
      // situação sem depender do painel (aparece no Railway).
      const porSituacao = {};
      todos.forEach(p => { porSituacao[p.situacao] = (porSituacao[p.situacao] || 0) + 1; });
      if (todos.length) {
        console.log(`   🏷️ patrimônios por situação: ${JSON.stringify(porSituacao)}`);
      }
      if (todos.length >= rp) {
        console.warn(`   ⚠️ lista de patrimônios bateu o limite de ${rp} — pode haver mais`);
      }

      const registros = todos.filter(p => !IXCService.SITUACOES_PATRIMONIO_BLOQUEADAS.has(String(p.situacao)));
      const escondidos = todos.length - registros.length;
      if (escondidos > 0) {
        console.log(`   🚫 ${escondidos} patrimônio(s) ocultado(s) (em comodato/devolvido)`);
      }

      return { ...data, registros, total: registros.length };
    } catch (error) {
      console.error('❌ Erro ao listar patrimônios IXC:', error.message);
      throw error;
    }
  }

  async buscarSaldoAlmoxarifado(almoxarifadoId) {
    try {
      const body = {
        qtype: 'estoque_produtos_almox_filial.id_almox',
        query: almoxarifadoId.toString(),
        oper: '=',
        page: '1',
        rp: '1000',
        sortname: 'estoque_produtos_almox_filial.id',
        sortorder: 'desc'
      };

      const response = await this.clientAlterar.post('/estoque_produtos_almox_filial', body, {
        headers: { 'ixcsoft': 'listar' }
      });
      return response.data.registros || [];
    } catch (error) {
      console.error(`❌ Erro ao buscar saldo almoxarifado ${almoxarifadoId}:`, error.message);
      return [];
    }
  }

  async buscarEstoquePorAlmoxarifado(filtros = {}) {
    try {
      const { almoxarifadoId, busca = '', page = 1, rp = 50, idFilial } = filtros;

      // Filtro base: almox da loja + saldo>0 + produto ativo. Quando a OS informa
      // a filial, filtra TAMBÉM por ela — o IXC só baixa estoque da mesma filial
      // da OS, então mostrar de outra filial só induziria o técnico ao erro.
      const grid = [
        { TB: 'estoque_produtos_almox_filial.id_almox', OP: '=', P: almoxarifadoId.toString() },
        { TB: 'estoque_produtos_almox_filial.saldo', OP: '>', P: '0' },
        { TB: 'estoque_produtos_almox_filial.produto_ativo', OP: '=', P: 'S' }
      ];
      if (idFilial) grid.push({ TB: 'estoque_produtos_almox_filial.id_filial', OP: '=', P: idFilial.toString() });

      const body = {
        qtype: busca ? 'estoque_produtos_almox_filial.produto_descricao' : 'estoque_produtos_almox_filial.id',
        query: busca || '1',
        oper: busca ? 'like' : '>=',
        page: page.toString(),
        rp: rp.toString(),
        sortname: 'estoque_produtos_almox_filial.produto_descricao',
        sortorder: 'asc',
        grid_param: JSON.stringify(grid)
      };

      const response = await this.clientAlterar.post('/estoque_produtos_almox_filial', body, {
        headers: { 'ixcsoft': 'listar' }
      });
      return response.data;
    } catch (error) {
      console.error('❌ Erro ao buscar estoque por almoxarifado:', error.message);
      throw error;
    }
  }

  async adicionarProdutoOS(dados) {
    try {
      console.log(`📦 Adicionando produto à OS ${dados.id_oss_chamado} no IXC...`);

      const response = await this.clientAlterar.post('/su_oss_mov_produto', dados);

      if (response.data?.type === 'error') {
        throw new Error(response.data.message || 'Erro ao adicionar produto');
      }

      console.log(`✅ Produto adicionado com sucesso`);
      return response.data;
    } catch (error) {
      console.error('❌ Erro ao adicionar produto à OS no IXC:', error.message);
      throw error;
    }
  }

  async listarProdutosOS(osIdExterno) {
    try {
      const body = {
        qtype: 'movimento_produtos.id_oss_chamado',
        query: osIdExterno.toString(),
        oper: '=',
        page: '1',
        rp: '100',
        sortname: 'movimento_produtos.id',
        sortorder: 'desc'
      };

      const response = await this.clientAlterar.post('/su_oss_mov_produto', body, {
        headers: { 'ixcsoft': 'listar' }
      });
      return response.data;
    } catch (error) {
      console.error(`❌ Erro ao listar produtos da OS ${osIdExterno}:`, error.message);
      throw error;
    }
  }

  async removerProdutoOS(movimentoId) {
    try {
      console.log(`🗑️ Removendo movimento ${movimentoId} do IXC...`);

      const response = await this.clientAlterar.delete(`/su_oss_mov_produto/${movimentoId}`);

      if (response.data?.type === 'error') {
        throw new Error(response.data.message || 'Erro ao remover produto');
      }

      console.log(`✅ Movimento ${movimentoId} removido`);
      return response.data;
    } catch (error) {
      console.error(`❌ Erro ao remover produto ${movimentoId}:`, error.message);
      throw error;
    }
  }

  /**
   * ✏️ Editar um movimento de produto já lançado na OS (ex.: auditoria viu que
   * o técnico usou 150m de drop e não 50m). PUT em /su_oss_mov_produto/:id.
   *
   * ⚠️ Só funciona enquanto o PEDIDO DE VENDA da OS não foi FATURADO pelo
   * financeiro — depois disso o IXC recusa ("Produtos e serviços não podem ser
   * alterados. O pedido de venda está finalizado."). Use [pedidoOsEditavel]
   * antes de tentar. (Validado ao vivo em 27/jul/2026.)
   */
  async editarProdutoOS(movimentoId, dados) {
    try {
      console.log(`✏️ Editando movimento ${movimentoId} na OS...`);

      const response = await this.clientAlterar.put(
        `/su_oss_mov_produto/${movimentoId}`, dados
      );

      if (response.data?.type === 'error') {
        throw new Error(response.data.message || 'Erro ao editar produto');
      }

      console.log(`✅ Movimento ${movimentoId} atualizado`);
      return response.data;
    } catch (error) {
      console.error(`❌ Erro ao editar produto ${movimentoId}:`, error.message);
      throw error;
    }
  }

  /**
   * 🚦 O pedido de venda gerado pela OS ainda aceita alteração de produtos?
   * O financeiro fatura MANUALMENTE (confirmado pelo suporte IXC); depois de
   * faturado (`status_fat_os='F'` / `id_saida` preenchido) nada mais pode ser
   * editado ou removido por webservice — só cancelando a venda no painel.
   *
   * Retorna { editavel, motivo, pedidoId }. Em caso de falha na consulta,
   * devolve editavel=true (não trava o fluxo por indisponibilidade do IXC —
   * a operação em si vai falhar com mensagem clara se for o caso).
   */
  async pedidoOsEditavel(osIdExterno) {
    try {
      const params = new URLSearchParams({
        qtype: 'pedido_os.id_oss_chamado',
        query: osIdExterno.toString(),
        oper: '=',
        page: '1',
        rp: '5',
        sortname: 'pedido_os.id',
        sortorder: 'desc'
      });
      const response = await this.clientListar.post('/pedido_os', params.toString());
      const pedidos = response.data?.registros || [];
      if (pedidos.length === 0) {
        // Sem pedido ainda = primeira vez que a OS recebe produto → livre.
        return { editavel: true, motivo: null, pedidoId: null };
      }

      const faturado = pedidos.find(p =>
        p.status_fat_os === 'F' || (p.id_saida && p.id_saida !== '0' && p.id_saida !== '')
      );
      if (faturado) {
        return {
          editavel: false,
          motivo: `O pedido de venda ${faturado.id} desta OS já foi faturado pelo financeiro. ` +
                  `Para alterar os produtos é preciso cancelar a venda no painel do IXC.`,
          pedidoId: faturado.id,
        };
      }
      return { editavel: true, motivo: null, pedidoId: pedidos[0].id };
    } catch (error) {
      console.warn(`⚠️ Não foi possível checar o pedido da OS ${osIdExterno}:`, error.message);
      return { editavel: true, motivo: null, pedidoId: null };
    }
  }

  /**
   * Lista os comodatos ATIVOS lançados nesta OS (pra reconciliar: o que já está
   * no IXC vs o que o técnico deixou na lista depois de editar).
   */
  async listarComodatosOS(osIdExterno) {
    try {
      const params = new URLSearchParams({
        qtype: 'movimento_produtos.id_oss_chamado',
        query: osIdExterno.toString(),
        oper: '=',
        page: '1',
        rp: '50',
        sortname: 'movimento_produtos.id',
        sortorder: 'desc',
        grid_param: JSON.stringify([{ TB: 'movimento_produtos.status_comodato', OP: '=', P: 'E' }]),
      });
      const response = await this.clientListar.post('/su_oss_mov_comodato_wiz', params.toString());
      return response.data?.registros || [];
    } catch (error) {
      console.error(`❌ Erro ao listar comodatos da OS ${osIdExterno}:`, error.message);
      return [];
    }
  }

  async criarRequisicaoMaterial(dados) {
      try {
        console.log(`📋 Criando requisição de material no IXC...`);
        const payload = {
          data:                    this.formatarDataIXC(new Date()),
          id_filial:               dados.id_filial || '1',
          status:                  'A',
          observacao:              dados.observacao || 'Requisição de EPI via SeeNet',
          id_colaborador:          dados.id_colaborador,
          id_funcionario:          dados.id_colaborador,
          id_solicitante:          dados.id_colaborador,
          id_tecnico:              dados.id_colaborador,
          id_almoxarifado_destino: dados.id_almoxarifado,
          id_almox_destino:        dados.id_almoxarifado,
          id_almoxarifado:         dados.id_almoxarifado,
          id_almox:                dados.id_almoxarifado,
          id_almoxarifado_saida:   dados.id_almoxarifado,
        };
        const response = await this.clientAlterar.post('/requisicao_material', payload);
        if (response.data?.type === 'error') throw new Error(response.data.message);
        console.log(`✅ Requisição IXC criada - ID: ${response.data.id}`);
        return { id: response.data.id, raw: response.data };
      } catch (error) {
        console.error('❌ Erro ao criar requisição de material:', error.message);
        throw error;
      }
    }

    async adicionarItemRequisicaoMaterial(requisicaoId, item) {
      try {
        const payload = {
          id_requisicao:          requisicaoId.toString(),
          id_requisicao_material: requisicaoId.toString(),
          id_produto:             item.id_produto.toString(),
          produto:                item.id_produto.toString(),
          quantidade:             item.quantidade.toString(),
          qtde:                   item.quantidade.toString(),
          qtde_solicitada:        item.quantidade.toString(),
        };
        const response = await this.clientAlterar.post('/requisicao_material_item', payload);
        if (response.data?.type === 'error') throw new Error(response.data.message);

        // qtde_saldo na resposta CONFIRMA que o estoque foi descontado
        const saldo = response.data?.atualiza_campos?.find(c => c.campo === 'qtde_saldo')?.valor;
        console.log(`✅ Item ${item.id_produto} descontado — saldo restante: ${saldo ?? 'N/A'}`);
        return { id: response.data.id, qtde_saldo: saldo };
      } catch (error) {
        console.error(`❌ Erro ao adicionar item ${item.id_produto}:`, error.message);
        throw error;
      }
    }

    async buscarSaldoProduto(almoxarifadoId, produtoId) {
      try {
        const saldos = await this.buscarSaldoAlmoxarifado(almoxarifadoId);
        const item = saldos.find(s => s.id_produto === produtoId.toString());
        return parseFloat(item?.saldo || '0');
      } catch (_) { return 0; }
    }

async adicionarProdutoEstruturaOS(dados) {
  try {
    console.log(`📦 Adicionando produto (estrutura) à OS ${dados.id_oss_chamado} no IXC...`);
    const response = await this.clientAlterar.post('/su_oss_mov_produto_estrutura_consumo', dados);
    if (response.data?.type === 'error') {
      throw new Error(response.data.message || 'Erro ao adicionar produto estrutura');
    }
    console.log(`✅ Produto (estrutura) adicionado com sucesso`);
    return response.data;
  } catch (error) {
    console.error('❌ Erro ao adicionar produto estrutura à OS no IXC:', error.message);
    throw error;
  }
}

    async buscarAssunto(assuntoId) {
      try {
        const params = new URLSearchParams({
          qtype: 'su_oss_assunto.id',
          query: assuntoId.toString(),
          oper: '=',
          page: '1',
          rp: '1'
        });
        const response = await this.clientListar.post('/su_oss_assunto', params.toString());

        console.log(`   🔎 Resposta assunto ${assuntoId}:`, JSON.stringify(response.data.registros?.[0]?.assunto));

        return response.data.registros?.[0]?.assunto || null;
      } catch (error) {
        console.error(`❌ Erro ao buscar assunto ${assuntoId}:`, error.message);
        return null;
      }
    }
    async adicionarComodatoOS(dados) {
      try {
        console.log(`📦 Adicionando comodato à OS ${dados.id_oss_chamado} no IXC...`);

        const response = await this.clientAlterar.post('/su_oss_mov_comodato_wiz', dados);

        if (response.data?.type === 'error') {
          throw new Error(response.data.message || 'Erro ao adicionar comodato');
        }

        console.log(`✅ Comodato adicionado com sucesso`);
        return response.data;
      } catch (error) {
        console.error('❌ Erro ao adicionar comodato à OS no IXC:', error.message);
        throw error;
      }
    }
    /**
     * Devolve um comodato ativo pro almoxarifado de destino.
     * Endpoint informado pelo suporte IXC (Ariane, 10/jul) — não documentado
     * nas rotas padrão. Requer que o token tenha acesso liberado ao almoxarifado
     * de destino (config feita no painel: Webservice → Almoxarifados).
     */
    async devolverComodato(idMovimentoComodato, idAlmoxDestino) {
      try {
        console.log(`↩️ Devolvendo comodato (mov ${idMovimentoComodato}) para almox ${idAlmoxDestino}...`);

        const response = await this.clientAlterar.post('/baixar_comodato_23069', {
          id: idMovimentoComodato.toString(),
          id_almox: idAlmoxDestino.toString(),
          id_almox_label: '',
          id_filial_baixa: '',
          id_filial_baixa_label: '',
        });

        if (response.data?.type === 'error') {
          throw new Error(response.data.message || 'Erro ao devolver comodato');
        }

        console.log(`✅ Comodato devolvido com sucesso`);
        return response.data;
      } catch (error) {
        console.error('❌ Erro ao devolver comodato no IXC:', error.message);
        throw error;
      }
    }

    /**
     * 🧹 Limpar MAC do login (botão "Limpar MAC" do IXC). Libera o MAC gravado
     * no login pra o cliente reconectar com outro equipamento. Endpoint de botão
     * do IXC: POST /radusuarios_25452 com { get_id: <id do login> }.
     */
    async limparMac(idLogin) {
      try {
        if (!idLogin || idLogin === '0') {
          throw new Error('id_login ausente — não dá pra limpar o MAC');
        }
        console.log(`🧹 Limpando MAC do login ${idLogin}...`);
        const response = await this.clientAlterar.post('/radusuarios_25452', {
          get_id: idLogin.toString(),
        });
        if (response.data?.type === 'error') {
          throw new Error(response.data.message || 'Erro ao limpar MAC');
        }
        console.log(`✅ MAC do login ${idLogin} limpo`);
        return response.data;
      } catch (error) {
        console.error('❌ Erro ao limpar MAC no IXC:', error.message);
        throw error;
      }
    }

    /**
     * Lista comodatos ATIVOS (status_comodato='E') de um login — usado para
     * detectar, ao adicionar patrimônio numa OS, se o contrato do cliente já
     * tem um equipamento em comodato (e oferecer devolução antes de adicionar novo).
     */
    async buscarComodatosAtivosPorLogin(idLogin) {
      try {
        if (!idLogin || idLogin === '0') return [];
        const params = new URLSearchParams({
          qtype: 'movimento_produtos.id_login',
          query: idLogin.toString(),
          oper: '=',
          page: '1',
          rp: '20',
          sortname: 'movimento_produtos.id',
          sortorder: 'desc',
          grid_param: JSON.stringify([{ TB: 'movimento_produtos.status_comodato', OP: '=', P: 'E' }]),
        });
        const response = await this.clientListar.post('/su_oss_mov_comodato_wiz', params.toString());
        return response.data?.registros || [];
      } catch (error) {
        console.error('❌ Erro ao buscar comodatos ativos por login:', error.message);
        return [];
      }
    }

    async buscarMensagensOS(osId) {
      try {
        const params = new URLSearchParams({
          qtype: 'su_oss_chamado_mensagem.id_chamado',
          query: osId.toString(),
          oper: '=',
          page: '1',
          rp: '100',
          sortname: 'su_oss_chamado_mensagem.id',
          sortorder: 'asc'
        });
        const response = await this.clientListar.post(
          '/su_oss_chamado_mensagem', params.toString()
        );
        return response.data?.registros || [];
      } catch (error) {
        console.error(`❌ Erro ao buscar mensagens OS ${osId}:`, error.message);
        return [];
      }
    }
}


module.exports = IXCService;
