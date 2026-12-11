const { db } = require('../config/database');
const notificationService = require('./NotificationService');
const IXCService = require('./IXCService');

class SincronizadorIXC {
  constructor() {
    this.intervalo = 120000;
    this.sincronizacaoAtiva = false;
    this.intervalId = null;
    this.cacheClientes = new Map();
    this.cacheAssuntos = new Map();
    this.cacheFibra = new Map(); // login → dados de fibra (Caixa FTTH / Porta FTTH)
    this.cacheLogin = new Map(); // id_login → { login, senha, id_contrato, endereco... }
    this.cacheCidade = new Map(); // id_cidade → { nome, uf } (cidade não muda)
    this.cacheContrato = new Map(); // id_contrato → { plano, endereco... } (25/set)

    // 🔒 Status do CONTRATO e do ACESSO (ativo / bloqueio automático / ...).
    // ⚠️ NÃO usa o `cacheContrato` acima de propósito: aquele é PERMANENTE (plano
    // e endereço quase não mudam), mas o status muda todo dia — o cliente paga e
    // desbloqueia. Aqui a validade é curta; passou disso, consulta de novo.
    this.cacheStatusContrato = new Map(); // id_contrato → { statusContrato, statusAcesso, em }
    this.statusContratoValidadeMs = 30 * 60 * 1000;
    // Teto de consultas de status por ciclo: o recheque roda em OS que JÁ estavam
    // enriquecidas (que antes não tocavam o IXC). O teto impede um ciclo de virar
    // um monte de chamadas; o que sobrar entra no ciclo seguinte.
    this.maxConsultasStatusPorCiclo = 20;
    this._consultasStatusCiclo = 0;
    // id_caixa_ftth → { id, nome } — nome de caixa não muda, e a MESMA caixa
    // atende dezenas de clientes; por isso este cache NÃO é limpo por ciclo
    // (igual cacheCidade): 1 consulta serve pro bairro inteiro.
    this.cacheCaixa = new Map();
    // 🗑️ OS APAGADA no IXC: some da listagem E o `buscarDetalhesOS` não acha.
    // Não dá pra cancelar na primeira ausência — instabilidade do IXC devolve
    // "não encontrada" do mesmo jeito, e cancelar OS boa seria grave. Então
    // conta ciclos SEGUIDOS e só cancela depois de `ciclosParaCancelarSumida`.
    // Fica na memória de propósito: reiniciou o servidor, a contagem zera
    // (erra pro lado seguro). Achou a OS de novo → zera.
    // Caso real (3/ago): 3 OS apagadas no IXC ficaram presas em "Em campo",
    // uma delas desde 29/mai, gerando erro em TODO ciclo e sem forma de sair.
    this._osSumidaContagem = new Map(); // "tenant:id_externo" → ciclos seguidos sem achar
    this.ciclosParaCancelarSumida = 5;  // ~10 min com o ciclo de 2min

    // Teto de OS processadas por técnico a cada ciclo (protege a transação de
    // ficar longa demais). Subiu de 10 → 40 em 31/jul: o Danilo tinha 28 OS
    // abertas e o teto de 10 deixava 18 de fora. Ver [_priorizarNaoSincronizadas],
    // que garante que as OS NOVAS entrem primeiro mesmo se alguém passar de 40.
    this.maxOSsPorSync = 40;

    // ⚡ Sync SOB DEMANDA (técnico abriu/atualizou a lista) — throttle por técnico
    // pra não martelar o IXC se ficar batendo "atualizar".
    this._ultimoSyncTecnico = new Map(); // "tenant:usuario" → timestamp
    this.throttleTecnicoMs = 20000; // no máx 1 sync on-demand a cada 20s por técnico

    // ✅ Circuit breaker — para de tentar quando IXC está fora
    this.falhasConsecutivas = new Map(); // tenant_id → { count, pausadoAte }
    this.maxFalhas = 3;
    this.pausaDuracao = 10 * 60 * 1000; // 10 minutos

    // 🚨 Desistir cedo quando o IXC está FORA (incidente de 17/set).
    //
    // O circuit breaker acima existia mas NUNCA abria: o catch de cada técnico
    // engolia o erro ("erro por técnico não abre o circuit breaker"), então com
    // o IXC caído o ciclo percorria os 38 técnicos inteiros, cada chamada
    // esperando o timeout. Resultado: transação aberta por horas, mutex travado
    // (`⏭️` infinito) e o pool do banco estourado — o app inteiro parou de
    // logar, não só o sync.
    //
    // Agora N técnicos SEGUIDOS falhando por INDISPONIBILIDADE (timeout/5xx/
    // conexão) abortam a empresa na hora, o que aciona o circuit breaker de
    // verdade e dá 10min de descanso. Erro de DADOS de um técnico específico
    // não conta — só quebra de comunicação.
    this.maxFalhasIxcSeguidas = 3;

    // Teto de tempo do ciclo. Protege o caso "IXC responde, mas devagar demais"
    // — que não conta como falha e mesmo assim seguraria a transação. O ciclo
    // normal leva ~31s; 4min é 2x o intervalo, folga grande sem virar horas.
    this.tempoMaxEmpresaMs = 4 * 60 * 1000;
  }

  // ── Circuit Breaker ──────────────────────────────────────────

  _circuitAberto(tenantId) {
    const estado = this.falhasConsecutivas.get(tenantId);
    if (!estado) return false;

    if (estado.pausadoAte && Date.now() < estado.pausadoAte) {
      const restante = Math.ceil((estado.pausadoAte - Date.now()) / 60000);
      console.log(`⚡ [CB] Tenant ${tenantId} pausado — retomando em ${restante}min`);
      return true;
    }

    // Passou o tempo de pausa — resetar
    if (estado.pausadoAte && Date.now() >= estado.pausadoAte) {
      this.falhasConsecutivas.delete(tenantId);
      console.log(`✅ [CB] Circuit breaker FECHADO para tenant ${tenantId} — tentando novamente`);
    }

    return false;
  }

  /**
   * O erro é "IXC fora do ar" ou é problema de dados daquele técnico/OS?
   *
   * Só indisponibilidade deve abortar o ciclo inteiro. Um erro de dados de UM
   * técnico não pode impedir os outros 37 de sincronizar — foi por isso que o
   * catch por técnico existe.
   *
   * O que a queda de 17/set produziu: `timeout of 60000ms exceeded`,
   * `status code 502` e `status code 530` (Cloudflare: origem inacessível).
   */
  static _ixcIndisponivel(error) {
    if (!error) return false;

    // axios: timeout de request e erros de socket vêm em `code`
    const code = error.code || '';
    if (['ECONNABORTED', 'ETIMEDOUT', 'ECONNRESET', 'ECONNREFUSED',
         'ENOTFOUND', 'EAI_AGAIN', 'EHOSTUNREACH', 'EPIPE'].includes(code)) {
      return true;
    }

    // 5xx = problema do servidor/borda, não da nossa consulta.
    // (4xx fica de FORA: 401/403 é credencial, 400 é consulta errada — repetir
    // ou abortar não muda nada, e abortar esconderia o erro real.)
    const status = error.response?.status;
    if (typeof status === 'number' && status >= 500) return true;

    const msg = String(error.message || '').toLowerCase();
    return msg.includes('timeout') || msg.includes('socket hang up') ||
           msg.includes('network error');
  }

  _registrarFalha(tenantId, empresaNome) {
    const estado = this.falhasConsecutivas.get(tenantId) || { count: 0, pausadoAte: null };
    estado.count++;

    if (estado.count >= this.maxFalhas) {
      estado.pausadoAte = Date.now() + this.pausaDuracao;
      console.log(`⚡ [CB] Circuit breaker ABERTO — ${empresaNome} (${estado.count} falhas consecutivas)`);
      console.log(`   🕐 Próxima tentativa em 10 minutos`);

      // Notificar admin sobre IXC fora
      this._notificarCircuitAberto(tenantId, empresaNome).catch(() => {});
    }

    this.falhasConsecutivas.set(tenantId, estado);
  }

  _registrarSucesso(tenantId) {
    if (this.falhasConsecutivas.has(tenantId)) {
      const anterior = this.falhasConsecutivas.get(tenantId);
      if (anterior.count > 0) {
        console.log(`✅ [CB] IXC respondendo novamente para tenant ${tenantId}`);
      }
      this.falhasConsecutivas.delete(tenantId);
    }
  }

