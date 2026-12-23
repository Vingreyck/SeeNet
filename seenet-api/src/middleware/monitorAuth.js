// src/middleware/monitorAuth.js
//
// Autenticação do monitor externo: "Authorization: Bearer <chave>", com a chave
// na variável MONITOR_API_KEY (mínimo 32 caracteres). Não tem relação com o
// login dos usuários. A chave NUNCA vai para o log.
const crypto = require('crypto');

const TAMANHO_MINIMO = 32;

// Compara os resumos (sempre 32 bytes): o tempo não revela nem o tamanho da chave.
const resumo = (v) => crypto.createHash('sha256').update(v, 'utf8').digest();

const chaveConfigurada = () => {
  const chave = (process.env.MONITOR_API_KEY || '').trim();
  return chave.length < TAMANHO_MINIMO ? null : chave;
};

/** O pedido traz a chave certa? */
function chaveValida(req) {
  const chave = chaveConfigurada();
  const m = /^Bearer[ ]+(\S+)$/i.exec(req.headers.authorization || '');
  return !!chave && !!m && crypto.timingSafeEqual(resumo(m[1]), resumo(chave));
}

function monitorAuth(req, res, next) {
  if (!chaveConfigurada()) {
    return res.status(503).json({ success: false, error: 'Monitor não configurado' });
  }
  if (!chaveValida(req)) {
    return res.status(401).json({ success: false, error: 'Não autorizado' });
  }
  next();
}

module.exports = monitorAuth;
module.exports.chaveValida = chaveValida;
