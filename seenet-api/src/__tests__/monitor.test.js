// Testes do GET /api/monitor/tecnicos: autenticação e filtro de campos.
// Não usa banco de verdade: a busca de dados é substituída por linhas inventadas.
const express = require('express');
const request = require('supertest');

jest.mock('../config/database', () => ({ db: { transaction: jest.fn() } }));

const { db } = require('../config/database');
const { formatResponse } = require('../middleware/responseFormatter');
const monitor = require('../services/MonitorService');
const { MonitorService } = require('../services/MonitorService');

const CHAVE = 'chave-de-teste-com-mais-de-32-caracteres-0001';
const URL = '/api/monitor/tecnicos';

// Quinta-feira, 01/01/2026, 10:00 no Brasil
const AGORA = Date.parse('2026-01-01T10:00:00-03:00');
const HORA = 3600;

function app() {
  const a = express();
  a.set('trust proxy', 1); // igual ao server.js
  a.use(express.json());
  a.use(formatResponse); // igual ao server.js
  a.use('/api/monitor', require('../routes/monitor'));
  return a;
}

/** Linha de O.S. como o banco devolve, com dados de cliente "plantados". */
function os(extra = {}) {
  return {
    tecnico_id: 1,
    status: 'em_execucao',
    origem: 'IXC',
    id_externo: '456',
    tipo_servico: 'Sem conexão',
    cliente_bairro: 'Bairro Exemplo',
    cidade: 'Cidade Exemplo - SE',
    ixc_data_inicio: '0000-00-00 00:00:00',
    seg_deslocamento: '2400',
    seg_inicio: '1200',
    latitude: '-10.0000',
    longitude: '-37.0000',
    seg_gps: '30',
    // nada disso pode aparecer na resposta
    cliente_nome: 'CLIENTE-SECRETO',
    cliente_telefone: '79988887777',
    cliente_cpf: '11122233344',
    cliente_endereco: 'RUA-SECRETA, 999',
    latitude_execucao: -11.123456,
    longitude_execucao: -38.654321,
    dados_ixc: { login: 'LOGIN-SECRETO', sn_senha: 'SENHA-SECRETA' },
    ...extra,
  };
}

function dados(extra = {}) {
  return {
    tecnicos: [{
      id: 1,
      nome: 'ANA SOBRENOME-SECRETO',
      tecnico_ixc_id: 123,
      cpf: '55566677788',
      email: 'ana-secreta@exemplo.com',
      telefone: '79911112222',
    }],
    emCampo: [os()],
    contagens: [
      { tecnico_id: 1, status: 'concluida', total: '3' },
      { tecnico_id: 1, status: 'pendente', total: '1' },
      { tecnico_id: 1, status: 'reaberta', total: '1' },
    ],
    ...extra,
  };
}

const ambiente = { ...process.env };

beforeEach(() => {
  monitor.cache = null;
  db.transaction.mockReset();
  process.env.MONITOR_API_KEY = CHAVE;
  process.env.MONITOR_EXPEDIENTE = 'dom-sab 00:00-24:00';
});

afterEach(() => {
  jest.restoreAllMocks();
  process.env = { ...ambiente };
});

const comDados = (d = dados()) => jest.spyOn(monitor, 'carregarDados').mockResolvedValue(d);
const chamar = (autorizacao = `Bearer ${CHAVE}`) => {
  const r = request(app()).get(URL);
  return autorizacao === null ? r : r.set('Authorization', autorizacao);
};
const um = (d, agora = AGORA) => monitor.montarResposta(d, agora).tecnicos[0];

