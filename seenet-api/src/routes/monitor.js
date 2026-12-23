// src/routes/monitor.js — monitor externo da BBnet (somente leitura)
const express = require('express');
const rateLimit = require('express-rate-limit');
const router = express.Router();
const monitorAuth = require('../middleware/monitorAuth');
const monitor = require('../services/MonitorService');

// 30 tentativas por minuto por IP para quem NÃO tem a chave (passou disso: 429
// com Retry-After). Quem tem a chave certa não conta nem é bloqueado, então um
// terceiro no mesmo IP não derruba o monitor; o banco já é protegido pelo cache.
const limite = rateLimit({
  windowMs: 60 * 1000,
  limit: 30,
  skip: monitorAuth.chaveValida,
  standardHeaders: true,
  legacyHeaders: false,
  message: { success: false, error: 'Muitas tentativas' },
});

router.get('/tecnicos', limite, monitorAuth, async (req, res) => {
  try {
    const dados = await monitor.obter();
    // `send` e não `json`: o formatResponse embrulharia em {success, data} e o
    // monitor espera o formato exato.
    res.set('Cache-Control', 'no-store').type('application/json').send(JSON.stringify(dados));
  } catch (error) {
    console.error('❌ [MONITOR] Erro ao montar a resposta:', error.message);
    res.set('Retry-After', '30')
      .status(503).json({ success: false, error: 'Dados indisponíveis no momento' });
  }
});

module.exports = router;
