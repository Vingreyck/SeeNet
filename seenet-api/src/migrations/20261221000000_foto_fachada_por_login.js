// Foto da fachada passa a ser POR LOGIN, não mais por cliente.
//
// Um cliente (contrato) pode ter 2+ logins em casas diferentes. Com a chave
// antiga (tenant, cliente) todas as OS do cliente mostravam a MESMA foto, e
// cada foto nova sobrescrevia a da outra casa.
//
// - coluna nova `id_login` (o login do IXC da OS onde a foto foi tirada);
// - preenche as fotos que já existem a partir da OS de origem (os_id_origem);
// - a unique (tenant, cliente) vira (tenant, cliente, login).
// Idempotente: pode rodar de novo sem erro.
exports.up = async function (knex) {
  if (!(await knex.schema.hasTable('foto_fachada'))) return;

  if (!(await knex.schema.hasColumn('foto_fachada', 'id_login'))) {
    await knex.schema.alterTable('foto_fachada', (t) => {
      t.string('id_login', 32).nullable();
    });
  }

  // Fotos antigas: descobre o login pela OS em que foram tiradas.
  await knex.raw(`
    UPDATE foto_fachada f
       SET id_login = NULLIF(NULLIF(os.dados_ixc->>'id_login', ''), '0')
      FROM ordem_servico os
     WHERE f.id_login IS NULL
       AND f.os_id_origem IS NOT NULL
       AND os.id::text = f.os_id_origem
       AND os.tenant_id = f.tenant_id
  `);

  // Troca a unique: antes 1 foto por cliente, agora 1 por (cliente, login).
  await knex.raw('ALTER TABLE foto_fachada DROP CONSTRAINT IF EXISTS foto_fachada_tenant_id_cliente_id_externo_unique');
  await knex.raw('DROP INDEX IF EXISTS foto_fachada_tenant_id_cliente_id_externo_unique');
  // Rede de segurança: se a unique antiga tiver OUTRO nome no banco, remove
  // qualquer unique que seja exatamente (tenant_id, cliente_id_externo) —
  // senão a 2ª foto do mesmo cliente (outro login) daria erro de duplicado.
  await knex.raw(`
    DO $$
    DECLARE c record;
    BEGIN
      FOR c IN
        SELECT con.conname
          FROM pg_constraint con
         WHERE con.conrelid = 'foto_fachada'::regclass
           AND con.contype = 'u'
           AND (SELECT array_agg(a.attname::text ORDER BY a.attname)
                  FROM unnest(con.conkey) k
                  JOIN pg_attribute a ON a.attrelid = con.conrelid AND a.attnum = k)
               = ARRAY['cliente_id_externo', 'tenant_id']
      LOOP
        EXECUTE format('ALTER TABLE foto_fachada DROP CONSTRAINT %I', c.conname);
      END LOOP;
    END $$;
  `);
  await knex.raw(`
    CREATE UNIQUE INDEX IF NOT EXISTS uniq_foto_fachada_cliente_login
        ON foto_fachada (tenant_id, cliente_id_externo, (COALESCE(id_login, '')))
  `);
};

exports.down = async function (knex) {
  if (!(await knex.schema.hasTable('foto_fachada'))) return;
  await knex.raw('DROP INDEX IF EXISTS uniq_foto_fachada_cliente_login');
  // Não recria a unique antiga: com 2+ fotos por cliente ela falharia.
  if (await knex.schema.hasColumn('foto_fachada', 'id_login')) {
    await knex.schema.alterTable('foto_fachada', (t) => t.dropColumn('id_login'));
  }
};