describe('autenticação', () => {
  it('503 sem a variável MONITOR_API_KEY', async () => {
    delete process.env.MONITOR_API_KEY;
    const busca = comDados();
    const res = await chamar();
    expect(res.status).toBe(503);
    expect(busca).not.toHaveBeenCalled();
  });

  it('503 com chave configurada menor que 32 caracteres', async () => {
    process.env.MONITOR_API_KEY = 'a'.repeat(31);
    const res = await chamar(`Bearer ${'a'.repeat(31)}`);
    expect(res.status).toBe(503);
  });

  it.each([
    ['sem cabeçalho', null],
    ['chave errada do mesmo tamanho', `Bearer ${CHAVE.slice(0, -1)}2`],
    ['só o começo da chave', `Bearer ${CHAVE.slice(0, 32)}`],
    ['chave com sobra', `Bearer ${CHAVE}x`],
    ['sem "Bearer"', CHAVE],
    ['outro esquema', `Basic ${CHAVE}`],
    ['Bearer vazio', 'Bearer '],
  ])('401: %s', async (_nome, cabecalho) => {
    const busca = comDados();
    const res = await chamar(cabecalho);
    expect(res.status).toBe(401);
    expect(res.body).toEqual({ success: false, error: 'Não autorizado' });
    expect(busca).not.toHaveBeenCalled();
  });

  it('401 quando a chave vem na URL em vez do cabeçalho', async () => {
    comDados();
    const res = await request(app()).get(`${URL}?key=${CHAVE}`);
    expect(res.status).toBe(401);
  });

  it('200 com a chave certa', async () => {
    comDados();
    const res = await chamar();
    expect(res.status).toBe(200);
    expect(res.headers['cache-control']).toBe('no-store');
  });

  it('a chave nunca é escrita no log (nem quando dá erro)', async () => {
    const saidas = ['log', 'info', 'warn', 'error', 'debug']
      .map((m) => jest.spyOn(console, m).mockImplementation(() => {}));
    jest.spyOn(monitor, 'carregarDados').mockRejectedValue(new Error('banco fora'));

    await chamar(`Bearer ${CHAVE}errada`);
    await chamar();

    const texto = JSON.stringify(saidas.flatMap((s) => s.mock.calls));
    expect(texto).not.toContain(CHAVE);
  });

  it('429 depois de 30 tentativas erradas; a chave certa continua passando', async () => {
    comDados();
    const a = app();
    const pedir = (chave) => request(a).get(URL)
      .set('X-Forwarded-For', '203.0.113.7') // IP só deste teste
      .set('Authorization', `Bearer ${chave}`);

    for (let i = 0; i < 40; i++) expect((await pedir(CHAVE)).status).toBe(200); // não conta
    for (let i = 0; i < 30; i++) expect((await pedir('errada')).status).toBe(401);

    const bloqueado = await pedir('errada');
    expect(bloqueado.status).toBe(429);
    expect(bloqueado.body).toEqual({ success: false, error: 'Muitas tentativas' });
    expect(Number(bloqueado.headers['retry-after'])).toBeGreaterThan(0);

    expect((await pedir(CHAVE)).status).toBe(200);
  });

  it('só existe GET: não há rota de escrita', async () => {
    for (const metodo of ['post', 'put', 'patch', 'delete']) {
      const res = await request(app())[metodo](URL).set('Authorization', `Bearer ${CHAVE}`);
      expect(res.status).toBe(404);
    }
  });
});

