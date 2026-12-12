# Pesquisa para agentes — publicada em 27 de novembro de 2026

Site: https://agent-sentinel-app.pages.dev/

Pesquisa: https://agent-sentinel-app.pages.dev/.well-known/search?q=hotspot

Documentação pública: https://agent-sentinel-app.pages.dev/agent-search.md

## Configuração

- Conta Cloudflare pessoal `e4db60303fe81b695d7789bc19a3d7e8`.
- AI Search namespace: `agent-sentinel`; instância: `agent-sentinel-public`.
- Fonte: exclusivamente o sitemap público do site, 15 páginas PT/EN/ES, indexadas com sucesso. Parsing estático, sem imagens; pesquisa híbrida, sem reescrita nem reranking.
- Endpoint público Cloudflare: `https://ee95b8ed-f6c6-4b49-b5f5-8c503a075645.search.ai.cloudflare.com/search`.
- Apenas `/search` ativo. Chat completions e MCP desativados. Limite público configurado na Cloudflare: 1 pedido por hora. Nenhum plano pago foi ativado.
- A Cloudflare inclui 1.000 consultas semânticas por mês; os limites, condições e eventuais cobranças além da quota devem continuar a ser revistos em https://developers.cloudflare.com/ai-search/platform/limits-pricing/. O limite de pedidos não é apresentado como garantia contratual de faturação zero.

## Compatibilidade com pages.dev

O botão Search for Agents exige uma zona/domínio gerido na conta. Como este site usa apenas pages.dev, a integração foi feita com AI Search e um adaptador Pages em `_worker.js`.

Só `/.well-known/search` invoca o Worker (`_routes.json`). As restantes páginas e recursos continuam estáticos. O adaptador aceita GET, HEAD, QUERY, POST e OPTIONS; limita o tamanho das perguntas/corpos, devolve Markdown com fontes do próprio site e guarda respostas em cache.

Quando AI Search falha, demora mais de cinco segundos ou devolve um limite, o adaptador pesquisa um índice das mesmas páginas gerado no build. Essa alternativa usa correspondência de palavras, não pesquisa semântica. Não gera respostas nem lê conversas, clientes, licenças ou segredos.

Os metadados `agent:endpoint`, `agent:method`, `agent:documentation` e `agent:instructions` são gerados nas 15 páginas. `llms.txt` anuncia também a pesquisa.

## Validação

- 10 testes Node passaram: formatos, idiomas, limites, origem das fontes, alternativa local e encaminhamento dos recursos estáticos.
- Publicação de produção confirmada como Success na Cloudflare.
- Testes HTTP no site publicado: GET devolveu conteúdo de AI Search; QUERY e POST devolveram conteúdo do índice do site ao atingir o limite. Todos HTTP 200 e `text/markdown`, com fontes públicas válidas.
- Homepage, EN, ES e instalação continuam acessíveis com os metadados de descoberta.
- Download público preservado em 1.0.0. Não foi publicada nova versão da app nem alterada a rede do Mac nesta tarefa.

Ao reconstruir enquanto a release pública 1.0.1 estiver pendente, usar `AGENT_SENTINEL_PUBLIC_VERSION=1.0.0 node AgentSentinelWeb/build.mjs`.