  async _notificarCircuitAberto(tenantId, empresaNome) {
    try {
      const admins = await db('usuarios')
        .where('tenant_id', tenantId)
        .where('tipo_usuario', 'administrador')
        .where('ativo', true)
        .select('id');

      for (const admin of admins) {
        await notificationService.enviarParaUsuario(
          db,
          admin.id,
          '⚡ Sincronização IXC pausada',
          `A conexão com o IXC de ${empresaNome} falhou 3 vezes. Sincronização pausada por 10 minutos.`,
          { tipo: 'circuit_breaker', route: '/admin/dashboard' }
        );
      }
    } catch (e) {
      // Não bloqueia
    }
  }

  // ── Ciclo principal ──────────────────────────────────────────

  iniciar() {
    if (this.sincronizacaoAtiva) {
      console.log('⚠️ Sincronização já está ativa');
      return;
    }

    console.log('🚀 Iniciando sincronização automática com IXC...');
    console.log(`⏱️ Intervalo: ${this.intervalo / 1000} segundos`);
    console.log(`📊 Máximo: ${this.maxOSsPorSync} OSs por ciclo`);

    this.sincronizacaoAtiva = true;
    // Expõe a instância ativa pro sync sob demanda (buscarMinhasOSs) reusar a
    // MESMA instância (mesmos caches, circuit breaker e mutex _cicloRodando).
    SincronizadorIXC._instanciaAtiva = this;
    this.sincronizarTodasEmpresas();

    this.intervalId = setInterval(() => {
      this.sincronizarTodasEmpresas();
    }, this.intervalo);
  }

  parar() {
    if (!this.sincronizacaoAtiva) {
      console.log('⚠️ Sincronização não está ativa');
      return;
    }

    console.log('🛑 Parando sincronização automática...');
    clearInterval(this.intervalId);
    this.sincronizacaoAtiva = false;
    this.cacheClientes.clear();
    this.cacheAssuntos.clear();
    this.falhasConsecutivas.clear();
  }

  async sincronizarTodasEmpresas() {
    // 🔒 Evita ciclos sobrepostos: se o ciclo anterior ainda está rodando (IXC
    // lento, demorou mais que o intervalo de 2min), pula este disparo em vez de
    // empilhar dois ciclos ao mesmo tempo.
    if (this._cicloRodando) {
      console.log('⏭️ Sincronização anterior ainda em andamento — pulando este ciclo');
      return;
    }
    this._cicloRodando = true;
    const inicioCiclo = Date.now();
    this._recusasOnDemand = 0;
    this._consultasStatusCiclo = 0;
    if (this.cacheStatusContrato.size > 5000) this.cacheStatusContrato.clear(); // não cresce pra sempre
    try {
      console.log('\n🔄 === INICIANDO CICLO DE SINCRONIZAÇÃO ===');
      console.log(`⏰ ${new Date().toLocaleString('pt-BR')}`);

      const integracoes = await db('integracao_ixc as i')
        .join('tenants as t', 't.id', 'i.tenant_id')
        .where('i.ativo', true)
        .select(
          'i.id', 'i.tenant_id', 'i.url_api', 'i.token_api',
          'i.ultima_sincronizacao', 't.nome as empresa_nome', 't.codigo as codigo_empresa'
        );

      console.log(`📋 ${integracoes.length} empresa(s) com integração ativa`);

      for (const integracao of integracoes) {
        await this.sincronizarEmpresa(integracao);
      }

      this.cacheClientes.clear();
      this.cacheFibra.clear();
      this.cacheLogin.clear();

      // 🛣️ Retenção da trilha GPS: apaga pontos com +7 dias (barato — indexado
      // por criado_em; na maioria dos ciclos deleta 0 linhas).
      try {
        await db('localizacao_trilha')
          .where('criado_em', '<', db.raw("NOW() - INTERVAL '7 days'"))
          .del();
      } catch (_) { /* tabela pode ainda não existir no 1º boot */ }

      // ⏱️ A DURAÇÃO do ciclo importa: enquanto ele roda, o sync sob demanda
      // (o "atualizar" do técnico) é recusado pelo MESMO mutex. Um ciclo de
      // vários minutos faz a OS nova demorar muito mais que os 2min do
      // intervalo — foi a queixa de 3/ago ("demorou uns 20 minutos").
      const segsCiclo = (Date.now() - inicioCiclo) / 1000;
      const recusas = this._recusasOnDemand || 0;
      const aviso = segsCiclo > this.intervalo / 1000
        ? ` ⚠️ MAIOR que o intervalo de ${this.intervalo / 1000}s — o app fica sem atualizar nesse meio tempo`
        : '';
      console.log(`✅ Ciclo concluído em ${segsCiclo.toFixed(1)}s${aviso}` +
        (recusas > 0 ? ` — ${recusas} atualização(ões) do app recusada(s) por ciclo ocupado` : '') + '\n');
    } catch (error) {
      console.error('❌ Erro no ciclo de sincronização:', error.message);
    } finally {
      this._cicloRodando = false;
    }
  }

