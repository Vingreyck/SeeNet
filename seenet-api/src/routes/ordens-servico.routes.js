const express = require('express');
const router = express.Router();
const OrdensServicoController = require('../controllers/OrdensServicoController');
const authMiddleware = require('../middleware/auth');

// ✅ Todas as rotas requerem autenticação
router.use(authMiddleware);

// Buscar OSs do técnico logado (pendentes e em execução)
router.get('/minhas', OrdensServicoController.buscarMinhasOSs.bind(OrdensServicoController));

// Buscar OSs concluídas
router.get('/concluidas', OrdensServicoController.buscarOSsConcluidas.bind(OrdensServicoController));

// Rastreamento ao vivo
router.get('/acompanhamento', OrdensServicoController.listarAcompanhamento.bind(OrdensServicoController));

// 📊 Dashboard de indicadores (tela Administração → Dashboard). A função
// existia desde sempre no controller, mas NUNCA tinha sido ligada a uma rota —
// a tela recebia 404 e mostrava "Sem dados". Só admin (são números da empresa
// inteira, com nome de técnico).
router.get('/dashboard', (req, res, next) => {
  const tipo = req.user && req.user.tipo_usuario;
  if (!['administrador', 'admin'].includes(tipo)) {
    return res.status(403).json({ success: false, error: 'Apenas administradores' });
  }
  return next();
}, OrdensServicoController.buscarDashboard.bind(OrdensServicoController));
router.put('/:id/location', OrdensServicoController.atualizarLocalizacao.bind(OrdensServicoController));
router.get('/:id/location', OrdensServicoController.consultarLocalizacao.bind(OrdensServicoController));
router.delete('/:id/location', OrdensServicoController.pararLocalizacao.bind(OrdensServicoController));
router.get('/:id/trilha', OrdensServicoController.consultarTrilha.bind(OrdensServicoController));
// 🎯 Rota até o cliente + tempo de chegada (acompanhamento do admin)
router.get('/:id/rota-destino', OrdensServicoController.rotaDestino.bind(OrdensServicoController));

// Buscar detalhes de uma OS
router.get('/:id/detalhes', OrdensServicoController.buscarDetalhesOS.bind(OrdensServicoController));

// 🤖 Briefing da OS (o que o técnico precisa saber antes de chegar). Nunca
// falha por causa da IA — sem ela, devolve só os fatos. ?refresh=1 força regerar.
router.get('/:id/briefing', OrdensServicoController.buscarBriefing.bind(OrdensServicoController));

// 📈 Histórico do sinal da ONU, leitura por leitura (o que o IXC mostra na tela
// de histórico). Separado do briefing pra não trafegar ~84 linhas em toda OS.
router.get('/:id/historico-sinal', OrdensServicoController.buscarHistoricoSinal.bind(OrdensServicoController));

// Listar admins para seleção
router.get('/admins', OrdensServicoController.listarAdmins.bind(OrdensServicoController));

// Listar técnicos da empresa (para encaminhar OS)
router.get('/tecnicos', OrdensServicoController.listarTecnicos.bind(OrdensServicoController));

// 1️⃣ Deslocamento (técnico saindo)
router.post('/:id/deslocar', OrdensServicoController.deslocarParaOS.bind(OrdensServicoController));

// 2️⃣ Chegada ao local (técnico chegou)
router.post('/:id/chegar-local', OrdensServicoController.chegarAoLocal.bind(OrdensServicoController));

// 3️⃣ Finalizar OS (serviço concluído)
router.post('/:id/finalizar', OrdensServicoController.finalizarExecucao.bind(OrdensServicoController));

// 4️⃣ Reagendar OS (cliente não estava → volta pra "Aguardando Agendamento" no IXC)
router.post('/:id/reagendar', OrdensServicoController.reagendarOS.bind(OrdensServicoController));

// 5️⃣ Encaminhar OS para outro técnico
router.post('/:id/encaminhar', OrdensServicoController.encaminharOS.bind(OrdensServicoController));

// 📦📸 Sincroniza material/patrimônio/fotos com o IXC DURANTE a execução (sem
// esperar finalizar/reagendar/encaminhar) — gestor acompanha em tempo real e
// não precisa reabrir a OS só pra corrigir foto/produto.
router.post('/:id/sincronizar-materiais', OrdensServicoController.sincronizarMateriaisEmAndamento.bind(OrdensServicoController));

// 🧹 Limpar MAC do login do cliente (botão Limpar MAC do IXC)
router.post('/:id/limpar-mac', OrdensServicoController.limparMac.bind(OrdensServicoController));

// 💾 Rascunho do wizard no servidor (preserva tudo ao reagendar/encaminhar)
router.get('/:id/rascunho', OrdensServicoController.buscarRascunho.bind(OrdensServicoController));
router.post('/:id/rascunho', OrdensServicoController.salvarRascunho.bind(OrdensServicoController));
router.delete('/:id/rascunho', OrdensServicoController.deletarRascunho.bind(OrdensServicoController));

router.get('/:id/historico-endereco', OrdensServicoController.buscarHistoricoEndereco.bind(OrdensServicoController));

// 🏠 Técnico corrige o endereço em campo (número/referência/complemento errados
// no cadastro). Grava no SeeNet + no cadastro do login e na OS no IXC.
router.put('/:id/endereco', OrdensServicoController.atualizarEnderecoOS.bind(OrdensServicoController));

// 📷 Foto da fachada (frente da casa) do cliente — 1 por cliente, só no SeeNet
router.get('/:id/fachada', OrdensServicoController.buscarFachada.bind(OrdensServicoController));
router.post('/:id/fachada', OrdensServicoController.salvarFachada.bind(OrdensServicoController));


module.exports = router;