describe('filtro de campos', () => {
  it('responde no formato pedido, sem o envelope {success, data}', async () => {
    comDados();
    const { body } = await chamar();

    expect(Object.keys(body)).toEqual(['gerado_em', 'tecnicos']);
    const t = body.tecnicos[0];
    expect(Object.keys(t)).toEqual(
      ['id_ixc', 'primeiro_nome', 'veiculo', 'situacao', 'posicao', 'os_atual', 'hoje']);
    expect(Object.keys(t.os_atual)).toEqual(
      ['id_ixc', 'assunto', 'situacao', 'iniciada_em', 'cidade', 'bairro']);
    expect(Object.keys(t.hoje)).toEqual(['os_concluidas', 'os_na_fila']);
  });

  it('não vaza dado de cliente nem dado pessoal do técnico', async () => {
    comDados();
    const { text, status } = await chamar();
    expect(status).toBe(200);

    for (const proibido of [
      'CLIENTE-SECRETO', '79988887777', '11122233344', 'RUA-SECRETA',
      '11.123456', '38.654321', 'LOGIN-SECRETO', 'SENHA-SECRETA',
      'SOBRENOME', 'obrenome', '55566677788', 'ana-secreta', '79911112222',
    ]) {
      expect(text).not.toContain(proibido);
    }
  });

  it('preenche os valores certos', () => {
    expect(um(dados())).toEqual({
      id_ixc: 123,
      primeiro_nome: 'Ana',
      veiculo: null,
      situacao: 'em atendimento',
      posicao: { lat: -10, lng: -37, lida_em: '2026-01-01T09:59:30-03:00' },
      os_atual: {
        id_ixc: 456,
        assunto: 'Sem conexão',
        situacao: 'em execução',
        iniciada_em: '2026-01-01T09:40:00-03:00',
        cidade: 'Cidade Exemplo',
        bairro: 'Bairro Exemplo',
      },
      hoje: { os_concluidas: 3, os_na_fila: 2 },
    });
    expect(monitor.montarResposta(dados(), AGORA).gerado_em).toBe('2026-01-01T10:00:00-03:00');
  });

  it('sem O.S. em andamento: os_atual, situacao e posicao nulos', () => {
    const t = um(dados({ emCampo: [], contagens: [] }));
    expect(t.os_atual).toBeNull();
    expect(t.situacao).toBeNull();
    expect(t.posicao).toBeNull();
    expect(t.hoje).toEqual({ os_concluidas: 0, os_na_fila: 0 });
  });

  it('o que não sabe vai como null, nunca zero', () => {
    const t = um(dados({
      tecnicos: [{ id: 1, nome: '   ', tecnico_ixc_id: 0 }],
      emCampo: [os({
        origem: 'MANUAL', id_externo: null, tipo_servico: '', cidade: null, cliente_bairro: null,
        latitude: null, longitude: null, seg_gps: null, seg_deslocamento: null, seg_inicio: null,
      })],
    }));
    expect(t.id_ixc).toBeNull();
    expect(t.primeiro_nome).toBeNull();
    expect(t.posicao).toBeNull();
    expect(t.os_atual).toEqual({
      id_ixc: null, assunto: null, situacao: 'em execução', iniciada_em: null, cidade: null, bairro: null,
    });
  });

  it('coordenada 0,0 não é posição', () => {
    expect(um(dados({ emCampo: [os({ latitude: 0, longitude: 0 })] })).posicao).toBeNull();
  });

  it('GPS antigo não aparece: 5 min no local, 2 min em deslocamento', () => {
    const posicao = (extra) => um(dados({ emCampo: [os(extra)] })).posicao;
    expect(posicao({ seg_gps: '299' })).not.toBeNull();
    expect(posicao({ seg_gps: '301' })).toBeNull();
    expect(posicao({ status: 'em_deslocamento', seg_gps: '119' })).not.toBeNull();
    expect(posicao({ status: 'em_deslocamento', seg_gps: '121' })).toBeNull();
    expect(posicao({ seg_gps: null })).toBeNull(); // sem hora de leitura
  });

  it('em deslocamento: situação e início são os do deslocamento', () => {
    const t = um(dados({ emCampo: [os({ status: 'em_deslocamento', seg_deslocamento: '600', seg_inicio: '90000' })] }));
    expect(t.situacao).toBe('em deslocamento');
    expect(t.os_atual.situacao).toBe('em deslocamento');
    expect(t.os_atual.iniciada_em).toBe('2026-01-01T09:50:00-03:00');
  });

  it('O.S. posta em execução direto no IXC usa o horário do IXC', () => {
    const t = um(dados({
      emCampo: [os({ seg_deslocamento: null, seg_inicio: '15000', ixc_data_inicio: '2026-01-01 08:15:00' })],
    }));
    expect(t.os_atual.iniciada_em).toBe('2026-01-01T08:15:00-03:00');
  });

  it('O.S. esquecida (12h+ sem GPS) não é a O.S. atual', () => {
    const t = um(dados({
      emCampo: [os({
        seg_deslocamento: String(14 * HORA), seg_inicio: String(13 * HORA),
        seg_gps: null, latitude: null, longitude: null,
      })],
    }));
    expect(t.os_atual).toBeNull();
    expect(t.situacao).toBeNull();
  });

  it('com duas O.S. abertas, vale a de GPS mais novo', () => {
    const t = um(dados({
      emCampo: [os({ id_externo: '1', seg_gps: '200' }), os({ id_externo: '2', seg_gps: '10' })],
    }));
    expect(t.os_atual.id_ixc).toBe(2);
  });

  it('hora de leitura no futuro não passa por posição atual', () => {
    const posicao = (seg) => um(dados({ emCampo: [os({ seg_gps: seg })] })).posicao;
    expect(posicao('-3').lida_em).toBe('2026-01-01T10:00:00-03:00'); // folga normal
    expect(posicao('-10800')).toBeNull(); // 3h no futuro: hora errada
  });

  it('expediente aceita "sáb" com acento', () => {
    process.env.MONITOR_EXPEDIENTE = 'seg-sex 08:00-18:00; SÁB 08:00-12:00';
    const sabado = (hora) => um(dados(), Date.parse(`2026-01-03T${hora}:00-03:00`)).posicao;
    expect(sabado('10:00')).not.toBeNull();
    expect(sabado('13:00')).toBeNull();
  });

  it.each([
    ['quinta 10:00', '2026-01-01T10:00:00-03:00', true],
    ['quinta 06:59', '2026-01-01T06:59:00-03:00', false],
    ['quinta 19:00', '2026-01-01T19:00:00-03:00', false],
    ['sábado 18:59', '2026-01-03T18:59:00-03:00', true],
    ['domingo 10:00', '2026-01-04T10:00:00-03:00', false],
  ])('expediente padrão (seg a sáb, 07h-19h): %s', (_nome, quando, aparece) => {
    delete process.env.MONITOR_EXPEDIENTE;
    const t = um(dados(), Date.parse(quando));
    expect(t.posicao !== null).toBe(aparece);
    expect(t.os_atual).not.toBeNull(); // só a posição depende do expediente
  });

  it('expediente configurável, e texto inválido esconde a posição', () => {
    process.env.MONITOR_EXPEDIENTE = 'seg-sex 08:00-12:00; sab 08:00-11:00';
    expect(um(dados()).posicao).not.toBeNull();
    process.env.MONITOR_EXPEDIENTE = 'seg-sex 13:00-18:00';
    expect(um(dados()).posicao).toBeNull();

    jest.spyOn(console, 'warn').mockImplementation(() => {});
    for (const ruim of ['sempre', '07:00-19:00', 'seg-sex 19:00-07:00', 'xyz 07:00-19:00']) {
      process.env.MONITOR_EXPEDIENTE = ruim;
      expect(um(dados()).posicao).toBeNull();
    }
  });
});