  async sincronizarEmpresa(integracao) {
    // ✅ Circuit breaker — pular se IXC estiver fora
    if (this._circuitAberto(integracao.tenant_id)) return;

    const trx = await db.transaction();

    try {
      console.log(`\n📡 Sincronizando: ${integracao.empresa_nome}`);

      const ixc = new IXCService(integracao.url_api, integracao.token_api);

      const mapeamentos = await trx('mapeamento_tecnicos_ixc as m')
        .join('usuarios as u', 'u.id', 'm.usuario_id')
        .where('m.tenant_id', integracao.tenant_id)
        .where('m.ativo', true)
        .select(
          'm.usuario_id', 'm.tecnico_ixc_id', 'm.tecnico_ixc_nome',
          'u.nome as tecnico_seenet_nome'
        );

      console.log(`👷 ${mapeamentos.length} técnico(s) mapeado(s)`);

      if (mapeamentos.length === 0) {
        console.log('⚠️ Nenhum técnico mapeado, pulando sincronização');
        await trx.commit();
        return;
      }

      let totalOSsSincronizadas = 0;
      let falhasIxcSeguidas = 0;
      const prazoEmpresa = Date.now() + this.tempoMaxEmpresaMs;

      for (const mapeamento of mapeamentos) {
        // Estourou o teto de tempo? Aborta e deixa o próximo ciclo continuar.
        // Melhor perder um ciclo do que segurar a transação (e o mutex) aberta.
        if (Date.now() > prazoEmpresa) {
          throw new Error(
            `Ciclo passou de ${this.tempoMaxEmpresaMs / 1000}s (IXC lento) — ` +
            `abortado em ${totalOSsSincronizadas} OS(s); o próximo ciclo retoma`
          );
        }

        try {
          const ossIXC = await ixc.buscarOSs({ tecnicoId: mapeamento.tecnico_ixc_id });
          falhasIxcSeguidas = 0; // respondeu → o IXC está de pé

          // Só loga técnicos COM OS — antes eram 3 linhas × 33 técnicos × ciclo
          // de 2min (a maioria "0 OS"), o que afogava o log do Railway.
          if (ossIXC.length > 0) {
            console.log(`   📋 ${mapeamento.tecnico_seenet_nome}: ${ossIXC.length} OS(s) abertas no IXC`);
          }

          const idsExternosIXC = ossIXC.map(os => os.id.toString());
          const ossParaProcessar =
            await this._priorizarNaoSincronizadas(trx, integracao.tenant_id, ossIXC, idsExternosIXC);

          // Placar por técnico: sem isso, uma OS que o IXC devolve mas que NÃO
          // vira linha no banco some sem deixar rastro no log — foi exatamente
          // o que impediu de explicar a OS 291507 (3/ago). Se o total do IXC
          // não fecha com o que foi criado/atualizado/inalterado, o aviso sai.
          const placar = { criada: 0, atualizada: 0, inalterada: 0, erro: 0, ignorada: 0 };
          for (const osIXC of ossParaProcessar) {
            const r = await this.sincronizarOS(trx, integracao.tenant_id, mapeamento.usuario_id, osIXC, ixc);
            if (placar[r] !== undefined) placar[r]++;
            totalOSsSincronizadas++;
          }
          if (placar.erro > 0 || placar.ignorada > 0) {
            console.warn(`   ⚠️ ${mapeamento.tecnico_seenet_nome}: ${ossParaProcessar.length} OS processada(s) → ` +
              `${placar.criada} criada(s), ${placar.atualizada} atualizada(s), ` +
              `${placar.inalterada} inalterada(s), ${placar.erro} ERRO(S), ${placar.ignorada} ignorada(s)`);
          } else if (placar.criada > 0) {
            console.log(`   📊 ${mapeamento.tecnico_seenet_nome}: ${placar.criada} criada(s), ` +
              `${placar.atualizada} atualizada(s), ${placar.inalterada} inalterada(s)`);
          }

          // 🔒 SÓ cancela se o IXC retornou ALGUMA OS. Lista vazia pode ser
          // instabilidade do IXC (buscarOSs engole o erro e devolve []), e cancelar
          // tudo nesse caso apagaria OSs reais. Na dúvida, não cancela nada.
          if (idsExternosIXC.length > 0) {
            const ossCanceladas = await trx('ordem_servico')
              .where('tenant_id', integracao.tenant_id)
              .where('tecnico_id', mapeamento.usuario_id)
              .where('origem', 'IXC')
              .whereIn('status', ['pendente'])
              .whereNotIn('id_externo', idsExternosIXC)
              .update({ status: 'cancelada', data_atualizacao: db.fn.now() });

            if (ossCanceladas > 0) {
              console.log(`   🗑️ ${ossCanceladas} OS(s) cancelada(s)`);
            }
          }

          {
            // 🔄 OSs em_execucao/em_deslocamento que SUMIRAM da lista de abertas
            // provavelmente foram finalizadas/canceladas MANUALMENTE no IXC
            // (buscarOSs exclui status F e C). Sem isso, elas travam pra sempre
            // em "em campo" no app. Confere o status REAL de cada uma e só
            // sincroniza se o IXC confirmar F (concluída) ou C (cancelada) —
            // OS que o técnico está de fato executando continua na lista aberta
            // do IXC, então nem entra aqui.
            // ⚠️ INCLUI 'reaberta': OS reaberta no IXC que depois é finalizada ou
            // reatribuída SUMIA da lista de abertas mas ficava presa no app pra
            // sempre — o status 'reaberta' (criado na feature de reabertura) não
            // estava aqui. Foi o bug do "David com OSs que não são dele".
            //
            // ⚠️ RODA MESMO COM A LISTA DE ABERTAS VAZIA (antes estava dentro do
            // `if (idsExternosIXC.length > 0)`): quando o técnico finaliza a
            // ÚLTIMA OS do dia, ele fica com ZERO OS abertas no IXC — e era
            // justamente aí que a autocorreção não rodava, deixando a OS presa
            // no app pra sempre. É seguro rodar sempre porque cada OS é
            // conferida INDIVIDUALMENTE no IXC (`buscarDetalhesOS`) e só muda
            // se o IXC confirmar; se o IXC estiver fora do ar, não mexe em nada.
            // (O cancelamento em massa acima continua exigindo lista não-vazia,
            // porque aquele age sem conferir OS por OS.)
            const ossTravadas = await trx('ordem_servico')
              .where('tenant_id', integracao.tenant_id)
              .where('tecnico_id', mapeamento.usuario_id)
              .where('origem', 'IXC')
              // ⚠️ `reagendada` PRECISA estar aqui (achado 25/set).
              //
              // Ela era um buraco negro: OS marcada como reagendada vira RAG no
              // IXC, e RAG não está no filtro do `buscarOSs` (A/AG/EA/EX/EN) —
              // então ela nunca mais volta na lista. Ficando também de fora
              // DAQUI, nada no sistema voltava a olhar pra ela: quando o IXC
              // fechava (F), o SeeNet nunca ficava sabendo.
              //
              // Resultado medido: 22 OS do Márcio presas em `reagendada`, a mais
              // antiga de 14/ago — uma delas (296482) finalizada no IXC e ainda
              // aparecendo aqui. Incluir o status resolve todas de uma vez,
              // porque este bloco confere cada OS INDIVIDUALMENTE no IXC e só
              // mexe se o IXC confirmar F/C/RAG.
              //
              // 📌 LIÇÃO (é a 2ª vez): status novo de OS exige revisar TODAS as
              // queries do Sincronizador. Aconteceu igual com `reaberta` em 13/ago.
              .whereIn('status',
                ['pendente', 'reaberta', 'reagendada', 'em_execucao', 'em_deslocamento'])
              .whereNotNull('id_externo')
              .whereNotIn('id_externo', idsExternosIXC)
              .select('id', 'id_externo', 'numero_os', 'status');

            for (const osTravada of ossTravadas) {
              try {
                const chaveSumida = `${integracao.tenant_id}:${osTravada.id_externo}`;
                const osReal = await ixc.buscarDetalhesOS(osTravada.id_externo);

                if (!osReal) {
                  // Pode ser OS apagada no IXC OU instabilidade momentânea.
                  // Só cancela depois de N ciclos SEGUIDOS sem achar.
                  const vezes = (this._osSumidaContagem.get(chaveSumida) || 0) + 1;
                  this._osSumidaContagem.set(chaveSumida, vezes);
                  if (vezes >= this.ciclosParaCancelarSumida) {
                    await trx('ordem_servico').where('id', osTravada.id)
                      .update({ status: 'cancelada', data_atualizacao: db.fn.now() });
                    this._osSumidaContagem.delete(chaveSumida);
                    console.warn(`   🗑️ OS ${osTravada.numero_os} cancelada: sumiu do IXC em ` +
                      `${vezes} ciclos seguidos (apagada lá) — estava presa em "${osTravada.status || 'aberta'}"`);
                  } else {
                    console.log(`   ⏳ OS ${osTravada.numero_os} não encontrada no IXC ` +
                      `(${vezes}/${this.ciclosParaCancelarSumida} — cancela se persistir)`);
                  }
                  continue;
                }

                // Achou → zera a contagem (foi instabilidade, não exclusão).
                this._osSumidaContagem.delete(chaveSumida);

                let novoStatus = null;
                if (osReal.status === 'F') novoStatus = 'concluida';
                else if (osReal.status === 'C') novoStatus = 'cancelada';
                else if (osReal.status === 'RAG') novoStatus = 'reagendada'; // "Necessário reagendar" no IXC
                // Ainda ABERTA no IXC, mas o dono agora é OUTRO técnico
                // (reatribuída) → tira da lista deste; o novo dono recebe pela
                // própria sync. Sem isso, ficava presa em "em campo".
                else if (osReal.id_tecnico &&
                         String(osReal.id_tecnico) !== String(mapeamento.tecnico_ixc_id)) {
                  novoStatus = 'cancelada';
                }
                if (novoStatus) {
                  const upd = { status: novoStatus, data_atualizacao: db.fn.now() };
                  if (novoStatus === 'concluida') upd.data_conclusao = db.fn.now();
                  await trx('ordem_servico').where('id', osTravada.id).update(upd);
                  console.log(`   🔄 OS ${osTravada.numero_os} → ${novoStatus} (mudou no IXC)`);
                  // 📣 Fechada direto no IXC → avisa o LZR (fila; roda em savepoint, não derruba o ciclo)
                  if (novoStatus === 'concluida') {
                    await require('./LzrWebhookService').registrar(trx, {
                      osId: osTravada.id, tenantId: integracao.tenant_id, origem: 'ixc',
                    });
                  }
                }
              } catch (e) {
                // erro ao consultar o IXC → não mexe nessa OS
              }
            }
          }

        } catch (error) {
          console.error(`   ❌ Erro ao sincronizar técnico ${mapeamento.tecnico_seenet_nome}:`, error.message);

          // Erro de DADOS de um técnico continua isolado (os outros seguem).
          // Mas INDISPONIBILIDADE do IXC repetida significa que insistir nos
          // demais só queima tempo com a transação aberta — aborta a empresa,
          // o que aciona o circuit breaker e pausa 10min.
          if (SincronizadorIXC._ixcIndisponivel(error)) {
            falhasIxcSeguidas++;
            if (falhasIxcSeguidas >= this.maxFalhasIxcSeguidas) {
              throw new Error(
                `IXC indisponível: ${falhasIxcSeguidas} técnicos seguidos falharam ` +
                `(último: ${error.message}). Abortando o ciclo em vez de percorrer ` +
                `os ${mapeamentos.length} técnicos com o IXC fora.`
              );
            }
          } else {
            falhasIxcSeguidas = 0; // erro de dados não conta pro circuit breaker
          }
        }
      }

      await trx('integracao_ixc')
        .where('id', integracao.id)
        .update({ ultima_sincronizacao: db.fn.now() });

      await trx.commit();

      // ✅ Registrar sucesso — fecha o circuit breaker se estava contando falhas
      this._registrarSucesso(integracao.tenant_id);

      console.log(`✅ Total: ${totalOSsSincronizadas} OS(s) sincronizada(s)`);

    } catch (error) {
      await trx.rollback();
      console.error(`❌ Erro ao sincronizar empresa ${integracao.empresa_nome}:`, error.message);

      // ✅ Registrar falha — pode abrir o circuit breaker
      this._registrarFalha(integracao.tenant_id, integracao.empresa_nome);
    }
  }

