# Agent Sentinel: site público

Página estática para Cloudflare Pages Free, em português, inglês e espanhol, com o ícone Olho. O site não inclui chaves privadas, tokens do Polar nem código da aplicação macOS.

Gerar: `node build.mjs` (testes: `node --test test/`).
Pasta a publicar: `dist/`.
Arquivo de carregamento: `../Agent-Sentinel-site-Cloudflare.zip`, com o conteúdo de `dist/` na raiz.

Pesquisa para agentes: `/.well-known/search` aceita GET (`q`), HTTP QUERY e POST e devolve Markdown com fontes. A integração usa Cloudflare AI Search e um índice das próprias páginas como alternativa quando o serviço é limitado ou indisponível. Configuração e limites em [SEARCH.md](SEARCH.md).

Os downloads apontam diretamente para a release verificada do GitHub. Todas as funcionalidades são gratuitas. Não existem botões de compra; um URL Ko-fi só é apresentado quando está configurado e validado.

Os termos e a política de privacidade estão em `src/legal/` (um ficheiro por língua e documento) e são gerados em `/terms/` e `/privacy/` de cada língua, com a identificação do vendedor.
