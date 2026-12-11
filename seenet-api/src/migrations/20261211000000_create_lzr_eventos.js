// Fila (outbox) de avisos enviados ao LZR quando uma OS é finalizada.
// O aviso é gravado junto com a finalização e enviado por um worker em segundo
// plano — assim uma queda do LZR nunca perde o aviso nem atrapalha o técnico.
exports.up = async function (knex) {
  if (await knex.schema.hasTable('lzr_eventos')) return;
  await knex.schema.createTable('lzr_eventos', (t) => {
    t.increments('id').primary();
    t.integer('tenant_id').notNullable();
    t.integer('os_id').notNullable();
    t.string('chave', 80).notNullable();          // identifica ESTA finalização (OS reaberta e fechada de novo = chave nova)
    t.string('origem', 10).notNullable();          // 'app' | 'ixc'
    t.jsonb('payload').notNullable();
    t.string('status', 12).notNullable().defaultTo('pendente'); // pendente | enviado | falhou
    t.integer('tentativas').notNullable().defaultTo(0);
    t.timestamp('proxima_tentativa').notNullable().defaultTo(knex.fn.now());
    t.text('ultimo_erro');
    t.timestamp('criado_em').notNullable().defaultTo(knex.fn.now());
    t.timestamp('enviado_em');
    t.unique(['tenant_id', 'os_id', 'chave'], 'uniq_lzr_evento');
    t.index(['status', 'proxima_tentativa'], 'idx_lzr_pendentes');
  });
};

exports.down = async function (knex) {
  await knex.schema.dropTableIfExists('lzr_eventos');
};