  /**
   * ⚡ Sincroniza SÓ um técnico, na hora (chamado quando o técnico abre/atualiza
   * a lista de OS). Faz a OS nova do IXC aparecer sem esperar o ciclo de 2min.
   *
   * Seguro por design:
   *  - throttle por técnico (não martela o IXC);
   *  - respeita o circuit breaker (IXC fora → nem tenta);
   *  - usa o MESMO mutex `_cicloRodando` do ciclo de fundo → NUNCA rodam juntos,
   *    logo sem corrida/duplicata/deadlock (mesma garantia de hoje);
   *  - só INSERE/ATUALIZA OS (via sincronizarOS). NÃO cancela nem mexe em OS
   *    "travada"/sumida — isso continua exclusivo do ciclo de fundo (conservador).
   *  - qualquer falha é engolida: a busca no banco segue normal.
   *
   * Retorna { ok, motivo? } — o chamador não precisa usar o retorno.
   */
  async sincronizarTecnicoAgora(tenantId, usuarioId) {
    const chave = `${tenantId}:${usuarioId}`;

    // Throttle: no máx 1 sync on-demand a cada throttleTecnicoMs por técnico
    const agora = Date.now();
    const ultima = this._ultimoSyncTecnico.get(chave) || 0;
    if (agora - ultima < this.throttleTecnicoMs) return { ok: false, motivo: 'throttle' };

    // Circuit breaker: IXC fora → não tenta (o ciclo de fundo cuida quando voltar)
    if (this._circuitAberto(tenantId)) return { ok: false, motivo: 'circuit' };

    // Mutex único: se QUALQUER sync está rodando (ciclo de fundo ou outro
    // on-demand), desiste — os dados vêm do banco e o ciclo cobre logo.
    // check + set SEM await entre eles = atômico no event loop (sem corrida).
    if (this._cicloRodando) {
      // Contado (e reportado no fim do ciclo) em vez de logado aqui: o app
      // consulta a lista o tempo todo e uma linha por recusa afogaria o log.
      this._recusasOnDemand = (this._recusasOnDemand || 0) + 1;
      return { ok: false, motivo: 'ocupado' };
    }
    this._cicloRodando = true;
    this._ultimoSyncTecnico.set(chave, agora);

    let empresaNome = `tenant ${tenantId}`;
    try {
      const integracao = await db('integracao_ixc as i')
        .join('tenants as t', 't.id', 'i.tenant_id')
        .where('i.tenant_id', tenantId).where('i.ativo', true)
        .select('i.url_api', 'i.token_api', 't.nome as empresa_nome')
        .first();
      if (!integracao) return { ok: false, motivo: 'sem_integracao' };
      empresaNome = integracao.empresa_nome || empresaNome;

      const mapeamento = await db('mapeamento_tecnicos_ixc')
        .where('tenant_id', tenantId).where('usuario_id', usuarioId).where('ativo', true)
        .first();
      if (!mapeamento) return { ok: false, motivo: 'sem_mapeamento' };

      const ixc = new IXCService(integracao.url_api, integracao.token_api);
      const ossIXC = await ixc.buscarOSs({ tecnicoId: mapeamento.tecnico_ixc_id });

      // Declarado FORA do try: é usado no return lá embaixo.
      let ossParaProcessar = [];
      const trx = await db.transaction();
      try {
        ossParaProcessar = await this._priorizarNaoSincronizadas(
          trx, tenantId, ossIXC, ossIXC.map(os => os.id.toString()));
        for (const osIXC of ossParaProcessar) {
          await this.sincronizarOS(trx, tenantId, usuarioId, osIXC, ixc);
        }
        await trx.commit();
      } catch (e) {
        await trx.rollback();
        throw e;
      }

      // Mesmos caches temporários que o ciclo de fundo limpa a cada volta.
      this.cacheClientes.clear();
      this.cacheFibra.clear();
      this.cacheLogin.clear();

      this._registrarSucesso(tenantId);
      return { ok: true, total: ossParaProcessar.length };
    } catch (error) {
      console.error(`⚡ [on-demand] Erro ao sincronizar técnico ${usuarioId}:`, error.message);
      this._registrarFalha(tenantId, empresaNome);
      return { ok: false, motivo: 'erro' };
    } finally {
      this._cicloRodando = false;
    }
  }

  /**
   * 🚨 Corrige a INANIÇÃO das OS novas (bug achado em 31/jul).
   *
   * O `buscarOSs` traz a lista do IXC em ordem CRESCENTE de id (mais antigas
   * primeiro) e o corte era um `slice(0, maxOSsPorSync)` seco. Resultado: para
   * um técnico com mais OS abertas do que o teto, o ciclo pegava SEMPRE as
   * mesmas mais antigas e as novas NUNCA eram criadas no SeeNet — não era
   * atraso, era permanente enquanto as antigas não fossem fechadas.
   * Caso real: técnico com 28 OS abertas, 23 paradas desde 20/jul; as 4
   * criadas depois simplesmente não existiam no app.
   *
   * Correção: as OS que ainda NÃO existem no SeeNet vão na FRENTE da fila —
   * são exatamente as que o técnico está esperando. O teto continua valendo
   * (a transação segue limitada), mas agora ele corta as já conhecidas, que
   * o técnico já enxerga, em vez das novas.
   */
  async _priorizarNaoSincronizadas(trx, tenantId, ossIXC, idsExternosIXC) {
    if (ossIXC.length <= this.maxOSsPorSync) return ossIXC;

    let jaNoSeenet = new Set();
    try {
      const existentes = await trx('ordem_servico')
        .where('tenant_id', tenantId)
        .where('origem', 'IXC')
        .whereIn('id_externo', idsExternosIXC)
        .pluck('id_externo');
      jaNoSeenet = new Set(existentes.map(String));
    } catch (e) {
      // Na dúvida mantém o comportamento antigo — nunca deixa o ciclo cair.
      console.warn('⚠️ Não consegui priorizar OS novas:', e.message);
      return ossIXC.slice(0, this.maxOSsPorSync);
    }

    const novas = ossIXC.filter(os => !jaNoSeenet.has(String(os.id)));
    const conhecidas = ossIXC.filter(os => jaNoSeenet.has(String(os.id)));
    if (novas.length > 0) {
      console.log(`   🆕 ${novas.length} OS ainda não estão no SeeNet — entram primeiro ` +
        `(${ossIXC.length} abertas, teto ${this.maxOSsPorSync}/ciclo)`);
    }
    return [...novas, ...conhecidas].slice(0, this.maxOSsPorSync);
  }

  /**
   * 🛡️ GUARDA DE ENDEREÇO — a rede de segurança que faltava.
   *
   * A própria OS (`su_oss_chamado.endereco`) traz o endereço JÁ RESOLVIDO pelo
   * IXC, com todas as regras dele aplicadas (padrão cliente, padrão contrato,
   * manual, ponta A/B/C...). Então, qualquer que seja a origem que a gente
   * escolha, o logradouro TEM que aparecer nesse texto. Se não aparecer,
   * escolhemos errado — não importa o motivo.
   *
   * Isso vale mais do que corrigir flag por flag: em 27/jul o problema era o
   * endereço do login sobrepondo o do cliente; em 29/jul achei que era a
   * cidade; em 4/ago era a flag "Padrão cliente". Cada correção tratava UM
   * sintoma. Esta guarda não depende de conhecer todas as regras do IXC —
   * confere o RESULTADO contra o que o próprio IXC diz.
   *
   * Medido em 4/ago contra as 102 OS abertas: 97 aprovadas, 5 reprovadas — e
   * as 5 estavam MESMO erradas (técnico ia pro lugar errado). Zero falso
   * positivo depois de ignorar tipo de logradouro (o IXC abrevia "AVENIDA"
   * como "AV" em um lugar e não em outro).
   */
  _enderecoConfere(escolhido, enderecoDaOS) {
    const norm = (s) => (s || '').toString().toUpperCase()
      .normalize('NFD').replace(/[̀-ͯ]/g, '')
      .replace(/[^A-Z0-9 ]/g, ' ').replace(/\s+/g, ' ').trim();

    // Tipo de logradouro e conectivos não distinguem endereço nenhum.
    const IGNORAR = new Set(['RUA', 'R', 'AVENIDA', 'AV', 'AVN', 'TRAVESSA', 'TV', 'TRV',
      'PRACA', 'PC', 'PCA', 'ALAMEDA', 'AL', 'RODOVIA', 'ROD', 'ESTRADA', 'EST', 'BECO',
      'LOTEAMENTO', 'LOT', 'POVOADO', 'POV', 'CONJUNTO', 'CJ', 'CONJ', 'VILA', 'QUADRA',
      'DE', 'DA', 'DO', 'DAS', 'DOS', 'E', 'SN']);

    const alvo = norm(escolhido).split(' ').filter(p => p && !IGNORAR.has(p));
    const texto = norm(enderecoDaOS);
    // Sem o que comparar → não bloqueia (nunca piora o que já funciona).
    if (alvo.length === 0 || !texto) return true;
    const achadas = alvo.filter(p => texto.includes(p)).length;
    return achadas / alvo.length >= 0.6;
  }

