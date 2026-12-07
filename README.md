# Fork do agentes.chat com melhorias próprias

Este branch (`ops`, o padrão do fork) guarda só a automação. O código fica nas outras branches:

| Branch | O que é |
|---|---|
| `main` | Cópia da main do oficial. Não recebe commits próprios (botão **Sync fork** no GitHub, se quiser atualizá-la). |
| `feat/...` | Uma melhoria por branch, criada a partir da main do oficial e com PR aberto para o oficial. |
| `ops` | Esta automação: `melhorias.txt`, `scripts/montar-vps.sh`, o workflow e o script da VPS. |

## Como a imagem é montada

O workflow **Sincronizar com o oficial e gerar imagem** roda todo dia às 04:17 UTC, ou pelo botão *Run workflow* na aba Actions:

1. Parte da main do oficial e faz merge de cada branch de `melhorias.txt`.
2. Conflito fora das migrações: para e abre uma issue com a etiqueta `sincronizacao`, com a branch e os arquivos.
3. As migrações das melhorias são descartadas e geradas de novo, numa só, a última da fila. Ela é idempotente (`IF NOT EXISTS`), então roda de novo sem erro quando muda de número. Um comando que não aguente rodar duas vezes para a montagem.
4. Roda `typecheck`, `check:migrations` e os testes que as melhorias tocam.
5. Gera `ghcr.io/denissonsantos/agentes-chat:vps` e `:vps-AAAAMMDD-<commit>`.

## Atualizar a VPS

Na VPS, como root:

```bash
/opt/agentes/atualizar.sh
```

Ele faz backup do banco (`/var/backups/agentes`, guarda 7), troca a imagem e espera o agentes ficar saudável. Se não ficar em 5 minutos, volta para a imagem anterior. Log em `/var/log/agentes-atualizar.log`.

Para fixar uma montagem: `./atualizar.sh ghcr.io/denissonsantos/agentes-chat:vps-AAAAMMDD-xxxx`. Para voltar ao oficial: `./atualizar.sh ghcr.io/agentes-chat/agentes:latest`.

## Nova melhoria

1. Crie a branch a partir de `upstream/main`, implemente, faça commit e envie ao fork.
2. Acrescente a branch em `melhorias.txt` (neste branch `ops`) e rode o workflow.
3. Abra o PR para o oficial. Quando ele entrar, tire a linha de `melhorias.txt`.

## Quando um conflito aparecer

Na branch da melhoria: `git fetch upstream && git merge upstream/main`, resolva, rode os testes dela, envie ao fork e rode o workflow de novo. Conflito em `packages/db/migrations/meta/*`: fique com a versão do oficial e rode `bun run db:generate <nome>`.

## Ao voltar para a imagem oficial

Se o oficial aceitar uma melhoria com migração, confira se a versão dele usa `IF NOT EXISTS`. Se não usar, ela falha num banco que já tem as colunas da versão do fork: restaure o backup ou ajuste antes de trocar.
