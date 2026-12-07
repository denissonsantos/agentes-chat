#!/usr/bin/env bash
# Monta a branch local `vps`: a main do oficial (upstream/main) mais as melhorias de melhorias.txt.
#
# Uso, dentro de um clone do fork com os remotos `origin` (fork) e `upstream` (oficial):
#   bash montar-vps.sh caminho/para/melhorias.txt
#
# O que faz:
#   1. Parte da main do oficial.
#   2. Faz merge de cada melhoria. Conflito fora de packages/db/migrations para tudo (exit 1).
#   3. Descarta as migrações das melhorias e gera uma só, a última da fila, a partir do schema já
#      com as melhorias. Ela é idempotente (IF NOT EXISTS) e tem `when` logo depois da última do
#      oficial, então roda de novo sem erro quando muda de número numa próxima montagem.
#   4. Roda typecheck, check:migrations e os testes que as melhorias tocam.
# Nada é enviado ao GitHub: o resultado é a branch local `vps`, que o workflow transforma em imagem.
set -euo pipefail

LISTA="${1:?informe o caminho do melhorias.txt}"
RELATORIO="${RELATORIO:-/dev/null}"
MIG=packages/db/migrations

relatar() { echo "$*" | tee -a "$RELATORIO"; }

git fetch --quiet upstream main
git fetch --quiet origin '+refs/heads/*:refs/remotes/origin/*'
git checkout --quiet -B vps upstream/main
relatar "Base: oficial \`$(git rev-parse --short upstream/main)\`"

falhas=0
while IFS= read -r br || [ -n "$br" ]; do
  br="${br%%#*}"; br="$(echo "$br" | xargs)"
  [ -z "$br" ] && continue
  if ! git rev-parse --verify --quiet "origin/$br" >/dev/null; then
    relatar "- **$br**: a branch não existe no fork."; falhas=1; continue
  fi
  git merge --quiet --no-ff --no-commit "origin/$br" >/dev/null 2>&1 || true
  conflitos="$(git diff --name-only --diff-filter=U | grep -v "^$MIG/" || true)"
  if [ -n "$conflitos" ]; then
    git merge --abort
    relatar "- **$br**: conflito com o oficial em:"
    while IFS= read -r f; do relatar "  - \`$f\`"; done <<<"$conflitos"
    falhas=1; continue
  fi
  # As migrações ficam como as do oficial; a das melhorias é gerada de novo no fim.
  git checkout HEAD -- "$MIG"
  git diff --cached --name-only --diff-filter=A HEAD -- "$MIG" | xargs -r git rm --quiet -f --
  if git diff --cached --quiet HEAD; then
    git merge --abort 2>/dev/null || true
    relatar "- **$br**: nada a acrescentar (já está no oficial?)."
    continue
  fi
  git commit --quiet --no-edit -m "Merge $br ($(git rev-parse --short "origin/$br"))"
  relatar "- **$br** \`$(git rev-parse --short "origin/$br")\`: ok"
done <"$LISTA"

[ "$falhas" = 0 ] || { relatar ""; relatar "Montagem interrompida: resolva na branch da melhoria (merge de upstream/main) e rode de novo."; exit 1; }

bun install --frozen-lockfile >/dev/null

antes="$(ls "$MIG"/*.sql | sort | tail -1)"
bun run db:generate melhorias_do_fork >/dev/null
depois="$(ls "$MIG"/*.sql | sort | tail -1)"
if [ "$antes" != "$depois" ]; then
  arq="$depois"
  # Idempotente: pode rodar de novo quando a migração ganhar outro número numa montagem futura.
  sed -i -E \
    -e 's/ADD COLUMN "/ADD COLUMN IF NOT EXISTS "/g' \
    -e 's/CREATE TABLE "/CREATE TABLE IF NOT EXISTS "/g' \
    -e 's/CREATE (UNIQUE )?INDEX "/CREATE \1INDEX IF NOT EXISTS "/g' \
    "$arq"
  # Só passam comandos que aguentam rodar duas vezes; o resto precisa de revisão manual.
  outros="$(sed 's/--> statement-breakpoint/\n/g' "$arq" | grep -v -E '^\s*$' \
    | grep -v -E '(ADD COLUMN IF NOT EXISTS|CREATE TABLE IF NOT EXISTS|CREATE (UNIQUE )?INDEX IF NOT EXISTS)' \
    | grep -v -E '^\s*("|\)|CONSTRAINT|--)' || true)"
  if [ -n "$outros" ]; then
    relatar "Migração das melhorias com comandos que não aguentam rodar duas vezes (revisar à mão):"
    relatar '```sql'; relatar "$outros"; relatar '```'
    exit 1
  fi
  # `when` logo depois da última migração do oficial (scripts/check-migrations.ts exige ordem crescente).
  bun -e '
    const p = "packages/db/migrations/meta/_journal.json";
    const j = await Bun.file(p).json();
    const n = j.entries.length;
    j.entries[n - 1].when = j.entries[n - 2].when + 1;
    await Bun.write(p, JSON.stringify(j, null, 2) + "\n");
  '
  git add -A "$MIG"
  git commit --quiet -m "Migração das melhorias do fork ($(basename "$arq"))"
  relatar "Migração das melhorias: \`$(basename "$arq")\`"
else
  relatar "As melhorias não mudam o banco."
fi

bun run typecheck >/dev/null
bun run check:migrations >/dev/null
testes="$(git diff --name-only upstream/main vps -- '*.test.ts' | while read -r f; do [ -f "$f" ] && echo "$f"; done)"
if [ -n "$testes" ]; then
  # shellcheck disable=SC2086
  bun test $testes
  relatar "Testes das melhorias: ok ($(echo "$testes" | wc -l | xargs) arquivo(s))"
fi
relatar "Branch vps: \`$(git rev-parse --short vps)\`"