  /** Guarda no cache de validade curta o status que ACABOU de vir do IXC. */
  _guardarStatusContrato(idContrato, ct) {
    if (!idContrato || !ct) return null;
    const reg = {
      statusContrato: ct.statusContrato || '',
      statusAcesso: ct.statusAcesso || '',
      em: Date.now(),
    };
    this.cacheStatusContrato.set(String(idContrato), reg);
    return reg;
  }

  /**
   * Status atual do contrato (cache de 30 min). Devolve `null` quando não deu
   * pra obter (IXC fora, contrato sumiu, teto do ciclo) — quem chama então NÃO
   * mexe no que já tinha, em vez de apagar uma informação boa por causa de uma
   * falha passageira.
   */
  async _statusContratoAtual(ixcService, idContrato) {
    const id = String(idContrato);
    const c = this.cacheStatusContrato.get(id);
    if (c && Date.now() - c.em < this.statusContratoValidadeMs) return c;
    if (this._consultasStatusCiclo >= this.maxConsultasStatusPorCiclo) return null;
    this._consultasStatusCiclo++;
    const ct = await ixcService.buscarDadosContrato(id);
    return this._guardarStatusContrato(id, ct);
  }

  async sincronizarOS(trx, tenantId, tecnicoId, osIXC, ixcService) {
    try {
      if (!osIXC || !osIXC.id) {
        console.log('   ⚠️ OS do IXC sem dados, pulando');
        return 'ignorada';
      }

      const osExistente = await trx('ordem_servico')
        .where('tenant_id', tenantId)
        .where('id_externo', osIXC.id.toString())
        .first();

      // ⚡ Reaproveita o enriquecimento já feito (cliente/endereço/cidade/plano/
      // senha/login/fibra quase não mudam). Sem isso, CADA ciclo re-consultava o
      // IXC pra TODA OS de TODO técnico → sync lento e pesado (rate-limit), e o
      // "iniciar deslocamento"/abrir OS travavam (o sync sob demanda esperava tudo).
      // Só a 1ª sincronização de uma OS busca no IXC; depois copia do snapshot.
      let ixcAntigo = null;
      if (osExistente && osExistente.dados_ixc) {
        try {
          ixcAntigo = typeof osExistente.dados_ixc === 'string'
            ? JSON.parse(osExistente.dados_ixc) : osExistente.dados_ixc;
        } catch (_) {}
      }
      const jaEnriquecido = !!(ixcAntigo && ixcAntigo.sn_enriquecido);

      let clienteNome = osIXC.cliente_nome || 'Cliente não identificado';
      let clienteEndereco = osIXC.endereco || null;
      let clienteTelefone = osIXC.telefone || null;
      let clienteNumero = osIXC.numero || null;
      let clienteBairro = osIXC.bairro || null;
      // Campos extras do cliente pro card (injetados no dados_ixc mais abaixo).
      let clienteCidade = null;      // "Nome - UF" (cidade é ID no IXC)
      let clienteCep = null;
      let clienteReferencia = null;
      let clienteComplemento = null;
      let clienteApartamento = null;

      // Já enriquecido antes → copia os campos-base do cliente do snapshot (a
      // linha existente já tem nome/endereço/número/bairro/telefone corretos) e
      // NÃO consulta o IXC. Os campos sn_* / login / fibra vêm do ixcAntigo na injeção.
      if (jaEnriquecido) {
        clienteNome = osExistente.cliente_nome || clienteNome;
        clienteEndereco = osExistente.cliente_endereco || clienteEndereco;
        clienteNumero = osExistente.cliente_numero || clienteNumero;
        clienteBairro = osExistente.cliente_bairro || clienteBairro;
        clienteTelefone = osExistente.cliente_telefone || clienteTelefone;
      }

      // Busca o cliente (só na 1ª sincronização da OS). Precisa do registro
      // completo pro endereço detalhado (cidade/cep/referência/complemento/apartamento).
      if (!jaEnriquecido && osIXC.id_cliente && osIXC.id_cliente !== '0') {
        let clienteIXC = this.cacheClientes.get(osIXC.id_cliente);

        if (!clienteIXC) {
          try {
            clienteIXC = await ixcService.buscarCliente(osIXC.id_cliente);
            if (clienteIXC) this.cacheClientes.set(osIXC.id_cliente, clienteIXC);
          } catch (error) {
            console.error(`   ❌ Erro ao buscar cliente ${osIXC.id_cliente}:`, error.message);
          }
        }

        if (clienteIXC) {
          clienteNome = clienteIXC.razao || clienteNome;
          clienteEndereco = clienteIXC.endereco || clienteEndereco;
          clienteTelefone = clienteIXC.telefone_celular || clienteIXC.telefone || clienteTelefone;
          clienteNumero = clienteIXC.numero || clienteNumero;
          clienteBairro = clienteIXC.bairro || clienteBairro;
          clienteCep = clienteIXC.cep || null;
          clienteReferencia = clienteIXC.referencia || null;
          clienteComplemento = clienteIXC.complemento || null;
          clienteApartamento = clienteIXC.apartamento || null;

          // Cidade vem como ID → resolve nome + UF (cache permanente, cidade não muda).
          if (clienteIXC.cidade && clienteIXC.cidade !== '0') {
            let cid = this.cacheCidade.get(clienteIXC.cidade);
            if (cid === undefined) {
              cid = await ixcService.buscarCidade(clienteIXC.cidade);
              this.cacheCidade.set(clienteIXC.cidade, cid);
            }
            if (cid && cid.nome) {
              clienteCidade = cid.uf ? `${cid.nome} - ${cid.uf}` : cid.nome;
            }
          }
        }
      }

      const prioridadeMap = { 'A': 'alta', 'M': 'media', 'B': 'baixa', 'U': 'urgente', 'N': 'media' };
      const prioridade = prioridadeMap[osIXC.prioridade] || 'media';

      const statusMap = {
        'A': 'pendente', 'AG': 'pendente', 'EN': 'pendente', 'EA': 'em_execucao',
        'E': 'em_execucao', 'EX': 'em_execucao', 'F': 'concluida', 'C': 'cancelada'
      };
      const status = statusMap[osIXC.status] || 'pendente';

      let nomeEstrutura = null;
      if (osIXC.tipo === 'E' && osIXC.id_estrutura && osIXC.id_estrutura !== '0') {
        try {
          const params = new URLSearchParams({
            qtype: 'estrutura.id', query: osIXC.id_estrutura,
            oper: '=', page: '1', rp: '1'
          });
          const resp = await ixcService.clientListar.post('/estrutura', params.toString());
          nomeEstrutura = resp.data?.registros?.[0]?.descricao || null;
          if (nomeEstrutura) console.log(`   🏗️ Estrutura ${osIXC.id_estrutura} → "${nomeEstrutura}"`);
        } catch (_) {}
      }

      // 🔑 LOGIN + 📋 PLANO + 🔌 FIBRA — só na 1ª sincronização da OS (depois vem
      // do snapshot, ver injeção). Evita 3 chamadas ao IXC por OS a cada ciclo.
      let senhaPppoe = null;
      let planoNome = null;
      let statusOnline = null; // true/false/null (null = não sabemos)
      let ultimaConexao = null;
      // 🔒 Contrato/acesso do plano mostrado no card (ver _statusContratoAtual)
      let contratoIdSnap = null;
      let statusContratoSnap = null;
      let statusAcessoSnap = null;
      let statusContratoEm = null;
      if (!jaEnriquecido) {
        // LOGIN: o su_oss_chamado só traz `id_login` (numérico). Resolve a STRING
        // do login p/ o card e a busca de fibra, + SENHA PPPoE + id_contrato.
        let idContratoLogin = null;
        if (osIXC.id_login && osIXC.id_login !== '0') {
          let rec = this.cacheLogin.get(osIXC.id_login);
          if (rec === undefined) {
            rec = await ixcService.buscarDadosLogin(osIXC.id_login);
            this.cacheLogin.set(osIXC.id_login, rec);
          }
          if (rec) {
            if (!osIXC.login && rec.login) osIXC.login = rec.login;
            senhaPppoe = rec.senha || null;
            idContratoLogin = rec.id_contrato || null;
            statusOnline = rec.online;
            ultimaConexao = rec.ultimaConexao || null;

            // 🏠 Endereço PRÓPRIO do login tem prioridade sobre o do cliente/contrato:
            // um contrato pode ter mais de um login, cada um numa casa diferente
            // (ex: contrato da mãe com 2 logins — "casa" e "casa da filha"). Se o
            // login não tiver endereço próprio (campos vazios), mantém o do cliente
            // já buscado acima (fallback).
            //
            // ⚠️ SANIDADE (bug real, 29/jul): o endereço do LOGIN pode estar
            // DESATUALIZADO no IXC (campo que ninguém mais mantém depois que o
            // cliente mudou de endereço) — vimos um caso onde isso trocou o
            // endereço certo de uma OS (Ribeirópolis) por um endereço de outra
            // cidade (N.Sra.Aparecida) que só existia, obsoleto, no cadastro do
            // login. A própria OS (`su_oss_chamado`) já carrega uma cidade
            // (id_cidade) confirmada/atual — só aceita o endereço do login se a
            // cidade dele BATER com a da OS (quando a OS tiver uma). Sem isso,
            // ignora o endereço do login e mantém o do cliente (mais confiável).
            const cidadeDaOsConhecida = osIXC.id_cidade && osIXC.id_cidade !== '0';
            const cidadeBate = !cidadeDaOsConhecida ||
              String(osIXC.id_cidade) === String(rec.cidade || '');

            // 🚩 TRAVA PRINCIPAL (4/ago): o login pode estar marcado como
            // "Padrão cliente" no IXC (`endereco_padrao_cliente = 'S'`). Nesse
            // caso o endereço VÁLIDO é o do CLIENTE e os campos de endereço do
            // login são LIXO ANTIGO que o próprio IXC ignora.
            // Caso real: login `darcilenepj` (OS 291745) estava "Padrão
            // cliente", com o cliente na AVENIDA JOSE CARLOS RIBEIRO DE
            // ANDRADE, mas o campo do login guardava "Rua Maria Freire de Lima,
            // 265" — e o app mandou o técnico para o endereço errado.
            // A checagem de cidade (29/jul) NÃO pega esse caso: as duas ruas
            // são da mesma cidade.
            // 🚩 'C' = "Padrão CONTRATO" (descoberto 25/set, OS 296638).
            //
            // O contrato pode ter endereço próprio, que é o LOCAL DO SERVIÇO —
            // diferente de onde o cliente mora. Caso real: Mateus mora na
            // "RUA F, 42, SAN LORENZO" e o contrato é de um TRAILER na "Rua
            // Robustiano Menezes, Tabocas". O técnico tinha que ir ao trailer e
            // o app mandava pra casa dele.
            //
            // Antes só existia o tratamento do 'S'. Como o login marcado 'C'
            // tem os campos de endereço VAZIOS, ele caía no ramo do fallback e
            // o endereço do CLIENTE prevalecia — errado.
            if (rec.enderecoPadrao === 'C' && idContratoLogin) {
              let ct = this.cacheContrato.get(idContratoLogin);
              if (ct === undefined) {
                ct = await ixcService.buscarDadosContrato(idContratoLogin);
                this.cacheContrato.set(idContratoLogin, ct);
              }

              if (ct && ct.temEnderecoProprio) {
                clienteEndereco   = ct.endereco;
                clienteNumero     = ct.numero || clienteNumero;
                clienteBairro     = ct.bairro || clienteBairro;
                clienteCep        = ct.cep || clienteCep;
                clienteComplemento = ct.complemento || clienteComplemento;
                clienteReferencia = ct.referencia || clienteReferencia;

                if (ct.cidade && ct.cidade !== '0') {
                  let cidCt = this.cacheCidade.get(ct.cidade);
                  if (cidCt === undefined) {
                    cidCt = await ixcService.buscarCidade(ct.cidade);
                    this.cacheCidade.set(ct.cidade, cidCt);
                  }
                  if (cidCt && cidCt.nome) {
                    clienteCidade = cidCt.uf ? `${cidCt.nome} - ${cidCt.uf}` : cidCt.nome;
                  }
                }
                console.log(`   🏠 Login usa "Padrão contrato" — endereço do CONTRATO ` +
                  `${idContratoLogin}: "${ct.endereco}"`);
              } else {
                console.log(`   🏠 Login marcado "Padrão contrato" mas o contrato ` +
                  `${idContratoLogin} não tem endereço próprio — mantendo o do cliente`);
              }
            } else if (rec.enderecoPadraoCliente) {
              console.log(`   🏠 Login usa "Padrão cliente" — endereço do login ` +
                `IGNORADO (mantendo o do cliente)`);
            } else if (rec.endereco && cidadeBate &&
                       !this._enderecoConfere(rec.endereco, osIXC.endereco)) {
              // 🛡️ O endereço do login NÃO bate com o que a própria OS carrega
              // → é dado velho/errado no cadastro do login. Mantém o do cliente.
              console.warn(`   🛡️ Endereço do login DESCARTADO (não confere com o da OS): ` +
                `login="${rec.endereco}" vs OS="${osIXC.endereco}"`);
            } else if (rec.endereco && cidadeBate) {
              clienteEndereco = rec.endereco;
              clienteNumero = rec.numero || clienteNumero;
              clienteBairro = rec.bairro || clienteBairro;
              clienteCep = rec.cep || clienteCep;
              clienteReferencia = rec.referencia || clienteReferencia;
              clienteComplemento = rec.complemento || clienteComplemento;
              clienteApartamento = rec.apartamento || clienteApartamento;

              if (rec.cidade && rec.cidade !== '0') {
                let cidLogin = this.cacheCidade.get(rec.cidade);
                if (cidLogin === undefined) {
                  cidLogin = await ixcService.buscarCidade(rec.cidade);
                  this.cacheCidade.set(rec.cidade, cidLogin);
                }
                if (cidLogin && cidLogin.nome) {
                  clienteCidade = cidLogin.uf ? `${cidLogin.nome} - ${cidLogin.uf}` : cidLogin.nome;
                }
              }
            } else if (rec.endereco && !cidadeBate) {
              console.log(`   ⚠️ Endereço do login IGNORADO (cidade não bate: ` +
                `OS id_cidade=${osIXC.id_cidade} vs login cidade=${rec.cidade}) — mantendo endereço do cliente`);
            }
          }
        }

        // 🛡️ Conferência FINAL do endereço, seja qual for a origem escolhida.
        // Se nem o endereço do cliente bate com o que a OS carrega, é problema
        // de cadastro no IXC — não temos fonte melhor, então mantém e AVISA
        // (fica no log pra alguém corrigir o cadastro).
        if (clienteEndereco && osIXC.endereco &&
            !this._enderecoConfere(clienteEndereco, osIXC.endereco)) {
          console.warn(`   🛡️ ATENÇÃO OS ${osIXC.id}: o endereço que vamos mostrar NÃO confere ` +
            `com o da OS no IXC → mostrando="${clienteEndereco}" | OS="${osIXC.endereco}". ` +
            `Conferir o cadastro do cliente ${osIXC.id_cliente} no IXC.`);
        }

        // PLANO: nome legível vem do contrato do login (cache permanente).
        //
        // ⚠️ O `cacheContrato` guarda o CONTRATO INTEIRO (não só o nome do
        // plano) desde 25/set — o bloco de endereço acima usa o mesmo registro
        // pra resolver o "Padrão contrato". Uma consulta serve às duas coisas.
        if (idContratoLogin) {
          let ct = this.cacheContrato.get(idContratoLogin);
          if (ct === undefined) {
            ct = await ixcService.buscarDadosContrato(idContratoLogin);
            this.cacheContrato.set(idContratoLogin, ct);
            // Veio AGORA do IXC → o status também é fresco, não gasta outra consulta.
            this._guardarStatusContrato(idContratoLogin, ct);
          }
          planoNome = ct?.plano || null;

          // Status do contrato/acesso: vem do cache de validade curta, NÃO do
          // `cacheContrato` (que é permanente e deixaria "bloqueado" pra sempre).
          try {
            const st = await this._statusContratoAtual(ixcService, idContratoLogin);
            if (st) {
              contratoIdSnap = String(idContratoLogin);
              statusContratoSnap = st.statusContrato;
              statusAcessoSnap = st.statusAcesso;
              statusContratoEm = st.em;
            }
          } catch (_) { /* sem status: o card só não mostra a linha */ }
        }

        // FIBRA (Caixa FTTH / Porta FTTH / sinal da ONU) pro card, com cache.
        // Busca pelo id_login (numérico) quando existe — é exato; o login em
        // string entra só como reserva. Ver a armadilha do qtype no IXCService.
        if (osIXC.login || (osIXC.id_login && osIXC.id_login !== '0')) {
          const chaveFibra = (osIXC.id_login && osIXC.id_login !== '0')
              ? `id:${osIXC.id_login}`
              : `login:${osIXC.login}`;
          let fibra = this.cacheFibra.get(chaveFibra);
          if (fibra === undefined) {
            fibra = await ixcService.buscarClienteFibra(osIXC.login, osIXC.id_login);
            this.cacheFibra.set(chaveFibra, fibra);
          }
          if (fibra) {
            // CTO: o registro de fibra só tem o ID da caixa (ex. 5839). O
            // técnico procura a caixa pela plaquinha, então buscamos o NOME
            // (ex. "PN-05-04") no recurso das caixas. Não achou o nome →
            // mostra o id, que é o comportamento de antes (nunca fica vazio).
            const idCaixa = String(fibra.id_caixa_ftth || fibra.caixa_ftth || '').trim();
            let nomeCaixa = '';
            if (idCaixa && idCaixa !== '0') {
              let caixa = this.cacheCaixa.get(idCaixa);
              if (caixa === undefined) {
                caixa = await ixcService.buscarCaixaFtth(idCaixa);
                this.cacheCaixa.set(idCaixa, caixa);
              }
              nomeCaixa = caixa?.nome || '';
            }
            osIXC.caixa_ftth = nomeCaixa || idCaixa ||
                fibra.caixa || fibra.caixa_hermetica || fibra.nome_caixa || '';
            // Guarda o id junto: quando o nome aparece, o número se perderia do
            // snapshot — e é por ele que a fase 3 (radar de CTO) vai agrupar OS
            // da mesma caixa. Nome é pra ler, id é pra comparar.
            osIXC.sn_caixa_id = idCaixa || '';
            osIXC.porta_ftth = fibra.porta_ftth || fibra.porta ||
                fibra.porta_ser || fibra.numero_porta || '';

            // 📡 SINAL DA ONU — vem no MESMO registro que já buscamos acima, então
            // não custa nenhuma chamada extra ao IXC. O IXC coleta sozinho e grava
            // aqui (conferido: ~88% dos logins têm sinal, medido no mesmo dia).
            // `data_sinal` é essencial: o app avisa quando a medição está velha,
            // porque a fibra só é consultada na 1ª sincronização da OS (sn_enriquecido).
            osIXC.sn_sinal_rx = this._numeroSinal(fibra.sinal_rx);
            osIXC.sn_sinal_tx = this._numeroSinal(fibra.sinal_tx);
            osIXC.sn_onu_temp = this._numeroSinal(fibra.temperatura);
            osIXC.sn_sinal_data = this._dataSinalValida(fibra.data_sinal);
            osIXC.sn_onu_tipo = fibra.onu_tipo || '';
            // Chave do HISTÓRICO de sinal (radpop_radio_cliente_fibra_historico
            // liga por id_cliente_fibra = este id). Sem guardar aqui, o briefing
            // teria que redescobrir o registro de fibra a cada consulta.
            osIXC.sn_fibra_id = fibra.id || null;
          }
        }
      }

      // 📇 Campos extras do cliente/plano pro card — injetados no dados_ixc (o app
      // lê no ordem_servico_model). Prefixo sn_ pra não colidir com campos nativos.
      if (jaEnriquecido && ixcAntigo) {
        // Copia do snapshot anterior (sem tocar o IXC).
        if (!osIXC.login && ixcAntigo.login) osIXC.login = ixcAntigo.login;
        osIXC.caixa_ftth = ixcAntigo.caixa_ftth || '';
        osIXC.sn_caixa_id = ixcAntigo.sn_caixa_id || '';
        osIXC.porta_ftth = ixcAntigo.porta_ftth || '';
        osIXC.sn_cidade = ixcAntigo.sn_cidade || '';
        osIXC.sn_cep = ixcAntigo.sn_cep || '';
        osIXC.sn_referencia = ixcAntigo.sn_referencia || '';
        osIXC.sn_complemento = ixcAntigo.sn_complemento || '';
        osIXC.sn_apartamento = ixcAntigo.sn_apartamento || '';
        osIXC.sn_plano = ixcAntigo.sn_plano || '';
        osIXC.sn_senha = ixcAntigo.sn_senha || '';
        osIXC.sn_online = ixcAntigo.sn_online ?? null;
        osIXC.sn_ultima_conexao = ixcAntigo.sn_ultima_conexao || '';
        // 📡 Sinal da ONU: mantém o do snapshot (junto com `sn_sinal_data`, que é
        // o que permite ao app dizer "medido há X" em vez de fingir que é atual).
        osIXC.sn_sinal_rx = ixcAntigo.sn_sinal_rx ?? null;
        osIXC.sn_sinal_tx = ixcAntigo.sn_sinal_tx ?? null;
        osIXC.sn_onu_temp = ixcAntigo.sn_onu_temp ?? null;
        osIXC.sn_sinal_data = ixcAntigo.sn_sinal_data || '';
        osIXC.sn_onu_tipo = ixcAntigo.sn_onu_tipo || '';
        osIXC.sn_fibra_id = ixcAntigo.sn_fibra_id || null;

        // 🔒 Status do contrato/acesso: copia o do snapshot, MAS reconsulta quando
        // passou de 30 min — bloqueio muda todo dia (o cliente paga e desbloqueia),
        // e mostrar "bloqueado" pra quem já pagou faz o técnico decidir errado.
        osIXC.sn_contrato_id = ixcAntigo.sn_contrato_id || '';
        osIXC.sn_contrato_status = ixcAntigo.sn_contrato_status || '';
        osIXC.sn_acesso_status = ixcAntigo.sn_acesso_status || '';
        osIXC.sn_contrato_status_em = ixcAntigo.sn_contrato_status_em || '';
        try {
          // OS em campo/concluída não é regravada (status protegido): nem consulta.
          const protegida = ['concluida', 'em_execucao', 'em_deslocamento']
            .includes(osExistente.status);
          // OS enriquecida ANTES desta feature não tem `sn_contrato_id`: usa o
          // contrato da própria OS (coluna `id_contrato_ixc`) pra poder preencher.
          const idCt = osIXC.sn_contrato_id || osExistente.id_contrato_ixc || '';
          const emAntigo = osIXC.sn_contrato_status_em
            ? Date.parse(osIXC.sn_contrato_status_em) : 0;
          // `!(a < b)` e não `a >= b`: data inválida (NaN) conta como vencida.
          const venceu = !(Date.now() - emAntigo < this.statusContratoValidadeMs);
          if (!protegida && idCt && venceu) {
            const st = await this._statusContratoAtual(ixcService, idCt);
            if (st && (st.statusContrato || st.statusAcesso)) {
              if (osIXC.sn_acesso_status && osIXC.sn_acesso_status !== st.statusAcesso) {
                console.log(`   🔒 Contrato ${idCt}: acesso ${osIXC.sn_acesso_status} → ${st.statusAcesso || '?'}`);
              }
              osIXC.sn_contrato_id = String(idCt);
              osIXC.sn_contrato_status = st.statusContrato;
              osIXC.sn_acesso_status = st.statusAcesso;
              osIXC.sn_contrato_status_em = new Date(st.em).toISOString();
            }
          }
        } catch (_) { /* mantém o que já tinha */ }
      } else {
        osIXC.sn_cidade = clienteCidade || '';
        osIXC.sn_cep = clienteCep || '';
        osIXC.sn_referencia = clienteReferencia || '';
        osIXC.sn_complemento = clienteComplemento || '';
        osIXC.sn_apartamento = clienteApartamento || '';
        osIXC.sn_plano = planoNome || '';
        osIXC.sn_senha = senhaPppoe || '';
        // status de conexão (Online/Offline) — FOTO de quando a OS foi
        // sincronizada, não é ao vivo (ver comentário no IXCService).
        osIXC.sn_online = statusOnline;
        osIXC.sn_ultima_conexao = ultimaConexao || '';
        osIXC.sn_contrato_id = contratoIdSnap || '';
        osIXC.sn_contrato_status = statusContratoSnap || '';
        osIXC.sn_acesso_status = statusAcessoSnap || '';
        osIXC.sn_contrato_status_em = statusContratoEm
          ? new Date(statusContratoEm).toISOString() : '';
      }
      // Marca como enriquecida → os próximos ciclos copiam daqui (não tocam o IXC).
      osIXC.sn_enriquecido = true;

      const dadosOS = {
        numero_os: osIXC.protocolo || `IXC-${osIXC.id}`,
        origem: 'IXC',
        id_externo: osIXC.id.toString(),
        tenant_id: tenantId,
        tecnico_id: tecnicoId,
        cliente_nome: clienteNome,
        cliente_endereco: clienteEndereco,
        cliente_numero: clienteNumero,
        cliente_bairro: clienteBairro,
        cliente_telefone: clienteTelefone,
        cliente_id_externo: osIXC.id_cliente?.toString(),
        tipo_servico: await this._resolverNomeAssunto(osIXC.id_assunto, ixcService) || this.obterTipoServico(osIXC.tipo),
        prioridade,
        status,
        observacoes: osIXC.observacao || osIXC.mensagem || null,
        data_abertura: this.parseDataIXC(osIXC.data_abertura),
        data_agendamento: this.parseDataIXC(osIXC.data_agenda),
        data_inicio: this.parseDataIXC(osIXC.data_inicio),
        data_conclusao: this.parseDataIXC(osIXC.data_final),
        dados_ixc: JSON.stringify(osIXC),
        tipo_os: osIXC.tipo || 'C',
        id_estrutura: (osIXC.id_estrutura && osIXC.id_estrutura !== '0') ? osIXC.id_estrutura : null,
        nome_estrutura: nomeEstrutura,
        id_contrato_ixc: osIXC.id_contrato_kit?.toString() || osIXC.id_contrato?.toString() || ''
      };

      if (osExistente) {
        const statusProtegidos = ['concluida', 'em_execucao', 'em_deslocamento'];

        // Admin mexeu direto no IXC → o app precisa RESPONDER:
        // (a) ENCAMINHADA: o técnico do IXC agora é OUTRO → a troca de dono vence
        //     a proteção (some pra quem tinha, aparece pro novo dono).
        const reatribuido = String(osExistente.tecnico_id) !== String(tecnicoId);
        // (b) REABERTA: estava 'concluida' aqui mas voltou a status ABERTO no IXC
        //     (admin usou "Reabrir") → reativa como 'reaberta' pro técnico.
        //
        // ⏱️ CARÊNCIA de 10min após a conclusão: o `finalizarExecucao` marca a OS
        // como concluída AQUI na hora, mas fecha no IXC em SEGUNDO PLANO — e
        // ainda passa por `executarOS` (que coloca a OS em EXECUÇÃO no IXC)
        // logo antes de fechar. Se um ciclo do sync caísse nessa janela, via
        // "concluída aqui + aberta no IXC" e marcava REABERTA por engano — a OS
        // voltava pro técnico mesmo tendo sido finalizada com sucesso.
        // Reabertura de verdade pelo admin nunca acontece segundos depois.
        const concluidaHaPouco = osExistente.data_conclusao != null &&
          (Date.now() - new Date(osExistente.data_conclusao).getTime()) < 10 * 60 * 1000;
        const reaberta = osExistente.status === 'concluida' &&
          !concluidaHaPouco &&
          ['pendente', 'em_execucao'].includes(dadosOS.status);

        const novoStatus = reaberta ? 'reaberta' : dadosOS.status;
        const deveAtualizar =
          !statusProtegidos.includes(osExistente.status) || reatribuido || reaberta;

        if (deveAtualizar) {
          await trx('ordem_servico')
            .where('id', osExistente.id)
            .update({
              tecnico_id: tecnicoId,
              status: novoStatus,
              tipo_servico: dadosOS.tipo_servico,
              prioridade: dadosOS.prioridade,
              observacoes: dadosOS.observacoes,
              data_abertura: dadosOS.data_abertura,
              data_agendamento: dadosOS.data_agendamento,
              dados_ixc: dadosOS.dados_ixc,
              id_contrato_ixc: dadosOS.id_contrato_ixc,
              tipo_os: dadosOS.tipo_os,
              id_estrutura: dadosOS.id_estrutura,
              nome_estrutura: dadosOS.nome_estrutura,
              data_atualizacao: db.fn.now()
            });

          if (reatribuido) {
            console.log(`   🔀 OS ${dadosOS.numero_os} reatribuída no IXC → técnico ${tecnicoId}`);
            try {
              await notificationService.notificarNovaOS(db, tecnicoId, dadosOS.numero_os, clienteNome);
            } catch (_) {}
          }
          if (reaberta) console.log(`   🔓 OS ${dadosOS.numero_os} REABERTA no IXC`);
          return 'atualizada';
        }
        // Caiu aqui = status protegido (em campo/concluída) e nada a fazer.
        return 'inalterada';
      } else {
        await trx('ordem_servico').insert(dadosOS);
        console.log(`   ✨ Nova OS ${dadosOS.numero_os} criada`);

        try {
          await notificationService.notificarNovaOS(db, tecnicoId, dadosOS.numero_os, clienteNome);
        } catch (notifErr) {
          console.warn('⚠️ Falha ao notificar técnico de nova OS:', notifErr.message);
        }
        return 'criada';
      }
    } catch (error) {
      console.error(`   ❌ Erro ao sincronizar OS ${osIXC.id}:`, error.message);
      return 'erro';
    }
  }

