// Equipes de técnicos (ex.: "Robson e Junior", "Equipe do David").
//
// Serve pra o admin FILTRAR o Dashboard e o Centro de Operações pela equipe
// que ele acompanha, em vez de ver a empresa inteira.
//
// Quem monta: o admin (tela Administração → Equipes) E o próprio técnico
// (Meu perfil → Minha equipe). Assim ninguém precisa mapear todo mundo na mão.
//
// Por que tabela de membros e não uma coluna em `usuarios`:
//   não mexe na tabela de usuários (que todo o sistema usa) — se esta
//   migração não rodar, nada do que já existe quebra.
// A unique (tenant_id, usuario_id) garante UMA equipe por pessoa: colocar
// alguém numa equipe nova tira ele da antiga.
exports.up = async function (knex) {
  if (!(await knex.schema.hasTable('equipes'))) {
    await knex.schema.createTable('equipes', (table) => {
      table.increments('id').primary();
      table.integer('tenant_id').notNullable();
      table.string('nome', 60).notNullable();
      table.integer('criado_por').nullable();
      table.timestamp('criado_em').defaultTo(knex.fn.now());
      table.timestamp('atualizado_em').defaultTo(knex.fn.now());
      table.unique(['tenant_id', 'nome'], 'uniq_equipe_nome');
    });
  }

  if (!(await knex.schema.hasTable('equipe_membros'))) {
    await knex.schema.createTable('equipe_membros', (table) => {
      table.increments('id').primary();
      table.integer('tenant_id').notNullable();
      table
        .integer('equipe_id')
        .notNullable()
        .references('id')
        .inTable('equipes')
        .onDelete('CASCADE');
      table.integer('usuario_id').notNullable();
      table.timestamp('criado_em').defaultTo(knex.fn.now());
      table.unique(['tenant_id', 'usuario_id'], 'uniq_equipe_membro');
      table.index(['tenant_id', 'equipe_id'], 'idx_equipe_membros_equipe');
    });
  }
};

exports.down = async function (knex) {
  await knex.schema.dropTableIfExists('equipe_membros');
  await knex.schema.dropTableIfExists('equipes');
};
