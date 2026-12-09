// Uma pessoa pode estar em MAIS DE UMA equipe (pedido do Vinícius, 9/dez/2026).
//
// A migração anterior (20261209000000_create_equipes.js) criou a regra
// "uma equipe por pessoa" (constraint uniq_equipe_membro = tenant + usuário).
// Aqui ela sai e entra "não repetir a mesma pessoa na MESMA equipe".
// Quem já está numa equipe continua nela — nenhum dado muda.
//
// Idempotente (IF EXISTS / IF NOT EXISTS): rodar de novo não faz nada.

exports.up = async function (knex) {
  if (!(await knex.schema.hasTable('equipe_membros'))) return;
  await knex.raw('ALTER TABLE equipe_membros DROP CONSTRAINT IF EXISTS uniq_equipe_membro');
  await knex.raw('DROP INDEX IF EXISTS uniq_equipe_membro');
  await knex.raw(
    'CREATE UNIQUE INDEX IF NOT EXISTS uniq_equipe_membro_por_equipe ON equipe_membros (tenant_id, equipe_id, usuario_id)'
  );
  await knex.raw('CREATE INDEX IF NOT EXISTS idx_equipe_membros_usuario ON equipe_membros (tenant_id, usuario_id)');
};

exports.down = async function (knex) {
  if (!(await knex.schema.hasTable('equipe_membros'))) return;
  // Volta pra "uma equipe por pessoa": fica só o vínculo mais antigo de cada um.
  await knex.raw(`
    DELETE FROM equipe_membros m
    USING equipe_membros o
    WHERE m.tenant_id = o.tenant_id AND m.usuario_id = o.usuario_id AND m.id > o.id
  `);
  await knex.raw('DROP INDEX IF EXISTS idx_equipe_membros_usuario');
  await knex.raw('DROP INDEX IF EXISTS uniq_equipe_membro_por_equipe');
  await knex.raw(
    'ALTER TABLE equipe_membros ADD CONSTRAINT uniq_equipe_membro UNIQUE (tenant_id, usuario_id)'
  );
};