  async _resolverNomeAssunto(idAssunto, ixcService) {
    if (!idAssunto) return null;
    const idStr = idAssunto.toString();

    if (this.cacheAssuntos.has(idStr)) return this.cacheAssuntos.get(idStr);

    try {
      const nomeAssunto = await ixcService.buscarAssunto(idStr);
      console.log(`   🔎 Resposta assunto ${idStr}: "${nomeAssunto}"`);
      console.log(`   📌 Assunto ${idStr} → "${nomeAssunto}"`);
      if (nomeAssunto) this.cacheAssuntos.set(idStr, nomeAssunto);
      return nomeAssunto;
    } catch (e) {
      return null;
    }
  }

  parseDataIXC(dataString) {
    if (!dataString || dataString === '0000-00-00 00:00:00' || dataString === '0000-00-00') return null;
    try {
      const data = new Date(dataString);
      return isNaN(data.getTime()) ? null : data;
    } catch {
      return null;
    }
  }

  obterTipoServico(tipoIXC) {
    const tiposMap = { 'I': 'Instalação', 'M': 'Manutenção', 'R': 'Reparo', 'C': 'Comercial', 'V': 'Visita Técnica' };
    return tiposMap[tipoIXC] || 'Manutenção';
  }

  /**
   * 📡 Converte um campo de sinal/temperatura da ONU em número, ou null.
   *
   * O IXC usa "0.00" como "nunca medido" (esses registros vêm com
   * data_sinal = '0000-00-00 00:00:00'). Potência óptica real nunca é
   * exatamente 0 dBm, então tratar 0 como ausente é seguro — e evita o app
   * mostrar "0 dBm" como se fosse uma leitura boa.
   */
  _numeroSinal(valor) {
    if (valor === null || valor === undefined || valor === '') return null;
    const n = parseFloat(valor);
    if (Number.isNaN(n) || n === 0) return null;
    return n;
  }

  /**
   * 📡 Data da medição do sinal, ou '' se o IXC nunca mediu.
   * É o que permite ao app dizer "medido há 3 dias" em vez de dar a entender
   * que o valor é de agora (a fibra só é consultada na 1ª sync da OS).
   */
  _dataSinalValida(dataString) {
    if (!dataString) return '';
    const s = String(dataString);
    if (s.startsWith('0000')) return '';
    return s;
  }
}

module.exports = SincronizadorIXC;