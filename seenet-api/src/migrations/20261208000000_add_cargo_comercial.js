/**
 * Cargo novo `comercial` (módulo Comercial / Banco de Horas do VR).
 *
 * A coluna `usuarios.tipo_usuario` nasceu com uma trava CHECK que só aceitava
 * 'tecnico' e 'administrador' (knex `table.enum`). Como 'gestor_seguranca' já
 * funciona em produção, essa trava foi alterada NA MÃO em algum momento — e não
 * sabemos o nome nem a lista exata dela. Por isso esta migração:
 *   1. acha TODA trava CHECK da tabela que mencione `tipo_usuario` (seja qual
 *      for o nome) e remove;
 *   2. recria UMA trava com a lista conhecida + o cargo novo + qualquer valor
 *      que JÁ exista no banco (assim nunca falha por causa de um dado antigo).
 * Idempotente: rodar de novo só recria a mesma trava.
 */
const CARGOS_CONHECIDOS = ['tecnico', 'administrador', 'gestor_seguranca', 'gestor', 'comercial'];

async function travasTipoUsuario(knex) {
  const r = await knex.raw(`
    SELECT conname, pg_get_constraintdef(oid) AS def
    FROM pg_constraint
    WHERE conrelid = 'usuarios'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%tipo_usuario%'
  `);
  return r.rows || [];
}

exports.up = async function (knex) {
  // Caso raro: se a coluna tiver virado um ENUM nativo do Postgres (e não
  // texto + CHECK), o cargo novo entra no próprio tipo.
  const col = await knex.raw(`
    SELECT data_type, udt_name FROM information_schema.columns
    WHERE table_name = 'usuarios' AND column_name = 'tipo_usuario'
  `);
  const info = (col.rows || [])[0];
  if (info && info.data_type === 'USER-DEFINED') {
    await knex.raw(`ALTER TYPE ?? ADD VALUE IF NOT EXISTS 'comercial'`, [info.udt_name]);
    return;
  }

  const travas = await travasTipoUsuario(knex);
  for (const t of travas) {
    await knex.raw('ALTER TABLE usuarios DROP CONSTRAINT IF EXISTS ??', [t.conname]);
  }

  const existentes = await knex('usuarios').distinct('tipo_usuario').whereNotNull('tipo_usuario');
  const valores = new Set(CARGOS_CONHECIDOS);
  existentes.forEach((l) => valores.add(String(l.tipo_usuario)));

  const lista = [...valores].map((v) => knex.raw('?', [v]).toQuery()).join(', ');
  await knex.raw(
    `ALTER TABLE usuarios ADD CONSTRAINT usuarios_tipo_usuario_check CHECK (tipo_usuario IN (${lista}))`
  );
};

exports.down = async function () {
  // Sem volta automática de propósito: recolocar a trava antiga (sem
  // 'comercial') falharia se já houver usuário comercial gravado.
};