describe('cache, erro e somente leitura', () => {
  it('reaproveita a resposta por alguns segundos', async () => {
    const busca = comDados();
    await chamar();
    await chamar();
    expect(busca).toHaveBeenCalledTimes(1);
  });

  it('erro no banco vira 503 sem detalhe e não fica em cache', async () => {
    jest.spyOn(console, 'error').mockImplementation(() => {});
    const busca = jest.spyOn(monitor, 'carregarDados')
      .mockRejectedValueOnce(new Error('relation "segredo" does not exist'))
      .mockResolvedValue(dados());

    const falhou = await chamar();
    expect(falhou.status).toBe(503);
    expect(falhou.headers['retry-after']).toBe('30');
    expect(falhou.text).not.toContain('segredo');

    expect((await chamar()).status).toBe(200);
    expect(busca).toHaveBeenCalledTimes(2);
  });

  it('desiste antes dos 8 segundos se o banco travar', async () => {
    jest.spyOn(console, 'error').mockImplementation(() => {});
    jest.spyOn(monitor, 'carregarDados').mockReturnValue(new Promise(() => {}));
    jest.replaceProperty(monitor, 'limiteConsultaMs', 50);
    expect((await chamar()).status).toBe(503);
  });

  it('consulta o banco numa transação somente leitura', async () => {
    db.transaction.mockResolvedValue({ tecnicos: [], emCampo: [], contagens: [] });
    await monitor.carregarDados(5, AGORA);
    expect(db.transaction).toHaveBeenCalledWith(expect.any(Function), { readOnly: true });
  });

  it('usa a empresa 5, ou a de MONITOR_TENANT_ID', () => {
    delete process.env.MONITOR_TENANT_ID;
    expect(MonitorService.tenantId()).toBe(5);
    process.env.MONITOR_TENANT_ID = '9';
    expect(MonitorService.tenantId()).toBe(9);
  });
});
