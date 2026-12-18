// Data de admissão do colaborador na ficha de EPI (primeira entrega).
// Idempotente: só cria se ainda não existir.
exports.up = async function (knex) {
  if (!(await knex.schema.hasTable('requisicoes_epi'))) return;
  if (!(await knex.schema.hasColumn('requisicoes_epi', 'data_admissao'))) {
    await knex.schema.alterTable('requisicoes_epi', (t) => {
      t.timestamp('data_admissao').nullable(); // timestamp (não date): o pg devolve date como meia-noite local e o PDF mostraria 1 dia antes
    });
  }
};

exports.down = async function (knex) {
  if (await knex.schema.hasColumn('requisicoes_epi', 'data_admissao')) {
    await knex.schema.alterTable('requisicoes_epi', (t) => t.dropColumn('data_admissao'));
  }
};
